import Foundation
import Photos

/// Do keywords and captions come back, and how many files have no known size?
enum ScanCheck {
    struct Found: Sendable {
        var section: Section
        /// The UUID part of every photo's local identifier, to look for in the
        /// database.
        var uuids: Set<String>
    }

    static func everything(prefetch: Bool = false) -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        options.includeAllBurstAssets = true
        options.prefetchAssetExtendedMetadata = prefetch
        return options
    }

    @concurrent
    static func run(progress: @escaping @Sendable (String) -> Void) async throws -> Found {
        var section = Section(title: "Scan through PhotoKit"), uuids: Set<String> = []
        let clock = ContinuousClock(), start = clock.now
        let assets = PHAsset.fetchAssets(with: everything(prefetch: true))
        var counts = Counts()
        for index in 0..<assets.count {
            if index.isMultiple(of: 500) {
                try Task.checkCancellation()
                progress("Scanning \(index) of \(assets.count)")
            }
            autoreleasepool {
                let asset = assets.object(at: index)
                uuids.insert(String(asset.localIdentifier.prefix { $0 != "/" }))
                counts.add(asset)
            }
        }
        counts.write(to: &section, total: assets.count)
        collections(&section)
        section.add("Time", Describe.seconds(clock.now - start))
        return Found(section: section, uuids: uuids)
    }

    private struct Counts {
        var videos = 0, live = 0, edited = 0, hidden = 0, favorites = 0, bursts = 0
        var withKeywords = 0, keywordLinks = 0, withCaption = 0, withTimeZone = 0, withFilename = 0, withLocation = 0
        var distinctKeywords: Set<String> = []
        var files: [Int: (count: Int, unknown: Int, bytes: Int64)] = [:]
        var withoutFiles = 0

        mutating func add(_ asset: PHAsset) {
            if asset.mediaType == .video { videos += 1 }
            if asset.mediaSubtypes.contains(.photoLive) { live += 1 }
            if asset.hasAdjustments { edited += 1 }
            if asset.isHidden { hidden += 1 }
            if asset.isFavorite { favorites += 1 }
            if asset.burstIdentifier != nil { bursts += 1 }
            if asset.location != nil { withLocation += 1 }

            let metadata = asset.extendedMetadata
            let keywords = metadata.keywords
            if !keywords.isEmpty { withKeywords += 1 }
            keywordLinks += keywords.count
            distinctKeywords.formUnion(keywords)
            if metadata.caption?.isEmpty == false { withCaption += 1 }
            if metadata.timeZone != nil { withTimeZone += 1 }
            if metadata.originalFilename != nil { withFilename += 1 }

            let resources = PHAssetResource.assetResources(for: asset)
            if resources.isEmpty { withoutFiles += 1 }
            for resource in resources {
                var entry = files[resource.type.rawValue] ?? (0, 0, 0)
                entry.count += 1
                if let size = resource.dataSize { entry.bytes += Int64(size) } else { entry.unknown += 1 }
                files[resource.type.rawValue] = entry
            }
        }

        func write(to section: inout Section, total: Int) {
            section.add("Photos and videos", total)
            section.add("Videos", videos)
            section.add("Live Photos", live)
            section.add("Edited", edited)
            section.add("Hidden (0 may mean the Hidden album is locked)", hidden)
            section.add("Favorites", favorites)
            section.add("In bursts", bursts)
            section.add("With a location", withLocation)
            section.add("With keywords", withKeywords)
            section.add("Keywords on photos, all together", keywordLinks)
            section.add("Different keywords", distinctKeywords.count)
            section.add("With a caption", withCaption)
            section.add("With a time zone", withTimeZone)
            section.add("With a file name", withFilename)
            section.add("Without any file", withoutFiles)
            for (type, entry) in files.sorted(by: { $0.key < $1.key }) {
                section.add("Files of type \(name(type))", "\(entry.count), \(Describe.bytes(entry.bytes)), \(entry.unknown) without a size")
            }
            section.add("All files together, at least", Describe.bytes(files.values.reduce(0) { $0 + $1.bytes }))
        }

        private func name(_ type: Int) -> String {
            switch PHAssetResourceType(rawValue: type) {
            case .photo: "photo"
            case .video: "video"
            case .alternatePhoto: "alternatePhoto"
            case .fullSizePhoto: "fullSizePhoto"
            case .fullSizeVideo: "fullSizeVideo"
            case .adjustmentData: "adjustmentData"
            case .adjustmentBasePhoto: "adjustmentBasePhoto"
            case .pairedVideo: "pairedVideo"
            case .fullSizePairedVideo: "fullSizePairedVideo"
            default: "\(type)"
            }
        }
    }

    private static func collections(_ section: inout Section) {
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        var shared = 0
        albums.enumerateObjects { album, _, _ in
            if album.assetCollectionSubtype == .albumCloudShared { shared += 1 }
        }
        section.add("Albums", albums.count - shared)
        section.add("Shared albums", shared)
        section.add("Folders", PHCollectionList.fetchCollectionLists(with: .folder, subtype: .any, options: nil).count)
    }
}
