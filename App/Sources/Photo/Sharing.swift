import GalleryModel
import SwiftUI

/// Gets photos ready for other apps, then opens the system's share sheet. The
/// sheet would wait for originals that aren't on this device without saying so.
@MainActor @Observable
final class Sharing {
    struct Progress: Equatable {
        var done = 0
        let total: Int
        /// Whether an original has to be fetched.
        let downloads: Bool

        var title: String {
            let verb = downloads ? "Downloading" : "Preparing"
            return total == 1 ? "\(verb) to share" : "\(verb) \(min(done + 1, total)) of \(total)"
        }
    }

    /// Nil while there's nothing to wait for.
    private(set) var progress: Progress?
    /// Whether it took long enough to say so.
    private(set) var isSlow = false
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The copies that another app may still read. They aren't encrypted. What's
    /// left when the app quits goes a day later (`ReadableCopies`).
    @ObservationIgnored private var copies: [Copy] = []

    struct Copy: Sendable {
        let photo: SharedPhoto
        let file: URL
    }

    /// - Parameters:
    ///   - file: makes a photo's file.
    ///   - show: opens the share sheet. It calls back when the person closes it
    ///     without sharing anything.
    func start(
        _ photos: [SharedPhoto], file: @escaping @Sendable (SharedPhoto) async throws -> URL = { try await $0.file() },
        show: @escaping @MainActor ([URL], @escaping @MainActor () -> Void) -> Void,
        failed: @escaping @MainActor (any Error) -> Void
    ) {
        guard work == nil, !photos.isEmpty else { return }
        isSlow = false
        progress = Progress(total: photos.count, downloads: photos.contains { !$0.photo.onDevice.contains(.original) })
        let old = copies
        copies = []
        work = Task {
            let slow = Task {
                try await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { isSlow = true }
            }
            defer {
                slow.cancel()
                progress = nil
                isSlow = false
                work = nil
            }
            await Self.release(old)
            do {
                let new = try await Self.prepare(photos, file) { [weak self] in await self?.oneMore() }
                copies = new
                show(new.map(\.file)) { [weak self = self] in self?.drop() }
            } catch is CancellationError {
            } catch {
                failed(error)
            }
        }
    }

    func stop() { work?.cancel() }

    /// Waits until the sheet is open, or it failed.
    func finish() async { await work?.value }

    private func oneMore() { progress?.done += 1 }

    private func drop() {
        let old = copies
        copies = []
        Task { await Self.release(old) }
    }

    private nonisolated static func release(_ copies: [Copy]) async {
        for copy in copies { await SharedPhoto.release(copy.file, copy.photo.library) }
    }

    /// The files in the photos' order, or none of them.
    private nonisolated static func prepare(
        _ photos: [SharedPhoto], _ file: @escaping @Sendable (SharedPhoto) async throws -> URL,
        oneMore: @Sendable () async -> Void
    ) async throws -> [Copy] {
        var copies: [Int: Copy] = [:]
        var failure: (any Error)?
        func take(_ result: (Int, Result<URL, any Error>)) async {
            switch result.1 {
            case .success(let url):
                copies[result.0] = Copy(photo: photos[result.0], file: url)
                await oneMore()
            case .failure(let error):
                // Once they're cancelled, the others fail too.
                if failure == nil { failure = error }
            }
        }
        // Originals mostly wait for the network. The app makes the others.
        for (isMade, atOnce) in [(false, 4), (true, 1)] {
            let part = photos.indices.filter { photos[$0].isMade == isMade }
            await withTaskGroup(of: (Int, Result<URL, any Error>).self) { group in
                for (place, index) in part.enumerated() {
                    if place >= atOnce, let result = await group.next() { await take(result) }
                    if failure != nil || Task.isCancelled { break }
                    let photo = photos[index]
                    group.addTask {
                        do { return (index, .success(try await file(photo))) } catch { return (index, .failure(error)) }
                    }
                }
                if failure != nil { group.cancelAll() }
                while let result = await group.next() {
                    await take(result)
                    if failure != nil { group.cancelAll() }
                }
            }
        }
        if Task.isCancelled { failure = CancellationError() }
        if let failure {
            await release(Array(copies.values))
            throw failure
        }
        return photos.indices.compactMap { copies[$0] }
    }
}

extension LibraryModel {
    /// Shares photos with other apps, from the button with this anchor.
    func share(_ photos: [Photo], from anchor: ShareAnchor) {
        let library = library
        sharing.start(photos.map { SharedPhoto(photo: $0, library: library) }) {
            // As if the originals had to be fetched, to look at the bar.
            if let seconds = await Launch.shareTakes { try await Task.sleep(for: .seconds(seconds)) }
            return try await $0.file()
        } show: {
            anchor.show($0, dropped: $1)
        } failed: { [weak self] in
            self?.failure = $0.localizedDescription
        }
    }
}

/// How far the photos to share are, once it takes a moment.
struct SharingBar: View {
    @Environment(LibraryModel.self) private var library
    /// Whether it's over a photo's black.
    var isOnDark = false

    var body: some View {
        let sharing = library.sharing
        Group {
            if sharing.isSlow, let progress = sharing.progress {
                HStack(spacing: 12) {
                    if progress.total == 1 || isOnDark {
                        ProgressView().controlSize(.small)
                    } else {
                        ProgressRing(fraction: Double(progress.done) / Double(progress.total))
                    }
                    Text(progress.title)
                        .font(.callout.weight(.medium))
                        .monospacedDigit()
                    Button(action: sharing.stop) {
                        // The frame is in the label, so all of it can be clicked.
                        Label("Stop", systemImage: "xmark")
                            .labelStyle(.iconOnly)
                            .frame(width: 32, height: 32)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(isOnDark ? .white : Design.accentText)
                    .help("Stop")
                }
                .foregroundStyle(isOnDark ? .white : Design.ink)
                .padding(.leading, 18)
                .padding(.trailing, 8)
                .padding(.vertical, 5)
                .modifier(BarBackground(isOnDark: isOnDark))
                .transition(.opacity)
            }
        }
        .animation(.default, value: sharing.isSlow)
    }
}

/// Glass, but a plain dark color over a photo: it could be a light one.
private struct BarBackground: ViewModifier {
    let isOnDark: Bool

    func body(content: Content) -> some View {
        if isOnDark {
            content.background(Design.darkPanel, in: .capsule).environment(\.colorScheme, .dark)
        } else {
            content.glassEffect()
        }
    }
}
