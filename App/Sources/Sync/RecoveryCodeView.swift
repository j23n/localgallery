import GalleryModel
import SwiftUI

/// Asks for the current recovery code, shows a new one, and changes it once
/// the person has saved it.
struct RecoveryCodeView: View {
    private enum Step {
        case current
        case new(String)
        case done
    }

    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.current
    @State private var current = ""
    @State private var isWorking = false
    /// Whether changing it failed, so that either code may count.
    @State private var isUnsure = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 18) {
            switch step {
            case .current:
                heading(
                    "Enter your current code",
                    "Whoever finds one of your devices can’t change the code without it. It can’t be shown again, because no device keeps it."
                )
                // Above the field, because the keyboard covers what's below it.
                FailureText(failure)
                CodeField(code: $current, submit: check)
                Button("Continue", action: check)
                    .buttonStyle(MainButtonStyle(isWide: true))
                    .disabled(current.trimmingCharacters(in: .whitespaces).isEmpty)
                cancel
            case .new(let code):
                heading(
                    "Save your new code",
                    "It replaces the old one when you go on. It’s the only way back in if you lose all your devices.")
                Text(code)
                    .font(.title3.monospaced())
                    .textSelection(.enabled)
                    .multilineTextAlignment(.center)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                    .card()
                Button(isUnsure ? "Try Again" : "I Saved It") { change(to: code) }
                    .buttonStyle(MainButtonStyle(isWide: true))
                // The new code may count already, so it has to be settled.
                if !isUnsure { cancel }
                FailureText(failure)
                if isUnsure {
                    Text("Keep both codes until this works. Either one may count.")
                        .foregroundStyle(Design.ink2).multilineTextAlignment(.center)
                    Button("Close, I Keep Both") { dismiss() }.buttonStyle(SecondButtonStyle(isWide: true))
                }
            case .done:
                Image(systemName: "checkmark.circle").font(.largeTitle).foregroundStyle(Design.accentText)
                heading(
                    "Your new code counts now", "The old one doesn’t open your library anymore. You can throw it away.")
                Button("Done") { dismiss() }.buttonStyle(MainButtonStyle(isWide: true))
            }
            if isWorking { ProgressView() }
        }
        .disabled(isWorking)
        .padding(28)
        .frame(maxWidth: 440, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .background(Design.background)
        .foregroundStyle(Design.ink)
        // Closing it with a swipe would lose a code that may count.
        .interactiveDismissDisabled(isWorking || isUnsure)
        #if os(macOS)
            .frame(width: 460, height: 460)
        #endif
    }

    private var cancel: some View {
        Button("Cancel") { dismiss() }.buttonStyle(SecondButtonStyle(isWide: true))
    }

    @ViewBuilder private func heading(_ title: String, _ text: String) -> some View {
        Text(title).font(.title2.bold()).multilineTextAlignment(.center)
        Text(text).foregroundStyle(Design.ink2).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func check() {
        run {
            try await library.library.checkRecoveryCode(current)
            step = .new(await app.opener.newRecoveryCode())
        }
    }

    private func change(to code: String) {
        run {
            do { try await library.library.changeRecoveryCode(from: current, to: code) } catch {
                isUnsure = true
                throw error
            }
            step = .done
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        failure = nil
        Task {
            do { try await work() } catch { failure = error.localizedDescription }
            isWorking = false
        }
    }
}
