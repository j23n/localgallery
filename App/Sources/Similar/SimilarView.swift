import GalleryModel
import SwiftUI

/// All groups of similar photos that the person hasn't chosen from yet.
struct SimilarView: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        let groups = library.similarGroups
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !groups.isEmpty {
                    Text(summary(groups)).font(.callout).foregroundStyle(Design.ink2)
                }
                TileGrid(size: .similar, spacing: 18) {
                    ForEach(groups) { group in
                        NavigationLink(value: Route.similarGroup(group.id)) { SimilarCard(group: group) }
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(16)
        }
        // Another order starts at the top.
        .id(library.orders.similar)
        .background(Design.background)
        .overlay { if library.isLoaded, groups.isEmpty { nothing } }
        .navigationTitle("Similar Photos")
        .toolbar { if groups.count > 1 { ToolbarItem { SimilarSortMenu() } } }
    }

    private func summary(_ groups: [SimilarGroup]) -> String {
        let photos = groups.reduce(0) { $0 + $1.photos.count }
        return "\(Words.photos(photos)) in \(groups.count == 1 ? "1 group" : "\(groups.count.formatted()) groups"). "
            + "Keep the best of each group and delete the rest."
    }

    private var nothing: some View {
        let tagging = library.state.tagging
        let text =
            if !tagging.isOn {
                "To compare photos, LocalGallery has to look at them. Turn on “Find tags in photos” in the settings."
            } else if tagging.look.waiting > 0 {
                "LocalGallery still has to look at \(Words.photos(tagging.look.waiting))."
            } else {
                "When you take several photos of the same thing in a row, you can choose the best ones here."
            }
        return ContentUnavailableView(
            "No similar photos", systemImage: "square.stack.3d.down.right", description: Text(text))
    }
}

/// A group's first photo on top of others, with how many there are.
struct SimilarCard: View {
    @Environment(LibraryModel.self) private var library
    let group: SimilarGroup

    var body: some View {
        let photos = group.photos.prefix(3).compactMap { library.index.photos[$0] }
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                ForEach(Array(photos.enumerated().reversed()), id: \.element.id) { place, photo in
                    ThumbView(photo: photo, radius: 12)
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Design.background, lineWidth: 1.5) }
                        .scaleEffect(1 - Double(place) * 0.07, anchor: .top)
                        .offset(y: Double(place) * -6)
                }
            }
            .padding(.top, 12)
            VStack(alignment: .leading, spacing: 1) {
                Text(Words.photos(group.photos.count)).font(.subheadline.weight(.semibold))
                if let taken = photos.first?.taken {
                    Text(Words.day(taken)).font(.caption).foregroundStyle(Design.ink2)
                }
            }
            .lineLimit(1)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
