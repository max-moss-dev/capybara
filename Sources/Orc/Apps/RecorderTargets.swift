import AppKit
import AVFoundation
import ScreenCaptureKit
import SwiftUI

/// The shape of the video: as captured, or cut (screen, area) or padded (window) to a ratio, centred.
enum RecordRatio: String, CaseIterable, Identifiable {
    case original, wide, tall, square
    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: "Auto"
        case .wide: "16:9"
        case .tall: "9:16"
        case .square: "1:1"
        }
    }

    /// Width over height; nil keeps what was captured.
    var value: CGFloat? {
        switch self {
        case .original: nil
        case .wide: 16.0 / 9.0
        case .tall: 9.0 / 16.0
        case .square: 1
        }
    }

    /// The biggest rectangle of this ratio that fits `rect`, centred in it (`rect` itself for Auto).
    func fit(in rect: CGRect) -> CGRect {
        guard let value, rect.width > 0, rect.height > 0 else { return rect }
        var size = rect.size
        if rect.width / rect.height > value { size.width = rect.height * value } else { size.height = rect.width / value }
        // Whole, even points (rounded down, so the cut stays inside), centred.
        size = CGSize(width: max(2, (size.width / 2).rounded(.down) * 2), height: max(2, (size.height / 2).rounded(.down) * 2))
        return CGRect(x: (rect.midX - size.width / 2).rounded(), y: (rect.midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }
}

/// The video's size: as captured, or scaled so its longer side is 1920 (HD) or 3840 (4K) pixels.
enum RecordQuality: String, CaseIterable, Identifiable {
    case original, hd, uhd
    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: "Original"
        case .hd: "HD"
        case .uhd: "4K"
        }
    }

    var longSide: CGFloat? {
        switch self {
        case .original: nil
        case .hd: 1920
        case .uhd: 3840
        }
    }
}

/// Ratio and quality together: the pixel size of the video made from a source of `source` pixels.
struct RecordFormat: Equatable {
    var ratio: RecordRatio
    var quality: RecordQuality

    /// nil when the video keeps the size it is captured at.
    func outputSize(source: CGSize, ratioApplied: Bool) -> CGSize? {
        guard source.width > 0, source.height > 0 else { return nil }
        // A window cannot be cut: its picture is fitted into the ratio instead, with bars.
        let shape = ratio.value ?? source.width / source.height
        let canvasRatio = ratioApplied ? source.width / source.height : shape
        if quality == .original && (ratio == .original || ratioApplied) { return nil }
        let longest = quality.longSide ?? max(source.width, source.height)
        let width = canvasRatio >= 1 ? longest : longest * canvasRatio
        let height = canvasRatio >= 1 ? longest / canvasRatio : longest
        return CGSize(width: max(2, (width / 2).rounded() * 2), height: max(2, (height / 2).rounded() * 2))
    }
}

/// What the recorder captures: the display under the pointer, one window, or an area dragged out on screen.
enum RecordTarget: String, CaseIterable, Identifiable {
    case screen, window, area
    var id: String { rawValue }

    var title: String {
        switch self {
        case .screen: "Screen"
        case .window: "Window"
        case .area: "Area"
        }
    }

    var icon: String {
        switch self {
        case .screen: "display"
        case .window: "macwindow"
        case .area: "rectangle.dashed"
        }
    }
}

// MARK: - Area

/// A dimmed layer over one display: drag out the area to record, Escape (or a click without a drag) cancels.
@MainActor
final class AreaSelector {
    static let shared = AreaSelector()

    private var panel: NSPanel?
    private var done: ((CGRect?, NSScreen) -> Void)?

    /// Calls back with the area in the display's own coordinates (points, origin at its bottom left), or nil.
    func select(on screen: NSScreen, done: @escaping (CGRect?, NSScreen) -> Void) {
        finish(nil)
        self.done = done
        let panel = AreaPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = AreaSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.finished = { [weak self] rect in self?.finish(rect) }
        panel.contentView = view
        panel.setFrame(screen.frame, display: true)
        self.panel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
        NSCursor.crosshair.push()
        screenOfPanel = screen
    }

    private var screenOfPanel: NSScreen?

    private func finish(_ rect: CGRect?) {
        guard let panel else { return }
        NSCursor.pop()
        panel.orderOut(nil)
        self.panel = nil
        let done = self.done
        self.done = nil
        if let screen = screenOfPanel { done?(rect, screen) }
    }
}

private final class AreaPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class AreaSelectionView: NSView {
    var finished: ((CGRect?) -> Void)?
    private var start: NSPoint?
    private var current: NSPoint?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var selection: NSRect? {
        guard let start, let current else { return nil }
        return NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(current.x - start.x), height: abs(current.y - start.y))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()
        let hint = "Drag over the area to record · Esc cancels" as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.white]
        let size = hint.size(withAttributes: attributes)
        guard let selection else {
            hint.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attributes)
            return
        }
        NSColor.clear.setFill()
        selection.fill(using: .copy)
        NSColor(red: 0.98, green: 0.30, blue: 0.38, alpha: 1).setStroke()
        let border = NSBezierPath(rect: selection.insetBy(dx: -1, dy: -1))
        border.lineWidth = 2
        border.stroke()
        let label = "\(Int(selection.width)) × \(Int(selection.height))" as NSString
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white]
        label.draw(at: NSPoint(x: selection.minX + 4, y: max(selection.minY - 18, 4)), withAttributes: small)
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        current = start
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        guard let selection, selection.width >= 16, selection.height >= 16 else { finished?(nil); return }
        finished?(selection.integral)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finished?(nil) } else { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) { finished?(nil) }
}

// MARK: - Window

/// A window someone can pick, as ScreenCaptureKit lists it.
struct RecordableWindow: Identifiable {
    let window: SCWindow
    var id: CGWindowID { window.windowID }
    var label: String {
        let app = window.owningApplication?.applicationName ?? "Window"
        guard let title = window.title, !title.isEmpty else { return app }
        return "\(app) — \(title)"
    }

    /// Normal windows on screen, front to back, without Chubi' own.
    static func list() async -> [RecordableWindow] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return [] }
        let own = Bundle.main.bundleIdentifier
        return content.windows
            .filter { $0.windowLayer == 0 && $0.frame.width >= 80 && $0.frame.height >= 60
                && $0.owningApplication?.bundleIdentifier != own && $0.owningApplication != nil }
            .map(RecordableWindow.init)
    }
}

/// Records one window with ScreenCaptureKit (it follows the window when moved and ignores what covers it) into a
/// QuickTime movie, with the microphone when asked. Runs on its own queue; callers only start and stop it.
final class WindowCapture: NSObject, SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.chubi.recorder.window")
    private let file: URL
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var audio: AVAssetWriterInput?
    private var stream: SCStream?
    private var microphone: AVCaptureSession?
    private var started = false
    private var stopping = false
    /// Called once on the main queue when the stream fails on its own (the window closed, for one).
    var failed: ((String) -> Void)?

    init(file: URL) { self.file = file }

    func start(_ window: SCWindow, microphone wantsSound: Bool, format: RecordFormat = RecordFormat(ratio: .original, quality: .original)) async throws {
        let scale = NSScreen.screens.first { $0.frame.intersects(window.frame) }?.backingScaleFactor ?? 2
        let width = max(2, Int(window.frame.width * scale) / 2 * 2)
        let height = max(2, Int(window.frame.height * scale) / 2 * 2)
        // The video's own size: the window's picture fitted into the ratio, with bars, at the quality asked.
        let canvas = format.outputSize(source: CGSize(width: width, height: height), ratioApplied: false)
        let videoWidth = canvas.map { Int($0.width) } ?? width
        let videoHeight = canvas.map { Int($0.height) } ?? height

        let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: videoWidth,
            AVVideoHeightKey: videoHeight,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
        ])
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else { throw CaptureError("The recording could not be set up.") }
        writer.add(video)

        var session: AVCaptureSession?
        if wantsSound, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let device = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: device) {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 96_000,
            ])
            audio.expectsMediaDataInRealTime = true
            let capture = AVCaptureSession()
            let output = AVCaptureAudioDataOutput()
            if writer.canAdd(audio), capture.canAddInput(input), capture.canAddOutput(output) {
                writer.add(audio)
                capture.addInput(input)
                output.setSampleBufferDelegate(self, queue: queue)
                capture.addOutput(output)
                self.audio = audio
                session = capture
            }
        }

        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = true
        configuration.queueDepth = 6
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)

        queue.sync {
            self.writer = writer
            self.video = video
            self.stream = stream
            self.microphone = session
        }
        try await stream.startCapture()
        session?.startRunning()
    }

    /// Ends the movie; `done` runs on the main queue with an error message, or nil when the file is good.
    func stop(_ done: @escaping @Sendable (String?) -> Void) {
        queue.async { [self] in
            guard !stopping else { return }
            stopping = true
            microphone?.stopRunning()
            let stream = self.stream
            Task {
                try? await stream?.stopCapture()
                self.queue.async { self.finishWriting(done) }
            }
        }
    }

    private func finishWriting(_ done: @escaping @Sendable (String?) -> Void) {
        guard let writer else { DispatchQueue.main.async { done(nil) }; return }
        guard started else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: file)
            DispatchQueue.main.async { done(nil) }
            return
        }
        video?.markAsFinished()
        audio?.markAsFinished()
        // ScreenCaptureKit sends frames only when the window changes: end at the moment of Stop, not the last change,
        // so a still window still gets its full length.
        writer.endSession(atSourceTime: CMClockGetTime(CMClockGetHostTimeClock()))
        writer.finishWriting {
            let error = writer.status == .failed ? writer.error?.localizedDescription ?? "The recording failed." : nil
            DispatchQueue.main.async { done(error) }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, !stopping, buffer.isValid, let writer, let video else { return }
        // Only complete frames carry pixels; idle and blank ones are bookkeeping.
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        if !started {
            guard writer.startWriting() else { return }
            writer.startSession(atSourceTime: buffer.presentationTimeStamp)
            started = true
        }
        if video.isReadyForMoreMediaData { video.append(buffer) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard started, !stopping, let audio, audio.isReadyForMoreMediaData else { return }
        audio.append(buffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let message = error.localizedDescription
        DispatchQueue.main.async { [weak self] in self?.failed?(message) }
    }

    struct CaptureError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
