import GalleryModel
import MapKit
import SwiftUI

/// Beside the photo in a wide window, in a sheet in a narrow one.
struct PhotoInspector: View {
    enum Page: String, CaseIterable {
        case details = "Details"
        case versions = "Versions"
    }

    let photo: Photo
    @Binding var page: Page

    var body: some View {
        VStack(spacing: 0) {
            Picker("Page", selection: $page) {
                ForEach(Page.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding()
            switch page {
            case .details: PhotoDetails(photo: photo)
            case .versions: PhotoVersions(photo: photo)
            }
        }
        .background(Design.background)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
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

private struct PhotoDetails: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo
    @State private var caption = ""
    @State private var tag = ""
    @State private var isDating = false
    /// The photo whose place is on a map. Apple sends the map, and so learns
    /// the area. That's why it takes a tap for each photo.
    @State private var mapped: EntityID?
    @FocusState private var isTyping: Bool

    var body: some View {
        Form {
            Section("Caption") {
                TextField("Caption", text: $caption, prompt: Text("Add a caption"), axis: .vertical)
                    .labelsHidden()
                    .focused($isTyping)
                    .onSubmit(saveCaption)
                    .onChange(of: isTyping) { if !isTyping { saveCaption() } }
            }
            Section("Taken") {
                if let taken = photo.taken {
                    Button {
                        isDating = true
                    } label: {
                        Text(Words.taken(taken))
                    }
                    .formButton()
                } else {
                    Button("Add a Date…") { isDating = true }.formButton()
                }
                if let place = photo.place {
                    LabeledContent("Place", value: Words.place(place))
                    if mapped == photo.id {
                        PlaceMap(place: place)
                    } else {
                        Button("Show on a Map") { mapped = photo.id }
                            .formButton()
                            .help("Apple sends the map and learns which area you look at.")
                    }
                }
            }
            if !people.isEmpty {
                Section("People") {
                    ForEach(people) { person in
                        HStack(spacing: 10) {
                            PersonPicture(person: person).frame(width: 32, height: 32)
                            Text(person.name)
                        }
                    }
                }
            }
            if !albums.isEmpty {
                Section("Albums") { ForEach(albums) { Text($0.name) } }
            }
            Section("Tags") {
                ForEach(photo.tags, id: \.self) { tag in
                    HStack {
                        Text(tag.replacing("/", with: " › "))
                        Spacer()
                        Button("Remove \(tag)", systemImage: "xmark") { library.send(.removeTag([photo.id], tag)) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
                TextField("Tag", text: $tag, prompt: Text("Add a tag"))
                    .labelsHidden()
                    .onSubmit {
                        let name = tag.trimmingCharacters(in: .whitespaces)
                        if !name.isEmpty { library.send(.addTag([photo.id], name)) }
                        tag = ""
                    }
            }
            Section("File") {
                LabeledContent("Name", value: photo.name)
                if photo.width > 0 { LabeledContent("Size", value: "\(photo.width) × \(photo.height)") }
                LabeledContent("Original", value: Words.bytes(photo.originalBytes))
                if let camera = photo.camera { LabeledContent("Camera", value: camera) }
                LabeledContent(
                    "On this device", value: photo.onDevice.contains(.original) ? "Original" : "Preview only")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onAppear { caption = photo.caption }
        .onChange(of: photo.caption) { _, new in if !isTyping { caption = new } }
        .onDisappear(perform: saveCaption)
        .sheet(isPresented: $isDating) { DateSheet(photo: photo) }
    }

    private var people: [Person] { photo.people.compactMap { library.index.people[$0] }.filter { !$0.isHidden } }

    private var albums: [Album] {
        library.state.albums.filter { $0.kind == .album && $0.photos.contains(photo.id) }.sorted { $0.name < $1.name }
    }

    private func saveCaption() {
        if caption != photo.caption { library.send(.setCaption(photo.id, caption)) }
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

/// Every kept version. Choosing one shows it on all devices.
private struct PhotoVersions: View {
    @Environment(LibraryModel.self) private var library
    let photo: Photo

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(photo.edits.reversed()) { edit in
                    row(edit.id, Words.steps(edit), Words.author(edit.author))
                }
                row(nil, "Original", photo.name)
                Text("Versions stay as long as the photo does. The original never changes.")
                    .font(.footnote)
                    .foregroundStyle(Design.ink2)
                    .padding(.top, 6)
            }
            .padding()
        }
    }

    private func row(_ edit: EditID?, _ title: String, _ detail: String) -> some View {
        Button {
            if edit != photo.shownEdit { library.send(.showEdit(photo.id, edit)) }
        } label: {
            HStack(spacing: 12) {
                Color.clear
                    .frame(width: 60, height: 60)
                    .overlay { PictureView(key: PictureKey(photo.id, edit: edit, size: .thumb)) }
                    .clipShape(.rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(detail).font(.caption).foregroundStyle(Design.ink2)
                }
                Spacer(minLength: 0)
                ChoiceMark(isOn: edit == photo.shownEdit)
            }
            .padding(10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .card()
        .accessibilityAddTraits(edit == photo.shownEdit ? .isSelected : [])
    }
}
