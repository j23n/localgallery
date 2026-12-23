import SwiftUI
struct Album: Identifiable { let id: String; var name: String }
enum Pick: Hashable { case a, album(String) }
struct Bunch: Identifiable { let id: String; var title: String; var albums: [Album] }

struct SectionTabs: TabContent {
    typealias TabValue = Pick
    let group: Bunch
    var body: some TabContent<Pick> {
        TabSection(group.title) {
            ForEach(group.albums) { album in
                Tab(album.name, systemImage: "photo.stack", value: Pick.album(album.id)) { Text(album.name) }
            }
        }
    }
}

struct V: View {
    @State private var pick = Pick.a
    var groups: [Bunch] = []
    var body: some View {
        TabView(selection: $pick) {
            Tab("A", systemImage: "heart", value: Pick.a) { Text("a") }
            tabs
        }
    }
    @TabContentBuilder<Pick> var tabs: some TabContent<Pick> {
        ForEach(groups) { group in SectionTabs(group: group) }
    }
}
