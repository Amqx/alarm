struct MathProblem: Equatable, Sendable {
    let text: String
    let answer: Int

    static func count(for difficulty: Difficulty) -> Int {
        switch difficulty {
        case .easy, .medium: 3
        case .hard: 5
        }
    }

    /// Answers are never negative, so the keypad needs no minus key.
    static func random(_ difficulty: Difficulty, using rng: inout some RandomNumberGenerator) -> MathProblem {
        let add = Bool.random(using: &rng)
        switch difficulty {
        case .easy:
            let a = Int.random(in: 11...49, using: &rng)
            let b = Int.random(in: 3...(add ? 49 : a), using: &rng)
            return add ? .init(text: "\(a) + \(b)", answer: a + b) : .init(text: "\(a) − \(b)", answer: a - b)
        case .medium:
            let a = Int.random(in: 12...29, using: &rng)
            let b = Int.random(in: 3...9, using: &rng)
            let c = Int.random(in: 11...35, using: &rng)
            return combine(a, b, c, add: add)
        case .hard:
            let a = Int.random(in: 13...49, using: &rng)
            let b = Int.random(in: 12...29, using: &rng)
            let c = Int.random(in: 21...149, using: &rng)
            return combine(a, b, c, add: add)
        }
    }

    static func random(_ difficulty: Difficulty) -> MathProblem {
        var rng = SystemRandomNumberGenerator()
        return random(difficulty, using: &rng)
    }

    private static func combine(_ a: Int, _ b: Int, _ c: Int, add: Bool) -> MathProblem {
        // Fall back to addition when subtracting would go below zero.
        add || a * b < c
            ? .init(text: "\(a) × \(b) + \(c)", answer: a * b + c)
            : .init(text: "\(a) × \(b) − \(c)", answer: a * b - c)
    }
}
