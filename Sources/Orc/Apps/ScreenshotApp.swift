import AppKit
import SwiftUI

/// Captures a screen, a window or an area with ScreenCaptureKit (the same sources, shapes and exclusions as Record),
/// saves it to the shared storage the Media app shows (see `CaptureStore`) and puts the image on the clipboard.
@MainActor
final class ScreenshotTaker: ObservableObject {
    static let shared = ScreenshotTaker()

    @Published private(set) var capturing = false
    @Published private(set) var problem: String?
    /// The last screenshot saved: its id in the shared storage.
    private var last: String?

    func capture(_ subject: CaptureSubject) {
        guard !capturing else { return }
        problem = nil
        capturing = true
        Task { @MainActor in
            defer { capturing = false }
            guard await ScreenCapturePermission.ensure() else { problem = ScreenCapturePermission.deniedMessage; return }
            do {
                let plan = try await CapturePlan.make(subject, options: .screenshot, shared: .shared)
                // Let the island finish closing so it is not in the picture when it is not left out.
                try? await Task.sleep(nanoseconds: 250_000_000)
                let image = try await StillGrabber.grab(plan)
                let file = try CaptureStore.shared.newFile("Screenshot", "png")
                let rep = NSBitmapImageRep(cgImage: image)
                guard let data = rep.representation(using: .png, properties: [:]) else { problem = "The picture could not be encoded."; return }
                try data.write(to: file)
                try finished(file)
            } catch {
                problem = "The screenshot failed: \(error.localizedDescription)"
            }
        }
    }

    private func finished(_ file: URL) throws {
        guard let item = try CaptureStore.shared.keep(file, as: .screenshot) else { return }
        last = item.id
        // The clipboard and its history point at the same file.
        ClipboardHistory.shared.copy(stored: item)
        announce(item.id)
        // The notch opens on the picture.
        IslandService.shared.showOnShelf(item.id, store: .shared)
    }

    static let activityKey = "screenshot"

    /// A short notice in the notch: saved and copied, with a way to the picture.
    private func announce(_ id: String) {
        let service = IslandService.shared
        guard let app = service.app(.screenshot, in: .shared) else { return }
        var content = IslandContent(icon: "camera.viewfinder", title: "Screenshot saved", subtitle: "In Media and on the clipboard",
                                    tint: "#3FB8B0")
        content.actions = [.init(id: "reveal", title: "Show", icon: "photo")]
        service.update(app, key: Self.activityKey, content: content)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if self.last == id { service.end(appID: app.id, key: Self.activityKey, announceStop: false) }
        }
    }

    func perform(_ action: String) {
        switch action {
        case "reveal": if let last { IslandService.shared.showOnShelf(last, store: .shared) }
        case "capture": IslandService.shared.quickScreenshot(store: .shared)
        default: break
        }
    }
}

struct IslandScreenshotApp: View {
    @ObservedObject var service: IslandService
    @ObservedObject var store: AppStore

    var body: some View {
        CapturePage(kind: .screenshot, service: service, store: store).islandPreviews(service, store)
    }
}
