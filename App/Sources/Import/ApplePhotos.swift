// Xcode 26 doesn't know what Photos gives out since macOS 27.
#if os(macOS) && compiler(>=6.4)
    import CoreLocation
    import Foundation
    import GalleryModel
    import Photos
    import UniformTypeIdentifiers

    /// The Photos library of this Mac, through Apple's public API. It only reads.
    ///
    /// Keywords, captions and file sizes are there since macOS 27. Titles and
    /// people aren't.
    @available(macOS 27, *)
    struct ApplePhotos: OutsideLibrary {
        /// How long nothing may come of a file before it counts as failed.
        private static let patience = Duration.seconds(180)

        @concurrent func contents(
            report: @escaping @Sendable (_ done: Int, _ total: Int) -> Void
        ) async throws -> OutsideContents {
            switch await PHPhotoLibrary.requestAuthorization(for: .readWrite) {
            case .authorized: break
            case .limited:
                throw LibraryError.failed(
                    "LocalGallery may see only some of your photos. Allow all of them in System Settings > Privacy & Security > Photos."
                )
            default:
                throw LibraryError.failed(
                    "LocalGallery may not read your photos. Allow it in System Settings > Privacy & Security > Photos.")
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

        /// - Parameter prefetch: also reads keywords and captions, all at once.
        private static func options(prefetch: Bool = false) -> PHFetchOptions {
            let options = PHFetchOptions()
            options.includeHiddenAssets = true
            options.includeAllBurstAssets = true
            options.includeAssetSourceTypes = .typeUserLibrary
            options.prefetchAssetExtendedMetadata = prefetch
            return options
        }

        // MARK: Photos

        /// Nil for one without a picture or a video.
        private static func photo(_ asset: PHAsset) -> OutsidePhoto? {
            guard asset.mediaType == .image || asset.mediaType == .video else { return nil }
            let files = files(of: asset).map(\.file)
            let metadata = asset.extendedMetadata
            let name = files.first { $0.part == .original }?.name ?? metadata.originalFilename ?? "Untitled"
            var tags = metadata.keywords
            if asset.rating.rawValue > 0 { tags.append("Rating/\(asset.rating.rawValue)") }
            let place = asset.location.map(\.coordinate).flatMap { place in
                CLLocationCoordinate2DIsValid(place) ? Place(latitude: place.latitude, longitude: place.longitude) : nil
            }
            return OutsidePhoto(
                id: asset.localIdentifier, name: name, kind: asset.mediaType == .video ? .video : .image,
                taken: asset.creationDate, offset: offset(metadata, at: asset.creationDate), added: asset.addedDate,
                place: place, caption: metadata.caption, tags: tags, isFavorite: asset.isFavorite,
                isHidden: asset.isHidden, burst: asset.burstIdentifier,
                isPick: asset.burstIdentifier == nil || asset.representsBurst || !asset.burstSelectionTypes.isEmpty,
                edited: asset.hasAdjustments ? asset.adjustmentTimestamp : nil, files: files)
        }

        /// The time zone is there since macOS 27.3. Asking this way builds with
        /// the SDKs before it too.
        private static func offset(_ metadata: PHAssetExtendedMetadata, at date: Date?) -> Int? {
            guard let date, metadata.responds(to: NSSelectorFromString("timeZone")) else { return nil }
            return (metadata.value(forKey: "timeZone") as? TimeZone)?.secondsFromGMT(for: date)
        }

        private static func files(of asset: PHAsset) -> [(file: OutsideFile, resource: PHAssetResource)] {
            let resources = PHAssetResource.assetResources(for: asset)
            let found = resources.map { resource in
                let type = UTType(resource.uniformTypeIdentifier)
                return Resource(
                    type: resource.type, name: name(resource.originalFilename, type),
                    isRaw: type?.conforms(to: .rawImage) ?? false, bytes: resource.dataSize.map(Int64.init))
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
                let main = find(.photo)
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
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [photo.id], options: Self.options())
            guard let asset = assets.firstObject,
                let resource = Self.files(of: asset).first(where: { $0.file.part == file.part })?.resource
            else { throw LibraryError.failed("It isn’t in Photos anymore.") }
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
#endif
