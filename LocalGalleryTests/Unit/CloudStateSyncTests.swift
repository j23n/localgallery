import Foundation
import XCTest
@testable import LocalGallery

/// In-memory stand-in for `NSUbiquitousKeyValueStore`. Values are stored as
/// the property-list objects the real store would hand back.
private final class FakeCloudStore: CloudKeyValueStore {
    var values: [String: Any] = [:]
    private(set) var writes: [String] = []

    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) {
        values[key] = value
        writes.append(key)
    }
    func removeObject(forKey key: String) { values[key] = nil }
    func synchronize() -> Bool { true }
}

/// People and memories decisions crossing devices through iCloud's
/// key-value store: what is pushed, what a peer's value does locally, the
/// first-sync merge, and cover photos travelling as library-relative paths.
@MainActor
final class CloudStateSyncTests: XCTestCase {
    private var defaults: UserDefaults!
    private var tmp: TempDir!
    private var cloud: FakeCloudStore!
    private var people: PeopleStore!
    private var memories: MemoryCoordinator!

    private let now = Date(timeIntervalSince1970: 1_718_107_200) // 2024-06-11 12:00 UTC

    override func setUp() async throws {
        try await super.setUp()
        defaults = TestUserDefaults.make()
        tmp = TempDir.make()
        cloud = FakeCloudStore()
        makeStores()
    }

    override func tearDown() async throws {
        TestUserDefaults.cleanup(defaults)
        tmp.teardown()
        defaults = nil
        tmp = nil
        cloud = nil
        people = nil
        memories = nil
        try await super.tearDown()
    }

    private func makeStores() {
        let clock = FixedClock(date: now)
        let index = CoreLibraryIndex()
        people = PeopleStore(defaults: defaults, clock: clock, index: index)
        memories = MemoryCoordinator(
            defaults: defaults,
            clock: clock,
            cache: JSONDiskCache(url: tmp.appending("memories.json"), version: 1, label: "test memories"),
            index: index,
            people: people
        )
    }

    private func makeSync() -> CloudStateSync {
        CloudStateSync(cloud: cloud, defaults: defaults, people: people, memories: memories)
    }

    // MARK: Local → cloud

    func testLocalChangesArePushed() {
        let sync = makeSync()
        sync.start()

        people.hidePerson("People/Anna")
        people.toggleFeaturePerson("People/Bob")
        people.markAsMe("People/Cy")
        memories.hide("trip-123")
        memories.birthdaysEnabled = false

        XCTAssertEqual(cloud.values["v1.hiddenPeople"] as? [String], ["People/Anna"])
        XCTAssertEqual(cloud.values["v1.featuredPeople"] as? [String], ["People/Bob"])
        XCTAssertEqual(cloud.values["v1.mePersonPath"] as? String, "People/Cy")
        XCTAssertEqual(cloud.values["v1.hiddenMemories"] as? [String], ["trip-123"])
        XCTAssertEqual(cloud.values["v1.birthdaysEnabled"] as? Bool, false)
        withExtendedLifetime(sync) {}
    }

    // MARK: Cloud → local

    func testAPeersChangeIsAppliedWithoutEchoingBack() {
        let sync = makeSync()
        sync.start()
        let writesBefore = cloud.writes.count

        cloud.values["v1.hiddenPeople"] = ["People/Dana"]
        cloud.values["v1.mePersonPath"] = "People/Eve"
        cloud.values["v1.hiddenMemories"] = ["onThisDay-2024-06-11"]
        sync.handleExternalChange(cloudKeys: ["v1.hiddenPeople", "v1.mePersonPath", "v1.hiddenMemories"])

        XCTAssertEqual(people.hiddenPeople, ["People/Dana"])
        XCTAssertEqual(people.mePersonPath, "People/Eve")
        XCTAssertEqual(memories.hiddenMemories, ["onThisDay-2024-06-11"])
        XCTAssertEqual(cloud.writes.count, writesBefore, "a pulled value must not be pushed straight back")
    }

    func testAfterTheFirstSyncTheCloudWins() {
        defaults.set(true, forKey: CloudStateSync.mergedOnceDefaultsKey)
        people.hidePerson("People/Stale")
        cloud.values["v1.hiddenPeople"] = ["People/Current"]

        let sync = makeSync()
        sync.start()

        XCTAssertEqual(people.hiddenPeople, ["People/Current"], "an unhide on another device must stick")
    }

    func testTheFirstSyncMergesInsteadOfOverwriting() {
        people.hidePerson("People/Local")
        people.toggleFeaturePerson("People/LocalPin")
        memories.hide("local-memory")
        cloud.values["v1.hiddenPeople"] = ["People/Remote"]
        cloud.values["v1.featuredPeople"] = ["People/RemotePin"]
        cloud.values["v1.hiddenMemories"] = ["remote-memory"]

        let sync = makeSync()
        sync.start()

        XCTAssertEqual(people.hiddenPeople, ["People/Local", "People/Remote"])
        XCTAssertEqual(people.featuredPeople, ["People/RemotePin", "People/LocalPin"])
        XCTAssertEqual(memories.hiddenMemories, ["local-memory", "remote-memory"])
        XCTAssertEqual(cloud.values["v1.hiddenPeople"] as? [String], ["People/Local", "People/Remote"])
        XCTAssertTrue(defaults.bool(forKey: CloudStateSync.mergedOnceDefaultsKey))
    }

    func testSeenDatesMergeToTheLaterDate() {
        let older = now.addingTimeInterval(-86_400 * 10)
        let newer = now.addingTimeInterval(-86_400)
        memories.markSeen("a") // `now`
        memories.seenMemoryIDs["b"] = older
        let sync = makeSync()
        sync.start()

        cloud.values["v1.seenMemories"] = ["a": older, "b": newer, "c": newer]
        sync.handleExternalChange(cloudKeys: ["v1.seenMemories"])

        XCTAssertEqual(memories.seenMemoryIDs, ["a": now, "b": newer, "c": newer])
        XCTAssertEqual(cloud.values["v1.seenMemories"] as? [String: Date], ["a": now, "b": newer, "c": newer],
                       "this device's later date goes back up")
    }

    // MARK: Cover photos

    func testCoverPhotosCrossAsLibraryRelativePaths() {
        let localID = UUID()
        let peerID = UUID()
        let sync = makeSync()
        sync.relativePath = { $0 == localID ? "2024/a.jpg" : nil }
        sync.photoID = { $0 == "2023/b.jpg" ? peerID : UUID() }
        sync.start()

        people.setFeaturedPhoto(personPath: "People/Anna", photoID: localID)
        XCTAssertEqual(cloud.values["v1.featuredPhotos"] as? [String: String], ["People/Anna": "2024/a.jpg"])

        cloud.values["v1.featuredPhotos"] = ["People/Anna": "2024/a.jpg", "People/Bob": "2023/b.jpg"]
        sync.photoID = { rel in rel == "2023/b.jpg" ? peerID : (rel == "2024/a.jpg" ? localID : nil) }
        sync.handleExternalChange(cloudKeys: ["v1.featuredPhotos"])

        XCTAssertEqual(people.featuredPhotoByPerson, ["People/Anna": localID, "People/Bob": peerID])
    }

    func testCoverPhotosWaitForTheLibraryRoot() {
        let peerID = UUID()
        var rootKnown = false
        cloud.values["v1.featuredPhotos"] = ["People/Bob": "2023/b.jpg"]
        let sync = makeSync()
        sync.photoID = { _ in rootKnown ? peerID : nil }
        sync.start()

        XCTAssertTrue(people.featuredPhotoByPerson.isEmpty)
        XCTAssertEqual(cloud.values["v1.featuredPhotos"] as? [String: String], ["People/Bob": "2023/b.jpg"],
                       "an unresolved pull must not push the cloud's covers away")

        rootKnown = true
        sync.libraryDidChange()
        XCTAssertEqual(people.featuredPhotoByPerson, ["People/Bob": peerID])
    }
}
