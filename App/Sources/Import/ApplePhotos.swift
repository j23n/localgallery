import CoreLocation
import Foundation
import GalleryModel
import Photos
import UniformTypeIdentifiers

/// The Photos library of this device, through Apple's public API.
///
/// Keywords, captions, ratings and file sizes are there since macOS 27 and
/// iOS 27. Titles and people aren't.
struct ApplePhotos: OutsideLibrary {
    /// How long nothing may come of a file before it counts as failed.
    private static let patience = Duration.seconds(180)

    @concurrent func contents(
        report: @escaping @Sendable (_ done: Int, _ total: Int) -> Void
    ) async throws -> OutsideContents {
        switch await askForAccess() {
        case .all: break
        case .limited:
            throw LibraryError.failed(
                "LocalGallery may see only some of your photos. Allow all of them in \(Self.settings).")
        default: throw LibraryError.failed("LocalGallery may not read your photos. Allow it in \(Self.settings).")
        }
        let assets = PHAsset.fetchAssets(with: Self.options(prefetch: true))
        var photos: [OutsidePhoto] = []
        photos.reserveCapacity(assets.count)
        for index in 0..<assets.count {
            if index.isMultiple(of: 200) {
                try Task.checkCancellation()
                report(index, assets.count)
            }
            autoreleasepool { if let photo = Self.photo(assets.object(at: index)) { photos.append(photo) } }
        }
        report(assets.count, assets.count)
        photos.sort { ($0.taken ?? .distantPast, $0.id) > ($1.taken ?? .distantPast, $1.id) }
        return OutsideContents(photos: photos, albums: try Self.albums(), otherAlbums: Self.otherAlbums())
    }

    private static var settings: String {
        #if os(macOS)
            "System Settings > Privacy & Security > Photos"
        #else
            "Settings > Privacy & Security > Photos"
        #endif
    }

    /// - Parameter prefetch: also reads keywords and captions, all at once.
    private static func options(prefetch: Bool = false) -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        options.includeAllBurstAssets = true
        options.includeAssetSourceTypes = .typeUserLibrary
        #if compiler(>=6.4)
            if #available(macOS 27, iOS 27, *) { options.prefetchAssetExtendedMetadata = prefetch }
        #endif
        return options
    }

    // MARK: Photos

    /// Nil for one without a picture or a video.
    private static func photo(_ asset: PHAsset) -> OutsidePhoto? {
        guard asset.mediaType == .image || asset.mediaType == .video else { return nil }
        let files = files(of: asset).map(\.file)
        let details = Details(asset)
        let name = files.first { $0.part == .original }?.name ?? details.name ?? "Untitled"
        let place = asset.location.map(\.coordinate).flatMap { place in
            CLLocationCoordinate2DIsValid(place) ? Place(latitude: place.latitude, longitude: place.longitude) : nil
        }
        return OutsidePhoto(
            id: asset.localIdentifier, name: name, kind: asset.mediaType == .video ? .video : .image,
            taken: asset.creationDate, offset: details.offset, added: asset.addedDate,
            place: place, caption: details.caption, tags: details.tags, isFavorite: asset.isFavorite,
            isHidden: asset.isHidden, burst: asset.burstIdentifier,
            isPick: asset.burstIdentifier == nil || asset.representsBurst || !asset.burstSelectionTypes.isEmpty,
            edited: asset.hasAdjustments ? edited(asset) : nil, files: files)
    }

    /// When the photo was edited last. Xcode 26 doesn't know that date. The last
    /// change of any kind stands for it then: the import reads the edit once
    /// more after each, and finds that it's the same.
    private static func edited(_ asset: PHAsset) -> Date? {
        #if compiler(>=6.4)
            asset.adjustmentTimestamp
        #else
            asset.modificationDate
        #endif
    }

    /// What only newer systems give out.
    private struct Details {
        var name: String?
        var caption: String?
        var tags: [String] = []
        var offset: Int?

        init(_ asset: PHAsset) {
            // Xcode 26 doesn't know any of it.
            #if compiler(>=6.4)
                guard #available(macOS 27, iOS 27, *) else { return }
                let metadata = asset.extendedMetadata
                name = metadata.originalFilename
                caption = metadata.caption
                tags = metadata.keywords
                if asset.rating.rawValue > 0 { tags.append("Rating/\(asset.rating.rawValue)") }
                // The time zone is there since macOS 27.3. Asking this way builds
                // with the SDKs before it too.
                guard let date = asset.creationDate, metadata.responds(to: NSSelectorFromString("timeZone")) else {
                    return
                }
                offset = (metadata.value(forKey: "timeZone") as? TimeZone)?.secondsFromGMT(for: date)
            #endif
        }
    }

    private static func size(of resource: PHAssetResource) -> Int64? {
        #if compiler(>=6.4)
            if #available(macOS 27, iOS 27, *) { return resource.dataSize.map(Int64.init) }
        #endif
        return nil
    }

    private static func files(of asset: PHAsset) -> [(file: OutsideFile, resource: PHAssetResource)] {
        let resources = PHAssetResource.assetResources(for: asset)
        let found = resources.map { resource in
            let type = UTType(resource.uniformTypeIdentifier)
            return Resource(
                type: resource.type, name: name(resource.originalFilename, type),
                isRaw: type?.conforms(to: .rawImage) ?? false, bytes: size(of: resource))
        }
        return files(found, isVideo: asset.mediaType == .video, isEdited: asset.hasAdjustments).map {
            ($0.file, resources[$0.index])
        }
    }

    /// A file as Photos describes it.
    struct Resource {
        var type: PHAssetResourceType
        var name: String
        var isRaw = false
        var bytes: Int64?
    }

    /// What each of a photo's files is for an import.
    static func files(
        _ resources: [Resource], isVideo: Bool, isEdited: Bool
    ) -> [(file: OutsideFile, index: Int)] {
        func find(_ type: PHAssetResourceType) -> Int? { resources.firstIndex { $0.type == type } }
        var result: [(file: OutsideFile, index: Int)] = []
        func add(_ part: OutsideFile.Part, _ index: Int?) {
            guard let index else { return }
            let resource = resources[index]
            result.append((OutsideFile(part, name: resource.name, bytes: resource.bytes), index))
        }
        if isVideo {
            add(.original, find(.video))
            if isEdited { add(.edited, find(.fullSizeVideo)) }
        } else {
            // Of a picture and its RAW file, either can come first.
            // Until an iPhone has finished a new photo, there's only a first
            // version. `copy` waits for the other.
            let main = find(.photo) ?? find(.photoProxy)
            let other = find(.alternatePhoto)
            let isSwapped = main.map { resources[$0].isRaw } ?? true && other.map { !resources[$0].isRaw } ?? false
            add(.original, isSwapped ? other : main)
            add(.raw, isSwapped ? main : other)
            add(.live, find(.pairedVideo))
            if isEdited {
                add(.edited, find(.fullSizePhoto))
                add(.editedLive, find(.fullSizePairedVideo))
            }
        }
        if isEdited { add(.recipe, find(.adjustmentData)) }
        return result
    }

    /// The name with an extension that says what kind of file it is.
    static func name(_ name: String, _ type: UTType?) -> String {
        let known = UTType(filenameExtension: (name as NSString).pathExtension)
        guard known == nil || known?.isDynamic == true, let end = type?.preferredFilenameExtension else {
            return name
        }
        return name + "." + end
    }

    // MARK: Albums

    /// Albums and folders as they're arranged, each folder before what's in it.
    private static func albums() throws -> [OutsideAlbum] {
        var result: [OutsideAlbum] = []
        func add(_ collections: PHFetchResult<PHCollection>, parent: String?) throws {
            for index in 0..<collections.count {
                try Task.checkCancellation()
                let collection = collections.object(at: index)
                let name = collection.localizedTitle ?? "Untitled"
                if let folder = collection as? PHCollectionList {
                    result.append(
                        OutsideAlbum(id: folder.localIdentifier, name: name, kind: .folder, parent: parent))
                    try add(PHCollection.fetchCollections(in: folder, options: nil), parent: folder.localIdentifier)
                } else if let album = collection as? PHAssetCollection, album.assetCollectionType == .album,
                    album.assetCollectionSubtype != .albumCloudShared
                {
                    let options = PHFetchOptions()
                    options.includeHiddenAssets = true
                    // Without a sort order, they come in the album's own.
                    let assets = PHAsset.fetchAssets(in: album, options: options)
                    var photos: [String] = []
                    assets.enumerateObjects { asset, _, _ in photos.append(asset.localIdentifier) }
                    let cover = PHAsset.fetchKeyAssets(in: album, options: nil)?.firstObject?.localIdentifier
                    result.append(
                        OutsideAlbum(
                            id: album.localIdentifier, name: name, parent: parent, cover: cover, photos: photos))
                }
            }
        }
        try add(PHCollection.fetchTopLevelUserCollections(with: nil), parent: nil)
        return result
    }

    /// Shared albums, and smart ones that the person made.
    private static func otherAlbums() -> Int {
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: nil).count
            + PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumGeneric, options: nil)
            .count
    }

    // MARK: Files

    @concurrent func copy(_ file: OutsideFile, of photo: OutsidePhoto, to url: URL) async throws {
        guard var asset = Self.assets([photo.id]).firstObject else {
            throw LibraryError.failed("It isn’t in Photos anymore.")
        }
        if file.part == .original, Self.mayBeUnfinished(asset) {
            await Self.finish(asset)
            asset = Self.assets([photo.id]).firstObject ?? asset
        }
        guard let resource = Self.files(of: asset).first(where: { $0.file.part == file.part })?.resource else {
            throw LibraryError.failed("It isn’t in Photos anymore.")
        }
        guard resource.type != .photoProxy else {
            throw LibraryError.failed("Your iPhone hasn’t finished processing it.")
        }
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        let request = Request(handle)
        let watch = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(10))
                if request.quietTime > Self.patience { request.finish(LibraryError.notReachable) }
            }
        }
        defer { watch.cancel() }
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { request.start(resource, $0) }
            } onCancel: {
                request.finish(CancellationError())
            }
        } catch { throw Self.isOffline(error) ? LibraryError.notReachable : error }
    }

    static func assets(_ ids: some Sequence<String>, prefetch: Bool = false) -> PHFetchResult<PHAsset> {
        PHAsset.fetchAssets(withLocalIdentifiers: Array(ids), options: options(prefetch: prefetch))
    }

    /// Whether a file couldn't come from iCloud.
    static func isOffline(_ error: any Error) -> Bool {
        let error = error as NSError
        if error.domain == PHPhotosErrorDomain {
            let codes: [PHPhotosError.Code] = [.networkAccessRequired, .networkError]
            return codes.contains { $0.rawValue == error.code }
        }
        return error.domain == NSURLErrorDomain || error.domain.contains("CloudPhotoLibrary")
    }

    /// Writes a file as it comes. Photos calls back on queues of its own, so
    /// everything here is behind the lock.
    private final class Request: @unchecked Sendable {
        private let lock = NSLock()
        private let handle: FileHandle
        private var continuation: CheckedContinuation<Void, any Error>?
        private var id: PHAssetResourceDataRequestID?
        private var result: Result<Void, any Error>?
        private var last = ContinuousClock.now

        init(_ handle: FileHandle) { self.handle = handle }

        /// How long nothing has come.
        var quietTime: Duration { lock.withLock { ContinuousClock.now - last } }

        func start(_ resource: PHAssetResource, _ continuation: CheckedContinuation<Void, any Error>) {
            let early = lock.withLock {
                if result == nil { self.continuation = continuation }
                return result
            }
            // It was cancelled before it began.
            if let early { return continuation.resume(with: early) }
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            options.progressHandler = { _ in self.lock.withLock { self.last = .now } }
            let id = PHAssetResourceManager.default().requestData(for: resource, options: options) { data in
                self.receive(data)
            } completionHandler: { error in
                self.finish(error)
            }
            let isDone = lock.withLock {
                self.id = id
                return result != nil
            }
            // It may have ended before Photos returned the request's ID.
            if isDone { PHAssetResourceManager.default().cancelDataRequest(id) }
        }

        private func receive(_ data: Data) {
            let failure: (any Error)? = lock.withLock {
                guard result == nil else { return nil }
                last = .now
                do { try handle.write(contentsOf: data) } catch { return error }
                return nil
            }
            if let failure { finish(failure) }
        }

        func finish(_ error: (any Error)?) {
            let ended: (CheckedContinuation<Void, any Error>?, PHAssetResourceDataRequestID?)? = lock.withLock {
                guard result == nil else { return nil }
                result = error.map { .failure($0) } ?? .success(())
                defer { continuation = nil }
                return (continuation, id)
            }
            guard let (continuation, id) = ended else { return }
            if error != nil, let id { PHAssetResourceManager.default().cancelDataRequest(id) }
            if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
        }
    }
}

// MARK: New photos

extension ApplePhotos: WatchedOutsideLibrary {
    var access: OutsideAccess { Self.access(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    func askForAccess() async -> OutsideAccess {
        Self.access(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
    }

    private static func access(_ status: PHAuthorizationStatus) -> OutsideAccess {
        switch status {
        case .notDetermined: .notAsked
        case .authorized: .all
        case .limited: .limited
        default: .denied
        }
    }

    @concurrent func news(since start: Date, after mark: Data?) async throws -> OutsideNews {
        // The mark comes first: what's added meanwhile is news the next time.
        let now = try NSKeyedArchiver.archivedData(
            withRootObject: PHPhotoLibrary.shared().currentChangeToken, requiringSecureCoding: true)
        let assets =
            if let mark, let changed = try Self.changed(after: mark) { Self.assets(changed) } else {
                PHAsset.fetchAssets(with: Self.options())
            }
        var photos: Set<String> = []
        for index in 0..<assets.count {
            if index.isMultiple(of: 500) { try Task.checkCancellation() }
            autoreleasepool {
                let asset = assets.object(at: index)
                if let added = asset.addedDate ?? asset.creationDate, added >= start {
                    photos.insert(asset.localIdentifier)
                }
            }
        }
        return OutsideNews(photos: photos, mark: now)
    }

    /// Nil when Photos doesn't remember that far back.
    private static func changed(after mark: Data) throws -> Set<String>? {
        guard let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: PHPersistentChangeToken.self, from: mark)
        else { return nil }
        do {
            var result: Set<String> = []
            for change in try PHPhotoLibrary.shared().fetchPersistentChanges(since: token) {
                let details = try change.changeDetails(for: .asset)
                result.formUnion(details.insertedLocalIdentifiers)
                result.formUnion(details.updatedLocalIdentifiers)
            }
            return result
        } catch let error as PHPhotosError
            where [.persistentChangeTokenExpired, .persistentChangeDetailsUnavailable].contains(error.code)
        { return nil }
    }

    @concurrent func photos(_ ids: Set<OutsidePhoto.ID>) async throws -> [OutsidePhoto] {
        let assets = Self.assets(ids, prefetch: true)
        var photos: [OutsidePhoto] = []
        for index in 0..<assets.count {
            if index.isMultiple(of: 200) { try Task.checkCancellation() }
            autoreleasepool { if let photo = Self.photo(assets.object(at: index)) { photos.append(photo) } }
        }
        return photos.sorted { ($0.taken ?? .distantPast, $0.id) > ($1.taken ?? .distantPast, $1.id) }
    }

    func delete(_ ids: Set<OutsidePhoto.ID>) async throws -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(Self.assets(ids)) }
            return true
        } catch let error as PHPhotosError where error.code == .userCancelled { return false }
    }

    // MARK: Photos that aren't finished

    /// An iPhone can show a new photo before it's done with it, and replaces the
    /// file later. Photos doesn't always say so, so every photo of the last day
    /// counts.
    private static func mayBeUnfinished(_ asset: PHAsset) -> Bool {
        guard asset.mediaType == .image else { return false }
        let added = asset.addedDate ?? asset.creationDate ?? .distantPast
        return added.timeIntervalSinceNow > -86_400
            || PHAssetResource.assetResources(for: asset).contains { $0.type == .photoProxy }
    }

    /// Asking for the picture has Photos finish it now.
    private static func finish(_ asset: PHAsset) async {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.version = .original
        options.isNetworkAccessAllowed = true
        let once = Once()
        let limit = Task {
            try await Task.sleep(for: .seconds(60))
            once.end()
        }
        defer { limit.cancel() }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.begin(continuation)
                let id = PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) {
                    _, _, _, _ in once.end()
                }
                once.stop = { PHImageManager.default().cancelImageRequest(id) }
            }
        } onCancel: {
            once.end()
        }
    }
}

/// Resumes once, whichever comes first: the answer, a cancellation or the end
/// of the time for it.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOver = false
    private var stopping: (() -> Void)?

    /// Stops what it waits for.
    var stop: () -> Void {
        get { lock.withLock { stopping } ?? {} }
        set {
            let isLate = lock.withLock {
                if !isOver { stopping = newValue }
                return isOver
            }
            if isLate { newValue() }
        }
    }

    func begin(_ continuation: CheckedContinuation<Void, Never>) {
        let isLate = lock.withLock {
            if !isOver { self.continuation = continuation }
            return isOver
        }
        if isLate { continuation.resume() }
    }

    func end() {
        let (waiting, stop) = lock.withLock {
            isOver = true
            defer { (continuation, stopping) = (nil, nil) }
            return (continuation, stopping)
        }
        waiting?.resume()
        stop?()
    }
}
