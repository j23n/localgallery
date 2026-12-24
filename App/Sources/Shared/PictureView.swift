import GalleryModel
import SwiftUI

/// A photo's picture. It fills or fits the space it gets.
struct PictureView: View {
    @Environment(LibraryModel.self) private var library
    let key: PictureKey
    var contentMode = ContentMode.fill
    /// Shows this size until the wanted one is there.
    var placeholder: PictureSize?

    @State private var loaded: (key: PictureKey, bitmap: Bitmap)?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let bitmap = shown {
                Image(decorative: bitmap.image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if failed {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(Design.ink3)
                    .accessibilityLabel("This picture can’t be shown")
            } else if contentMode == .fill {
                Design.grouped
            }
        }
        .task(id: key) { await load() }
        // A lazy stack keeps the state of what has scrolled away. The cache
        // has the picture for when it comes back.
        .onDisappear { loaded = nil }
    }

    private var shown: Bitmap? {
        if let loaded, loaded.key == key { return loaded.bitmap }
        if let cached = library.pictures.cached(key) { return cached }
        if let placeholder {
            var smaller = key
            smaller.size = placeholder
            if let cached = library.pictures.cached(smaller) { return cached }
        }
        // Keeps the last version on the screen while the next one loads.
        if let loaded, loaded.key.photo == key.photo { return loaded.bitmap }
        return nil
    }

    private func load() async {
        failed = false
        do {
            let bitmap = try await library.pictures.bitmap(key)
            // Decoding doesn't stop halfway, so it can end after the view is gone.
            guard !Task.isCancelled else { return }
            loaded = (key, bitmap)
        } catch is CancellationError {
        } catch {
            failed = !Task.isCancelled
        }
    }
}

/// A square of a photo that fills its cell.
struct ThumbView: View {
    let photo: Photo
    var radius: CGFloat = 0

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { PictureView(key: PictureKey(photo, size: .thumb)) }
            .clipShape(.rect(cornerRadius: radius))
            .contentShape(.rect(cornerRadius: radius))
    }
}
