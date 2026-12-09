import Foundation

enum Fmt {
    /// Hours as "7h 24m". Rounds to the nearest minute.
    static func hoursMinutes(_ hours: Double) -> String {
        let total = Int((hours * 60).rounded())
        return String(format: "%dh %02dm", total / 60, total % 60)
    }
}
