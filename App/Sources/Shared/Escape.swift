import SwiftUI

extension View {
    /// Does something when the Esc key is pressed on a Mac. It doesn't need the
    /// focus, which can be anywhere on the screen, such as on a toolbar button.
    @ViewBuilder func onEscape(_ isOn: Bool = true, perform action: @escaping () -> Void) -> some View {
        #if os(macOS)
            modifier(OnEscape(isOn: isOn, action: action))
        #else
            self
        #endif
    }
}

#if os(macOS)
    private struct OnEscape: ViewModifier {
        let isOn: Bool
        let action: () -> Void
        /// A screen under another one on the stack leaves the key to that one.
        @State private var isInFront = false

        func body(content: Content) -> some View {
            content
                .background {
                    if isOn, isInFront {
                        // Only buttons have keys that work without the focus.
                        Button("Back", action: action)
                            .keyboardShortcut(.cancelAction)
                            .buttonStyle(.plain)
                            .opacity(0)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .onAppear { isInFront = true }
                .onDisappear { isInFront = false }
        }
    }
#endif
