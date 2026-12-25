import Foundation
import GalleryModel
@testable import GalleryLibrary
import SyncKit
import Testing

/// Gives pictures numbers that are the closer, the closer the angle that their
/// text names, such as `photo 30`.
private struct AngleTagger: PhotoTagger {
    let version = 1, cluesVersion = 1

    func clues(in picture: Data) async throws -> Clues {
        let angle = String(decoding: picture, as: UTF8.self).split(separator: " ").compactMap { Double($0) }.first ?? 0
        return Clues(version: 1, labels: [], numbers: Self.numbers(angle))
    }

    func tags(for clues: Clues) async throws -> [String] { [] }

    static func numbers(_ angle: Double) -> [Float] { [Float(cos(angle * .pi / 180)), Float(sin(angle * .pi / 180))] }
}

/// One shot of a run: how many seconds after the first, its angle, its burst.
private typealias Moment = (second: Double, angle: Double?, burst: String?)

private func groups(_ moments: [Moment]) -> [[String]] {
    let start = Date(timeIntervalSince1970: 1_798_000_000)
    let shots = moments.enumerated().map { SimilarFinder.Shot(id: "\($0.offset)", taken: start + $0.element.second, burst: $0.element.burst) }
    var clues: [String: Clues] = [:]
    for (index, moment) in moments.enumerated() {
        if let angle = moment.angle { clues["\(index)"] = Clues(version: 1, labels: [], numbers: AngleTagger.numbers(angle)) }
    }
    return SimilarFinder.runs(shots.shuffled()).flatMap { SimilarFinder.groups($0, clues) }
}

@Suite struct SimilarFinderTests {
    @Test func photosOfOneThingBelongTogether() {
        #expect(groups([(0, 0, nil), (5, 3, nil), (9, 5, nil), (12, 80, nil)]) == [["0", "1", "2"]])
        #expect(groups([]).isEmpty && groups([(0, 0, nil)]).isEmpty)
    }

    @Test func aLongPauseEndsAGroup() {
        let long = SimilarFinder.Limit.pause + 1
        #expect(groups([(0, 0, nil), (5, 0, nil), (5 + long, 0, nil), (9 + long, 0, nil)]) == [["0", "1"], ["2", "3"]])
        // Something else in between doesn't keep it open.
        #expect(groups([(0, 0, nil), (100, 90, nil), (200, 0, nil)]).isEmpty)
    }

    @Test func twoScenesCanTakeTurns() {
        #expect(groups([(0, 0, nil), (5, 90, nil), (10, 1, nil), (15, 91, nil)]) == [["0", "2"], ["1", "3"]])
    }

    /// Each photo is like the one before it, but the last isn't like the first.
    @Test func aWalkIsNotOneGroup() {
        let found = groups((0..<10).map { (Double($0) * 10, Double($0) * 15, nil) })
        #expect(found.count > 1 && found.allSatisfy { $0.count < 6 })
    }

    @Test func aBurstBelongsTogetherWhateverItShows() {
        #expect(groups([(0, 0, "a"), (1, 90, "a"), (2, nil, "a"), (3, 200, "b"), (4, nil, nil)]) == [["0", "1", "2"]])
        #expect(groups([(0, nil, nil), (1, nil, nil)]).isEmpty)
    }
}

@Suite struct SimilarTests {
    private let world: World
    init() throws { world = try World() }

    private func device(_ name: String, _ kind: Device.Kind = .mac) -> LibraryConfiguration {
        var configuration = world.configuration(name, kind)
        configuration.tagger = AngleTagger()
        return configuration
    }

    /// Photos that `TextReader` dates to the same moment, by their angle.
    private func add(_ angles: [Int], to library: SyncedLibrary) async throws -> [String] {
        var result: [String] = []
        for angle in angles { result += try await library.add(world.file("\(angle).jpg", "photo \(angle)")).added }
        return result
    }

    private func similar(_ library: SyncedLibrary) async -> [Set<String>] {
        await library.grouping.finish()
        return await library.state().similar.map { Set($0.photos) }
    }

    @Test func aGroupIsSettledOnce() async throws {
        let mac = try await world.start(device("Mac"))
        let ids = try await add([1, 2, 3, 4, 90], to: mac)
        #expect(await similar(mac) == [Set(ids[0..<4])])
        let phone = try await world.join(device("Phone", .phone), to: mac)
        try await world.settle(mac, phone)
        #expect(await similar(phone) == [Set(ids[0..<4])])

        try await phone.perform(.chooseSimilar(keep: Array(ids[0..<2]), trash: Array(ids[2..<4])))
        try await world.settle(phone, mac)
        for library in [mac, phone] {
            #expect(await similar(library).isEmpty)
            let state = await library.state()
            #expect(Set(state.photos.filter { $0.trashed != nil }.map(\.id)) == Set(ids[2..<4]))
            #expect(state.reviews.isEmpty)
        }
        // One that comes back was looked at too.
        try await mac.perform(.restore([ids[2]]))
        #expect(await similar(mac).isEmpty)
        // A new one is a new question.
        let new = try await add([5], to: mac)
        #expect(await similar(mac) == [Set(ids[0..<3] + new)])
    }

    @Test func hiddenAndDeletedPhotosAreInNoGroup() async throws {
        let mac = try await world.start(device("Mac"))
        let ids = try await add([1, 2, 3], to: mac)
        try await mac.perform(.setHidden([ids[0]], true))
        #expect(await similar(mac) == [Set(ids[1...])])
        try await mac.perform(.trash([ids[1]]))
        #expect(await similar(mac).isEmpty)
        try await mac.perform(.setHidden([ids[0]], false))
        #expect(await similar(mac) == [[ids[0], ids[2]]])
    }

    /// The person kept a photo on one device and deleted it on the other.
    @Test func whatSomeoneKeptComesBack() async throws {
        let mac = try await world.start(device("Mac"))
        let ids = try await add([1, 2, 3], to: mac)
        let phone = try await world.join(device("Phone", .phone), to: mac)
        try await world.settle(mac, phone)
        try await world.atOnce {
            try await mac.perform(.chooseSimilar(keep: [ids[0]], trash: [ids[1], ids[2]]))
            try await mac.sync()
        } _: {
            try await phone.perform(.chooseSimilar(keep: [ids[1]], trash: [ids[0], ids[2]]))
            try await phone.sync()
        }
        try await world.settle(mac, phone)
        for library in [mac, phone] {
            let state = await library.state()
            #expect(Set(state.photos.filter { $0.trashed == nil }.map(\.id)) == Set(ids[0..<2]))
            #expect(Set(state.reviews.compactMap(\.photo)) == Set(ids[0..<2]))
            for review in state.reviews {
                guard case .deleted(_, _, _, let changed) = review.question else {
                    Issue.record("It asks something else.")
                    continue
                }
                #expect(changed == [.chosen])
            }
        }
    }

    @Test func aKeptFrameOfABurstShows() async throws {
        let mac = try await world.start(device("Mac"))
        let ids = try await add([1, 2], to: mac)
        let document = try await mac.documentID(ids[0])
        try await mac.engine.edit(document) { try $0.put("pick", false) }
        try await mac.refresh([document])
        // Keeping all of them changes nothing in the grid.
        try await mac.perform(.chooseSimilar(keep: ids, trash: []))
        #expect(await mac.state().photos.first { $0.id == ids[0] }?.isPick == false)
        try await mac.perform(.chooseSimilar(keep: [ids[0]], trash: [ids[1]]))
        #expect(await mac.state().photos.first { $0.id == ids[0] }?.isPick == true)
    }
}
