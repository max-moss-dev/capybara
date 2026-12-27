import SwiftUI

/// What the right-click menu of an app's tile on the launcher offers: hiding the tile and, for an app made by Claude,
/// deleting the app. Nothing else.
@MainActor
enum IslandAppMenu {
    struct Item {
        var title: String
        var icon: String
        var destructive = false
        var run: () -> Void
    }

    /// What a click on a running app's tile offers: going to it or closing it.
    static func running(_ appID: UUID, store: AppStore = .shared) -> [Item] {
        [Item(title: "Open", icon: "arrow.up.forward") {
            withAnimation(IslandMotion.swipe) { IslandService.shared.launch(appID, store: store) }
        }, close(appID, store: store)]
    }

    private static func close(_ appID: UUID, store: AppStore) -> Item {
        Item(title: "Close app", icon: "xmark", destructive: true) {
            IslandService.shared.waitsForPointer = true
            withAnimation(IslandMotion.swipe) { IslandService.shared.closeApp(appID, store: store) }
        }
    }

    static func items(for appID: UUID, store: AppStore = .shared) -> [Item] {
        guard let app = store.miniApp(with: appID) else { return [] }
        let service = IslandService.shared
        var items: [Item] = []
        if service.isRunning(appID, in: store) { items.append(close(appID, store: store)) }
        if store.canHideFromLauncher(app) {
            items.append(Item(title: "Hide", icon: "eye.slash") {
                // The pointer is on the menu, maybe off the island: it stays open to show the tile go.
                service.waitsForPointer = true
                withAnimation(OrcMotion.snappy) { store.setHiddenFromLauncher(app, hidden: true) }
            })
        }
        // The bundled apps are part of Capybara: they can only be hidden. No second question: a deleted app goes to
        // the Trash, where it can be taken back.
        if store.isDeletable(app) {
            items.append(Item(title: "Delete", icon: "trash", destructive: true) {
                service.waitsForPointer = true
                withAnimation(OrcMotion.snappy) { service.delete(app, store: store) }
            })
        }
        return items
    }
}
