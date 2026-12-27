import AppKit
import SwiftUI
import WebKit

/// Where the pointer is, for the hero's eyes. Updated only while a hero is on screen, so nothing redraws otherwise.
@MainActor
final class IslandPointer: ObservableObject {
    static let shared = IslandPointer()
    @Published private(set) var location = NSEvent.mouseLocation
    private(set) var lastMoved = Date()
    private var watchers = 0
    private var lastPublished = Date.distantPast

    func watch() { watchers += 1; location = NSEvent.mouseLocation; lastMoved = Date() }
    func unwatch() { watchers = max(0, watchers - 1) }

    func track(_ point: NSPoint, now: Date = Date()) {
        guard watchers > 0, point != location, now.timeIntervalSince(lastPublished) >= 1.0 / 40 else { return }
        lastPublished = now
        lastMoved = now
        location = point
    }
}

/// The pointer's pull on the hero.
enum MascotGaze {
    /// How far a pointer far away pulls, before the lean's own damping.
    static let reach = CGSize(width: 2.3, height: 2.1)
    /// How far away the pointer turns the eyes about half way.
    static let softness: CGFloat = 70

    /// The pull for a pointer at `pointer` seen from `eyes`, both in screen coordinates (y upward). The result
    /// is in view coordinates (y downward).
    static func offset(from eyes: CGPoint, to pointer: CGPoint) -> CGSize {
        let dx = pointer.x - eyes.x, dy = pointer.y - eyes.y
        let distance = hypot(dx, dy)
        // Smooth through the middle: a pointer crossing the hero moves the hero across, it never makes them jump from
        // one side to the other. Far away it reaches the limit and stays inside it.
        let scale = 1 / (distance + softness)
        return CGSize(width: dx * scale * reach.width, height: -dy * scale * reach.height)
    }
}

/// Capybara's jelly from the brand book (`Assets/Character`). It breathes and blinks by itself, leans a little toward the
/// pointer, shows a paw when it gets attention, dozes when the pointer has not moved for a long while, and puts on
/// headphones for music.
struct IslandMascot: View {
    enum Mood { case calm, happy, music }
    var mood: Mood = .calm

    @ObservedObject private var pointer = IslandPointer.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frame = CGRect.zero
    @State private var asleep = false
    /// A little act it puts on now and then while nothing happens.
    @State private var trick: MascotArt.Pose?
    @State private var hop = false

    var body: some View {
        GeometryReader { proxy in
            // The layout frame holds the body; the glow (and the headphones) spill out around it, so the drawing's
            // whole canvas is larger than the frame.
            let scale = min(proxy.size.width / MascotArt.body.width, proxy.size.height / MascotArt.body.height)
            MascotArt(pose: pose, still: reduceMotion)
                .frame(width: MascotArt.canvas * scale, height: MascotArt.canvas * scale)
                .position(x: proxy.size.width / 2 + (MascotArt.canvas / 2 - MascotArt.body.midX) * scale,
                          y: proxy.size.height / 2 + (MascotArt.canvas / 2 - MascotArt.body.midY) * scale)
        }
        .aspectRatio(MascotArt.body.width / MascotArt.body.height, contentMode: .fit)
        .offset(x: gaze.width * 0.5, y: gaze.height * 0.35 - (hop ? 3 : 0))
        .task { await play() }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 1), value: gaze)
        .background(ScreenFrameReader { frame = $0 })
        .onAppear { pointer.watch() }
        .onDisappear { pointer.unwatch() }
        .task { await doze() }
        .accessibilityElement()
        .accessibilityLabel("Capybara")
    }

    private var pose: MascotArt.Pose {
        switch mood {
        case .music: .focus
        case .happy: .hello
        case .calm: asleep ? .sleep : trick ?? .idle
        }
    }

    private var gaze: CGSize {
        guard !frame.isEmpty, !asleep, !reduceMotion else { return .zero }
        return MascotGaze.offset(from: CGPoint(x: frame.midX, y: frame.midY), to: pointer.location)
    }

    /// Every few seconds at rest: a hop, then push-ups, a splash, a soak, a thought, a wink of pride or a wave.
    private func play() async {
        guard !reduceMotion else { return }
        var last: MascotArt.Pose?
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(Double.random(in: 5...9) * 1_000_000_000))
            guard !Task.isCancelled, mood == .calm, !asleep else { continue }
            let next = MascotArt.Pose.tricks.filter { $0 != last }.randomElement()
            last = next
            withAnimation(.spring(response: 0.18, dampingFraction: 0.5)) { hop = true }
            try? await Task.sleep(nanoseconds: 180_000_000)
            trick = next
            withAnimation(.spring(response: 0.3, dampingFraction: 0.45)) { hop = false }
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            trick = nil
        }
    }

    /// Falls asleep when nothing has moved for a while.
    private func doze() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            asleep = Date().timeIntervalSince(pointer.lastMoved) > 90
        }
    }
}

/// The animated SVG poses, all in one transparent page: a change of pose only switches which one shows, with no reload.
struct MascotArt: NSViewRepresentable {
    enum Pose: String, CaseIterable {
        case idle, hello, focus, sleep, push, splash, bath, think, done
        static let tricks: [Pose] = [.hello, .push, .splash, .bath, .think, .done]
    }

    /// The side of the square drawing, and the part of it the body and its floor light take up.
    static let canvas: CGFloat = 800
    static let body = CGRect(x: 130, y: 180, width: 660, height: 580)

    var pose: Pose
    var still: Bool

    static func page(in folder: URL?) -> String {
        let drawings = Pose.allCases.map { pose in
            let svg = folder.flatMap { try? String(contentsOf: $0.appendingPathComponent("capy-\(pose.rawValue).svg"), encoding: .utf8) }
            return "<div id=\"\(pose.rawValue)\">\(svg ?? "")</div>"
        }.joined()
        return """
        <!doctype html><meta charset="utf-8"><style>
        html,body{margin:0;height:100%;overflow:hidden;background:transparent}
        div{position:absolute;inset:0;display:none}svg{display:block;width:100%;height:100%}
        div.on{display:block}body.still *{animation:none!important}
        </style><body>\(drawings)<script>
        // The animations are stepped by hand, a dozen times a second: left to run at the screen's rate, repainting the
        // gradients costs about a third of a core for as long as the island is on screen.
        let timer = 0;
        function show(pose, still) {
          for (const d of document.querySelectorAll('div')) d.className = d.id === pose ? 'on' : '';
          document.body.className = still ? 'still' : '';
          clearInterval(timer);
          if (still) return;
          const moving = document.getAnimations();
          moving.forEach(a => a.pause());
          const start = performance.now();
          timer = setInterval(() => { const t = performance.now() - start; moving.forEach(a => a.currentTime = t); }, 83);
        }
        </script>
        """
    }

    func makeNSView(context: Context) -> Web { Web() }

    func updateNSView(_ view: Web, context: Context) {
        view.show(pose, still: still)
    }

    /// Only a picture: clicks and hovers go to the island underneath.
    final class Web: WKWebView, WKNavigationDelegate {
        private static let html = MascotArt.page(in: Bundle.main.resourceURL?.appendingPathComponent("Character"))
        private var script = ""
        private var loaded = false

        init() {
            super.init(frame: .zero, configuration: WKWebViewConfiguration())
            setValue(false, forKey: "drawsBackground")
            navigationDelegate = self
            loadHTMLString(Self.html, baseURL: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(_ pose: Pose, still: Bool) {
            let next = "show('\(pose.rawValue)', \(still))"
            guard next != script else { return }
            script = next
            if loaded { evaluateJavaScript(script) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loaded = true
            evaluateJavaScript(script)
        }
    }
}

/// Reports a view's frame in screen coordinates, whenever it is laid out anew.
private struct ScreenFrameReader: NSViewRepresentable {
    let changed: (CGRect) -> Void

    func makeNSView(context: Context) -> Reader { Reader() }

    func updateNSView(_ view: Reader, context: Context) {
        view.changed = changed
        view.report()
    }

    final class Reader: NSView {
        var changed: ((CGRect) -> Void)?
        private var last = CGRect.zero

        override func layout() { super.layout(); report() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); report() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func report() {
            // After this layout pass: a SwiftUI state change in the middle of one is ignored.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                let frame = window.convertToScreen(self.convert(self.bounds, to: nil))
                if frame != self.last { self.last = frame; self.changed?(frame) }
            }
        }
    }
}
