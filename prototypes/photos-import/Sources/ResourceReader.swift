import CryptoKit
import Foundation
import Photos

/// Reads a photo's file through PhotoKit and keeps nothing but its hash.
enum ResourceReader {
    struct Result: Sendable {
        var bytes: Int64
        /// The hash of the content, when all of it was read.
        var digest: String?
        var error: (any Error)?
    }

    /// - Parameters:
    ///   - network: whether PhotoKit may fetch the file from iCloud.
    ///   - firstPartOnly: stop once the first bytes arrive, to see whether the
    ///     file is on this device.
    static func read(_ resource: PHAssetResource, network: Bool, firstPartOnly: Bool = false) async -> Result {
        let request = Request(firstPartOnly: firstPartOnly)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                request.start(resource, network: network, continuation)
            }
        } onCancel: {
            request.finish(CancellationError())
        }
    }

    /// PhotoKit calls back on queues of its own, so everything here is behind
    /// the lock.
    private final class Request: @unchecked Sendable {
        private let lock = NSLock()
        private let firstPartOnly: Bool
        private var continuation: CheckedContinuation<Result, Never>?
        private var id: PHAssetResourceDataRequestID?
        private var hasher = SHA256()
        private var bytes: Int64 = 0
        /// Set when it ended before it began.
        private var early: Result?
        private var isDone = false

        init(firstPartOnly: Bool) { self.firstPartOnly = firstPartOnly }

        func start(_ resource: PHAssetResource, network: Bool, _ continuation: CheckedContinuation<Result, Never>) {
            lock.lock()
            if let early {
                lock.unlock()
                continuation.resume(returning: early)
                return
            }
            self.continuation = continuation
            lock.unlock()

            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = network
            let id = PHAssetResourceManager.default().requestData(for: resource, options: options) { data in
                self.receive(data)
            } completionHandler: { error in
                self.finish(error, isComplete: error == nil)
            }
            lock.lock()
            self.id = id
            let isDone = isDone
            lock.unlock()
            // It may have ended before PhotoKit returned the request's ID.
            if isDone { PHAssetResourceManager.default().cancelDataRequest(id) }
        }

        private func receive(_ data: Data) {
            lock.lock()
            if !isDone {
                bytes += Int64(data.count)
                if !firstPartOnly { hasher.update(data: data) }
            }
            lock.unlock()
            if firstPartOnly { finish(nil) }
        }

        func finish(_ error: (any Error)?, isComplete: Bool = false) {
            lock.lock()
            guard !isDone else { return lock.unlock() }
            isDone = true
            let digest = isComplete && !firstPartOnly ? Digest.hex(hasher.finalize()) : nil
            let result = Result(bytes: bytes, digest: digest, error: error)
            if continuation == nil { early = result }
            let continuation = continuation, id = id
            self.continuation = nil
            lock.unlock()
            if !isComplete, let id { PHAssetResourceManager.default().cancelDataRequest(id) }
            continuation?.resume(returning: result)
        }
    }
}
