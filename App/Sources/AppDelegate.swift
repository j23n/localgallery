#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Takes the silent pushes that iCloud sends when another device changed
/// something.
#if os(macOS)
    final class AppDelegate: NSObject, NSApplicationDelegate {
        func applicationDidFinishLaunching(_ notification: Notification) {
            if Libraries.usesCloud { NSApplication.shared.registerForRemoteNotifications() }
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
