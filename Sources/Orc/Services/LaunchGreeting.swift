import AppKit
import SwiftUI

/// On launch a rounded black card rises slightly below the notch (which is hidden meanwhile), a pen writes "hello" on it
/// stroke by stroke with soft light rings and a chime, and then the card shrinks into the notch, which appears as it lands.
/// A click or key skips it. Off with `islandLaunchGreeting`, and under Reduce Motion.
@MainActor
enum LaunchGreeting {
    private static var panel: NSPanel?
    private static var monitors: [Any] = []
    private static var timers: [Task<Void, Never>] = []

    static func show(store: AppStore) {
        guard panel == nil,
              store.settings.islandLaunchGreeting ?? true,
              store.settings.islandEnabled ?? true,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              IslandController.shared.isShowing else { return }
        let geometry = IslandService.shared.geometry
        let closed = geometry.screenRect(for: geometry.idleSize)
        let card = CGSize(width: 340, height: 150)
        // Room for the card below the notch plus the rings of light around it.
        let size = CGSize(width: 640, height: 400)
        let frame = NSRect(x: geometry.screenFrame.midX + geometry.offsetX - size.width / 2,
                           y: geometry.screenFrame.maxY - size.height, width: size.width, height: size.height)
        let model = GreetingModel()
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 4)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let hosting = NSHostingView(rootView: GreetingView(model: model, card: card, closed: closed.size,
                                                           top: geometry.topInset, floating: geometry.floating,
                                                           notchHeight: geometry.notch.height))
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setFrame(frame, display: true)
        // Only the greeting shows: the notch waits, invisible, until the card lands on it.
        IslandController.shared.panelWindow?.alphaValue = 0
        panel.orderFrontRegardless()
        self.panel = panel

        let skip: (NSEvent) -> Void = { _ in MainActor.assumeIsolated { finish(model) } }
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: skip) as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { event in
            MainActor.assumeIsolated { finish(model) }
            return event
        } as Any)

        // Rise (0.6 s), write (2.6 s), hold, then land in the notch (0.9 s): about 5 s in all.
        timers.append(Task { @MainActor in
            IslandFlightSound.play()
            withAnimation(.spring(response: 0.7, dampingFraction: 0.72)) { model.phase = .shown }
            model.rings += 1
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.timingCurve(0.4, 0.05, 0.55, 0.95, duration: 2.7)) { model.write = 1 }
            try? await Task.sleep(nanoseconds: 3_600_000_000)
            guard !Task.isCancelled else { return }
            finish(model)
        })
    }

    /// Lands the card in the notch and removes the panel. Safe to call again (a second skip does nothing).
    private static func finish(_ model: GreetingModel) {
        guard panel != nil, !model.leaving else { return }
        model.leaving = true
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        timers.forEach { $0.cancel() }
        timers.removeAll()
        withAnimation(.spring(response: 0.75, dampingFraction: 0.92)) { model.phase = .notch }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            // The notch appears under the card as it settles, with a wave and a chime.
            IslandController.shared.panelWindow?.alphaValue = 1
            IslandService.shared.sendWave(tint: "#FFC670")
            try? await Task.sleep(nanoseconds: 250_000_000)
            panel?.orderOut(nil)
            panel = nil
        }
    }
}

@MainActor
private final class GreetingModel: ObservableObject {
    enum Phase { case hidden, shown, notch }
    @Published var phase = Phase.hidden
    /// How much of the word the pen has written, 0 to 1.
    @Published var write: CGFloat = 0
    /// Counts the pulses of light rings.
    @Published var rings = 0
    var leaving = false
}

/// "hello" as one pen stroke in cursive: chained cubic curves on a 372 × 130 sheet.
private enum HelloPath {
    static let size = CGSize(width: 376, height: 130)
    private static let curves: [(CGPoint, CGPoint, CGPoint, CGPoint)] = [
        (p(24, 118), p(28, 70), p(40, 12), p(62, 14)),
        (p(62, 14), p(84, 16), p(58, 84), p(50, 118)),
        (p(50, 118), p(52, 92), p(62, 70), p(80, 72)),
        (p(80, 72), p(98, 74), p(92, 102), p(92, 116)),
        (p(92, 116), p(94, 124), p(108, 112), p(118, 100)),
        (p(118, 100), p(126, 86), p(144, 66), p(152, 78)),
        (p(152, 78), p(160, 92), p(134, 98), p(128, 96)),
        (p(128, 96), p(130, 116), p(156, 124), p(170, 100)),
        (p(170, 100), p(180, 82), p(196, 40), p(206, 16)),
        (p(206, 16), p(216, 2), p(224, 16), p(214, 60)),
        (p(214, 60), p(208, 92), p(206, 112), p(216, 116)),
        (p(216, 116), p(226, 120), p(236, 106), p(244, 94)),
        (p(244, 94), p(252, 78), p(262, 48), p(272, 18)),
        (p(272, 18), p(282, 0), p(292, 18), p(280, 64)),
        (p(280, 64), p(274, 94), p(272, 114), p(282, 116)),
        (p(282, 116), p(292, 118), p(298, 104), p(304, 96)),
        (p(304, 96), p(308, 82), p(322, 70), p(334, 78)),
        (p(334, 78), p(348, 88), p(338, 116), p(320, 114)),
        (p(320, 114), p(304, 112), p(306, 84), p(324, 76)),
        (p(324, 76), p(336, 72), p(350, 88), p(372, 92)),
    ]
    private static func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    static func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / size.width, rect.height / size.height)
        let dx = rect.minX + (rect.width - size.width * scale) / 2, dy = rect.minY + (rect.height - size.height * scale) / 2
        func map(_ point: CGPoint) -> CGPoint { CGPoint(x: dx + point.x * scale, y: dy + point.y * scale) }
        var path = Path()
        path.move(to: map(curves[0].0))
        for curve in curves { path.addCurve(to: map(curve.3), control1: map(curve.1), control2: map(curve.2)) }
        return path
    }
}

/// The ink: the stroke up to `progress` of its length.
private struct HelloInk: Shape {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func path(in rect: CGRect) -> Path { HelloPath.path(in: rect).trimmedPath(from: 0, to: max(0.0001, progress)) }
}

/// The pen's tip, at the end of the ink.
private struct HelloNib: Shape {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func path(in rect: CGRect) -> Path {
        guard let tip = HelloPath.path(in: rect).trimmedPath(from: 0, to: max(0.0001, progress)).currentPoint else { return Path() }
        return Path(ellipseIn: CGRect(x: tip.x - 4, y: tip.y - 4, width: 8, height: 8))
    }
}

private struct GreetingView: View {
    @ObservedObject var model: GreetingModel
    let card: CGSize
    let closed: CGSize
    let top: CGFloat
    let floating: Bool
    let notchHeight: CGFloat

    var body: some View {
        let shown = model.phase == .shown
        let size = shown ? card : closed
        let y = shown ? notchHeight + 46 : top
        let radius: CGFloat = shown ? 38 : (floating ? closed.height / 2 : 14)
        let ink = LinearGradient(colors: [IslandLamp.cream, IslandLamp.glow], startPoint: .top, endPoint: .bottom)
        return ZStack(alignment: .top) {
            // Rings of soft light spreading from the card.
            ForEach(0..<3, id: \.self) { index in
                RoundedRectangle(cornerRadius: radius + 8, style: .continuous)
                    .strokeBorder(IslandLamp.glow.opacity(0.55), lineWidth: 1.5)
                    .frame(width: card.width, height: card.height)
                    .scaleEffect(model.rings > 0 ? 1.55 + CGFloat(index) * 0.12 : 1)
                    .opacity(model.rings > 0 ? 0 : (shown ? 0.5 : 0))
                    .blur(radius: 1.5)
                    .animation(.easeOut(duration: 1.9).delay(Double(index) * 0.22), value: model.rings)
                    .offset(y: notchHeight + 46)
            }
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [Color.black, IslandLamp.ember], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(IslandLamp.warm.opacity(shown ? 0.18 : 0), lineWidth: 1))
                .shadow(color: IslandLamp.glow.opacity(shown ? 0.32 : 0), radius: 30, y: 8)
                .frame(width: size.width, height: size.height)
                .overlay(pen(ink).opacity(shown ? 1 : 0))
                .offset(y: y)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// The word, written by a pen with a small glow at its tip.
    private func pen(_ ink: LinearGradient) -> some View {
        ZStack {
            HelloInk(progress: model.write)
                .stroke(IslandLamp.glow.opacity(0.6), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                .blur(radius: 6)
            HelloInk(progress: model.write)
                .stroke(ink, style: StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round))
            HelloNib(progress: model.write)
                .fill(Color.white).opacity(model.write > 0 && model.write < 1 ? 1 : 0)
                .shadow(color: IslandLamp.glow, radius: 6)
        }
        .frame(width: card.width - 72, height: card.height - 44)
    }
}
