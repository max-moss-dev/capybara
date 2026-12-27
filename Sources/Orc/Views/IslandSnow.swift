import SwiftUI

/// A few soft flakes drifting down inside the open island, like dust in lamp light. Cheap on purpose: dots at 20 fps,
/// computed from the clock (no state), and the view exists only while the island is open.
struct IslandSnow: View {
    private static let count = 90
    /// The field the flakes live in, larger than any island. It never follows the island's size: a fall that wrapped at
    /// the current height made every flake race while the island grew or shrank between two pages.
    private static let field = CGSize(width: 860, height: 660)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                for i in 0..<Self.count {
                    let point = Self.flake(i, at: t, width: size.width)
                    guard point.y < size.height + 6 else { continue }
                    let seed = Double(i) * 12.9898
                    let radius = 1 + Self.unit(seed) * 1.3
                    let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(IslandLamp.halo.opacity(0.25 + Self.unit(seed + 3.17) * 0.4)))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Where a flake is at a moment, in an island `width` wide: the field stays centred on it.
    static func flake(_ index: Int, at time: TimeInterval, width: CGFloat) -> CGPoint {
        let seed = Double(index) * 12.9898
        let r1 = unit(seed), r2 = unit(seed + 7.31), r3 = unit(seed + 3.17)
        let speed = 9 + r2 * 13                                  // points per second: slow
        let y = (r3 * field.height + time * speed).truncatingRemainder(dividingBy: field.height) - 6
        let x = width / 2 + (r2 - 0.5) * field.width + sin(time * (0.4 + r1 * 0.5) + seed) * 5
        return CGPoint(x: x, y: y)
    }

    private static func unit(_ x: Double) -> Double {
        let v = sin(x) * 43758.5453
        return v - v.rounded(.down)
    }
}
