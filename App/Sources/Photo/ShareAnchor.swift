import SwiftUI

extension View {
    /// The share sheet points to this view, where it's a popover or a menu.
    func anchorsShare(_ anchor: ShareAnchor) -> some View { background(AnchorView(anchor: anchor)) }
}

#if os(iOS)
    /// Where the system's share sheet comes from.
    @MainActor
    final class ShareAnchor {
        fileprivate weak var view: UIView?

        /// - Parameter dropped: called when the person closes it without sharing.
        func show(_ files: [URL], dropped: @escaping () -> Void) {
            let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
            // The person may have left the button's screen meanwhile.
            guard var top = (view?.window ?? windows.first)?.rootViewController else { return dropped() }
            while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
            let sheet = UIActivityViewController(activityItems: files, applicationActivities: nil)
            sheet.completionWithItemsHandler = { activity, isDone, _, _ in
                // Without an activity, the sheet itself was closed.
                if activity == nil, !isDone { dropped() }
            }
            let popover = sheet.popoverPresentationController
            if let view, view.window != nil {
                popover?.sourceView = view
                popover?.sourceRect = view.bounds
            } else if let button = top.toolbarButton("Share") {
                // The toolbar makes its own button and leaves out this view.
                popover?.sourceItem = button
            } else {
                popover?.sourceView = top.view
                // Below the toolbar.
                popover?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.safeAreaInsets.top, width: 1, height: 1)
            }
            top.present(sheet, animated: true)
        }
    }

    extension UIViewController {
        /// The button with this title in the toolbar on the screen.
        fileprivate func toolbarButton(_ title: String) -> UIBarButtonItem? {
            guard viewIfLoaded?.window != nil else { return nil }
            let groups = navigationItem.leadingItemGroups + navigationItem.trailingItemGroups
            return groups.flatMap(\.barButtonItems).first { $0.title == title }
                ?? children.lazy.compactMap { $0.toolbarButton(title) }.first
        }
    }

    private struct AnchorView: UIViewRepresentable {
        let anchor: ShareAnchor

        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            return view
        }
        func updateUIView(_ view: UIView, context: Context) { anchor.view = view }
    }
#else
    /// Where the system's share menu comes from.
    @MainActor
    final class ShareAnchor: NSObject, @MainActor NSSharingServicePickerDelegate {
        fileprivate weak var view: NSView?
        private var dropped: (() -> Void)?

        /// - Parameter dropped: called when the person closes it without sharing.
        func show(_ files: [URL], dropped: @escaping () -> Void) {
            // The person may have left the button's screen meanwhile.
            let isHere = view?.window != nil
            guard let view = isHere ? view : (NSApp.mainWindow ?? NSApp.keyWindow)?.contentView else { return dropped() }
            self.dropped = dropped
            let picker = NSSharingServicePicker(items: files)
            picker.delegate = self
            let middle = NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            picker.show(relativeTo: isHere ? view.bounds : middle, of: view, preferredEdge: .minY)
        }

        func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
            if service == nil { dropped?() }
            dropped = nil
        }
    }

    private struct AnchorView: NSViewRepresentable {
        let anchor: ShareAnchor

        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
    }
#endif
