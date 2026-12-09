import Foundation

/// Small app-wide preferences.
enum AppPrefs {
    /// The Google Sheet (Apps Script) option is hidden; everyone keeps data on the phone.
    /// The code is still there, so turning this back on restores the option.
    static let sheetModeAvailable = false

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
