import Foundation

enum ChallengeMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case math, typing
    var id: Self { self }
    var title: String { self == .math ? "Math" : "Typing" }
    var symbol: String { self == .math ? "plus.forwardslash.minus" : "keyboard" }
}

enum Difficulty: Int, Codable, CaseIterable, Identifiable, Comparable, Sendable {
    case easy, medium, hard
    var id: Self { self }
    var title: String {
        switch self {
        case .easy: "Easy"
        case .medium: "Medium"
        case .hard: "Hard"
        }
    }
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

struct AwakeCheck: Codable, Hashable, Sendable {
    static let delayRange = 1...30
    static let windowRange = 1...10

    var isEnabled = true
    /// Minutes between solving the challenge and being asked "are you awake?".
    var delayMinutes = 5
    /// Minutes allowed to answer before the alarm rings again.
    var windowMinutes = 2
}

struct AlarmItem: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var hour = 7
    var minute = 0
    var label = ""
    /// Empty means the alarm rings once.
    var weekdays: Set<Locale.Weekday> = []
    var isEnabled = true
    var mode = ChallengeMode.math
    var difficulty = Difficulty.medium
    var awakeCheck = AwakeCheck()
    var ringtone = Ringtone.classic
    /// Set only on quick alarms: they ring once at this moment, then are removed.
    var firesAt: Date?

    var isQuick: Bool { firesAt != nil }
    var repeats: Bool { !weekdays.isEmpty }
    var title: String { label.isEmpty ? "Alarm" : label }

    var timeText: String {
        let date = firesAt ?? Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// The first time the alarm rings after `date`, or nil if it won't.
    func nextDate(after date: Date) -> Date? {
        if let firesAt { return firesAt > date ? firesAt : nil }
        // Gregorian, because that is what `weekdayNumber` counts in.
        let calendar = Calendar(identifier: .gregorian)
        let days: [Int?] = repeats ? weekdays.map(\.weekdayNumber) : [nil]
        return days.compactMap {
            let time = DateComponents(hour: hour, minute: minute, second: 0, weekday: $0)
            return calendar.nextDate(after: date, matching: time, matchingPolicy: .nextTime)
        }.min()
    }

    var repeatText: String {
        let weekend: Set<Locale.Weekday> = [.saturday, .sunday]
        switch weekdays.count {
        case 0: return "Once"
        case 7: return "Every day"
        case 2 where weekdays == weekend: return "Weekends"
        case 5 where weekdays.isDisjoint(with: weekend): return "Weekdays"
        default:
            return Locale.Weekday.ordered.filter(weekdays.contains).map(\.shortName).joined(separator: " ")
        }
    }
}

extension Locale.Weekday {
    private static let sundayFirst: [Locale.Weekday] = [
        .sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday,
    ]

    /// Weekdays starting from the user's preferred first day.
    static var ordered: [Locale.Weekday] {
        let offset = Calendar.current.firstWeekday - 1
        return Array(sundayFirst[offset...] + sundayFirst[..<offset])
    }

    private var index: Int { Self.sundayFirst.firstIndex(of: self) ?? 0 }
    /// As in `DateComponents.weekday`, where Sunday is 1.
    var weekdayNumber: Int { index + 1 }
    var shortName: String { Calendar.current.shortWeekdaySymbols[index] }
    var initial: String { Calendar.current.veryShortWeekdaySymbols[index] }
    var fullName: String { Calendar.current.weekdaySymbols[index] }
}
