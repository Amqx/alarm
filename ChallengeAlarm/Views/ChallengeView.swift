import SwiftUI

struct ChallengeView: View {
    let mode: ChallengeMode
    let difficulty: Difficulty
    let onSolved: () -> Void
    var onTouch: () -> Void = {}

    var body: some View {
        switch mode {
        case .math: MathChallengeView(difficulty: difficulty, onSolved: onSolved, onTouch: onTouch)
        case .typing: TypingChallengeView(difficulty: difficulty, onSolved: onSolved, onTouch: onTouch)
        }
    }
}

private extension View {
    /// The box holding the user's answer. Turns green with a checkmark once it is correct.
    func answerBox(isCorrect: Bool) -> some View {
        background(isCorrect ? AnyShapeStyle(.green.opacity(0.25)) : AnyShapeStyle(.background.secondary),
                   in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(.green, lineWidth: 3).opacity(isCorrect ? 1 : 0)
            }
            .overlay(alignment: .trailing) {
                if isCorrect {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title)
                        .foregroundStyle(.green)
                        .padding(.trailing)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .animation(.snappy(duration: 0.2), value: isCorrect)
            .sensoryFeedback(.success, trigger: isCorrect) { _, isCorrect in isCorrect }
    }
}

/// Leaves the correct-answer cue on screen for a moment before moving on. Not tied to
/// the view's lifetime, so a solved challenge always counts.
@MainActor private func afterCorrectCue(_ action: @escaping @MainActor () -> Void) {
    AccessibilityNotification.Announcement("Correct").post()
    Task {
        try? await Task.sleep(for: .seconds(0.5))
        action()
    }
}

private struct MathChallengeView: View {
    let difficulty: Difficulty
    let onSolved: () -> Void
    let onTouch: () -> Void

    @State private var problem: MathProblem
    @State private var solved = 0
    @State private var entry = ""
    /// Wrong answers since the last correct one.
    @State private var misses = 0
    @State private var isCorrect = false

    init(difficulty: Difficulty, onSolved: @escaping () -> Void, onTouch: @escaping () -> Void) {
        self.difficulty = difficulty
        self.onSolved = onSolved
        self.onTouch = onTouch
        _problem = State(initialValue: .random(difficulty))
    }

    private var total: Int { MathProblem.count(for: difficulty) }

    var body: some View {
        VStack(spacing: 16) {
            Text("Problem \(min(solved + 1, total)) of \(total)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(problem.text)
                .font(.system(size: 44, weight: .semibold, design: .rounded))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text(entry.isEmpty ? " " : entry)
                .font(.system(size: 40, weight: .medium, design: .rounded))
                .monospacedDigit()
                .frame(maxWidth: .infinity, minHeight: 64)
                .answerBox(isCorrect: isCorrect)
                .accessibilityLabel(entry.isEmpty ? "No answer yet" : "Answer \(entry)")
            Text(misses > 0 && entry.isEmpty ? "Not quite. Here's a new one." : " ")
                .font(.subheadline)
                .foregroundStyle(.red)
            Spacer(minLength: 0)
            keypad
        }
        .sensoryFeedback(.error, trigger: misses) { old, new in new > old }
    }

    private var keypad: some View {
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                GridRow {
                    ForEach(row, id: \.self) { digitKey($0) }
                }
            }
            GridRow {
                key { if !entry.isEmpty { entry.removeLast() } } label: {
                    Image(systemName: "delete.left").accessibilityLabel("Delete")
                }
                digitKey(0)
                key(action: submit) {
                    Image(systemName: "checkmark").accessibilityLabel("Submit answer")
                }
                .disabled(entry.isEmpty)
            }
        }
    }

    private func digitKey(_ digit: Int) -> some View {
        key { if entry.count < 5 { entry.append(String(digit)) } } label: { Text(String(digit)) }
    }

    private func key(action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        KeypadKey {
            onTouch()
            // The answered problem is still showing.
            guard !isCorrect else { return }
            action()
        } label: {
            label()
        }
    }

    private func submit() {
        guard Int(entry) == problem.answer else {
            // A new problem each time, so answers can't be guessed one by one.
            misses += 1
            return nextProblem()
        }
        misses = 0
        isCorrect = true
        afterCorrectCue {
            if solved + 1 == total { return onSolved() }
            solved += 1
            isCorrect = false
            nextProblem()
        }
    }

    private func nextProblem() {
        entry = ""
        problem = .random(difficulty)
    }
}

private struct TypingChallengeView: View {
    let onSolved: () -> Void
    let onTouch: () -> Void

    @State private var prompt: TypingPrompt
    @State private var input = ""
    @State private var isCorrect = false
    @FocusState private var isFocused: Bool

    init(difficulty: Difficulty, onSolved: @escaping () -> Void, onTouch: @escaping () -> Void) {
        self.onSolved = onSolved
        self.onTouch = onTouch
        _prompt = State(initialValue: .random(difficulty))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Type this exactly, including capitals")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(highlightedPrompt)
                    .font(.system(.title3, design: .monospaced))
                    .accessibilityLabel(prompt.text)
                    .speechSpellsOutCharacters()
                TextField("Start typing", text: $input)
                    .font(.system(.title3, design: .monospaced))
                    .focused($isFocused)
                    .onSubmit { isFocused = !isCorrect }
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.asciiCapable)
                    .padding()
                    .answerBox(isCorrect: isCorrect)
                    .allowsHitTesting(!isCorrect)
                    .onChange(of: input) { old, new in inputChanged(from: old, to: new) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { isFocused = true }
    }

    private var highlightedPrompt: AttributedString {
        let results = prompt.results(for: input)
        var output = AttributedString()
        for (index, character) in prompt.text.enumerated() {
            var piece = AttributedString(String(character))
            if index < results.count {
                piece.foregroundColor = results[index] ? .green : .red
                if !results[index] { piece.underlineStyle = .single }
            }
            output += piece
            // A zero-width space lets the code wrap anywhere without a misleading hyphen.
            output += AttributedString("\u{200B}")
        }
        return output
    }

    private func inputChanged(from old: String, to new: String) {
        guard !isCorrect else { return }
        onTouch()
        if !TypingPrompt.isKeystroke(from: old, to: new) {
            input = old
        } else if prompt.isComplete(new) {
            isFocused = false
            isCorrect = true
            afterCorrectCue { onSolved() }
        }
    }
}
