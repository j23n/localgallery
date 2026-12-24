import SwiftUI

/// The text field of an alert that asks for a name. It has the keyboard from
/// the start.
struct NameField: View {
    @Binding var name: String

    var body: some View {
        TextField("Name", text: $name)
            #if os(macOS)
                // With keyboard navigation turned on, a Mac gives the keyboard to
                // Cancel, and a focus state changes nothing in an alert.
                .onAppear { Task { Self.takeKeyboard() } }
            #endif
    }

    #if os(macOS)
        private static func takeKeyboard() {
            for alert in NSApp.windows where alert is NSPanel && alert.isVisible && alert.sheetParent != nil {
                if let field = field(in: alert.contentView) { alert.makeFirstResponder(field) }
            }
        }

        private static func field(in view: NSView?) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view?.subviews.lazy.compactMap { field(in: $0) }.first
        }
    #endif
}
