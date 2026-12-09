import Foundation

/// Small app-wide preferences.
enum AppPrefs {
    static let showMounjaroKey = "showMounjaro"
    static let nameKey = "userName"

    /// Mounjaro tab on or off. Existing Google Sheet installs keep it on.
    static var showMounjaro: Bool {
        get { UserDefaults.standard.object(forKey: showMounjaroKey) as? Bool ?? (API.mode == .sheet) }
        set { UserDefaults.standard.set(newValue, forKey: showMounjaroKey) }
    }

    static var name: String {
        get { UserDefaults.standard.string(forKey: nameKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: nameKey) }
    }
}
