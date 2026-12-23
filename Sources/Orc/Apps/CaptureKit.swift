import AppKit
import AVFoundation
import CoreImage
import ScreenCaptureKit
import SwiftUI

/// What Record and Screenshot share: the same sources (Screen, Window, Area), shapes, sizes and exclusions, the same
/// picker page in the notch, and the same way of turning a choice into pixels (ScreenCaptureKit).

/// What is captured: a whole display, an area dragged out on one (points, origin at the display's bottom left) or a window.
enum CaptureSubject {
    case screen(NSScreen)
    case area(NSScreen, CGRect)
    case window(RecordableWindow)

    var name: String {
        switch self {
        case .screen: "Screen"
        case .area: "Area"
        case .window(let item): item.window.owningApplication?.applicationName ?? "Window"
        }
    }
}

/// Settings both kinds use: what to leave out of the picture, and the sound of a recording.
@MainActor
final class CaptureShared: ObservableObject {
    static let shared = CaptureShared()
    private let defaults = UserDefaults.standard

    /// The notch itself (every Capybara window) stays out of the picture. On unless switched off.
    @Published var hideCapybara: Bool { didSet { defaults.set(hideCapybara, forKey: "captureHideCapybara") } }
    /// The icons on the desktop stay out of the picture.
    @Published var hideDesktopIcons: Bool { didSet { defaults.set(hideDesktopIcons, forKey: "captureHideIcons") } }
    @Published var microphone: Bool { didSet { defaults.set(microphone, forKey: "recorderMicrophone") } }
    @Published var systemAudio: Bool { didSet { defaults.set(systemAudio, forKey: "recorderSystemAudio") } }

    private init() {
        hideCapybara = defaults.object(forKey: "captureHideCapybara") as? Bool ?? true
        hideDesktopIcons = defaults.bool(forKey: "captureHideIcons")
        microphone = defaults.bool(forKey: "recorderMicrophone")
        systemAudio = defaults.bool(forKey: "recorderSystemAudio")
    }
}

/// The last choices of one kind, kept for the next time the page opens.
@MainActor
final class CaptureOptions: ObservableObject {
    static let record = CaptureOptions(prefix: "recorder")
    static let screenshot = CaptureOptions(prefix: "screenshot")

    private let prefix: String
    @Published var target: RecordTarget { didSet { UserDefaults.standard.set(target.rawValue, forKey: prefix + "Target") } }
    @Published var ratio: RecordRatio { didSet { UserDefaults.standard.set(ratio.rawValue, forKey: prefix + "Ratio") } }
    @Published var quality: RecordQuality { didSet { UserDefaults.standard.set(quality.rawValue, forKey: prefix + "Quality") } }

    private init(prefix: String) {
        self.prefix = prefix
        let defaults = UserDefaults.standard
        target = RecordTarget(rawValue: defaults.string(forKey: prefix + "Target") ?? "") ?? .area
        ratio = RecordRatio(rawValue: defaults.string(forKey: prefix + "Ratio") ?? "") ?? .original
        quality = RecordQuality(rawValue: defaults.string(forKey: prefix + "Quality") ?? "") ?? .original
    }

    var format: RecordFormat { RecordFormat(ratio: ratio, quality: quality) }
}

/// Everything a capture needs, worked out from a subject and the options.
struct CapturePlan {
    var filter: SCContentFilter
    /// The part of the display to capture (points, origin top left); nil is all of it.
    var sourceRect: CGRect?
    /// Pixels of what is captured, and of the file when it is scaled (nil: the same).
    var captureSize: CGSize
    var outputSize: CGSize?

    @MainActor
    static func make(_ subject: CaptureSubject, options: CaptureOptions, shared: CaptureShared) async throws -> CapturePlan {
        func even(_ value: CGFloat) -> CGFloat { max(2, (value / 2).rounded(.down) * 2) }
        switch subject {
        case .window(let item):
            let scale = NSScreen.screens.first { $0.frame.intersects(item.window.frame) }?.backingScaleFactor ?? 2
            let size = CGSize(width: even(item.window.frame.width * scale), height: even(item.window.frame.height * scale))
            let format = RecordFormat(ratio: .original, quality: options.quality)
            return CapturePlan(filter: SCContentFilter(desktopIndependentWindow: item.window), sourceRect: nil, captureSize: size,
                               outputSize: format.outputSize(source: size, ratioApplied: false))
        case .screen(let screen), .area(let screen, _):
            var region = CGRect(origin: .zero, size: screen.frame.size)
            var isArea = false
            if case .area(_, let rect) = subject { region = rect; isArea = true }
            // The shape cuts the display (or the dragged area) to its centre.
            let crop = options.ratio == .original ? region : options.ratio.fit(in: region)
            let scale = screen.backingScaleFactor
            let size = CGSize(width: even(crop.width * scale), height: even(crop.height * scale))
            let filter = try await displayFilter(screen, shared: shared)
            let whole = !isArea && options.ratio == .original
            let source = whole ? nil : CGRect(x: crop.minX, y: screen.frame.height - crop.maxY, width: crop.width, height: crop.height)
            return CapturePlan(filter: filter, sourceRect: source, captureSize: size,
                               outputSize: options.format.outputSize(source: size, ratioApplied: true))
        }
    }

    /// A display without what the user left out: the notch (all Capybara windows) and the desktop's icons.
    @MainActor
    private static func displayFilter(_ screen: NSScreen, shared: CaptureShared) async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else {
            throw WindowCapture.CaptureError("This display cannot be captured.")
        }
        var left: [SCWindow] = []
        if shared.hideCapybara {
            let own = Bundle.main.bundleIdentifier
            left += content.windows.filter { $0.owningApplication?.bundleIdentifier == own }
        }
        if shared.hideDesktopIcons {
            let level = Int(CGWindowLevelForKey(.desktopIconWindow))
            left += content.windows.filter { $0.windowLayer == level }
        }
        return SCContentFilter(display: display, excludingWindows: left)
    }
}

/// One still frame of a capture, grabbed with a stream that lives for a moment.
final class StillGrabber: NSObject, SCStreamOutput, @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.capybara.still")
    private var continuation: CheckedContinuation<CGImage, Error>?
    private let context = CIContext()

    static func grab(_ plan: CapturePlan) async throws -> CGImage {
        let configuration = SCStreamConfiguration()
        configuration.width = Int(plan.outputSize?.width ?? plan.captureSize.width)
        configuration.height = Int(plan.outputSize?.height ?? plan.captureSize.height)
        if let source = plan.sourceRect { configuration.sourceRect = source }
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        configuration.queueDepth = 3
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        let grabber = StillGrabber()
        let stream = SCStream(filter: plan.filter, configuration: configuration, delegate: nil)
        try stream.addStreamOutput(grabber, type: .screen, sampleHandlerQueue: grabber.queue)
        let image: CGImage = try await withCheckedThrowingContinuation { continuation in
            grabber.queue.sync { grabber.continuation = continuation }
            Task {
                do { try await stream.startCapture() } catch { grabber.finish(.failure(error)) }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                grabber.finish(.failure(WindowCapture.CaptureError("The screenshot timed out.")))
            }
        }
        try? await stream.stopCapture()
        return image
    }

    private func finish(_ result: Result<CGImage, Error>) {
        queue.async {
            guard let continuation = self.continuation else { return }
            self.continuation = nil
            continuation.resume(with: result)
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        let image = CIImage(cvPixelBuffer: pixels)
        if let cg = context.createCGImage(image, from: image.extent) { finish(.success(cg)) }
    }
}

// MARK: - The picker page

/// The page of both Record and Screenshot: Screen, Window or Area with the same shapes, sizes, exclusions and a Start.
/// Opening it starts the area selection at once (or shows the mode used last time).
struct CapturePage: View {
    let kind: CaptureKind
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore
    @ObservedObject private var options: CaptureOptions
    @ObservedObject private var shared = CaptureShared.shared
    @ObservedObject private var selector = AreaSelector.shared
    @ObservedObject private var recorder = ScreenRecorder.shared
    @ObservedObject private var taker = ScreenshotTaker.shared
    @ObservedObject private var shelf = ShelfStore.shared
    @State private var windows: [RecordableWindow] = []
    @State private var loadingWindows = false

    init(kind: CaptureKind, service: IslandService, store: AppStore) {
        self.kind = kind
        self.service = service
        self.store = store
        _options = ObservedObject(wrappedValue: kind == .recording ? CaptureOptions.record : CaptureOptions.screenshot)
    }

    private var tint: Color { kind == .recording ? Color(red: 0.98, green: 0.30, blue: 0.38) : Color(red: 0.20, green: 0.66, blue: 0.68) }
    private var problem: String? { kind == .recording ? recorder.problem : taker.problem }
    private var busy: Bool { kind == .recording ? recorder.recording : taker.capturing }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                if kind == .recording, recorder.recording {
                    recordingRow
                } else {
                    picker
                }
                if let problem {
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
                if !shelf.captures(kind).isEmpty {
                    IslandCaptureStrip(capture: kind, service: service, store: store)
                }
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
            .modifier(IslandHeightReporter { height in
                if let app = service.app(kind == .recording ? .recorder : .screenshot, in: store) { service.resize(app, height: height) }
            })
        }
        .onAppear { enter(options.target) }
        .onDisappear { AreaSelector.shared.cancel() }
        .onChange(of: options.ratio) { _ in AreaSelector.shared.setRatio(options.ratio.value) }
    }

    private var recordingRow: some View {
        HStack(spacing: 12) {
            NativeAppButton(icon: "stop.fill", title: "Stop", tint: tint, help: "Stop and save") { recorder.stop() }
            if let since = recorder.since {
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text(TasksStore.clock(context.date.timeIntervalSince(since)))
                        .font(IslandLamp.title(15, .bold).monospacedDigit()).foregroundStyle(tint)
                }
            }
            Spacer()
            IslandMediaLink(service: service, store: store)
        }
    }

    @ViewBuilder private var picker: some View {
        HStack(spacing: 8) {
            ForEach(RecordTarget.allCases) { target in
                CaptureModeTile(target: target, selected: options.target == target, tint: tint) { enter(target) }
            }
        }
        if options.target != .window {
            optionRow("Shape") {
                ForEach(RecordRatio.allCases) { item in
                    IslandChip(title: item == .original ? "Free" : item.title, selected: options.ratio == item,
                               help: item == .original ? "Any shape" : "Keep the shape \(item.title)") { options.ratio = item }
                }
            }
        }
        optionRow("Size") {
            ForEach(RecordQuality.allCases) { item in
                IslandChip(title: item.title, selected: options.quality == item,
                           help: item == .original ? "As the screen shows it" : "Scale the longer side to \(item.title)") { options.quality = item }
            }
        }
        optionRow("Hide") {
            IslandChip(title: "Notch", selected: shared.hideCapybara, help: "Leave the notch (all of Capybara) out of the picture") { shared.hideCapybara.toggle() }
            IslandChip(title: "Desktop icons", selected: shared.hideDesktopIcons, help: "Leave the icons on the desktop out of the picture") { shared.hideDesktopIcons.toggle() }
        }
        if kind == .recording {
            optionRow("Sound") {
                IslandChip(title: shared.microphone ? "Mic on" : "Mic off", selected: shared.microphone, help: "Record your voice with the screen") { shared.microphone.toggle() }
                IslandChip(title: shared.systemAudio ? "System audio on" : "System audio off", selected: shared.systemAudio,
                           help: "Record what the Mac plays (a second sound track in the video)") { shared.systemAudio.toggle() }
            }
        }
        if options.target == .window { windowList }
        HStack(spacing: 10) {
            if options.target != .window {
                NativeAppButton(icon: kind == .recording ? "record.circle" : "camera.viewfinder", title: "Start", tint: tint,
                                help: hint) { start() }
                    .disabled(!canStart)
            }
            Text(hint).font(.system(size: 10.5)).foregroundStyle(IslandLamp.cream.opacity(0.5)).lineLimit(2)
            Spacer(minLength: 0)
            IslandMediaLink(service: service, store: store)
        }
    }

    private var canStart: Bool { options.target != .area || options.ratio != .original || selector.hasRegion }

    private var hint: String {
        let what = kind == .recording ? "record" : "capture"
        switch options.target {
        case .screen: return "Start \(what)s the whole display."
        case .window: return "Choose a window to \(what)."
        case .area:
            return options.ratio == .original ? "Drag over the area to \(what) it · Esc cancels"
                : "Click the area or press Start · drag to move, pull a corner to resize · Esc cancels"
        }
    }

    private func optionRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(IslandLamp.cream.opacity(0.5))
                .frame(width: 38, alignment: .leading).frame(height: 26)
            IslandChoiceRow { content() }
        }
    }

    @ViewBuilder private var windowList: some View {
        if windows.isEmpty {
            Text(loadingWindows ? "Looking for windows…" : "No windows to capture.")
                .font(.system(size: 11)).foregroundStyle(IslandLamp.cream.opacity(0.55))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 2) {
                ForEach(windows.prefix(8)) { window in
                    CaptureWindowRow(window: window, kind: kind) { begin(.window(window)) }
                }
            }
        }
    }

    // MARK: Flow

    /// The display the notch is on.
    private var screen: NSScreen {
        let frame = service.geometry.screenFrame
        return NSScreen.screens.first { $0.frame == frame } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Chooses what to capture: Area shows the selection over the screen at once; the others wait for Start or a window.
    private func enter(_ target: RecordTarget) {
        options.target = target
        AreaSelector.shared.cancel()
        switch target {
        case .area:
            let screen = screen
            AreaSelector.shared.select(on: screen, ratio: options.ratio.value) { rect, screen in
                guard let rect else { return }
                begin(.area(screen, rect))
            }
        case .window:
            loadingWindows = true
            Task { @MainActor in
                windows = await RecordableWindow.list()
                loadingWindows = false
            }
        case .screen:
            break
        }
    }

    private func start() {
        switch options.target {
        case .area: AreaSelector.shared.commit()
        case .screen: begin(.screen(screen))
        case .window: break
        }
    }

    /// The island gets out of the way (the picture has no notch in it unless it is left in), then the capture starts.
    private func begin(_ subject: CaptureSubject) {
        service.close(store: store)
        if kind == .recording { recorder.start(subject) } else { taker.capture(subject) }
    }
}

/// Screen, Window or Area: a tile with a drawn mark.
private struct CaptureModeTile: View {
    let target: RecordTarget
    let selected: Bool
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                CaptureModeMark(target: target).frame(width: 30, height: 22)
                Text(target.title).font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(selected ? Color.white : IslandLamp.cream.opacity(hovering ? 0.95 : 0.7))
            .frame(maxWidth: .infinity).frame(height: 62)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(selected ? tint.opacity(0.55) : hovering ? tint.opacity(0.25) : IslandLamp.warm.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(selected ? tint.opacity(0.9) : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
        .animation(IslandLamp.hover, value: selected)
        .help(target == .window ? "Capture one window" : target == .area ? "Capture an area you choose" : "Capture the whole display")
    }
}

/// The marks of the three sources, drawn: a display, a window with its bar, an area with handles.
private struct CaptureModeMark: View {
    let target: RecordTarget

    var body: some View {
        Canvas { context, size in
            let color = GraphicsContext.Shading.foreground
            let line = StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
            switch target {
            case .screen:
                let body = CGRect(x: 1, y: 1, width: size.width - 2, height: size.height - 6)
                context.stroke(Path(roundedRect: body, cornerRadius: 3.5), with: color, style: line)
                context.fill(Path(roundedRect: body.insetBy(dx: 3, dy: 3), cornerRadius: 1.5), with: .color(.white.opacity(0.25)))
                var stand = Path()
                stand.move(to: CGPoint(x: size.width / 2 - 5, y: size.height - 1.5))
                stand.addLine(to: CGPoint(x: size.width / 2 + 5, y: size.height - 1.5))
                context.stroke(stand, with: color, style: line)
            case .window:
                let body = CGRect(x: 4, y: 2, width: size.width - 8, height: size.height - 4)
                context.stroke(Path(roundedRect: body, cornerRadius: 3), with: color, style: line)
                var bar = Path()
                bar.move(to: CGPoint(x: body.minX, y: body.minY + 6))
                bar.addLine(to: CGPoint(x: body.maxX, y: body.minY + 6))
                context.stroke(bar, with: color, style: StrokeStyle(lineWidth: 1.3))
                for index in 0..<3 {
                    context.fill(Path(ellipseIn: CGRect(x: body.minX + 3 + CGFloat(index) * 3.6, y: body.minY + 1.8, width: 2, height: 2)), with: color)
                }
            case .area:
                let body = CGRect(x: 4, y: 3, width: size.width - 8, height: size.height - 6)
                context.stroke(Path(roundedRect: body, cornerRadius: 2), with: color,
                               style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [3, 2.6]))
                for point in [CGPoint(x: body.minX, y: body.minY), CGPoint(x: body.maxX, y: body.minY),
                              CGPoint(x: body.minX, y: body.maxY), CGPoint(x: body.maxX, y: body.maxY)] {
                    context.fill(Path(roundedRect: CGRect(x: point.x - 2.5, y: point.y - 2.5, width: 5, height: 5), cornerRadius: 1.2), with: color)
                }
            }
        }
    }
}

private struct CaptureWindowRow: View {
    let window: RecordableWindow
    let kind: CaptureKind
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
                if hovering { Image(systemName: kind == .recording ? "record.circle" : "camera.viewfinder").font(.system(size: 11, weight: .bold)) }
            }
            .foregroundStyle(IslandLamp.cream.opacity(hovering ? 1 : 0.75))
            .padding(.horizontal, 8).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(IslandLamp.warm.opacity(hovering ? 0.14 : 0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
    }
}
