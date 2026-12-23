import Foundation
import XCTest
@testable import LocalGallery

/// The app-side half of on-device faces: availability, the eligibility rule, a
/// full scan → name → refresh cycle, and the guards around a run.
///
/// The `FaceSession`/FFI half lives in `FaceSessionTests`.
@MainActor
final class FaceServiceTests: XCTestCase {
    /// A temp dir scoped to the running test. Built per test rather than in
    /// `setUp`, which XCTest calls from a nonisolated context.
    private func makeTemp() -> TempDir {
        let temp = TempDir.make()
        addTeardownBlock { temp.teardown() }
        return temp
    }

    private func bundleResource(_ name: String) throws -> URL {
        let bundle = Bundle(for: FaceServiceTests.self)
        return try XCTUnwrap(
            bundle.url(forResource: name, withExtension: nil),
            "\(name)/ is missing from the test bundle — check project.yml"
        )
    }

    /// A service pointed at a temp cache, told a face-capable pack is
    /// installed. `installedPack` is the seam `GalleryStore` wires to
    /// `TaggingService`, so a test can supply either kind of pack without
    /// staging one on disk.
    private func makeService(
        _ temp: TempDir,
        pack: TaggingService.PackStatus?,
        refresh: SidecarRefreshCoalescer? = nil
    ) -> FaceService {
        let service = FaceService(
            cacheDatabaseURL: temp.appending("gallery-cache.sqlite"),
            refresh: refresh ?? SidecarRefreshCoalescer(interval: FaceService.refreshInterval)
        )
        service.installedPack = { pack }
        return service
    }

    private func facePack() throws -> TaggingService.PackStatus {
        TaggingService.PackStatus(
            version: "gallery-ml-facepack-1",
            labelCount: 6,
            hasFaces: true,
            directory: try bundleResource("facepack"),
            source: .bundled
        )
    }

    private func tagOnlyPack() throws -> TaggingService.PackStatus {
        TaggingService.PackStatus(
            version: "gallery-ml-testpack-1",
            labelCount: 6,
            hasFaces: false,
            directory: try bundleResource("testpack"),
            source: .bundled
        )
    }

    /// Copy the three face fixtures into `temp` and return them as photos.
    @discardableResult
    private func stageLibrary(in temp: TempDir) throws -> [PhotoFile] {
        let fixtures = try bundleResource("fixtures")
        return try ["face_dark.png", "face_mid.png", "face_bright.png"].map { name in
            let url = temp.appending(name)
            try FileManager.default.copyItem(
                at: fixtures.appendingPathComponent(name), to: url
            )
            return PhotoFile.fixture(url: url)
        }
    }

    /// Wait for an in-flight run to settle. `startScan` returns as soon as the
    /// core-owned thread is spawned; the finish arrives through `onFinished`.
    ///
    /// The final `refreshClusters()` is not redundant: `finish()` drops the
    /// ONNX session after it re-reads the cluster list, so this loop can
    /// return with `allClusters` already populated but no session. Re-reading
    /// is idempotent and is exactly the call the run itself makes.
    private func waitForRun(_ service: FaceService) async throws {
        var waited = 0
        while service.isRunning && waited < 6_000 {
            waited += 1
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(service.isRunning, "the run never finished")
        await service.refreshTask?.value
        await service.refreshClusters()
    }

    // MARK: - Availability

    /// A tagging-only pack is a valid pack. Faces are simply not offered — the
    /// app must not report it as a broken install.
    func testATagOnlyPackLeavesFacesUnavailableWithoutAnError() async throws {
        let temp = makeTemp()
        let service = makeService(temp, pack: try tagOnlyPack())
        XCTAssertFalse(service.isAvailable)

        await service.startScan()
        XCTAssertEqual(service.lastError, .noFaceModels)
        XCTAssertFalse(service.isRunning)

        // And with no pack at all.
        let none = makeService(temp, pack: nil)
        XCTAssertFalse(none.isAvailable)
        await none.refreshClusters()
        XCTAssertTrue(none.allClusters.isEmpty)
    }

    func testAFaceCapablePackMakesFacesAvailable() throws {
        let temp = makeTemp()
        XCTAssertTrue(makeService(temp, pack: try facePack()).isAvailable)
    }

    // MARK: - Eligibility

    /// Faces run over exactly the photos tagging runs over — same bytes, same
    /// decoder, same sidecar. This is the test that fails the day one of them
    /// drifts.
    func testEligibilityMatchesTagging() throws {
        let temp = makeTemp()
        let photo = PhotoFile.fixture(url: temp.appending("a.jpg"))
        let video = PhotoFile.fixture(url: temp.appending("clip.mov"), isVideo: true)
        var placeholder = PhotoFile.fixture(url: temp.appending("cloud.jpg"))
        placeholder.locality = .remote(downloaded: false)
        var downloaded = placeholder
        downloaded.locality = .remote(downloaded: true)

        for candidate in [photo, video, placeholder, downloaded] {
            XCTAssertEqual(
                FaceService.isEligible(candidate),
                TaggingService.isEligible(candidate),
                "faces and tagging disagree about \(candidate.url.lastPathComponent)"
            )
        }
        XCTAssertTrue(FaceService.isEligible(photo))
        XCTAssertFalse(FaceService.isEligible(video))
        XCTAssertFalse(FaceService.isEligible(placeholder))
        XCTAssertTrue(FaceService.isEligible(downloaded))
    }

    /// A library of nothing eligible is not a failure — it is a run with
    /// nothing to do, and the summary has to say so rather than leaving the
    /// last one on screen.
    func testALibraryWithNothingEligibleFinishesWithAnEmptySummary() async throws {
        let temp = makeTemp()
        let service = makeService(temp, pack: try facePack())
        service.eligiblePhotos = { [PhotoFile.fixture(url: temp.appending("clip.mov"), isVideo: true)] }

        await service.startScan()
        XCTAssertEqual(service.lastSummary, FaceService.Summary())
        XCTAssertFalse(service.isRunning)
        XCTAssertNil(service.lastError)
    }

    /// Clusters already in the cache must reach the UI even when a scan has
    /// nothing new to enqueue. Settings "Scan Photos" reporting "Nothing to
    /// do" used to return before `refreshClusters()`, so Review New People
    /// stayed empty until a later run that actually started.
    func testANoOpScanStillPublishesExistingClusters() async throws {
        let temp = makeTemp()
        let photos = try stageLibrary(in: temp)
        let pack = try facePack()
        let service = makeService(temp, pack: pack)
        service.eligiblePhotos = { photos }
        service.libraryRoot = { temp.url }

        await service.startScan()
        try await waitForRun(service)
        XCTAssertFalse(service.allClusters.isEmpty, "the fixtures produced no clusters")

        // What a cancelled Collections `.task` leaves behind: sqlite is full,
        // the published list is empty.
        service.installedPack = { nil }
        await service.refreshClusters()
        XCTAssertTrue(service.allClusters.isEmpty)

        service.installedPack = { pack }
        service.eligiblePhotos = {
            [PhotoFile.fixture(url: temp.appending("clip.mov"), isVideo: true)]
        }
        await service.startScan()
        XCTAssertEqual(service.lastSummary, FaceService.Summary())
        XCTAssertFalse(
            service.allClusters.isEmpty,
            "a no-op scan left existing groups unpublished"
        )
    }

    // MARK: - A full cycle

    /// Scan → clusters appear → name one → the sidecar refresh fires.
    ///
    /// The refresh is the load-bearing half on this side: naming writes `.xmp`
    /// files the last scan never saw, so without it `PeopleStore` would never
    /// learn about the person.
    func testScanningThenNamingPublishesTheClusterAndTriggersARefresh() async throws {
        let temp = makeTemp()
        let photos = try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())
        service.eligiblePhotos = { photos }
        service.libraryRoot = { temp.url }

        var refreshes = 0
        service.onSidecarsWritten = { refreshes += 1 }

        await service.startScan()
        try await waitForRun(service)

        let summary = try XCTUnwrap(service.lastSummary)
        XCTAssertNil(summary.failure)
        XCTAssertEqual(summary.processed, photos.count)
        XCTAssertGreaterThan(summary.facesFound, 0)
        XCTAssertFalse(service.allClusters.isEmpty, "the run produced no clusters")
        // The run stamps every photo it scanned and names nobody.
        XCTAssertEqual(summary.sidecarsWritten, photos.count)
        for photo in photos {
            let stamp = parseXmpBytes(
                bytes: try Data(contentsOf: photo.url.appendingPathExtension("xmp"))
            )
            XCTAssertTrue(stamp.rawTags.isEmpty, "a scan tagged \(photo.filename): \(stamp.rawTags)")
        }
        let refreshesAfterScan = refreshes
        XCTAssertGreaterThan(refreshesAfterScan, 0, "the end-of-run refresh did not fire")

        let cluster = try XCTUnwrap(
            service.allClusters.filter { $0.state == .unlabeled }.max { $0.size < $1.size }
        )
        XCTAssertFalse(cluster.exemplars.isEmpty)
        // The exemplar is a `FaceRegion` the existing cover-crop renderer takes
        // unchanged — that equivalence is the reason no new crop path exists.
        let exemplar = try XCTUnwrap(cluster.exemplars.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exemplar.url.path))
        XCTAssertTrue((0...1).contains(exemplar.region.centerX))
        XCTAssertNil(exemplar.region.name, "an unlabeled face has no person")

        // Every face of the cluster, for the detail screen.
        let faces = await service.faces(inCluster: cluster.id)
        XCTAssertEqual(faces.count, cluster.size)

        let named = await service.name(cluster: cluster.id, as: "Ada Lovelace")
        XCTAssertTrue(named)
        XCTAssertNil(service.lastError)
        XCTAssertGreaterThan(refreshes, refreshesAfterScan, "naming did not trigger a refresh")

        // The cluster list was re-read, so the review queue drops it.
        let after = try XCTUnwrap(service.allClusters.first { $0.id == cluster.id })
        XCTAssertEqual(after.state, .named)
        XCTAssertEqual(after.name, "Ada Lovelace")
        XCTAssertFalse(service.reviewableClusters.contains { $0.id == cluster.id })
        XCTAssertTrue(service.namedClusters.contains { $0.id == cluster.id })

        // And a sidecar the app's own reader understands is on disk.
        let sidecar = exemplar.url.appendingPathExtension("xmp")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sidecar.path))
        let xmp = parseXmpBytes(bytes: try Data(contentsOf: sidecar))
        XCTAssertTrue(xmp.rawTags.contains("People/Ada Lovelace"), "\(xmp.rawTags)")
        XCTAssertFalse(xmp.faceRegions.isEmpty)
    }

    /// Review offers every unlabeled cluster, including a single face.
    func testOnlyClustersOverTheThresholdAreOfferedForReview() async throws {
        let temp = makeTemp()
        let photos = try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())
        service.eligiblePhotos = { photos }
        await service.startScan()
        try await waitForRun(service)

        XCTAssertFalse(service.allClusters.isEmpty)
        for cluster in service.reviewableClusters {
            XCTAssertEqual(cluster.state, .unlabeled)
            XCTAssertGreaterThanOrEqual(cluster.size, FaceService.reviewMinimumFaces)
        }
        // Biggest first, so the most useful card is at the top.
        XCTAssertEqual(
            service.reviewableClusters.map(\.size),
            service.reviewableClusters.map(\.size).sorted(by: >)
        )
        // Nothing under the bar leaks in.
        let small = service.allClusters.filter {
            $0.state == .unlabeled && $0.size < FaceService.reviewMinimumFaces
        }
        for cluster in small {
            XCTAssertFalse(service.reviewableClusters.contains { $0.id == cluster.id })
        }
    }

    /// Naming is refused while a scan runs — the core will not re-derive a
    /// sidecar from a cluster table a run is mutating. The service has to
    /// report that rather than let a button silently do nothing.
    func testNamingIsRefusedWhileAScanIsRunning() async throws {
        let temp = makeTemp()
        let photos = try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())
        service.eligiblePhotos = { photos }

        // First run, so there is a cluster to aim at.
        await service.startScan()
        try await waitForRun(service)
        let cluster = try XCTUnwrap(service.allClusters.first)

        // Drive the guard directly: `isRunning` is what gates it, and staging a
        // second real run just to be inside it would be a timing race.
        let run = Task { await service.startScan() }
        var spins = 0
        while !service.isRunning && spins < 100_000 {
            spins += 1
            await Task.yield()
        }
        XCTAssertTrue(service.isRunning, "startScan never reached its opening phase")

        let named = await service.name(cluster: cluster.id, as: "Ada")
        XCTAssertFalse(named)
        XCTAssertEqual(service.lastError, .alreadyRunning)

        service.cancel()
        await run.value
        try await waitForRun(service)
    }

    /// Cancel pressed while the session is opening has no run to reach — the
    /// request has to be honoured by *not starting*.
    func testCancellingWhileTheSessionOpensNeverStartsTheRun() async throws {
        let temp = makeTemp()
        let photos = try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())
        service.eligiblePhotos = { photos }

        let run = Task { await service.startScan() }
        var spins = 0
        while !service.isRunning && spins < 100_000 {
            spins += 1
            await Task.yield()
        }
        XCTAssertTrue(service.isRunning, "startScan never reached its opening phase")

        service.cancel()
        await run.value

        XCTAssertFalse(service.isRunning, "cancelling left the service stuck in the running state")
        XCTAssertNil(service.progress)
        XCTAssertEqual(service.lastSummary?.cancelled, true)
        XCTAssertEqual(service.lastSummary?.processed, 0)

        // And the service is not wedged: a fresh start runs normally.
        await service.startScan()
        try await waitForRun(service)
        XCTAssertEqual(service.lastSummary?.cancelled, false)
        XCTAssertEqual(service.lastSummary?.processed, photos.count)
    }

    // MARK: - Availability on a cold launch

    /// `installedPack` reads `TaggingService.pack`, which is nil until somebody
    /// calls `refreshAvailability()` — and until this fix the only caller was
    /// Settings' `.task`. A user who never opened Settings had no faces UI at
    /// all, because the People screen asked and was told "no pack".
    func testRefreshingClustersAsksForThePackToBeCheckedFirst() async throws {
        let temp = makeTemp()
        var pack: TaggingService.PackStatus?
        let service = FaceService(
            cacheDatabaseURL: temp.appending("gallery-cache.sqlite"),
            refresh: SidecarRefreshCoalescer(interval: FaceService.refreshInterval)
        )
        service.installedPack = { pack }

        var checks = 0
        let facePack = try facePack()
        service.ensurePackChecked = {
            checks += 1
            // What `TaggingService.refreshAvailability()` does: find the pack.
            pack = facePack
        }

        XCTAssertFalse(service.isAvailable, "nothing has looked for a pack yet")
        await service.refreshClusters()
        XCTAssertEqual(checks, 1, "refreshClusters never asked")
        XCTAssertTrue(service.isAvailable, "the pack was found but faces stayed hidden")
    }

    // MARK: - Merge and split

    /// Split then merge back, through the service: the faces come home, the
    /// absorbed group is gone from the published list, and both halves went
    /// through the ordinary refresh so the review screen is looking at the
    /// result rather than at what it remembered.
    func testSplittingThenMergingBackRestoresTheGroup() async throws {
        let temp = makeTemp()
        let photos = try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())
        service.eligiblePhotos = { photos }
        service.libraryRoot = { temp.url }

        await service.startScan()
        try await waitForRun(service)
        let cluster = try XCTUnwrap(
            service.allClusters.filter { $0.state == .unlabeled }.max { $0.size < $1.size }
        )
        let faces = await service.faces(inCluster: cluster.id)
        XCTAssertGreaterThan(faces.count, 1, "the fixtures produced nothing to split")
        // Every face carries the core's key, which is what a split acts on.
        XCTAssertEqual(Set(faces.map(\.key)).count, faces.count, "face keys are not unique")

        let moving = [faces[0].key]
        let didSplit = await service.split(cluster: cluster.id, faces: moving)
        XCTAssertTrue(didSplit)

        let source = try XCTUnwrap(service.allClusters.first { $0.id == cluster.id })
        XCTAssertEqual(source.size, cluster.size - 1)
        let fresh = try XCTUnwrap(
            service.allClusters.first { $0.id != cluster.id && $0.size == 1 && $0.state == .unlabeled }
        )

        var rescans = 0
        service.onSidecarsWritten = { rescans += 1 }

        let didMerge = await service.merge(into: cluster.id, from: fresh.id)
        XCTAssertTrue(didMerge)
        XCTAssertNil(service.allClusters.first { $0.id == fresh.id }, "the absorbed group survived")
        XCTAssertEqual(service.allClusters.first { $0.id == cluster.id }?.size, cluster.size)
        XCTAssertNil(service.lastError)
        XCTAssertEqual(rescans, 0, "an unnamed merge walked the library")
    }

    /// Three unlabeled groups in one call: the pairwise loop this replaces
    /// would have refreshed and rescanned after every absorbed id.
    func testMergingSeveralUnnamedGroupsIsOnePassAndDoesNotRescan() async throws {
        let temp = makeTemp()
        let photos = try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())
        service.eligiblePhotos = { photos }
        service.libraryRoot = { temp.url }

        await service.startScan()
        try await waitForRun(service)
        let cluster = try XCTUnwrap(
            service.allClusters.filter { $0.state == .unlabeled }.max { $0.size < $1.size }
        )
        let faces = await service.faces(inCluster: cluster.id)
        XCTAssertGreaterThanOrEqual(faces.count, 3, "need two faces to split off")

        let didSplitFirst = await service.split(cluster: cluster.id, faces: [faces[0].key])
        XCTAssertTrue(didSplitFirst)
        let didSplitSecond = await service.split(cluster: cluster.id, faces: [faces[1].key])
        XCTAssertTrue(didSplitSecond)
        let absorbed = service.allClusters
            .filter { $0.id != cluster.id && $0.state == .unlabeled && $0.size == 1 }
            .map(\.id)
        XCTAssertEqual(absorbed.count, 2, "\(service.allClusters.map { ($0.id, $0.size) })")

        var rescans = 0
        service.onSidecarsWritten = { rescans += 1 }
        let didMerge = await service.merge(into: cluster.id, absorbing: absorbed)
        XCTAssertTrue(didMerge)
        XCTAssertEqual(service.allClusters.first { $0.id == cluster.id }?.size, cluster.size)
        XCTAssertTrue(
            absorbed.allSatisfy { id in service.allClusters.contains { $0.id == id } == false },
            "an absorbed group survived"
        )
        XCTAssertEqual(rescans, 0, "an unnamed n-way merge walked the library")
        XCTAssertNil(service.lastError)
    }

    /// Merging into a named person still owes one library walk — the absorbed
    /// photos just gained the tag — but only one, not one per absorbed group.
    func testMergingIntoANamedPersonRescansOnce() async throws {
        let temp = makeTemp()
        let photos = try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())
        service.eligiblePhotos = { photos }
        service.libraryRoot = { temp.url }

        await service.startScan()
        try await waitForRun(service)
        let cluster = try XCTUnwrap(
            service.allClusters.filter { $0.state == .unlabeled }.max { $0.size < $1.size }
        )
        let faces = await service.faces(inCluster: cluster.id)
        XCTAssertGreaterThanOrEqual(faces.count, 3)
        let didSplitFirst = await service.split(cluster: cluster.id, faces: [faces[0].key])
        XCTAssertTrue(didSplitFirst)
        let didSplitSecond = await service.split(cluster: cluster.id, faces: [faces[1].key])
        XCTAssertTrue(didSplitSecond)
        let didName = await service.name(cluster: cluster.id, as: "Ada")
        XCTAssertTrue(didName)

        let absorbed = service.allClusters
            .filter { $0.id != cluster.id && $0.state == .unlabeled && $0.size == 1 }
            .map(\.id)
        XCTAssertEqual(absorbed.count, 2)

        var rescans = 0
        service.onSidecarsWritten = { rescans += 1 }
        let didMerge = await service.merge(into: cluster.id, absorbing: absorbed)
        XCTAssertTrue(didMerge)
        XCTAssertEqual(rescans, 1, "named n-way merge should rescan once, not per group")
        XCTAssertEqual(service.allClusters.first { $0.id == cluster.id }?.name, "Ada")
        XCTAssertNil(service.lastError)
    }

    /// Splitting everything, or nothing, leaves the partition where it was —
    /// the core refuses both, and the service has to report that rather than
    /// claim success.
    func testASplitThatWouldChangeNothingIsReportedAsAFailure() async throws {
        let temp = makeTemp()
        let photos = try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())
        service.eligiblePhotos = { photos }

        await service.startScan()
        try await waitForRun(service)
        let cluster = try XCTUnwrap(
            service.allClusters.filter { $0.state == .unlabeled }.max { $0.size < $1.size }
        )
        let faces = await service.faces(inCluster: cluster.id)

        let emptySplit = await service.split(cluster: cluster.id, faces: [])
        XCTAssertFalse(emptySplit)
        XCTAssertEqual(service.lastError, .staleSelection)
        let wholeSplit = await service.split(cluster: cluster.id, faces: faces.map(\.key))
        XCTAssertFalse(wholeSplit)
        XCTAssertEqual(service.lastError, .staleSelection)
        XCTAssertEqual(service.allClusters.first { $0.id == cluster.id }?.size, cluster.size)
    }

    /// Every write the review screen offers is refused mid-run, for the same
    /// reason naming is: the core will not re-derive a sidecar from a cluster
    /// table a run is mutating, and a button that silently does nothing is
    /// worse than a disabled one.
    func testEveryClusterEditIsRefusedWhileAScanIsRunning() async throws {
        let temp = makeTemp()
        let photos = try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())
        service.eligiblePhotos = { photos }

        await service.startScan()
        try await waitForRun(service)
        let cluster = try XCTUnwrap(service.allClusters.first)
        let before = service.allClusters

        let run = Task { await service.startScan() }
        var spins = 0
        while !service.isRunning && spins < 100_000 {
            spins += 1
            await Task.yield()
        }
        XCTAssertTrue(service.isRunning, "startScan never reached its opening phase")

        let merged = await service.merge(into: cluster.id, from: cluster.id + 1)
        XCTAssertFalse(merged)
        XCTAssertEqual(service.lastError, .alreadyRunning)
        let didSplit = await service.split(cluster: cluster.id, faces: ["deadbeef:0"])
        XCTAssertFalse(didSplit)
        XCTAssertEqual(service.lastError, .alreadyRunning)
        let renamed = await service.rename(person: "Ada", to: "Grace")
        XCTAssertFalse(renamed)
        XCTAssertEqual(service.lastError, .alreadyRunning)
        await service.dismissProposal(FaceService.Proposal(a: 1, b: 2, similarity: 0.9))
        XCTAssertEqual(service.lastError, .alreadyRunning)
        XCTAssertEqual(service.allClusters, before, "a refused edit changed the published list")

        service.cancel()
        await run.value
        try await waitForRun(service)
    }

    /// The rename hook exists so the app's per-person state moves *between* the
    /// core's success and the rescan. Both halves matter: it must not fire on a
    /// refusal, and it must fire before the refresh the rename schedules.
    func testARenameNotifiesTheAppBeforeItRescans() async throws {
        let temp = makeTemp()
        let photos = try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())
        service.eligiblePhotos = { photos }
        service.libraryRoot = { temp.url }

        var events: [String] = []
        service.onPersonRenamed = { old, new in events.append("renamed:\(old)->\(new)") }
        service.onSidecarsWritten = { events.append("rescan") }

        await service.startScan()
        try await waitForRun(service)
        events.removeAll()
        let cluster = try XCTUnwrap(
            service.allClusters.filter { $0.state == .unlabeled }.max { $0.size < $1.size }
        )
        let named = await service.name(cluster: cluster.id, as: "Ada")
        XCTAssertTrue(named)
        events.removeAll()

        let renamed = await service.rename(person: "Ada", to: "Grace")
        XCTAssertTrue(renamed)
        XCTAssertEqual(events.first, "renamed:Ada->Grace", "\(events)")
        XCTAssertTrue(events.contains("rescan"), "\(events)")
        XCTAssertEqual(service.allClusters.first { $0.id == cluster.id }?.name, "Grace")

        // A refused rename must not move the app's state: the sidecars still
        // say the old name.
        events.removeAll()
        service.otherEngineIsRunning = { true }
        let refused = await service.rename(person: "Grace", to: "Ada")
        XCTAssertFalse(refused)
        XCTAssertTrue(events.isEmpty, "\(events)")
    }

    // MARK: - Cross-engine exclusion

    /// The core refuses a naming during a *face* run, but it cannot see the
    /// tagging run — that belongs to a different session over the same cache
    /// file and the same sidecars. This is the app-side half.
    func testNamingIsRefusedWhileTheTaggingEngineIsRunning() async throws {
        let temp = makeTemp()
        let service = makeService(temp, pack: try facePack())
        service.otherEngineIsRunning = { true }

        XCTAssertTrue(service.isCoreBusy)
        let named = await service.name(cluster: 1, as: "Ada")
        XCTAssertFalse(named)
        XCTAssertEqual(service.lastError, .alreadyRunning)

        service.otherEngineIsRunning = { false }
        XCTAssertFalse(service.isCoreBusy)
    }

    // MARK: - Sessions

    /// Two callers reaching `openSession` at once used to build two sessions:
    /// two ONNX loads, two SQLite connections, and — the part that breaks — two
    /// run locks, so `cancel()` reached whichever one `self.session` ended up
    /// holding rather than the one owning the run.
    func testConcurrentCallersShareOneSession() async throws {
        let temp = makeTemp()
        try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())

        // Two callers that both need a session and neither of which has one —
        // the People screen's `.task` and Settings' faces block, in the real
        // app. `async let` gives them separate child tasks, so the second
        // reaches `openSession` while the first is suspended inside it.
        async let first: Void = service.refreshClusters()
        async let second: Void = service.refreshClusters()
        _ = await (first, second)

        XCTAssertEqual(service.sessionsOpened, 1, "the open was not shared")
        XCTAssertNil(service.lastError)
    }

    /// A pack import replaces the models the open session holds, so the session
    /// has to be dropped and the next call has to open a fresh one.
    func testInvalidatingTheSessionReopensOnTheNextCall() async throws {
        let temp = makeTemp()
        try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())

        await service.refreshClusters()
        XCTAssertEqual(service.sessionsOpened, 1)
        await service.refreshClusters()
        XCTAssertEqual(service.sessionsOpened, 1, "the session was not reused")

        await service.invalidateSession()
        XCTAssertTrue(service.allClusters.isEmpty, "stale clusters survived the invalidation")

        await service.refreshClusters()
        XCTAssertEqual(service.sessionsOpened, 2, "the session was not reopened")
        XCTAssertNil(service.lastError)
    }

    /// A different pack directory is a different set of models: reusing the
    /// open session would keep detecting under the version the user replaced.
    func testAPackChangeReopensTheSession() async throws {
        let temp = makeTemp()
        try stageLibrary(in: temp)
        var directory = try facePack().directory
        let service = FaceService(
            cacheDatabaseURL: temp.appending("gallery-cache.sqlite"),
            refresh: SidecarRefreshCoalescer(interval: FaceService.refreshInterval)
        )
        service.installedPack = {
            TaggingService.PackStatus(
                version: "gallery-ml-facepack-1",
                labelCount: 6,
                hasFaces: true,
                directory: directory,
                source: .bundled
            )
        }

        await service.refreshClusters()
        XCTAssertEqual(service.sessionsOpened, 1)

        // The same pack, copied somewhere else: a new directory is all the
        // service can see, and all it needs to see.
        let moved = temp.appending("facepack-2", isDirectory: true)
        try FileManager.default.copyItem(at: directory, to: moved)
        directory = moved

        await service.refreshClusters()
        XCTAssertEqual(service.sessionsOpened, 2, "the session kept the old pack's models")
        XCTAssertNil(service.lastError)
    }

    // MARK: - Partial failures

    /// The core reports a failed sidecar write in a *count*, not by throwing.
    /// Clearing `lastError` unconditionally swallowed that whole: the review
    /// screen showed nothing and stayed open with no explanation.
    func testAPartlyFailedNamingSurfacesAnError() async throws {
        let temp = makeTemp()
        let photos = try stageLibrary(in: temp)
        let service = makeService(temp, pack: try facePack())
        service.eligiblePhotos = { photos }
        service.libraryRoot = { temp.url }

        await service.startScan()
        try await waitForRun(service)
        let cluster = try XCTUnwrap(
            service.allClusters.filter { $0.state == .unlabeled }.max { $0.size < $1.size }
        )

        // Every sidecar this cluster would write is blocked by a directory
        // standing where the file has to go. The scan left a stamp there, so
        // that file goes first.
        let faces = await service.faces(inCluster: cluster.id)
        XCTAssertFalse(faces.isEmpty)
        for url in Set(faces.map(\.url)) {
            let sidecar = url.appendingPathExtension("xmp")
            try FileManager.default.removeItem(at: sidecar)
            try FileManager.default.createDirectory(
                at: sidecar, withIntermediateDirectories: true
            )
        }

        let ok = await service.name(cluster: cluster.id, as: "Ada")
        XCTAssertFalse(ok, "a naming that wrote nothing reported success")
        guard case .sidecarWritesFailed(let count)? = service.lastError else {
            return XCTFail("expected sidecarWritesFailed, got \(String(describing: service.lastError))")
        }
        XCTAssertGreaterThan(count, 0)
        XCTAssertFalse(service.lastError?.message.isEmpty ?? true)
    }

    // MARK: - Ordering

    /// Equal-sized clusters must not swap places between two reads of the same
    /// list — `sorted(by:)` is not stable, so size alone shuffles the screen.
    func testEqualSizedClustersAreOrderedByIdNotByLuck() {
        let a = FaceService.Cluster(id: 7, size: 4, state: .named, name: "Ada", exemplars: [])
        let b = FaceService.Cluster(id: 3, size: 4, state: .named, name: "Bob", exemplars: [])
        let c = FaceService.Cluster(id: 9, size: 9, state: .named, name: "Cy", exemplars: [])

        for input in [[a, b, c], [c, b, a], [b, c, a]] {
            XCTAssertEqual(
                input.sorted(by: FaceService.biggestFirst).map(\.id),
                [9, 3, 7],
                "\(input.map(\.id))"
            )
        }
    }

    // MARK: - Refresh coalescing

    /// The coalescer is shared with tagging; this pins that faces actually use
    /// it rather than refreshing per batch.
    func testAScannedBatchJournalsWithoutRefreshing() {
        let temp = makeTemp()
        let service = makeService(temp, pack: nil)
        var recorded: [String] = []
        var refreshes = 0
        service.onPhotosRecorded = { recorded.append(contentsOf: $0) }
        service.onSidecarsWritten = { refreshes += 1 }

        service.notePhotosScanned(["/lib/a.jpg", "/lib/b.jpg"])
        XCTAssertEqual(recorded, ["/lib/a.jpg", "/lib/b.jpg"])
        XCTAssertEqual(refreshes, 0, "a scan batch is not a disk write")
    }

    func testASuppressedBatchDoesNotPushTheRefreshWindowOut() async {
        let temp = makeTemp()
        let service = makeService(temp, pack: nil)
        var refreshes = 0
        service.onSidecarsWritten = { refreshes += 1 }

        service.noteSidecarsWritten(8)
        await service.refreshTask?.value
        XCTAssertEqual(refreshes, 1)

        service.noteSidecarsWritten(8)
        await service.refreshTask?.value
        XCTAssertEqual(refreshes, 1, "a batch inside the interval should coalesce away")
    }
}
