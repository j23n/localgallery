import SwiftUI

/// What the parts of a photo's details are made of.
enum DetailsStyle {
    #if os(macOS)
        static let button: CGFloat = 26
        static let face: CGFloat = 54
        static let chipPadding = EdgeInsets(top: 4, leading: 11, bottom: 4, trailing: 11)
    #else
        static let button: CGFloat = 44
        static let face: CGFloat = 62
        static let chipPadding = EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
    #endif
}

/// A heading with what's below it. Its plus adds something.
struct DetailsPart<Add: View, Content: View>: View {
    let title: String
    @ViewBuilder let add: Add
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                add
            }
            .frame(minHeight: DetailsStyle.button)
            content
        }
    }
}

/// The plus beside a heading.
struct AddButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "plus")
                .labelStyle(.iconOnly)
                .fontWeight(.semibold)
                .foregroundStyle(Design.accentText)
                .frame(width: DetailsStyle.button, height: DetailsStyle.button, alignment: .trailing)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

/// One fact about the photo: a symbol, the fact, and what else there is to say.
struct PhotoFact<Detail: View>: View {
    let symbol: String
    let title: String
    @ViewBuilder let detail: Detail

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Design.accentText)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                detail
                    .font(.callout)
                    .foregroundStyle(Design.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// An album or a tag. A click opens its menu.
struct Chip<Actions: View>: View {
    let title: String
    /// Whether the app found it, and nobody has confirmed it.
    var isFound = false
    @ViewBuilder let actions: Actions

    var body: some View {
        Menu {
            actions
        } label: {
            HStack(spacing: 5) {
                if isFound { Image(systemName: "sparkles").foregroundStyle(Design.accentText).imageScale(.small) }
                Text(title).lineLimit(1).foregroundStyle(isFound ? Design.ink2 : Design.ink)
            }
            .padding(DetailsStyle.chipPadding)
            .background(isFound ? .clear : Design.card, in: .capsule)
            .overlay { Capsule().strokeBorder(Design.ink.opacity(isFound ? 0.22 : 0.12)) }
            .contentShape(.capsule)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel(isFound ? "\(title), found by LocalGallery" : title)
    }
}
