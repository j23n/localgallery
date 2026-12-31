import GalleryModel
import MapKit
import SwiftUI

/// What there is to know about a photo: beside it in a wide window, in a sheet
/// in a narrow one.
struct PhotoInspector: View {
    let photo: Photo
    /// Goes down to the versions, and is false again after that.
    @Binding var showsVersions: Bool
    /// Shows the faces on the photo, to name them there.
    let markFaces: () -> Void
    /// Leaves the photo for another screen.
    let open: (Route) -> Void

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    CaptionField(photo: photo)
                    PhotoFacts(photo: photo)
                    Divider()
                    PeoplePart(photo: photo, markFaces: markFaces, open: open)
                    AlbumsPart(photo: photo, open: open)
                    TagsPart(photo: photo, open: open)
                    if !photo.edits.isEmpty {
                        Divider()
                        VersionsPart(photo: photo).id(Self.versions)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, Self.margin)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: showsVersions, initial: true) {
                guard showsVersions else { return }
                showsVersions = false
                // Once the sheet has its place.
                scroll.show(Self.versions)
            }
        }
        .foregroundStyle(Design.ink)
        .background(Design.background)
        .presentationBackground(Design.background)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private static let versions = "versions"

    #if os(macOS)
        private static let margin: CGFloat = 16
    #else
        private static let margin: CGFloat = 28
    #endif
}

/// The caption, which reads like a title and can be changed in place.
private struct CaptionField: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo
    @State private var caption = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        TextField("Caption", text: $caption, prompt: Text("Add a caption"), axis: .vertical)
            .labelsHidden()
            .textFieldStyle(.plain)
            .font(.title3.weight(.semibold))
            .focused($isTyping)
            .onSubmit(save)
            // Before the photo gets the key, and closes.
            .onKeyPress(.escape) {
                isTyping = false
                return .handled
            }
            .onChange(of: isTyping) { if !isTyping { save() } }
            .onAppear { caption = photo.caption }
            .onChange(of: photo.caption) { _, new in if !isTyping { caption = new } }
            .onDisappear(perform: save)
    }

    private func save() {
        if caption != photo.caption { library.send(.setCaption(photo.id, caption)) }
    }
}

/// When and where it was taken, and its file.
private struct PhotoFacts: View {
    let photo: Photo
    @State private var isDating = false
    @State private var placing: PlaceQuestion?
    /// The photo whose place is on a map. Apple sends the map, and so learns
    /// the area. That's why it takes a tap for each photo.
    @State private var mapped: EntityID?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            date
            spot
            file
        }
        .sheet(item: $placing) { PlacePicker(question: $0) }
        .sheet(isPresented: $isDating) { DateSheet(photo: photo) }
    }

    private var date: some View {
        Button {
            isDating = true
        } label: {
            HStack(alignment: .firstTextBaseline) {
                PhotoFact(symbol: "calendar", title: photo.taken.map(Words.weekday) ?? "Add a Date…") {
                    if let taken = photo.taken { Text(Words.time(taken)) }
                }
                if photo.taken != nil {
                    Image(systemName: "pencil").foregroundStyle(Design.ink3).accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Change the date and time")
    }

    @ViewBuilder private var spot: some View {
        Button {
            placing = PlaceQuestion(photos: [photo.id], place: photo.place)
        } label: {
            HStack(alignment: .firstTextBaseline) {
                PhotoFact(symbol: "mappin.and.ellipse", title: photo.place.map(Words.place) ?? "Add a Place…") {
                    if photo.placeOrigin == .nearby { Text("From photos around that time") }
                }
                if photo.place != nil {
                    Image(systemName: "pencil").foregroundStyle(Design.ink3).accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Change the place")
        if let place = photo.place {
            if mapped != photo.id {
                Button("Show on a Map") { mapped = photo.id }
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .foregroundStyle(Design.accentText)
                    .font(.callout)
                    .padding(.leading, 32)
            } else {
                PlaceMap(place: place)
            }
        }
    }

    private var file: some View {
        PhotoFact(symbol: photo.kind == .video ? "film" : "photo", title: photo.name) {
            Text(Words.size(photo))
            if let camera = photo.camera { Text(camera) }
            if !photo.onDevice.contains(.original) {
                Label("Original not on this device", systemImage: "arrow.down.circle")
            }
        }
    }
}

private struct PlaceMap: View {
    let place: Place

    var body: some View {
        let point = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        Map(
            initialPosition: .region(
                MKCoordinateRegion(center: point, latitudinalMeters: 8000, longitudinalMeters: 8000)),
            interactionModes: []
        ) { Marker("", coordinate: point) }
        .frame(height: 140)
        .clipShape(.rect(cornerRadius: 10))
        .accessibilityLabel("Map of where the photo was taken")
    }
}

/// Changes when a photo was taken, on the clock of the place it was taken in.
private struct DateSheet: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let photo: Photo
    @State private var date: Date

    init(photo: Photo) {
        self.photo = photo
        _date = State(initialValue: photo.taken?.date ?? photo.added)
    }

    var body: some View {
        NavigationStack {
            DatePicker("Taken", selection: $date)
                .datePickerStyle(.graphical)
                .environment(\.timeZone, zone)
                .labelsHidden()
                .padding()
                .navigationTitle("Date and Time")
                .inlineTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            let offset = photo.taken?.offset ?? zone.secondsFromGMT(for: date)
                            library.send(.setTaken(photo.id, CaptureDate(date: date, offset: offset)))
                            dismiss()
                        }
                    }
                }
        }
        .presentationDetents([.large])
    }

    private var zone: TimeZone { photo.taken?.timeZone ?? .current }
}
