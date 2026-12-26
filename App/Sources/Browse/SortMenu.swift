import GalleryModel
import SwiftUI

/// Sorts the photos of a grid.
struct SortMenu: View {
    @Environment(LibraryModel.self) private var library
    let source: PhotoSource

    var body: some View {
        let order = library.order(of: source)
        Menu("Sort", systemImage: "arrow.up.arrow.down") {
            Picker(
                "Sort By",
                selection: Binding {
                    order.key
                } set: {
                    if $0 != order.key { library.setOrder(PhotoOrder($0), of: source) }
                }
            ) {
                ForEach(library.sortKeys(for: source), id: \.self) { Text(Words.sortKey($0)) }
            }
            .pickerStyle(.inline)
            if order.key != .album {
                Picker(
                    "Order",
                    selection: Binding {
                        order.isAscending
                    } set: {
                        library.setOrder(PhotoOrder(order.key, isAscending: $0), of: source)
                    }
                ) {
                    let start = PhotoOrder(order.key).isAscending
                    ForEach([start, !start], id: \.self) { isAscending in
                        Text(Words.order(PhotoOrder(order.key, isAscending: isAscending))).tag(isAscending)
                    }
                }
                .pickerStyle(.inline)
            }
        }
        .help("Sort")
    }
}

/// Sorts the groups of similar photos.
struct SimilarSortMenu: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        @Bindable var orders = library.orders
        Menu("Sort", systemImage: "arrow.up.arrow.down") {
            Picker("Sort By", selection: $orders.similar) {
                ForEach(SimilarOrder.allCases, id: \.self) { Text(Words.order($0)) }
            }
            .pickerStyle(.inline)
        }
        .help("Sort")
    }
}

extension Words {
    static func sortKey(_ key: PhotoOrder.Key) -> String {
        switch key {
        case .album: "Album Order"
        case .taken: "Date Taken"
        case .added: "Date Added"
        case .size: "File Size"
        case .name: "Name"
        }
    }

    static func order(_ order: PhotoOrder) -> String {
        switch order.key {
        case .album: "Album Order"
        case .taken, .added: order.isAscending ? "Oldest First" : "Newest First"
        case .size: order.isAscending ? "Smallest First" : "Largest First"
        case .name: order.isAscending ? "A to Z" : "Z to A"
        }
    }

    static func order(_ order: SimilarOrder) -> String {
        switch order {
        case .newest: "Newest First"
        case .oldest: "Oldest First"
        case .most: "Most Photos First"
        case .fewest: "Fewest Photos First"
        }
    }
}
