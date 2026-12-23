import Foundation
import GalleryModel
import GalleryWidgets
import WidgetKit
import os

/// Keeps the files for the widgets up to date with the library. Only the
/// photos that a widget on this device shows leave the library.
@MainActor
final class WidgetPublisher {
    private static let log = Logger(subsystem: "com.j23n.localgallery", category: "widgets")

    private let library: any Library
    private let place: WidgetPlace
    private var state: LibraryState?
    private var following: Task<Void, Never>?
    private var work: Task<Void, Never>?
    /// Something changed since the last time began.
    private var isDue = false

    init(_ library: any Library, in place: WidgetPlace) {
        self.library = library
        self.place = place
        following = Task { [weak self] in
            for await state in library.updates() {
                guard let self else { return }
                self.state = state
                refresh()
            }
        }
    }

    func stop() {
        following?.cancel()
        work?.cancel()
    }

    /// Looks again soon, for a widget that was added or changed while the app was away.
    func refresh() {
        isDue = true
        guard work == nil else { return }
        work = Task {
            while isDue, !Task.isCancelled {
                isDue = false
                // Sync changes many photos in a row.
                try? await Task.sleep(for: .seconds(1))
                await publish()
            }
            work = nil
        }
    }

    /// The same, and waits for it.
    func finish() async {
        refresh()
        await work?.value
    }

    private func publish() async {
        guard let state, !Task.isCancelled else { return }
        do {
            let wanted = try await Self.wanted()
            if try await Self.write(state, wanted: wanted, from: library, to: place) {
                WidgetCenter.shared.reloadAllTimelines()
            }
        } catch is CancellationError {
        } catch {
            Self.log.error("The widgets didn’t get their photos: \(String(describing: error), privacy: .public)")
        }
    }

    /// Returns whether anything changed.
    nonisolated static func write(
        _ state: LibraryState, wanted: Set<WidgetChoice.ID>, from library: any Library, to place: WidgetPlace
    ) async throws -> Bool {
        let plan = WidgetPlan(state, wanted: wanted, day: .now)
        return try await place.storeOrMake().write(plan) { photo in
            let data = try await library.picture(of: photo.id, edit: photo.shownEdit, size: photo.widgetSize ?? .thumb)
            guard let copy = WidgetPicture.copy(of: data) else { throw LibraryError.notReachable }
            return copy
        }
    }

    /// What the widgets on this device show.
    private nonisolated static func wanted() async throws -> Set<WidgetChoice.ID> {
        try await withCheckedThrowingContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                continuation.resume(
                    with: result.map { widgets in
                        Set(
                            widgets.filter { $0.kind == PhotoWidgetIntent.kind }.map {
                                $0.widgetConfigurationIntent(of: PhotoWidgetIntent.self)?.choiceID
                                    ?? WidgetChoice.all.id
                            })
                    })
            }
        }
    }
}
