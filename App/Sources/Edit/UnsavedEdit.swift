import GalleryModel
import Observation
import SwiftUI

/// The section that shows in a window, and the editor that's open in it. While the
/// editor has changes, another section and closing the window wait until the person
/// says what becomes of them.
@MainActor @Observable
final class SectionChoice {
    private enum Next {
        case section(LibraryView.Section?)
        /// Closes the window.
        case closing(() -> Void)
    }

    /// Nil in a narrow window on iPad while it shows the sidebar.
    private(set) var section: LibraryView.Section?
    /// Shows the question about the changes.
    var isAsking = false
    private var next: Next?
    private var editor: EditorModel?

    init(_ section: LibraryView.Section?) { self.section = section }

    /// The row that's selected in the sidebar, or the tab. It stays while another
    /// one waits: SwiftUI closes the editor as soon as the selection changes.
    var chosen: LibraryView.Section? {
        get { section }
        set {
            // No section shows Collections.
            guard let editor, editor.isChanged, (newValue ?? .collections) != (section ?? .collections) else {
                next = nil
                section = newValue
                return
            }
            next = .section(newValue)
            // One that's being saved closes by itself.
            isAsking = !editor.isSaving
        }
    }

    /// Whether something would be lost if the editor closed now.
    var hasUnsavedEdit: Bool { editor.map(\.isUnsaved) ?? false }

    /// Returns whether the window can close now. If not, `close` does it after the
    /// answer. An edit that's being saved doesn't need the window.
    func canClose(_ close: @escaping () -> Void) -> Bool {
        guard hasUnsavedEdit else { return true }
        next = .closing(close)
        isAsking = true
        return false
    }

    func editorOpened(_ editor: EditorModel) { self.editor = editor }

    func editorClosed(_ editor: EditorModel) {
        guard self.editor === editor else { return }
        self.editor = nil
        isAsking = false
        goOn()
    }

    /// Saves the changes and goes on to what waits. When that fails, the editor stays.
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
        switch next {
        case .section(let section): self.section = section
        case .closing(let close): close()
        }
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
                Button(UnsavedEdit.save) { Task { await choice.save(to: library) } }
                Button(UnsavedEdit.discard, role: .destructive) { choice.discard() }
                Button(UnsavedEdit.keepEditing, role: .cancel) { choice.keepEditing() }
            } message: {
                Text(UnsavedEdit.message)
            }
            #if os(macOS)
                .background { ClosingWindow(choice: choice, isNeeded: choice.hasUnsavedEdit) }
            #endif
    }
}

#if os(macOS)
    /// Asks the choice before the window closes. SwiftUI's dismissalConfirmationDialog
    /// also asks when the app quits, but then it leaves out applicationShouldTerminate,
    /// and the app is gone before the edit is saved.
    private struct ClosingWindow: NSViewRepresentable {
        let choice: SectionChoice
        /// Updates the view when there's something to lose, in case SwiftUI has set its
        /// delegate again.
        let isNeeded: Bool

        func makeNSView(context: Context) -> WindowView { WindowView(choice: choice) }
        func updateNSView(_ view: WindowView, context: Context) { view.guardWindow() }

        final class WindowView: NSView {
            private let guarding: WindowGuard

            init(choice: SectionChoice) {
                guarding = WindowGuard(choice: choice)
                super.init(frame: .zero)
            }

            @available(*, unavailable) required init?(coder: NSCoder) { nil }

            override func viewWillMove(toWindow window: NSWindow?) {
                super.viewWillMove(toWindow: window)
                if let old = self.window, old !== window { guarding.leave(old) }
            }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                guardWindow()
            }

            func guardWindow() { if let window { guarding.stand(before: window) } }
        }
    }

    /// The window's delegate. SwiftUI's own one still does everything else.
    @MainActor private final class WindowGuard: NSObject, NSWindowDelegate {
        private let choice: SectionChoice
        /// Only used on the main thread, like the window.
        nonisolated(unsafe) private weak var other: (any NSWindowDelegate)?

        init(choice: SectionChoice) { self.choice = choice }

        func stand(before window: NSWindow) {
            guard window.delegate !== self else { return }
            // One of ours that's about to leave has SwiftUI's.
            other = (window.delegate as? WindowGuard)?.other ?? window.delegate
            window.delegate = self
        }

        /// The window can outlast the library's screens, and needs SwiftUI's again then.
        func leave(_ window: NSWindow) {
            if window.delegate === self { window.delegate = other }
        }

        func windowShouldClose(_ window: NSWindow) -> Bool {
            guard choice.canClose({ [weak window] in window?.close() }) else { return false }
            return other?.windowShouldClose?(window) ?? true
        }

        nonisolated override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || other?.responds(to: selector) == true
        }

        nonisolated override func forwardingTarget(for selector: Selector!) -> Any? { other }
    }
#endif
