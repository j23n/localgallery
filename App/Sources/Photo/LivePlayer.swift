import AVFoundation
import GalleryModel
import Observation

/// Plays the video of one Live Photo, once each time.
@MainActor @Observable
final class LivePlayer {
    enum Phase { case still, fetching, playing }

    private(set) var phase = Phase.still
    /// Nil until the video is on this device.
    private(set) var player: AVPlayer?
    /// Whether a frame can be shown. Until then, the photo stays.
    var hasFrame = false

    @ObservationIgnored private var library: (any Library)?
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var fetching: Task<Void, Never>?
    @ObservationIgnored private var ending: Task<Void, Never>?
    /// The person may let go before the video is here.
    @ObservationIgnored private var isWanted = false
    @ObservationIgnored private var isMuted = false

    /// Plays from the start, and fetches the video first when it isn't on this
    /// device.
    /// - Parameter fail: Gets a sentence to show when it can't be fetched.
    func play(_ photo: Photo, from library: any Library, isMuted: Bool, fail: @escaping (String) -> Void) {
        guard photo.playsLive, phase == .still else { return }
        self.isMuted = isMuted
        isWanted = true
        if player != nil { return start() }
        phase = .fetching
        guard fetching == nil else { return }
        self.library = library
        fetching = Task {
            do {
                let file = try await library.liveVideo(of: photo.id)
                // The page is gone, or shows another version.
                guard !Task.isCancelled else { return await library.release(file) }
                fetching = nil
                open(file)
                if isWanted { start() }
            } catch {
                guard !Task.isCancelled else { return }
                fetching = nil
                phase = .still
                if isWanted { fail(error.localizedDescription) }
            }
        }
    }

    /// Goes back to the photo. A video that is on its way still comes, for the
    /// next time.
    func stop() {
        isWanted = false
        player?.pause()
        phase = .still
    }

    func mute(_ isMuted: Bool) {
        self.isMuted = isMuted
        player?.isMuted = isMuted
    }

    /// Stops, and deletes the readable copy of the video.
    func close() {
        stop()
        fetching?.cancel()
        fetching = nil
        ending?.cancel()
        ending = nil
        player = nil
        hasFrame = false
        if let file, let library { Task { await library.release(file) } }
        file = nil
    }

    private func open(_ file: URL) {
        self.file = file
        let item = AVPlayerItem(url: file)
        let player = AVPlayer(playerItem: item)
        player.allowsExternalPlayback = false
        self.player = player
        let ends = NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .map { _ in () }
        ending = Task { [weak self] in
            for await _ in ends { self?.stop() }
        }
    }

    private func start() {
        guard let player else { return }
        #if os(iOS)
            // Leaves other apps' music on, and is silent when the iPhone is.
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
        #endif
        player.isMuted = isMuted
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
        phase = .playing
    }
}
