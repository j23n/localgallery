import Foundation
import GalleryModel
@testable import GalleryPlaces
import Testing

@Suite struct MissingGroupDetailsTests {
    private let garmisch = Place(latitude: 47.4917, longitude: 11.0955)

    private func details(_ photos: [Photo], clocks: [String: Double] = [:]) throws -> (details: MissingGroupDetails, photos: [EntityID: Photo]) {
        let found = MissingPlaces(photos, albums: []), all = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) })
        return (MissingGroupDetails(try #require(found.groups.first ?? found.placed.first), in: found, photos: all, clocks: clocks), all)
    }

    @Test func aDayComesApartAtPausesAndPlaces() throws {
        let photos = [
            phone("p", 0), shot("a", 0.1), shot("b", 0.5), shot("c", 2), phone("q", 2.4, at: garmisch), shot("d", 2.5), shot("e", 24),
        ]
        let days = try details(photos).details.days
        #expect(days.map { $0.parts.map(\.photos) } == [[["a", "b"], ["c", "d"]], [["e"]]])
        #expect(days[0].parts.map(\.place) == [grainau, garmisch] && days[0].places == [grainau, garmisch])
        #expect(abs((days[0].parts[0].gap ?? 0) - 1800) < 1)
    }

    @Test func aDayWithFewPhotosHasNotAPartForEach() throws {
        let days = try details((0..<20).map { shot("\($0)", Double($0) * 1.1 - 7) }).details.days
        #expect(days.map(\.parts.count) == [6])
    }

    /// The camera's clock was two hours behind.
    @Test func aCorrectedClockFindsOtherPlaces() throws {
        let photos = [phone("p", 0), phone("q", 2, at: garmisch), shot("a", 0, offset: 0)]
        let before = try details(photos).details, after = try details(photos, clocks: ["Canon": 7200])
        #expect(before.places == ["a": grainau] && after.details.places == ["a": garmisch])
        #expect(after.details.days[0].shots[0].source == "q" && after.details.days[0].shots[0].gap == 0)
        // It takes the phone's time zone too, so both are the same moment.
        #expect(after.details.times(after.photos, clocks: ["Canon": 7200]) == ["a": try #require(after.photos["q"]?.taken)])
        #expect(before.times(after.photos, clocks: [:]).isEmpty)
        // Another camera's clock changes nothing.
        #expect(try details(photos, clocks: ["NIKON": 7200]).details.places == ["a": grainau])
    }

    @Test func theTimelineHasBothCameras() throws {
        let photos = [phone("p", 1), phone("q", 5, at: garmisch), shot("a", 1.2), shot("b", 4.9), phone("other", 30), shot("c", 4.91)]
        let details = try details(photos).details, line = try #require(details.timeline(of: details.days[0]) { _ in true })
        #expect(line.located.map(\.id) == ["p", "q"] && line.shots.map(\.id) == ["a", "b", "c"])
        #expect(line.bands.map(\.place) == [grainau, garmisch] && line.bands.first?.start == line.start && line.bands.last?.end == line.end)
        #expect(line.end - line.start >= 6 * 3600 && line.start.truncatingRemainder(dividingBy: 3600) == 0)
        #expect(line.hours(7).count <= 7 && line.hours(7).allSatisfy { (0...1).contains(line.spot($0)) })
        #expect(line.spread(20).map(\.id) == ["a", "b"])
        // Hidden photos aren't on it.
        #expect(details.timeline(of: details.days[0]) { $0 == "p" }?.located.map(\.id) == ["p"])
    }

    @Test func whatGotAPlaceIsOnATimelineToo() throws {
        let details = try details([phone("p", 0), shot("a", 0.5, at: grainau, origin: .person), shot("b", 0.5, at: munich, origin: .person)]).details
        let shots = details.days[0].shots
        #expect(shots.map(\.place) == [grainau, munich] && shots.map(\.source) == ["p", nil])
        #expect(details.timeline(of: details.days[0]) { _ in true } != nil)
    }

    @Test func withoutPhotosAroundThereIsNoTimeline() throws {
        let details = try details([shot("a", 0), shot("b", nil), phone("p", 400)]).details
        #expect(details.timeline(of: details.days[0]) { _ in true } == nil && details.places.isEmpty)
    }
}
