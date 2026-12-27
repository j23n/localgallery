#if os(macOS)
    import AppKit
    import SwiftUI
#else
    import UIKit
#endif

/// Takes the silent pushes that iCloud sends when another device changed
/// something.
#if os(macOS)
    final class AppDelegate: NSObject, NSApplicationDelegate {
        func applicationDidFinishLaunching(_ notification: Notification) {
            if Libraries.usesCloud { NSApplication.shared.registerForRemoteNotifications() }
            Task { openMissingWindow() }
        }

        /// SwiftUI opens no window when the Mac remembers one that this version
        /// doesn't know, such as an older version's.
        @MainActor private func openMissingWindow() {
            // An app that starts hidden has its window too, but it isn't visible.
            guard !NSApplication.shared.windows.contains(where: { $0.styleMask.contains(.titled) }) else { return }
            EnvironmentValues().openWindow(id: LocalGalleryApp.window)
        }

        func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
            Task { await LocalGalleryApp.model.sync() }
        }

        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            let app = LocalGalleryApp.model
            let unsaved = app.unsavedEditors
            var saves = false
            if !unsaved.isEmpty {
                switch askAboutEdits(unsaved.count) {
                case .alertFirstButtonReturn: saves = true
                case .alertSecondButtonReturn: return .terminateCancel
                default: unsaved.forEach { $0.discard() }
                }
            }
            Task {
                // The window says why it didn't work.
                if saves, !(await app.saveEdits()) { return sender.reply(toApplicationShouldTerminate: false) }
                // Hardly ever takes long, but a change must not get lost.
                await atMost(.seconds(20)) { await app.finishChanges() }
                await atMost(.seconds(3)) { await app.leave() }
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }

        @MainActor private func askAboutEdits(_ count: Int) -> NSApplication.ModalResponse {
            let alert = NSAlert()
            alert.messageText = UnsavedEdit.title(photos: count)
            alert.informativeText = UnsavedEdit.message
            alert.addButton(withTitle: UnsavedEdit.save)
            alert.addButton(withTitle: UnsavedEdit.keepEditing).keyEquivalent = "\u{1b}"
            alert.addButton(withTitle: UnsavedEdit.discard).hasDestructiveAction = true
            // The app can be asked to quit while another one is in front.
            NSApplication.shared.activate()
            return alert.runModal()
        }
    }
#else
    final class AppDelegate: NSObject, UIApplicationDelegate {
        func application(
            _ application: UIApplication,
            didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
        ) -> Bool {
            BackgroundSync.register()
            if Libraries.usesCloud { application.registerForRemoteNotifications() }
            return true
        }

        func application(
            _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
            fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
        ) {
            Task {
                await syncBriefly()
                completionHandler(.newData)
            }
        }

        /// iOS gives an app in the background 30 seconds. What isn't done by
        /// then goes on another time.
        private func syncBriefly() async {
            // What the push is about goes before new photos from here.
            await atMost(.seconds(20)) { await LocalGalleryApp.model.sync(copies: false) }
        }
    }
#endif

/// Waits for some work, but not for longer than a limit. The work goes on then.
@MainActor func atMost(_ limit: Duration, _ work: @escaping @MainActor () async -> Void) async {
    let (end, continuation) = AsyncStream.makeStream(of: Never.self)
    Task {
        await work()
        continuation.finish()
    }
    let timer = Task {
        try? await Task.sleep(for: limit)
        continuation.finish()
    }
    for await _ in end {}
    timer.cancel()
}
