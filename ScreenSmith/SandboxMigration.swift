import Foundation

/// Versions up to 1.02 were sandboxed, so their settings live in the app's container. Window snapping needs
/// Accessibility, which sandboxed apps can't use, so ScreenSmith now keeps settings in the usual place and
/// copies the old ones over once.
enum SandboxMigration {
    private static let doneKey = "importedSandboxSettings"

    static func importSettings() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey), let bundleID = Bundle.main.bundleIdentifier else { return }
        let oldSettings = URL.homeDirectory
            .appending(path: "Library/Containers/\(bundleID)/Data/Library/Preferences/\(bundleID).plist")
        do {
            // macOS may ask the user to allow this read, because containers are protected.
            let data = try Data(contentsOf: oldSettings)
            let saved = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] ?? [:]
            for (key, value) in saved where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
            defaults.set(true, forKey: doneKey)
        } catch CocoaError.fileReadNoSuchFile {
            defaults.set(true, forKey: doneKey)
        } catch {
            // Most likely access was declined. Leave it unmarked so the next launch tries again.
            NSLog("ScreenSmith couldn't import its earlier settings: \(error.localizedDescription)")
        }
    }
}
