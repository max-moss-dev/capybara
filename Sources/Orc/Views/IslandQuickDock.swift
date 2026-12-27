import SwiftUI

/// The quick actions, in a small lamp-lit menu of their own under the open island: one press each.
struct IslandQuickDock: View {
    @ObservedObject var store: AppStore
    @ObservedObject var service: IslandService
    @ObservedObject private var recorder = ScreenRecorder.shared

    var body: some View {
        HStack(spacing: 4) {
            IslandQuickDockButton(title: "Screenshot", icon: "camera.viewfinder") { service.quickScreenshot(store: store) }
            IslandQuickDockButton(title: recorder.recording ? "Stop" : "Record",
                                  icon: recorder.recording ? "stop.fill" : "record.circle",
                                  on: recorder.recording) { service.quickRecord(store: store) }
            if let mirror = service.app(.mirror, in: store) { open("Mirror", icon: "web.camera", app: mirror) }
            if let clipboard = service.app(.clipboard, in: store) { open("Clipboard", icon: "doc.on.clipboard", app: clipboard) }
        }
        .padding(4)
        .frame(width: IslandGeometry.dockSize.width, height: IslandGeometry.dockSize.height)
        .background {
            Capsule().fill(Color.black)
                .overlay(Capsule().fill(EllipticalGradient(colors: [IslandLamp.tangerine.opacity(0.3), .clear],
                                                           center: UnitPoint(x: 0.5, y: 1.1),
                                                           startRadiusFraction: 0, endRadiusFraction: 0.45)))
                .overlay(Capsule().strokeBorder(IslandLamp.amber.opacity(0.6), lineWidth: 0.8))
        }
        .shadow(color: IslandLamp.amber.opacity(0.45), radius: 12, y: 3)
    }

    private func open(_ title: String, icon: String, app: MiniAppDefinition) -> some View {
        IslandQuickDockButton(title: title, icon: icon) {
            withAnimation(IslandMotion.swipe) { service.openApp(app.id, store: store) }
        }
    }
}

private struct IslandQuickDockButton: View {
    let title: String
    let icon: String
    var on = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(on ? IslandLamp.ink : (hovering ? IslandLamp.halo : IslandLamp.amber))
                Text(title).font(IslandLamp.title(11.5)).lineLimit(1)
                    .foregroundStyle(on ? IslandLamp.ink : IslandLamp.cream.opacity(hovering ? 1 : 0.8))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Capsule().fill(on ? IslandLamp.amber : IslandLamp.amber.opacity(hovering ? 0.16 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(IslandLamp.hover, value: hovering)
        .help(title)
        .accessibilityLabel(title)
    }
}
