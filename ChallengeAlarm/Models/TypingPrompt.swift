/// A random code of digits, uppercase and lowercase letters to copy exactly.
struct TypingPrompt: Equatable, Sendable {
    /// Characters that are easily mistaken for each other (0/O/o, 1/l/I) are left out.
    private static let digits = Array("23456789")
    private static let uppercase = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
    private static let lowercase = Array("abcdefghijkmnpqrstuvwxyz")

    let text: String

    static func length(for difficulty: Difficulty) -> Int {
        switch difficulty {
        case .easy: 8
        case .medium: 16
        case .hard: 32
        }
    }

    static func random(_ difficulty: Difficulty) -> TypingPrompt {
        let kinds = [digits, uppercase, lowercase]
        // One of each kind first, so every code mixes all three.
        var characters = kinds.map { $0.randomElement()! }
        let all = kinds.flatMap(\.self)
        while characters.count < length(for: difficulty) {
            characters.append(all.randomElement()!)
        }
        return .init(text: String(characters.shuffled()))
    }

    func isComplete(_ input: String) -> Bool { input == text }

    /// Per-character result for what has been typed so far.
    func results(for input: String) -> [Bool] {
        zip(input, text).map(==)
    }

    /// Only single keystrokes count: pasting, dictation and autofill are rejected.
    static func isKeystroke(from old: String, to new: String) -> Bool {
        new.count <= old.count + 1
    }
}
