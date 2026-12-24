import Foundation

/// What every new quick alarm starts from.
struct QuickAlarmSettings: Codable, Equatable, Sendable {
    /// Durations offered for the shortcut buttons, in minutes.
    static let presetChoices = [
        5, 10, 15, 20, 25, 30, 45, 60, 90, 120, 150, 180, 240, 300, 360, 420, 450, 480, 540, 600, 720,
    ]

    /// Supplies the label, ringtone, challenge and awake check. Its time is never used.
    var template = AlarmItem(label: "Quick alarm")
    /// Shortcut buttons above "Set alarm", in minutes.
    var presets = [30, 120, 480]

    func alarm(at date: Date) -> AlarmItem {
        var alarm = template
        alarm.id = UUID()
        alarm.firesAt = date
        return alarm
    }
}

/// A duration typed on a keypad, filling in from the right: 1, 3, 0 is 1 h 30 m.
struct DurationEntry: Equatable, Sendable {
    private(set) var digits = 0

    var hours: Int { digits / 100 }
    /// Up to 99, so "90" means 90 minutes.
    var minutes: Int { digits % 100 }
    var totalMinutes: Int { hours * 60 + minutes }
    var isEmpty: Bool { digits == 0 }

    init() {}
    init(totalMinutes: Int) { digits = totalMinutes / 60 * 100 + totalMinutes % 60 }

    /// Whether there is room for `count` more digits. Leading zeros do nothing.
    func hasRoom(for count: Int, isZero: Bool) -> Bool {
        // Seven digits is 99,999 hours, over 11 years, and still fits the display.
        isZero && isEmpty ? false : digits < (count == 1 ? 1_000_000 : 100_000)
    }

    mutating func append(_ digit: Int) {
        guard hasRoom(for: 1, isZero: digit == 0) else { return }
        digits = digits * 10 + digit
    }

    mutating func appendDoubleZero() {
        guard hasRoom(for: 2, isZero: true) else { return }
        digits *= 100
    }

    mutating func deleteLast() { digits /= 10 }
}
