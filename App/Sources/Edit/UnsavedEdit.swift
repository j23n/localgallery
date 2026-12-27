import GalleryModel
import Observation
import SwiftUI

/// The section that shows in a window, and the editor that's open in it. While the
/// editor has changes, another section waits until the person says what becomes of
/// them.
@MainActor @Observable
final class SectionChoice {
    private struct Next { let section: LibraryView.Section? }

    /// Nil in a narrow window on iPad while it shows the sidebar.
    private(set) var section: LibraryView.Section?
    /// Shows the question about the changes.
    var isAsking = false
    private var next: Next?
    private var editor: EditorModel?

    init(_ section: LibraryView.Section?) { self.section = section }

    /// The row that's selected in the sidebar, or the tab. It's ahead of the
    /// section that shows while that one waits.
    var chosen: LibraryView.Section? {
        get { if let next { next.section } else { section } }
        set {
            // No section shows Collections.
            guard let editor, editor.isChanged, (newValue ?? .collections) != (section ?? .collections) else {
                next = nil
                section = newValue
                return
            }
            next = Next(section: newValue)
            // One that's being saved closes by itself.
            isAsking = !editor.isSaving
        }
    }

    /// Whether closing the window would lose something.
    var hasUnsavedEdit: Bool { editor.map(\.isUnsaved) ?? false }

    func editorOpened(_ editor: EditorModel) { self.editor = editor }

    func editorClosed(_ editor: EditorModel) {
        guard self.editor === editor else { return }
        self.editor = nil
        isAsking = false
        goOn()
    }

    /// Saves the changes and goes on to the section that waits. When that fails,
    /// the editor stays.
    @discardableResult
    func save(to library: LibraryModel) async -> Bool {
        guard let editor else { return false }
        let isSaved = await editor.save(to: library)
        if isSaved { goOn() } else { next = nil }
        return isSaved
    }

    func discard() {
        editor?.discard()
        goOn()
    }

    func keepEditing() { next = nil }

    private func goOn() {
        guard let next else { return }
        self.next = nil
        section = next.section
    }
}

/// What the app asks before it closes an editor with changes.
enum UnsavedEdit {
    static func title(photos: Int = 1) -> String {
        photos == 1 ? "Save your changes to this photo?" : "Save your changes to \(photos) photos?"
    }
    static let message = "If you don’t save them, they’re lost."
    static let save = "Save"
    static let discard = "Discard Changes"
    static let keepEditing = "Keep Editing"
}

/// Asks before another section, or closing the window on the Mac, drops an edit.
struct UnsavedEditQuestion: ViewModifier {
    @Environment(LibraryModel.self) private var library
    @Bindable var choice: SectionChoice

    func body(content: Content) -> some View {
        content
            .alert(UnsavedEdit.title(), isPresented: $choice.isAsking) {
                saveButton
                discardButton
                Button(UnsavedEdit.keepEditing, role: .cancel) { choice.keepEditing() }
            } message: {
                Text(UnsavedEdit.message)
            }
            #if os(macOS)
                .dismissalConfirmationDialog(UnsavedEdit.title(), shouldPresent: choice.hasUnsavedEdit) {
                    saveButton.keyboardShortcut(.defaultAction)
                    discardButton
                    Button(UnsavedEdit.keepEditing, role: .cancel) {}
                } message: {
                    Text(UnsavedEdit.message)
                }
            #endif
    }

    private var saveButton: some View { Button(UnsavedEdit.save) { Task { await choice.save(to: library) } } }

    private var discardButton: some View {
        Button(UnsavedEdit.discard, role: .destructive) { choice.discard() }
    }
}
