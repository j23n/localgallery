import Foundation
import Photos

/// What one device sees, as digests, to compare with another device's.
struct Fingerprints: Codable, Sendable, Equatable {
    var device: String
    /// Of each album's and folder's cloud identifier.
    var albums: Set<String> = []
    /// From the digest of a photo's cloud identifier to the hash of its edit
    /// recipe.
    var recipes: [String: String] = [:]
    /// The same, to the hash of its original.
    var originals: [String: String] = [:]
}

/// Are cloud identifiers, edit recipes and originals the same on two devices?
enum IdentifierCheck {
    static let recipes = 200, originals = 20

    @concurrent
    static func run(device: String, progress: @escaping @Sendable (String) -> Void) async throws -> (section: Section, found: Fingerprints) {
        var section = Section(title: "Identifiers on this device"), found = Fingerprints(device: device)

        var collections: [String] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil).enumerateObjects { album, _, _ in
            if album.assetCollectionSubtype != .albumCloudShared { collections.append(album.localIdentifier) }
        }
        PHCollectionList.fetchCollectionLists(with: .folder, subtype: .any, options: nil).enumerateObjects { folder, _, _ in
            collections.append(folder.localIdentifier)
        }
        progress("Looking up albums")
        let albums = cloudDigests(collections)
        found.albums = Set(albums.values)
        section.add("Albums and folders", collections.count)
        section.add("With a cloud identifier", albums.count)

        // Oldest first and by digest, so that both devices pick the same ones.
        let options = ScanCheck.everything()
        options.includeHiddenAssets = false
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let assets = PHAsset.fetchAssets(with: options)
        var edited: [PHAsset] = [], oldest: [PHAsset] = []
        for index in 0..<assets.count {
            if index.isMultiple(of: 1_000) { try Task.checkCancellation() }
            let asset = assets.object(at: index)
            if asset.hasAdjustments, edited.count < 2_000 { edited.append(asset) }
            if asset.mediaType == .image, oldest.count < 500 { oldest.append(asset) }
            if edited.count == 2_000, oldest.count == 500 { break }
        }
        found.recipes = try await hashes(of: edited, limit: recipes, "edit recipes", &section, progress) { asset in
            PHAssetResource.assetResources(for: asset).first { $0.type == .adjustmentData }
        }
        found.originals = try await hashes(of: oldest, limit: originals, "originals", &section, progress) { DownloadCheck.original(of: $0) }
        return (section, found)
    }

    private static func hashes(of assets: [PHAsset], limit: Int, _ label: String, _ section: inout Section,
                               _ progress: @Sendable (String) -> Void,
                               _ file: (PHAsset) -> PHAssetResource?) async throws -> [String: String] {
        let digests = cloudDigests(assets.map(\.localIdentifier))
        let picked = assets.compactMap { asset in digests[asset.localIdentifier].map { ($0, asset) } }.sorted { $0.0 < $1.0 }.prefix(limit)
        var result: [String: String] = [:], failed: [String: Int] = [:], without = 0
        for (index, (digest, asset)) in picked.enumerated() {
            try Task.checkCancellation()
            progress("Reading \(label): \(index + 1) of \(picked.count)")
            guard let resource = file(asset) else { without += 1; continue }
            let read = await ResourceReader.read(resource, network: true)
            if let hash = read.digest { result[digest] = hash } else if let error = read.error { failed[Describe.error(error), default: 0] += 1 }
        }
        section.add("Read \(label)", "\(result.count) of \(picked.count)")
        if without > 0 { section.add("Without a file among the \(label)", without) }
        for (error, count) in failed.sorted(by: { $0.key < $1.key }) { section.add("Failed with \(error)", count) }
        return result
    }

    /// From local identifiers to the digests of their cloud identifiers.
    /// Those without one are left out.
    private static func cloudDigests(_ identifiers: [String]) -> [String: String] {
        var result: [String: String] = [:]
        for start in stride(from: 0, to: identifiers.count, by: 500) {
            let part = Array(identifiers[start..<min(start + 500, identifiers.count)])
            for (local, cloud) in PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: part) {
                if let cloud = try? cloud.get() { result[local] = Digest.of(cloud.archivalStringValue) }
            }
        }
        return result
    }

    static func compare(_ here: Fingerprints, _ there: Fingerprints) -> Section {
        var section = Section(title: "Compared: \(here.device) and \(there.device)")
        let shared = here.albums.intersection(there.albums).count
        section.add("Albums and folders with the same identifier", shared)
        section.add("Only on \(here.device)", here.albums.count - shared)
        section.add("Only on \(there.device)", there.albums.count - shared)
        for (label, a, b) in [("Edit recipes", here.recipes, there.recipes), ("Originals", here.originals, there.originals)] {
            let both = Set(a.keys).intersection(b.keys), same = both.count { a[$0] == b[$0] }
            section.add(label, "\(both.count) on both, \(same) the same, \(both.count - same) different")
        }
        return section
    }
}
