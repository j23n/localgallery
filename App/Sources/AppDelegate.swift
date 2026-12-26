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
            let (end, continuation) = AsyncStream.makeStream(of: Never.self)
            Task {
                // What the push is about goes before new photos from here.
                await LocalGalleryApp.model.sync(copies: false)
                continuation.finish()
            }
            Task {
                try? await Task.sleep(for: .seconds(20))
                continuation.finish()
            }
            for await _ in end {}
        }
    }
#endif
