import AVFoundation
import ScreenCaptureKit
import SwiftUI

/// Records one display to a video, with the microphone when asked. While it runs the notch shows its time and a Stop.
@MainActor
final class ScreenRecorder: NSObject, ObservableObject {
    static let shared = ScreenRecorder()
    static let activityKey = "recording"
    static let savedKey = "recording-saved"
    /// The last recording saved to Media: its id there.
    private var last: String?

    @Published private(set) var since: Date?
    @Published private(set) var problem: String?
    @Published var microphone = UserDefaults.standard.bool(forKey: "recorderMicrophone") {
        didSet { UserDefaults.standard.set(microphone, forKey: "recorderMicrophone") }
    }
    @Published var target = RecordTarget(rawValue: UserDefaults.standard.string(forKey: "recorderTarget") ?? "") ?? .screen {
        didSet { UserDefaults.standard.set(target.rawValue, forKey: "recorderTarget") }
    }
    @Published var ratio = RecordRatio(rawValue: UserDefaults.standard.string(forKey: "recorderRatio") ?? "") ?? .original {
        didSet { UserDefaults.standard.set(ratio.rawValue, forKey: "recorderRatio") }
    }
    @Published var quality = RecordQuality(rawValue: UserDefaults.standard.string(forKey: "recorderQuality") ?? "") ?? .original {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: "recorderQuality") }
    }
    var format: RecordFormat { RecordFormat(ratio: ratio, quality: quality) }
    /// What the running recording shows, for the notch: "Screen", "Area" or the window's name.
    private var subject = "Screen"
    private var windowCapture: WindowCapture?

    private var session: AVCaptureSession?
    private var output: AVCaptureMovieFileOutput?
    /// The video being written now.
    private(set) var file: URL?
    private let queue = DispatchQueue(label: "app.chubi.recorder")

    var recording: Bool { since != nil }

    /// Starts what `target` names; a window recording passes the window picked in the island.
    func start(window: RecordableWindow? = nil) {
        guard !recording else { return }
        problem = nil
        // The quick answer is cached per process; when it says no, ask the live source before giving up.
        guard CGPreflightScreenCaptureAccess() else {
            Task { @MainActor in
                if await ScreenCapturePermission.ensure() { begin(window: window) } else { problem = ScreenCapturePermission.deniedMessage }
            }
            return
        }
        begin(window: window)
    }

    private func begin(window: RecordableWindow?) {
        guard !recording else { return }
        if microphone, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in Task { @MainActor in self?.begin(window: window) } }
            return
        }
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main ?? NSScreen.screens[0]
        if let window {
            beginWindow(window)
        } else if target == .area {
            AreaSelector.shared.select(on: screen, ratio: ratio.value, fullScreen: { [weak self] in
                self?.beginDisplay(screen, crop: nil)
            }, done: { [weak self] area, screen in
                guard let self, let area else { return }
                self.beginDisplay(screen, crop: area)
            })
        } else {
            beginDisplay(screen, crop: nil)
        }
    }

    private func beginWindow(_ window: RecordableWindow) {
        let file: URL
        do { file = try CaptureStore.shared.newFile("Screen", "mov") } catch { problem = error.localizedDescription; return }
        let capture = WindowCapture(file: file)
        capture.failed = { [weak self] message in
            guard let self, self.windowCapture === capture else { return }
            self.problem = message
            self.stop()
        }
        windowCapture = capture
        self.file = file
        subject = window.window.owningApplication?.applicationName ?? "Window"
        since = Date()
        announce()
        let picked = window.window
        let sound = microphone
        Task { @MainActor in
            do { try await capture.start(picked, microphone: sound, format: format) } catch {
                guard self.windowCapture === capture else { return }
                self.windowCapture = nil
                try? FileManager.default.removeItem(at: file)
                self.file = nil
                self.since = nil
                self.problem = error.localizedDescription
                self.announce()
            }
        }
    }

    /// The whole display, or `crop` of it (points, origin at the display's bottom left).
    private func beginDisplay(_ screen: NSScreen, crop: CGRect?) {
        guard !recording else { return }
        // The ratio cuts the display (or the dragged area) to its centre.
        let isArea = crop != nil
        let crop: CGRect? = ratio == .original ? crop : ratio.fit(in: crop ?? CGRect(origin: .zero, size: screen.frame.size))
        let display = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        let session = AVCaptureSession()
        let output = AVCaptureMovieFileOutput()
        guard let input = AVCaptureScreenInput(displayID: display), session.canAddInput(input) else {
            problem = "This display cannot be recorded."
            return
        }
        input.minFrameDuration = CMTime(value: 1, timescale: 30)
        input.capturesCursor = true
        input.capturesMouseClicks = true
        if let crop { input.cropRect = crop }
        session.addInput(input)
        if microphone {
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, let device = AVCaptureDevice.default(for: .audio),
               let sound = try? AVCaptureDeviceInput(device: device), session.canAddInput(sound) {
                session.addInput(sound)
            } else {
                problem = "Recording without sound: the microphone is not allowed."
            }
        }
        guard session.canAddOutput(output) else { problem = "The recording could not be set up."; return }
        session.addOutput(output)
        // Scaled to the quality asked; the capture itself stays at the screen's own resolution.
        let scale = screen.backingScaleFactor
        let pixels = crop.map { CGSize(width: $0.width * scale, height: $0.height * scale) }
            ?? CGSize(width: screen.frame.width * scale, height: screen.frame.height * scale)
        if let size = format.outputSize(source: pixels, ratioApplied: true), let connection = output.connection(with: .video) {
            output.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.h264,
                                      AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)], for: connection)
        }
        let file: URL
        do { file = try CaptureStore.shared.newFile("Screen", "mov") } catch { problem = error.localizedDescription; return }
        self.session = session
        self.output = output
        self.file = file
        subject = isArea ? "Area" : "Screen"
        since = Date()
        announce()
        queue.async { [weak self] in
            session.startRunning()
            guard let self else { return }
            output.startRecording(to: file, recordingDelegate: self)
        }
    }

    func stop() {
        if let windowCapture, let file {
            windowCapture.stop { [weak self] error in
                MainActor.assumeIsolated { self?.finished(file, error: error) }
            }
            return
        }
        guard let output, let file else { return }
        queue.async { [weak self] in
            if output.isRecording { output.stopRecording(); return }
            // Stopped before the first frame: no callback would come.
            Task { @MainActor in self?.finished(file, error: nil) }
        }
    }

    /// For quitting: stops and gives the video a moment to be closed properly.
    func stopAndWait(_ seconds: TimeInterval = 3) {
        guard let file else { return }
        stop()
        let deadline = Date().addingTimeInterval(seconds)
        while self.file == file, Date() < deadline { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
    }

    private func announce() {
        let service = IslandService.shared
        guard let app = service.app(.recorder, in: .shared) else { return }
        guard let since else { service.end(appID: app.id, key: Self.activityKey, announceStop: false); return }
        var content = IslandContent(icon: "record.circle.fill", title: "Recording", subtitle: subject, tint: "#FF4D5E")
        content.startedAt = since
        // No announcement or wave: they would be in the video, and the closed island shows the Stop at once.
        content.quiet = true
        content.actions = [.init(id: "stop", title: "Stop", icon: "stop.fill")]
        service.update(app, key: Self.activityKey, content: content)
    }

    func perform(_ action: String) {
        switch action {
        case "stop": stop()
        case "reveal": if let last { IslandService.shared.showOnShelf(last, store: .shared) }
        default: break
        }
    }

    /// A short notice in the notch: the video is in Media, with a way to it.
    private func announceSaved(_ id: String) {
        last = id
        let service = IslandService.shared
        guard let app = service.app(.recorder, in: .shared) else { return }
        var content = IslandContent(icon: "checkmark.circle.fill", title: "Recording saved", subtitle: "In Media", tint: "#FF4D5E")
        content.actions = [.init(id: "reveal", title: "Show", icon: "play.rectangle")]
        service.update(app, key: Self.savedKey, content: content)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if self.last == id { service.end(appID: app.id, key: Self.savedKey, announceStop: false) }
        }
    }

    private func finished(_ url: URL, error: String?) {
        // A late word about an earlier recording changes nothing now.
        guard url == file else { return }
        let session = session
        queue.async { session?.stopRunning() }
        self.session = nil
        output = nil
        windowCapture = nil
        file = nil
        since = nil
        if let error { problem = error }
        announce()
        do {
            if let item = try CaptureStore.shared.keep(url, as: .recording) { announceSaved(item.id) }
        } catch { problem = "The recording could not be moved to Media: \(error.localizedDescription)" }
    }
}

extension ScreenRecorder: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection], error: Error?) {
        // A recording ended by a limit still counts as finished.
        let finished = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool
        let problem = finished == true ? nil : error?.localizedDescription
        Task { @MainActor in self.finished(outputFileURL, error: problem) }
    }
}

struct IslandRecorderApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var recorder = ScreenRecorder.shared
    @ObservedObject private var shelf = ShelfStore.shared
    @State private var windows: [RecordableWindow] = []
    @State private var loadingWindows = false
    @State private var choosingWindow = false

    private static let red = Color(red: 0.98, green: 0.30, blue: 0.38)

    var body: some View { page.islandPreviews(service, store) }

    /// Starts at once, with the island out of the way first so neither the area picker nor the video has it in.
    private func begin(_ target: RecordTarget) {
        recorder.target = target
        if target == .window { choosingWindow = true; reloadWindows(); return }
        choosingWindow = false
        if target == .area { service.close(store: store) }
        recorder.start()
        if recorder.recording { service.close(store: store) }
    }

    private var page: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                if recorder.recording {
                    HStack(spacing: 12) {
                        NativeAppButton(icon: "stop.fill", title: "Stop", tint: Self.red, help: "Stop and save") { recorder.stop() }
                        if let since = recorder.since {
                            TimelineView(.periodic(from: since, by: 1)) { context in
                                Text(TasksStore.clock(context.date.timeIntervalSince(since)))
                                    .font(IslandLamp.title(15, .bold).monospacedDigit()).foregroundStyle(Self.red)
                            }
                        }
                        Spacer()
                        IslandMediaLink(service: service, store: store)
                    }
                } else {
                    // What to record: a click on a source starts it, no second step.
                    HStack(spacing: 8) {
                        ForEach(RecordTarget.allCases) { target in
                            RecordSourceTile(target: target, selected: choosingWindow && target == .window, tint: Self.red) { begin(target) }
                        }
                    }
                    HStack(spacing: 10) {
                        NativeAppButton(icon: recorder.microphone ? "mic.fill" : "mic.slash",
                                        title: recorder.microphone ? "Mic on" : "Mic off",
                                        help: "Record your voice with the screen") { recorder.microphone.toggle() }
                        Spacer()
                        IslandMediaLink(service: service, store: store)
                    }
                    if choosingWindow { windowList }
                }
                if let problem = recorder.problem {
                    HStack(spacing: 8) {
                        Text(problem).font(.system(size: 11)).foregroundStyle(Color(red: 1, green: 0.66, blue: 0.5))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        NativeAppButton(title: "Settings", help: "Open Screen Recording in System Settings") {
                            service.close(store: store)
                            ScreenCapturePermission.openSettings()
                        }
                    }
                }
                if !shelf.captures(.recording).isEmpty {
                    IslandCaptureStrip(capture: .recording, service: service, store: store)
                }
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
            .modifier(IslandHeightReporter { height in
                if let app = service.app(.recorder, in: store) { service.resize(app, height: height) }
            })
        }
    }

    @ViewBuilder private var windowList: some View {
        if windows.isEmpty {
            Text(loadingWindows ? "Looking for windows…" : "No windows to record.")
                .font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.55))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 2) {
                ForEach(windows.prefix(8)) { window in
                    RecordWindowRow(window: window) {
                        service.close(store: store)
                        recorder.start(window: window)
                    }
                }
            }
        }
    }

    private func reloadWindows() {
        loadingWindows = true
        Task { @MainActor in
            windows = await RecordableWindow.list()
            loadingWindows = false
        }
    }
}

/// Screen, Window or Area: a click starts that recording (a window first asks which).
private struct RecordSourceTile: View {
    let target: RecordTarget
    let selected: Bool
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: target.icon).font(.system(size: 17, weight: .semibold))
                Text(target.title).font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(selected || hovering ? Color.white : IslandLamp.cream.opacity(0.75))
            .frame(maxWidth: .infinity).frame(height: 58)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? tint.opacity(0.6) : hovering ? tint.opacity(0.35) : IslandLamp.warm.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
        .help(target == .window ? "Choose a window to record" : "Record the \(target.title.lowercased())")
    }
}

/// A window to record: its app's icon and its title; a click starts.
private struct RecordWindowRow: View {
    let window: RecordableWindow
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let pid = window.window.owningApplication?.processID,
                   let icon = NSRunningApplication(processIdentifier: pid)?.icon {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                } else {
                    Image(systemName: "macwindow").font(.system(size: 11)).frame(width: 16, height: 16)
                }
                Text(window.label).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if hovering { Image(systemName: "record.circle").font(.system(size: 11, weight: .bold)) }
            }
            .foregroundStyle(IslandLamp.cream.opacity(hovering ? 1 : 0.75))
            .padding(.horizontal, 8).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(IslandLamp.warm.opacity(hovering ? 0.14 : 0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .help("Record \(window.label)")
    }
}


/// The dropdown under the notch's Record button: what to record, one click each; Window shows the windows to pick from.
struct RecordQuickMenu: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var recorder = ScreenRecorder.shared
    @State private var windows: [RecordableWindow] = []
    @State private var pickingWindow = false
    @State private var loading = false

    private static let red = Color(red: 0.98, green: 0.30, blue: 0.38)

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if pickingWindow {
                row("chevron.left", "Windows") { pickingWindow = false }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        if windows.isEmpty {
                            Text(loading ? "Looking for windows…" : "No windows to record.")
                                .font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.55)).padding(8)
                        }
                        ForEach(windows.prefix(10)) { window in
                            row("macwindow", window.label) {
                                begin(.window) { recorder.start(window: window) }
                            }
                        }
                    }
                }
                .frame(maxHeight: 130)
            } else {
                ForEach(RecordTarget.allCases) { target in
                    row(target.icon, target.title) {
                        if target == .window { pickingWindow = true; reload() }
                        else { begin(target) { recorder.start() } }
                    }
                }
                Divider().overlay(IslandLamp.cream.opacity(0.12)).padding(.vertical, 2)
                row(recorder.microphone ? "mic.fill" : "mic.slash", recorder.microphone ? "Mic on" : "Mic off") {
                    recorder.microphone.toggle()
                }
                Divider().overlay(IslandLamp.cream.opacity(0.12)).padding(.vertical, 2)
                // A shape opens the region picker at once, with a region of that shape ready in the middle.
                choices("Shape", RecordRatio.allCases, selected: recorder.ratio, title: \.title) { item in
                    recorder.ratio = item
                    if item != .original { begin(.area) { recorder.start() } }
                }
                choices("Size", RecordQuality.allCases, selected: recorder.quality, title: \.title) { recorder.quality = $0 }
            }
            if let problem = recorder.problem {
                Text(problem).font(.system(size: 10.5)).foregroundStyle(Color(red: 1, green: 0.66, blue: 0.5))
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8)
            }
        }
        .padding(6)
        .frame(width: 262)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.11)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Self.red.opacity(0.35), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
    }

    /// A label and a few options in a line; the current one is lit.
    private func choices<Item: Identifiable & Equatable>(_ label: String, _ items: [Item], selected: Item,
                                                         title: KeyPath<Item, String>, set: @escaping (Item) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(IslandLamp.cream.opacity(0.55))
                .frame(width: 38, alignment: .leading)
            ForEach(items) { item in
                let on = item == selected
                Button { set(item) } label: {
                    Text(item[keyPath: title]).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(on ? Color.white : IslandLamp.cream.opacity(0.7))
                        .frame(maxWidth: .infinity).frame(height: 22)
                        .background(Capsule().fill(on ? Self.red.opacity(0.6) : IslandLamp.warm.opacity(0.08)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).focusable(false)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 1)
    }

    private func begin(_ target: RecordTarget, _ start: () -> Void) {
        recorder.target = target
        // Out of the way first, so neither the area picker nor the video has the island in it.
        service.close(store: store)
        start()
    }

    private func reload() {
        loading = true
        Task { @MainActor in
            windows = await RecordableWindow.list()
            loading = false
        }
    }

    private func row(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        RecordQuickRow(icon: icon, title: title, tint: Self.red, action: action)
    }
}

private struct RecordQuickRow: View {
    let icon: String
    let title: String
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).font(.system(size: 11.5, weight: .semibold)).frame(width: 16)
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .foregroundStyle(hovering ? Color.white : IslandLamp.cream.opacity(0.82))
            .padding(.horizontal, 9).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? tint.opacity(0.45) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
    }
}
