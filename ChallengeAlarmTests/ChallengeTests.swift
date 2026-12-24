import Testing
@testable import ChallengeAlarm

struct ChallengeTests {
    @Test(arguments: Difficulty.allCases)
    func mathAnswersAreCorrectAndTypeable(_ difficulty: Difficulty) throws {
        for _ in 0..<2_000 {
            let problem = MathProblem.random(difficulty)
            #expect(problem.answer == evaluate(problem.text))
            #expect((0...99_999).contains(problem.answer))
        }
    }

    /// Evaluates "a × b ± c" and "a ± b" from the text the user sees.
    private func evaluate(_ text: String) -> Int? {
        let parts = text.split(separator: " ").map(String.init)
        guard var total = Int(parts[0]) else { return nil }
        for i in stride(from: 1, to: parts.count, by: 2) {
            guard let value = Int(parts[i + 1]) else { return nil }
            switch parts[i] {
            case "×": total *= value
            case "+": total += value
            case "−": total -= value
            default: return nil
            }
        }
        return total
    }

    @Test func typingMustMatchExactly() {
        let prompt = TypingPrompt(text: "aB3x")
        #expect(prompt.isComplete("aB3x"))
        #expect(!prompt.isComplete("ab3x"))
        #expect(!prompt.isComplete("aB3"))
        #expect(prompt.results(for: "ab3") == [true, false, true])
    }

    @Test func pastingIsRejected() {
        #expect(TypingPrompt.isKeystroke(from: "a", to: "ab"))
        #expect(TypingPrompt.isKeystroke(from: "abc", to: ""))
        #expect(!TypingPrompt.isKeystroke(from: "", to: "wake up"))
    }

    @Test(arguments: zip(Difficulty.allCases, [8, 16, 32]))
    func codesMixDigitsAndBothCases(_ difficulty: Difficulty, length: Int) {
        for _ in 0..<500 {
            let text = TypingPrompt.random(difficulty).text
            #expect(text.count == length)
            #expect(text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) })
            #expect(text.contains { $0.isNumber })
            #expect(text.contains { $0.isUppercase })
            #expect(text.contains { $0.isLowercase })
            #expect(Set(text).isDisjoint(with: "0Oo1lI"))
        }
    }

    @Test func codesAreDifferentEachTime() {
        #expect(TypingPrompt.random(.hard) != TypingPrompt.random(.hard))
    }
}
