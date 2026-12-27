import Foundation
import GalleryMemories
import GalleryModel
import Observation

/// The library's memories, and which of them to show today.
@MainActor @Observable
final class MemoriesModel {
    /// The most fitting first.
    private(set) var today: [Memory] = []
    /// Newest first.
    private(set) var all: [Memory] = []
    private(set) var hidden: [Memory] = []
    private(set) var isLoaded = false
    @ObservationIgnored private var found: Memories?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The state that came while it was still busy with the one before.
    @ObservationIgnored private var next: LibraryState?

    subscript(id: Memory.ID) -> Memory? { today.first { $0.id == id } ?? all.first { $0.id == id } }

    /// Finds the memories in the library's first state, before there's a screen.
    func prepare(_ state: LibraryState) async { show(await Task.detached { Memories(state) }.value) }

    /// Finds the memories in a new state of the library. An import has many
    /// states in a row, and only the last one counts.
    func update(_ state: LibraryState) {
        next = state
        guard work == nil else { return }
        work = Task {
            while let state = next {
                next = nil
                let found = await Task.detached(priority: .utility) { Memories(state) }.value
                show(found)
            }
            work = nil
        }
    }

    private func show(_ found: Memories) {
        self.found = found
        if all != found.all { all = found.all }
        if hidden != found.hidden { hidden = found.hidden }
        pickToday()
        isLoaded = true
    }

    /// Picks again, for a new day.
    func pickToday() {
        let picked = found?.on(Launch.today ?? Date()) ?? []
        if today != picked { today = picked }
    }

    func hide(_ memory: Memory) -> LibraryChange { .setMemoriesHidden([memory.id], true) }
    func showAgain(_ memory: Memory) -> LibraryChange { .setMemoriesHidden(found?.idsHiding(memory) ?? [], false) }
}
