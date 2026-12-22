import Foundation
import Photos

/// How fast do originals arrive that are only in iCloud, and do they then stay
/// on this device?
enum DownloadCheck {
    static let files = 20, lookedAt = 2_000
    static let largest = 100_000_000, most: Int64 = 500_000_000

    @concurrent
    static func run(progress: @escaping @Sendable (String) -> Void) async throws -> Section {
        var section = Section(title: "Originals that are only in iCloud")
        let assets = PHAsset.fetchAssets(with: ScanCheck.everything())
        guard assets.count > 0 else {
            section.add("Photos and videos", 0)
            return section
        }

        var remote: [PHAssetResource] = [], local = 0, failed: [String: Int] = [:], looked = 0, skipped = 0
        // Spread over the whole library: the newest are the likeliest to be here.
        let step = max(1, assets.count / lookedAt)
        for index in stride(from: 0, to: assets.count, by: step) where remote.count < files {
            try Task.checkCancellation()
            looked += 1
            progress("Looked at \(looked), found \(remote.count) of \(files) that are only in iCloud")
            guard let resource = original(of: assets.object(at: index)) else { continue }
            let result = await ResourceReader.read(resource, network: false, firstPartOnly: true)
            if let error = result.error {
                if needsNetwork(error) {
                    // One of unknown size could be a long video.
                    if let size = resource.dataSize, size <= largest { remote.append(resource) } else { skipped += 1 }
                } else { failed[Describe.error(error), default: 0] += 1 }
            } else { local += 1 }
        }
        section.add("Looked at", looked)
        section.add("On this device", local)
        section.add("Only in iCloud, up to 100 MB each", remote.count)
        section.add("Only in iCloud, larger or of unknown size", skipped)
        for (error, count) in failed.sorted(by: { $0.key < $1.key }) { section.add("Failed with \(error)", count) }
        guard !remote.isEmpty else { return section }

        let freeBefore = freeSpace(), clock = ContinuousClock(), start = clock.now
        var bytes: Int64 = 0, fetched: [PHAssetResource] = [], slowest = Duration.zero
        for (index, resource) in remote.enumerated() where bytes < most {
            try Task.checkCancellation()
            progress("Downloading \(index + 1) of \(remote.count)")
            let began = clock.now, result = await ResourceReader.read(resource, network: true)
            slowest = max(slowest, clock.now - began)
            bytes += result.bytes
            if let error = result.error { section.add("Download failed", Describe.error(error)) } else { fetched.append(resource) }
        }
        let time = clock.now - start
        section.add("Downloaded", "\(fetched.count) files, \(Describe.bytes(bytes)) in \(Describe.seconds(time))")
        section.add("Speed", String(format: "%.1f Mbit/s, one file at a time", Double(bytes) * 8 / 1e6 / max(time / .seconds(1), 0.001)))
        section.add("Slowest file", Describe.seconds(slowest))

        progress("Checking whether they stayed")
        try await Task.sleep(for: .seconds(10))
        var stayed = 0
        for resource in fetched {
            try Task.checkCancellation()
            if await ResourceReader.read(resource, network: false, firstPartOnly: true).error == nil { stayed += 1 }
        }
        section.add("Still on this device afterwards", "\(stayed) of \(fetched.count)")
        if let freeBefore, let freeAfter = freeSpace() { section.add("Free space changed by", Describe.bytes(freeAfter - freeBefore)) }
        return section
    }

    static func original(of asset: PHAsset) -> PHAssetResource? {
        PHAssetResource.assetResources(for: asset).first { $0.type == .photo || $0.type == .video }
    }

    static func needsNetwork(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == PHPhotosErrorDomain && error.code == PHPhotosError.Code.networkAccessRequired.rawValue
    }

    private static func freeSpace() -> Int64? {
        let values = try? FileManager.default.homeDirectoryForProbe.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return values?.volumeAvailableCapacity.map(Int64.init)
    }
}

extension FileManager {
    var homeDirectoryForProbe: URL { URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true) }
}
