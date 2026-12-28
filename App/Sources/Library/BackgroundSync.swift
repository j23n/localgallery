import Foundation
import GalleryModel
import SyncKitUI

#if os(iOS)
    import BackgroundTasks
    import UIKit

    /// Goes on with sync while the app isn't on the screen, and copies new
    /// photos from Apple Photos first:
    /// - for some seconds after the person leaves it, so that their last change
    ///   goes out,
    /// - for some seconds now and then, when the system expects the person to
    ///   open the app soon,
    /// - after an import until all is uploaded; the system shows how far it is,
    ///   and the person can stop it there,
    /// - and while the device charges and nobody uses it.
    ///
    /// Each can end at any time. The upload goes on later where it stopped.
    @MainActor
    enum BackgroundSync {
        /// `App/Signing/Info.plist` permits all of them.
        private static let nowAndThen = "com.j23n.localgallery.next.refresh"
        private static let whileCharging = "com.j23n.localgallery.next.sync"
        private static let afterImport = "com.j23n.localgallery.next.upload."
        private static var isGoingOn = false

        /// Call it before the app has finished launching.
        static func register() {
            for name in [whileCharging, nowAndThen] {
                BGTaskScheduler.shared.register(forTaskWithIdentifier: name, using: .main) { task in
                    nonisolated(unsafe) let task = task
                    MainActor.assumeIsolated {
                        schedule()
                        let work = BackgroundWork { task.setTaskCompleted(success: $0) }
                        task.expirationHandler = { Task { @MainActor in work.end(false) } }
                        work.start { await LocalGalleryApp.model.sync() }
                    }
                }
            }
        }

        /// The person left the app.
        static func leave() {
            let app = LocalGalleryApp.model
            guard app.isSynced, app.syncing?.isOn == true || app.newPhotos?.isOn == true
            else { return }
            schedule()
            finish { _ = await app.sync() }
        }

        /// Does something short after the person left the app. The system gives
        /// it some seconds.
        static func finish(_ body: @escaping @MainActor () async -> Void) {
            var id = UIBackgroundTaskIdentifier.invalid
            let work = BackgroundWork { _ in UIApplication.shared.endBackgroundTask(id) }
            id = UIApplication.shared.beginBackgroundTask { work.end(false) }
            work.start {
                await body()
                return true
            }
        }

        private static func schedule() {
            let request = BGProcessingTaskRequest(identifier: whileCharging)
            request.requiresNetworkConnectivity = true
            request.requiresExternalPower = true
            // The simulator has none of this.
            try? BGTaskScheduler.shared.submit(request)
            let refresh = BGAppRefreshTaskRequest(identifier: nowAndThen)
            refresh.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
            try? BGTaskScheduler.shared.submit(refresh)
        }

        /// Asks the system to let the app finish what the person just started,
        /// also when they leave it. It works without that too, but only while
        /// the app is open.
        static func goOn(_ library: LibraryModel) {
            guard !isGoingOn, LocalGalleryApp.model.isSynced else { return }
            // The system takes each name only once.
            let name = afterImport + UUID().uuidString.lowercased()
            let isKnown = BGTaskScheduler.shared.register(forTaskWithIdentifier: name, using: .main) { task in
                nonisolated(unsafe) let task = task
                MainActor.assumeIsolated {
                    guard let task = task as? BGContinuedProcessingTask else {
                        return task.setTaskCompleted(success: false)
                    }
                    follow(library, with: task)
                }
            }
            guard isKnown else { return }
            let request = BGContinuedProcessingTaskRequest(
                identifier: name, title: "Syncing your photos", subtitle: "Starting")
            request.strategy = .fail
            do {
                try BGTaskScheduler.shared.submit(request)
                isGoingOn = true
            } catch {}
        }

        private static func follow(_ library: LibraryModel, with task: BGContinuedProcessingTask) {
            task.progress.totalUnitCount = 1000
            let telling = Task {
                while !Task.isCancelled {
                    let step = SyncStep(importing: library.importing, sync: library.state.sync)
                    task.progress.completedUnitCount = max(
                        task.progress.completedUnitCount, Int64(step.fraction * 1000))
                    task.updateTitle(step.title, subtitle: step.detail)
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            let work = BackgroundWork { isDone in
                telling.cancel()
                isGoingOn = false
                // The import is done, and the files go up another time.
                if library.importing == nil, library.state.sync.uploadPause != nil {
                    let step = SyncStep(importing: nil, sync: library.state.sync)
                    task.updateTitle(step.title, subtitle: step.detail)
                }
                if isDone { task.progress.completedUnitCount = 1000 }
                task.setTaskCompleted(success: isDone)
            }
            task.expirationHandler = { Task { @MainActor in work.end(false) } }
            work.start {
                while library.importing != nil, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
                return await LocalGalleryApp.model.sync()
            }
        }
    }

    /// Something that ends once: when it's done, or when the system says so.
    @MainActor
    private final class BackgroundWork {
        private var ending: ((Bool) -> Void)?
        private var task: Task<Void, Never>?

        init(ending: @escaping (Bool) -> Void) { self.ending = ending }

        func start(_ body: @escaping @MainActor () async -> Bool) {
            guard ending != nil else { return }
            task = Task { end(await body()) }
        }

        func end(_ isDone: Bool) {
            guard let ending else { return }
            self.ending = nil
            task?.cancel()
            ending(isDone)
        }
    }
#else
    /// Keeps the Mac awake while files go up, also when the app has no window.
    @MainActor
    final class UploadActivity {
        private var activity: (any NSObjectProtocol)?

        /// Follows the library until the task ends. What waits for the person
        /// or for another connection doesn't go up.
        func follow(_ library: any Library, _ syncing: SyncModel) async {
            for await state in library.updates() {
                if state.sync.upload != nil, state.sync.uploadPause == nil, !syncing.isPaused { begin() } else { end() }
            }
            end()
        }

        private func begin() {
            guard activity == nil else { return }
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Uploading photos")
        }

        private func end() {
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
        }
    }
#endif

/// How far an import and the upload after it are, for the system to show.
struct SyncStep: Equatable {
    var fraction = 0.0
    var title = "Syncing your photos"
    var detail = "Almost done"

    /// The import is the first half, the upload the second.
    init(importing: ImportProgress?, sync: SyncStatus) {
        if let importing {
            fraction = importing.total > 0 ? Double(importing.done) / Double(importing.total) / 2 : 0
            title = "Adding your photos"
            detail = "\(importing.done.formatted()) of \(importing.total.formatted())"
        } else if let upload = sync.upload, let pause = sync.uploadPause {
            fraction = 0.5 + upload.fraction / 2
            title = "Your photos are added"
            detail =
                switch pause {
                case .cellular: "They upload once you’re off cellular data"
                case .lowData: "They upload once Low Data Mode is off"
                }
        } else if let upload = sync.upload {
            fraction = 0.5 + upload.fraction / 2
            title = "Uploading your photos"
            detail = "\(Words.bytes(upload.done)) of \(Words.bytes(upload.total))"
        }
    }
}
