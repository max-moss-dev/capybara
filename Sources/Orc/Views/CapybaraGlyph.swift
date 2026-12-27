import AppKit

/// The jelly's silhouette for the menu bar, after `Assets/Character/capy-mono.svg`: ear, dome, eye and nostril cut out. A
/// template image, so macOS tints it for light, dark and highlighted menu bars.
enum CapybaraGlyph {
    static let menuBar: NSImage = {
        let image = NSImage(size: NSSize(width: 19, height: 16), flipped: true) { rect in
            // The SVG's own coordinates: the box from (140, 180) that is 630 × 548.
            let transform = NSAffineTransform()
            transform.scale(by: min(rect.width / 630, rect.height / 548))
            transform.translateX(by: -135, yBy: -180)
            transform.concat()
            func path(_ start: (CGFloat, CGFloat), _ curves: [[CGFloat]]) -> NSBezierPath {
                let path = NSBezierPath()
                path.move(to: NSPoint(x: start.0, y: start.1))
                for c in curves {
                    path.curve(to: NSPoint(x: c[4], y: c[5]), controlPoint1: NSPoint(x: c[0], y: c[1]),
                               controlPoint2: NSPoint(x: c[2], y: c[3]))
                }
                path.close()
                return path
            }
            NSColor.black.setFill()
            path((282, 300), [[246, 250, 262, 192, 308, 190], [346, 188, 366, 214, 368, 250]]).fill()
            path((490, 200), [[575, 200, 655, 225, 700, 285], [742, 342, 738, 410, 742, 480], [745, 530, 754, 560, 753, 612],
                              [752, 690, 715, 716, 650, 717], [560, 722, 340, 722, 250, 717], [175, 716, 146, 690, 147, 610],
                              [148, 500, 190, 400, 232, 320], [262, 262, 360, 200, 490, 200]]).fill()
            // The eye and the nostril are holes in the silhouette.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSBezierPath(roundedRect: NSRect(x: 370, y: 284, width: 112, height: 58), xRadius: 29, yRadius: 29).fill()
            NSBezierPath(ovalIn: NSRect(x: 616, y: 282, width: 92, height: 74)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = AppIdentity.name
        return image
    }()
}
