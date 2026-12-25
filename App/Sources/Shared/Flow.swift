import SwiftUI

/// Puts views next to each other and goes on in the next row when one is full.
struct Flow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let places = Self.places(sizes(subviews, in: width), in: width, spacing: spacing)
        return CGSize(width: places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = Self.places(sizes(subviews, in: bounds.width), in: bounds.width, spacing: spacing)
        for (view, place) in zip(subviews, places) {
            view.place(
                at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY),
                proposal: ProposedViewSize(place.size))
        }
    }

    /// A view that's too wide for a row of its own gets the row's width.
    private func sizes(_ subviews: Subviews, in width: CGFloat) -> [CGSize] {
        subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            return size.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : size
        }
    }

    static func places(_ sizes: [CGSize], in width: CGFloat, spacing: CGFloat) -> [CGRect] {
        var places: [CGRect] = []
        var corner = CGPoint.zero
        var height: CGFloat = 0
        for size in sizes {
            if corner.x > 0, corner.x + size.width > width {
                corner = CGPoint(x: 0, y: corner.y + height + spacing)
                height = 0
            }
            places.append(CGRect(origin: corner, size: size))
            corner.x += size.width + spacing
            height = max(height, size.height)
        }
        return places
    }
}
