import Foundation
import GalleryMemories
import GalleryModel
import GalleryWidgets
import WidgetKit
import os

/// Keeps the files for the widgets up to date with the library. Only the
/// photos that a widget on this device shows leave the library.
@MainActor
final class WidgetPublisher {
    private static let log = Logger(subsystem: "com.j23n.localgallery", category: "widgets")

    /// What the widgets on this device show.
    struct Wanted: Sendable {
        var choices: Set<WidgetChoice.ID> = []
        var memories = false
    }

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
        _ state: LibraryState, wanted: Wanted, from library: any Library, to place: WidgetPlace, on date: Date = .now
    ) async throws -> Bool {
        let plan = WidgetPlan(
            state, wanted: wanted.choices, memories: wanted.memories ? memories(in: state, from: date) : nil, day: date)
        return try await place.storeOrMake().write(plan) { photo in
            let data = try await library.picture(of: photo.id, edit: photo.shownEdit, size: photo.widgetSize ?? .thumb)
            guard let copy = WidgetPicture.copy(of: data) else { throw LibraryError.notReachable }
            return copy
        }
    }

    /// The memories of a week, so the widget has some while the app is closed.
    private nonisolated static func memories(in state: LibraryState, from date: Date) -> [String: [WidgetPlan.Memory]] {
        let found = Memories(state)
        let photos = Dictionary(state.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var days: [String: [WidgetPlan.Memory]] = [:]
        for offset in 0..<7 {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: date) else { continue }
            let memories = found.on(day).compactMap { memory in
                WidgetPlan.Memory(
                    id: memory.id, title: memory.title, dates: memory.dates,
                    photos: ([memory.cover] + memory.photos).compactMap { photos[$0] })
            }
            days[WidgetMemory.day(day)] = Array(memories.prefix(WidgetMemory.perDay))
        }
        return days
    }

    private nonisolated static func wanted() async throws -> Wanted {
        try await withCheckedThrowingContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                continuation.resume(
                    with: result.map { widgets in
                        var wanted = Wanted()
                        for widget in widgets {
                            switch widget.kind {
                            case WidgetKind.memories: wanted.memories = true
                            case WidgetKind.photos:
                                let intent = widget.widgetConfigurationIntent(of: PhotoWidgetIntent.self)
                                wanted.choices.insert(intent?.choiceID ?? WidgetChoice.all.id)
                            default: break
                            }
                        }
                        return wanted
                    })
            }
        }
    }
}
