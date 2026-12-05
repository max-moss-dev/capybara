import AVFoundation
import ScreenCaptureKit
import SwiftUI

/// Records a display, an area or a window to a video, with the microphone and the Mac's sound when asked. While it runs
/// the notch shows its time and a Stop; when it stops the notch opens on the video.
@MainActor
final class ScreenRecorder: NSObject, ObservableObject {
    static let shared = ScreenRecorder()
    static let activityKey = "recording"
    static let savedKey = "recording-saved"
    /// The last recording saved to Media: its id there.
    private var last: String?

    @Published private(set) var since: Date?
    @Published private(set) var problem: String?
    /// What the running recording shows, for the notch: "Screen", "Area" or the window's name.
    private var subject = "Screen"
    private var capture: WindowCapture?
    /// The video being written now.
    private(set) var file: URL?

    var recording: Bool { since != nil }

    func start(_ subject: CaptureSubject) {
        guard !recording else { return }
        problem = nil
        Task { @MainActor in
            // The quick answer is cached per process; when it says no, ask the live source before giving up.
            if !CGPreflightScreenCaptureAccess(), !(await ScreenCapturePermission.ensure()) {
                problem = ScreenCapturePermission.deniedMessage
                return
            }
            if CaptureShared.shared.microphone, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            }
            await begin(subject)
        }
    }

    private func begin(_ subject: CaptureSubject) async {
        guard !recording else { return }
        let plan: CapturePlan
        let file: URL
        do {
            plan = try await CapturePlan.make(subject, options: .record, shared: .shared)
            file = try CaptureStore.shared.newFile("Screen", "mov")
        } catch { problem = error.localizedDescription; return }
        let capture = WindowCapture(file: file)
        capture.failed = { [weak self] message in
            guard let self, self.capture === capture else { return }
            self.problem = message
            self.stop()
        }
        self.capture = capture
        self.file = file
        self.subject = subject.name
        since = Date()
        announce()
        let shared = CaptureShared.shared
        do {
            try await capture.start(plan, microphone: shared.microphone, systemAudio: shared.systemAudio)
            if shared.microphone, !capture.hasMicrophone { problem = "Recording without your voice: the microphone is not allowed." }
        } catch {
            guard self.capture === capture else { return }
            self.capture = nil
            try? FileManager.default.removeItem(at: file)
            self.file = nil
            since = nil
            problem = error.localizedDescription
            announce()
        }
    }

    func stop() {
        guard let capture, let file else { return }
        capture.stop { [weak self] error in
            MainActor.assumeIsolated { self?.finished(file, error: error) }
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

    /// The video is in Media; the notch opens on it.
    private func announceSaved(_ id: String) {
        last = id
        let service = IslandService.shared
        guard let app = service.app(.recorder, in: .shared) else { return }
        var content = IslandContent(icon: "checkmark.circle.fill", title: "Recording saved", subtitle: "In Media", tint: "#FF4D5E")
        content.actions = [.init(id: "reveal", title: "Show", icon: "play.rectangle")]
        service.update(app, key: Self.savedKey, content: content)
        service.showOnShelf(id, store: .shared)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if self.last == id { service.end(appID: app.id, key: Self.savedKey, announceStop: false) }
        }
    }

    private func finished(_ url: URL, error: String?) {
        // A late word about an earlier recording changes nothing now.
        guard url == file else { return }
        capture = nil
        file = nil
        since = nil
        if let error { problem = error }
        announce()
        do {
            if let item = try CaptureStore.shared.keep(url, as: .recording) { announceSaved(item.id) }
        } catch { problem = "The recording could not be moved to Media: \(error.localizedDescription)" }
    }
}

struct IslandRecorderApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore

    var body: some View {
        CapturePage(kind: .recording, service: service, store: store).islandPreviews(service, store)
    }
}
