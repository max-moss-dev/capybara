import Foundation

/// Who this app is on disk and to macOS. Capybara (Капібара) started as a copy of Orc; nothing here may point at Orc's folders,
/// or both apps would share data, logs and the island socket.
enum AppIdentity {
    static let name = "Capybara"
    static let bundleID = "app.capybara.mac"
    /// Folder name under ~/Library/Application Support and ~/Library/Logs, and in Movies and Pictures.
    static let folderName = "Capybara"

    static var supportFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folderName, isDirectory: true)
    }

    static var logsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/\(folderName)", isDirectory: true)
    }
}
