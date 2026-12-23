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

/// A guide line shown while a region is moved: it is on the screen's middle, or on one of its edges.
enum RegionGuide: Hashable {
    case centerX, centerY, left, right, top, bottom
}

/// The corner of a region being dragged to resize it (the opposite one stays).
enum RegionCorner: CaseIterable {
    case bottomLeft, bottomRight, topLeft, topRight
}

/// The maths of a region with a fixed ratio on a display (points, origin at the bottom left): where it starts, how it moves
/// with a magnet toward the screen's middle and edges, and how it grows without losing its shape.
enum FixedRatioRegion {
    /// The biggest region of `ratio` (width over height) that fits `bounds`, in its middle: a 9:16 one is the full height.
    static func largest(in bounds: CGRect, ratio: CGFloat) -> CGRect {
        var size = bounds.size
        if bounds.width / bounds.height > ratio { size.width = bounds.height * ratio } else { size.height = bounds.width / ratio }
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// Moves `rect` by `delta`, kept inside `bounds`; within `snap` points of the middle (or an edge) it clings to it.
    static func move(_ rect: CGRect, by delta: CGSize, in bounds: CGRect, snap: CGFloat = 10) -> CGRect {
        var moved = rect.offsetBy(dx: delta.width, dy: delta.height)
        moved.origin.x = min(max(moved.origin.x, bounds.minX), bounds.maxX - moved.width)
        moved.origin.y = min(max(moved.origin.y, bounds.minY), bounds.maxY - moved.height)
        moved.origin.x += pull(low: moved.minX - bounds.minX, middle: moved.midX - bounds.midX, high: moved.maxX - bounds.maxX, snap: snap)
        moved.origin.y += pull(low: moved.minY - bounds.minY, middle: moved.midY - bounds.midY, high: moved.maxY - bounds.maxY, snap: snap)
        return moved
    }

    /// How far to shift so the nearest of the edges and the middle (each given as its offset from the target) lands on it.
    private static func pull(low: CGFloat, middle: CGFloat, high: CGFloat, snap: CGFloat) -> CGFloat {
        let nearest = [low, middle, high].min { abs($0) < abs($1) } ?? 0
        return abs(nearest) <= snap ? -nearest : 0
    }

    /// The guides a region lies on.
    static func guides(of rect: CGRect, in bounds: CGRect, tolerance: CGFloat = 0.5) -> Set<RegionGuide> {
        var result = Set<RegionGuide>()
        if abs(rect.midX - bounds.midX) <= tolerance { result.insert(.centerX) }
        if abs(rect.midY - bounds.midY) <= tolerance { result.insert(.centerY) }
        if abs(rect.minX - bounds.minX) <= tolerance { result.insert(.left) }
        if abs(rect.maxX - bounds.maxX) <= tolerance { result.insert(.right) }
        if abs(rect.minY - bounds.minY) <= tolerance { result.insert(.bottom) }
        if abs(rect.maxY - bounds.maxY) <= tolerance { result.insert(.top) }
        return result
    }

    /// The region after `corner` is dragged to `point`: the opposite corner stays, the ratio too; it stays on the display.
    static func resize(_ rect: CGRect, corner: RegionCorner, to point: CGPoint, ratio: CGFloat, in bounds: CGRect,
                       minimumWidth: CGFloat = 80) -> CGRect {
        let right = corner == .bottomRight || corner == .topRight
        let top = corner == .topLeft || corner == .topRight
        let anchor = CGPoint(x: right ? rect.minX : rect.maxX, y: top ? rect.minY : rect.maxY)
        let roomX = right ? bounds.maxX - anchor.x : anchor.x - bounds.minX
        let roomY = top ? bounds.maxY - anchor.y : anchor.y - bounds.minY
        let most = min(roomX, roomY * ratio)
        var width = max(abs(point.x - anchor.x), abs(point.y - anchor.y) * ratio)
        width = min(max(width, min(minimumWidth, most)), most)
        let height = width / ratio
        return CGRect(x: right ? anchor.x : anchor.x - width, y: top ? anchor.y : anchor.y - height, width: width, height: height)
    }
}

/// A dimmed layer over one display to choose what to capture. Free: drag out an area. With a ratio: a region of that shape
/// starts as large as it can be, in the middle; drag it (it clings to the middle and the edges, with guide lines) or
/// pull a corner to resize it. Click or Return starts, Escape cancels. The choices (shape, size, Start) are in the notch,
/// which stays above this layer.
@MainActor
final class AreaSelector: ObservableObject {
    static let shared = AreaSelector()

    private var panel: NSPanel?
    private var view: AreaSelectionView?
    private var done: ((CGRect?, NSScreen) -> Void)?
    private var screenOfPanel: NSScreen?
    /// A region is there to start (always for a fixed shape; after a drag for the free one).
    @Published private(set) var hasRegion = false

    var isActive: Bool { panel != nil }

    /// Calls back with the area in the display's own coordinates (points, origin at its bottom left), or nil on Escape.
    /// `ratio` fixes the shape (nil: free).
    func select(on screen: NSScreen, ratio: CGFloat? = nil, done: @escaping (CGRect?, NSScreen) -> Void) {
        cancel()
        self.done = done
        let panel = AreaPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Under the notch (mainMenu + 3) so its buttons stay reachable, over everything else.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = AreaSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size), ratio: ratio)
        view.finished = { [weak self] rect in self?.finish(rect) }
        view.changed = { [weak self] has in self?.hasRegion = has }
        panel.contentView = view
        panel.setFrame(screen.frame, display: true)
        self.panel = panel
        self.view = view
        hasRegion = view.hasRegion
        panel.orderFront(nil)
        panel.makeKey()
        panel.makeFirstResponder(view)
        NSCursor.crosshair.push()
        screenOfPanel = screen
    }

    /// The shape changed in the notch: the region starts again in that shape.
    func setRatio(_ ratio: CGFloat?) { view?.setRatio(ratio) }

    /// The notch's Start: takes the region as it is.
    func commit() { view?.commit() }

    /// Closes the layer without an answer.
    func cancel() {
        guard panel != nil else { return }
        done = nil
        finish(nil, silently: true)
    }

    private func finish(_ rect: CGRect?, silently: Bool = false) {
        guard let panel else { return }
        NSCursor.pop()
        panel.orderOut(nil)
        self.panel = nil
        view = nil
        hasRegion = false
        let done = self.done
        self.done = nil
        if !silently, let screen = screenOfPanel { done?(rect, screen) }
    }
}

private final class AreaPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class AreaSelectionView: NSView {
    var finished: ((CGRect?) -> Void)?
    /// Whether a region is there to start.
    var changed: ((Bool) -> Void)?
    private var start: NSPoint?
    private var current: NSPoint?
    private var ratio: CGFloat?
    /// The region of a fixed shape.
    private var region: NSRect?
    private enum Drag { case none, moving, resizing(RegionCorner) }
    private var drag = Drag.none
    private var downPoint = NSPoint.zero
    private var lastPoint = NSPoint.zero
    /// Where the region would be without the magnet: moving follows this, so the pointer can pull away from a guide.
    private var raw = NSRect.zero
    private var moved = false
    private var guides = Set<RegionGuide>()

    init(frame: NSRect, ratio: CGFloat?) {
        self.ratio = ratio
        super.init(frame: frame)
        reshape()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// A new shape: its region starts as large as it can be, in the middle; free has none until one is dragged.
    private func reshape() {
        start = nil; current = nil
        if let ratio { region = FixedRatioRegion.largest(in: bounds, ratio: ratio) } else { region = nil }
        guides = region.map { FixedRatioRegion.guides(of: $0, in: bounds) } ?? []
        needsDisplay = true
        changed?(hasRegion)
    }

    var hasRegion: Bool { ratio != nil && region != nil }

    func setRatio(_ value: CGFloat?) {
        ratio = value
        reshape()
    }

    /// Starts with the region as it is (a fixed shape only; a free area starts by being dragged).
    func commit() {
        if ratio != nil, let region { finished?(region.integral) }
    }

    private var selection: NSRect? {
        if ratio != nil { return region }
        guard let start, let current else { return nil }
        return NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(current.x - start.x), height: abs(current.y - start.y))
    }

    private func corner(at point: NSPoint) -> RegionCorner? {
        guard let region else { return nil }
        let spots: [(RegionCorner, NSPoint)] = [(.bottomLeft, NSPoint(x: region.minX, y: region.minY)),
                                                (.bottomRight, NSPoint(x: region.maxX, y: region.minY)),
                                                (.topLeft, NSPoint(x: region.minX, y: region.maxY)),
                                                (.topRight, NSPoint(x: region.maxX, y: region.maxY))]
        return spots.first { hypot($0.1.x - point.x, $0.1.y - point.y) <= 14 }?.0
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill()
        bounds.fill()
        let hint = (ratio == nil ? "Drag over the area · Esc cancels"
                    : "Click the area, press Return or Start · drag to move · pull a corner to resize · Esc cancels") as NSString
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
        if ratio != nil {
            // Guides: the middle lines while centred, an edge line while the region touches it.
            let guide = NSColor(red: 1, green: 0.88, blue: 0.3, alpha: 0.95)
            guide.setStroke()
            func line(_ a: NSPoint, _ b: NSPoint) {
                let path = NSBezierPath(); path.move(to: a); path.line(to: b)
                path.lineWidth = 1; path.setLineDash([6, 4], count: 2, phase: 0); path.stroke()
            }
            if guides.contains(.centerX) { line(NSPoint(x: bounds.midX, y: 0), NSPoint(x: bounds.midX, y: bounds.maxY)) }
            if guides.contains(.centerY) { line(NSPoint(x: 0, y: bounds.midY), NSPoint(x: bounds.maxX, y: bounds.midY)) }
            if case .moving = drag {
                if guides.contains(.left) { line(NSPoint(x: bounds.minX + 0.5, y: 0), NSPoint(x: bounds.minX + 0.5, y: bounds.maxY)) }
                if guides.contains(.right) { line(NSPoint(x: bounds.maxX - 0.5, y: 0), NSPoint(x: bounds.maxX - 0.5, y: bounds.maxY)) }
                if guides.contains(.bottom) { line(NSPoint(x: 0, y: bounds.minY + 0.5), NSPoint(x: bounds.maxX, y: bounds.minY + 0.5)) }
                if guides.contains(.top) { line(NSPoint(x: 0, y: bounds.maxY - 0.5), NSPoint(x: bounds.maxX, y: bounds.maxY - 0.5)) }
            }
            NSColor.white.setFill()
            for corner in RegionCorner.allCases {
                let point = NSPoint(x: corner == .bottomLeft || corner == .topLeft ? selection.minX : selection.maxX,
                                    y: corner == .bottomLeft || corner == .bottomRight ? selection.minY : selection.maxY)
                NSBezierPath(ovalIn: NSRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)).fill()
            }
        }
        let label = "\(Int(selection.width)) × \(Int(selection.height))" as NSString
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white]
        label.draw(at: NSPoint(x: selection.minX + 4, y: max(selection.minY - 18, 4)), withAttributes: small)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard ratio != nil, let region else {
            start = point
            current = start
            needsDisplay = true
            return
        }
        downPoint = point
        lastPoint = point
        moved = false
        if let corner = corner(at: point) {
            drag = .resizing(corner)
        } else if region.contains(point) {
            drag = .moving
            raw = region
        } else {
            drag = .none
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let ratio, let region else {
            current = point
            needsDisplay = true
            return
        }
        if hypot(point.x - downPoint.x, point.y - downPoint.y) > 3 { moved = true }
        switch drag {
        case .moving:
            raw = raw.offsetBy(dx: point.x - lastPoint.x, dy: point.y - lastPoint.y)
            // The magnet works from where the pointer says the region is, not from where it last clung.
            let free = FixedRatioRegion.move(raw, by: .zero, in: bounds, snap: 0)
            raw = free
            self.region = FixedRatioRegion.move(free, by: .zero, in: bounds)
        case .resizing(let corner):
            self.region = FixedRatioRegion.resize(region, corner: corner, to: point, ratio: ratio, in: bounds)
        case .none:
            break
        }
        lastPoint = point
        guides = self.region.map { FixedRatioRegion.guides(of: $0, in: bounds) } ?? []
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if ratio != nil {
            defer { drag = .none; needsDisplay = true }
            // A click that did not drag, inside the region, starts the recording.
            if !moved, case .none = drag { return }
            if !moved, let region, region.contains(point) { finished?(region.integral) }
            return
        }
        current = point
        guard let selection, selection.width >= 16, selection.height >= 16 else { finished?(nil); return }
        finished?(selection.integral)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finished?(nil) }
        else if (event.keyCode == 36 || event.keyCode == 76), ratio != nil, let region { finished?(region.integral) }
        else { super.keyDown(with: event) }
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

    /// Normal windows on screen, front to back, without Capybara' own.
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
    private let queue = DispatchQueue(label: "app.capybara.recorder.window")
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

    /// The movie's second sound track: what the Mac plays.
    private var system: AVAssetWriterInput?
    private(set) var hasMicrophone = false

    func start(_ plan: CapturePlan, microphone wantsSound: Bool, systemAudio wantsSystem: Bool) async throws {
        let width = Int(plan.captureSize.width), height = Int(plan.captureSize.height)
        // The video's own size: the capture scaled to the quality asked, fitted into it.
        let videoWidth = plan.outputSize.map { Int($0.width) } ?? width
        let videoHeight = plan.outputSize.map { Int($0.height) } ?? height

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
                hasMicrophone = true
            }
        }
        if wantsSystem {
            let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ])
            sound.expectsMediaDataInRealTime = true
            if writer.canAdd(sound) { writer.add(sound); system = sound }
        }

        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        if let source = plan.sourceRect { configuration.sourceRect = source }
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = true
        configuration.queueDepth = 6
        if system != nil {
            configuration.capturesAudio = true
            configuration.sampleRate = 48_000
            configuration.channelCount = 2
            // What Capybara itself plays (its soft chimes) is not in the video.
            configuration.excludesCurrentProcessAudio = true
        }
        let stream = SCStream(filter: plan.filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if system != nil { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }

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
        system?.markAsFinished()
        // ScreenCaptureKit sends frames only when the window changes: end at the moment of Stop, not the last change,
        // so a still window still gets its full length.
        writer.endSession(atSourceTime: CMClockGetTime(CMClockGetHostTimeClock()))
        writer.finishWriting {
            let error = writer.status == .failed ? writer.error?.localizedDescription ?? "The recording failed." : nil
            DispatchQueue.main.async { done(error) }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio {
            guard started, !stopping, buffer.isValid, let system, system.isReadyForMoreMediaData else { return }
            system.append(buffer)
            return
        }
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
