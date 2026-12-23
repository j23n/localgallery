import Foundation
import GalleryModel
import GalleryPlaces
import GallerySample
import Testing

@testable import GalleryMemories

@Suite struct MemoriesTests {
    // MARK: Trips

    @Test func aTripIsTheTimeAwayFromHome() throws {
        var library = Builder()
        library.liveInBerlin()
        library.take(20, from: Day(year: 2024, month: 5, day: 10), days: 4, at: .rome)
        // A camera that doesn't know its place, and one more at home on the way back.
        let camera = library.take(1, from: Day(year: 2024, month: 5, day: 11), at: nil, hour: 20)
        let back = library.take(1, from: Day(year: 2024, month: 5, day: 13), at: .berlin, hour: 23)
        let trip = try #require(library.memories.all.first { $0.kind == .trip })
        #expect(library.memories.all.count == 1)
        #expect(trip.id == "days/2024-05-10" && trip.title == "Rome in May" && trip.photos.count == 21)
        #expect(trip.photos.contains(camera[0]) && !trip.photos.contains(back[0]))
        #expect(Day(trip.start) == Day(year: 2024, month: 5, day: 10) && Day(trip.end) == Day(year: 2024, month: 5, day: 13))
    }

    @Test func aTripIsNamedAfterWhereItWent() {
        func title(_ places: [Place]) -> String? {
            var library = Builder()
            library.liveInBerlin()
            for (index, place) in places.enumerated() { library.take(15, from: Day(year: 2024, month: 7, day: 10 + index), at: place) }
            return library.memories.all.first?.title
        }
        #expect(title([.rome, .rome, .florence]) == "Rome in July")
        #expect(title([.rome, .florence, .venice]) == "Italy in July")
        #expect(title([.rome, .paris]) == "France and Italy in July")
        #expect(title([.rome, .florence, .paris, .lyon]) == "France and Italy in July")
        // Berlin is in Germany, so that doesn't say where they were.
        #expect(title([.munich, .hamburg, .cologne, .cologne, .hamburg]) == "Cologne and Hamburg in July")
        #expect(title([.sea]) == "Away in July")
    }

    @Test func daysWithoutPhotosEndATrip() {
        var library = Builder()
        library.liveInBerlin()
        library.take(15, from: Day(year: 2024, month: 7, day: 1), at: .rome)
        library.take(15, from: Day(year: 2024, month: 7, day: 9), at: .rome)
        // Too few to be one.
        library.take(3, from: Day(year: 2024, month: 8, day: 1), at: .paris)
        #expect(library.memories.all.map(\.id) == ["days/2024-07-09", "days/2024-07-01"])
    }

    // MARK: Busy days and albums

    @Test func daysWithManyPhotosAreMemories() {
        var library = Builder()
        library.liveInBerlin()
        library.take(20, from: Day(year: 2024, month: 6, day: 5), at: .berlin)
        library.take(40, from: Day(year: 2024, month: 6, day: 22), days: 2, at: .berlin)
        library.take(20, from: Day(year: 2024, month: 9, day: 7), at: nil)
        #expect(library.memories.all.map(\.title) == ["A Saturday in September", "A weekend in Berlin", "A Wednesday in Berlin"])
        #expect(library.memories.all.allSatisfy { $0.kind == .busyDays })
    }

    @Test func anAlbumNamesTheTripItShows() throws {
        var library = Builder()
        library.liveInBerlin()
        let trip = library.take(20, from: Day(year: 2024, month: 5, day: 10), days: 4, at: .rome)
        library.state.albums = [
            Album(id: "album:rome", name: "Our honeymoon", cover: trip[7], photos: Array(trip.dropFirst(4))),
            Album(id: "album:few", name: "Two of them", photos: Array(trip.prefix(2))),
        ]
        let memory = try #require(library.memories.all.first)
        #expect(library.memories.all.count == 1)
        #expect(memory.title == "Our honeymoon" && memory.id == "days/2024-05-10" && memory.cover == trip[7] && memory.photos == trip)
    }

    @Test func otherAlbumsAreMemoriesToo() {
        var library = Builder()
        library.liveInBerlin()
        let garden = library.state.photos.filter { $0.place == .berlin }.map(\.id).enumerated().filter { $0.offset % 5 == 0 }.map(\.element)
        library.state.albums = [
            Album(id: "album:garden", name: "Garden", photos: garden),
            Album(id: "album:all", name: "Everything", photos: library.state.photos.map(\.id)),
        ]
        #expect(library.memories.all.map(\.id) == ["album/album:garden"])
        #expect(library.memories.all.first?.title == "Garden" && library.memories.all.first?.kind == .album)
    }

    // MARK: The photos of one

    @Test func aMemoryHasTheBestPhotos() throws {
        var library = Builder()
        library.liveInBerlin()
        let trip = library.take(300, from: Day(year: 2024, month: 5, day: 10), days: 3, at: .rome)
        library.change(trip[101]) { $0.isFavorite = true }
        library.change(trip[103]) { $0.kind = .video }
        library.change(trip[205]) { $0.isHidden = true }
        let memory = try #require(library.memories.all.first)
        #expect(memory.photos.count == Memory.limit && memory.cover == trip[101])
        #expect(memory.photos.contains(trip[101]) && !memory.photos.contains(trip[205]))
        let places = memory.photos.compactMap(trip.firstIndex)
        #expect(places == places.sorted() && places.first! < 10 && places.last! > 290)
    }

    @Test func photosWithinAMinuteAreOne() {
        var library = Builder()
        library.liveInBerlin()
        // 20 photos, but only 4 moments.
        for minute in 0..<4 { library.take(5, from: Day(year: 2024, month: 5, day: 10), at: .rome, hour: 10 + minute, apart: 5) }
        #expect(library.memories.all.isEmpty)
    }

    @Test func someoneHiddenIsInNoMemory() throws {
        var library = Builder()
        library.liveInBerlin()
        let trip = library.take(20, from: Day(year: 2024, month: 5, day: 10), at: .rome)
        library.state.people = [Person(id: "person:x", name: "X", isHidden: true)]
        library.change(trip[3]) { $0.people = ["person:x"] }
        let memory = try #require(library.memories.all.first)
        #expect(memory.photos.count == 19 && !memory.photos.contains(trip[3]))
    }

    // MARK: Days

    @Test func thisDayInEarlierYears() throws {
        var library = Builder()
        library.take(4, from: Day(year: 2021, month: 12, day: 23), at: nil)
        library.take(4, from: Day(year: 2026, month: 12, day: 23), at: nil)
        let one = try #require(library.memories.on(noon(2026, 12, 23), timeZone: .gmt).first)
        #expect(one.id == "on/12-23" && one.title == "5 years ago today" && one.photos.count == 4)
        #expect(library.memories.on(noon(2022, 12, 23), timeZone: .gmt).first?.title == "One year ago today")
        #expect(library.memories.on(noon(2026, 12, 24), timeZone: .gmt).isEmpty)

        library.take(2, from: Day(year: 2019, month: 12, day: 23), at: nil)
        let several = try #require(library.memories.on(noon(2026, 12, 23), timeZone: .gmt).first)
        #expect(several.title == "On this day" && several.photos.count == 6 && several.dates == "2019 – 2021")
    }

    @Test func theDayIsTheOneWhereThePhotoWasTaken() {
        var library = Builder()
        // 23:30 in San Francisco is the next day in UTC.
        library.take(3, from: Day(year: 2021, month: 12, day: 23), at: nil, hour: 23, offset: -8 * 3600)
        #expect(library.memories.on(noon(2026, 12, 23), timeZone: .gmt).count == 1)
        #expect(library.memories.on(noon(2026, 12, 24), timeZone: .gmt).isEmpty)
    }

    @Test func leapDaysComeEveryYear() {
        var library = Builder()
        library.take(3, from: Day(year: 2024, month: 2, day: 29), at: nil)
        #expect(library.memories.on(noon(2027, 2, 28), timeZone: .gmt).first?.title == "3 years ago today")
        #expect(library.memories.on(noon(2028, 2, 28), timeZone: .gmt).isEmpty)
        #expect(library.memories.on(noon(2028, 2, 29), timeZone: .gmt).count == 1)
    }

    @Test func eachDayShowsOthers() throws {
        var library = Builder()
        library.liveInBerlin()
        for month in 1...12 {
            for year in 2020...2024 { library.take(15, from: Day(year: year, month: month, day: 10), at: .rome) }
        }
        let memories = library.memories, today = memories.on(noon(2026, 3, 20), timeZone: .gmt)
        #expect(memories.all.count == 60 && today.count == Memories.perDay && Set(today.map(\.id)).count == Memories.perDay)
        // The same whenever and wherever it's asked.
        #expect(Memories(library.state).on(noon(2026, 3, 20), timeZone: .gmt) == today)
        #expect(memories.on(noon(2026, 3, 21), timeZone: .gmt) != today)

        // Over a year, everything comes up, and more often around its time of the year.
        var shown: [String: Int] = [:], inSeason = 0
        for day in 0..<365 {
            let date = noon(2026, 1, 1).addingTimeInterval(Double(day) * 86400)
            for memory in memories.on(date, timeZone: .gmt) where memory.kind != .onThisDay {
                shown[memory.id, default: 0] += 1
                if Day(memory.start).distanceInYear(to: Day(date, offset: 0)) <= 3 { inSeason += 1 }
            }
        }
        #expect(shown.count == 60)
        #expect(inSeason > 200)
    }

    @Test func theLastTripIsNotAMemoryYet() {
        var library = Builder()
        library.liveInBerlin()
        library.take(15, from: Day(year: 2025, month: 6, day: 1), at: .rome)
        #expect(library.memories.on(noon(2025, 6, 10), timeZone: .gmt).isEmpty)
        #expect(library.memories.on(noon(2025, 6, 20), timeZone: .gmt).map(\.id) == ["days/2025-06-01"])
        #expect(library.memories.all.count == 1)
    }

    // MARK: Hiding

    @Test func hiddenOnesStayHidden() throws {
        var library = Builder()
        library.liveInBerlin()
        library.take(15, from: Day(year: 2024, month: 5, day: 10), at: .rome)
        library.take(3, from: Day(year: 2021, month: 5, day: 30), at: nil)
        library.state.hiddenMemories = ["days/2024-05-10", "on/05-30"]
        #expect(library.memories.all.isEmpty && library.memories.on(noon(2025, 5, 30), timeZone: .gmt).isEmpty)
        #expect(library.memories.hidden.map(\.title) == ["Rome in May", "Every " + Day(year: 2021, month: 5, day: 30).text(.dateTime.month(.wide).day())])

        // Another device adds photos from the day before.
        library.take(5, from: Day(year: 2024, month: 5, day: 9), at: .rome)
        let trip = try #require(library.memories.hidden.first)
        #expect(trip.id == "days/2024-05-09" && library.memories.all.isEmpty)
        #expect(library.memories.idsHiding(trip) == ["days/2024-05-10"])
    }

    // MARK: The rest

    @Test func daysCountLikeTheCalendar() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        for number in stride(from: -40000, through: 60000, by: 37) {
            let day = Day(number: number), parts = calendar.dateComponents([.year, .month, .day, .weekday], from: day.date)
            #expect(day.year == parts.year && day.month == parts.month && day.dayOfYear % 100 == parts.day)
            #expect(day.weekday == ((parts.weekday ?? 0) + 5) % 7)
            #expect(Day(year: day.year, month: day.month, day: day.dayOfYear % 100) == day)
        }
        #expect(Day(year: 2026, month: 1, day: 2).distanceInYear(to: Day(year: 2020, month: 12, day: 30)) == 3)
        #expect("\(Day(year: 2026, month: 1, day: 2))" == "2026-01-02")
    }

    @Test func anEmptyLibraryHasNone() {
        let memories = Memories(LibraryState())
        #expect(memories.all.isEmpty && memories.hidden.isEmpty && memories.on(Date()).isEmpty)
    }

    @Test func theSampleHasSome() async throws {
        let library = SampleLibrary(filled: true) { data, _, _ in data }
        for await state in library.updates() {
            let memories = Memories(state)
            #expect(memories.all.map(\.title).contains("Eibsee") && memories.all.map(\.title).contains("North Sea"))
            #expect(memories.on(noon(2026, 12, 23)).count >= 2)
            break
        }
    }
}

private func noon(_ year: Int, _ month: Int, _ day: Int) -> Date { Day(year: year, month: month, day: day).date }

extension Place {
    fileprivate static let berlin = Place(latitude: 52.52, longitude: 13.41), munich = Place(latitude: 48.14, longitude: 11.58)
    fileprivate static let hamburg = Place(latitude: 53.55, longitude: 9.99), cologne = Place(latitude: 50.94, longitude: 6.96)
    fileprivate static let rome = Place(latitude: 41.89, longitude: 12.49), florence = Place(latitude: 43.77, longitude: 11.25)
    fileprivate static let venice = Place(latitude: 45.44, longitude: 12.33), paris = Place(latitude: 48.86, longitude: 2.35)
    fileprivate static let lyon = Place(latitude: 45.76, longitude: 4.84), sea = Place(latitude: 30, longitude: -40)
}

/// Makes a library of photos.
private struct Builder {
    var state = LibraryState()
    private var made = 0

    var memories: Memories {
        Memories(state) { place in
            let towns: [Place: (String, String, String)] = [
                .berlin: ("Berlin", "Germany", "DE"), .munich: ("Munich", "Germany", "DE"), .hamburg: ("Hamburg", "Germany", "DE"),
                .cologne: ("Cologne", "Germany", "DE"), .rome: ("Rome", "Italy", "IT"), .florence: ("Florence", "Italy", "IT"),
                .venice: ("Venice", "Italy", "IT"), .paris: ("Paris", "France", "FR"), .lyon: ("Lyon", "France", "FR"),
            ]
            return towns[place].map { TownName(town: $0.0, country: $0.1, countryCode: $0.2) }
        }
    }

    /// A photo every third day for three years.
    mutating func liveInBerlin() {
        for number in stride(from: Day(year: 2022, month: 1, day: 1).number, to: Day(year: 2025, month: 1, day: 1).number, by: 3) {
            take(1, from: Day(number: number), at: .berlin, hour: 8)
        }
    }

    /// Spreads photos over days, from an hour on.
    @discardableResult
    mutating func take(
        _ count: Int, from day: Day, days: Int = 1, at place: Place?, hour: Int = 10, apart seconds: Double = 90, offset: Int = 0
    ) -> [EntityID] {
        if let place, place != .berlin {
            // Nobody is in two places.
            state.photos.removeAll { $0.place == .berlin && $0.taken.map { (day.number..<day.number + days).contains(Day($0).number) } ?? false }
        }
        let first = made
        made += count
        let ids = (0..<count).map { index in
            let perDay = (count + days - 1) / days
            let start = day.date.addingTimeInterval(Double((hour - 12) * 3600 + index / perDay * 86400 - offset))
            let taken = CaptureDate(date: start.addingTimeInterval(Double(index % perDay) * seconds), offset: offset)
            let id = "photo:\(first + index)"
            state.photos.append(Photo(id: id, name: id, width: 4, height: 3, added: Date(timeIntervalSince1970: 0), taken: taken, place: place))
            return id
        }
        return ids
    }

    mutating func change(_ id: EntityID, _ change: (inout Photo) -> Void) {
        if let index = state.photos.firstIndex(where: { $0.id == id }) { change(&state.photos[index]) }
    }
}
