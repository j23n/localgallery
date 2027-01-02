import GalleryModel
import GalleryPlaces
import SwiftUI

/// The photos of one day on a line, with those from a phone that say where they
/// were taken. When the camera's clock was off, the person picks a photo of each
/// that show the same moment.
struct CameraClock: View {
    @Environment(LibraryModel.self) private var library
    let details: MissingGroupDetails
    /// Whether the photos have their place already. Then there's only the line.
    let isPlaced: Bool
    let isWide: Bool
    @Binding var clocks: [String: Double]
    @Binding var correctsTimes: Bool
    /// A photo of the day that shows. The day itself can change with the clock.
    @State private var shown: EntityID?
    /// The camera whose clock it is, when the day has photos from several.
    @State private var chosenCamera: String?
    @State private var pickedLocated: EntityID?
    @State private var pickedShot: EntityID?
    /// All as wide, so that the cameras' names start below each other.
    @ScaledMetric(relativeTo: .callout) private var symbolWidth: CGFloat = 20

    var body: some View {
        let lines = lines
        if let index = lines.firstIndex(where: { line in shown.map { id in line.day.photos.contains(id) } ?? false })
            ?? lines.indices.first
        {
            let (day, line) = lines[index]
            let camera = camera(of: day)
            VStack(alignment: .leading, spacing: 14) {
                if lines.count > 1 { days(lines.map(\.day), index) }
                if !isPlaced {
                    HStack(spacing: 12) {
                        question(camera)
                        Spacer(minLength: 0)
                        if isWide { stepper(camera) }
                    }
                    strips(day, line, camera)
                }
                labeled {
                    if isWide {
                        VStack(alignment: .leading, spacing: 0) {
                            Color.clear.frame(height: TimelineChart.dots - 10)
                            label(locatedName(line.located)).frame(height: 20)
                            label(name(camera), isCamera: true)
                                .frame(height: TimelineChart.thumb)
                                .padding(.top, TimelineChart.thumbs - TimelineChart.dots - 10)
                        }
                    }
                } content: {
                    TimelineChart(line: line, picked: [pickedShot, pickedLocated].compactMap(\.self))
                        // Larger, the names would cover the dots.
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
                if !isPlaced {
                    if !isWide { stepper(camera) }
                    if clocks[camera] ?? 0 != 0 {
                        labeled {
                        } content: {
                            correction
                        }
                    }
                }
            }
            .padding(16)
            .card()
        }
    }

    /// The days with photos to compare with.
    private var lines: [(day: MissingGroupDetails.Day, line: MissingGroupDetails.Timeline)] {
        details.days.compactMap { day in details.timeline(of: day, isShown: isShown).map { (day, $0) } }
    }

    private func isShown(_ id: EntityID) -> Bool { library.index.photos[id]?.isBrowsable ?? false }

    /// A column for the cameras' names where there's room, as next to the line.
    private func labeled(@ViewBuilder label: () -> some View, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if isWide { VStack(alignment: .leading) { label() }.frame(width: 148, alignment: .leading) }
            content()
        }
    }

    // MARK: The day and the camera

    private func days(_ days: [MissingGroupDetails.Day], _ index: Int) -> some View {
        func step(_ title: String, _ symbol: String, _ step: Int) -> some View {
            Button(title, systemImage: symbol) {
                shown = days[index + step].photos.first
                (pickedShot, pickedLocated) = (nil, nil)
            }
            .labelStyle(.iconOnly)
            .frame(width: 44, height: 32)
            .contentShape(.rect)
            .disabled(!days.indices.contains(index + step))
        }
        return HStack(spacing: 4) {
            Text(days[index].day.map(Words.dayAndMonth) ?? "").font(.headline)
            Spacer()
            step("Day Before", "chevron.left", -1)
            step("Next Day", "chevron.right", 1)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Design.ink)
    }

    private func key(_ id: EntityID) -> String { library.index.photos[id]?.camera ?? "" }

    /// The one with the most photos on that day, until the person picks another.
    private func camera(of day: MissingGroupDetails.Day) -> String {
        let all = cameras(of: day)
        return chosenCamera.flatMap { all.contains($0) ? $0 : nil } ?? all.first ?? ""
    }

    private func cameras(of day: MissingGroupDetails.Day) -> [String] {
        let counts = Dictionary(day.photos.map { (key($0), 1) }, uniquingKeysWith: +)
        return counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
    }

    private func name(_ camera: String) -> String { camera.isEmpty ? "No camera" : camera }

    private func locatedName(_ photos: [LocatedPhoto]) -> String {
        let all = Set(photos.map { key($0.id) })
        return all.count == 1 ? all.first.map { $0.isEmpty ? "With a place" : $0 } ?? "" : "With a place"
    }

    private func label(_ name: String, isCamera: Bool = false) -> some View {
        Label {
            Text(name)
        } icon: {
            Image(systemName: isCamera ? "camera" : name.contains("iPhone") ? "iphone" : "mappin.and.ellipse")
                .frame(width: symbolWidth)
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(Design.ink2)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    // MARK: The same moment

    private func question(_ camera: String) -> some View {
        HStack(spacing: 12) {
            Text("Pick two photos of the same moment").font(.headline)
            if clocks[camera] ?? 0 != 0 || pickedShot != nil || pickedLocated != nil {
                Button("Reset") {
                    clocks[camera] = nil
                    (pickedShot, pickedLocated) = (nil, nil)
                }
                .buttonStyle(.plain)
                .fontWeight(.semibold)
                .foregroundStyle(Design.accentText)
                .frame(minWidth: 44, minHeight: 32)
                .contentShape(.rect)
            }
        }
    }

    @ViewBuilder private func strips(
        _ day: MissingGroupDetails.Day, _ line: MissingGroupDetails.Timeline, _ camera: String
    ) -> some View {
        let moved = clocks[camera] ?? 0
        let all = cameras(of: day)
        let shots = line.shots.filter { key($0.id) == camera }
        let first = shots.first?.time.map { time in line.located.min { abs($0.time - time) < abs($1.time - time) } }
        strip(line.located.map { ($0.id, $0.time) }, picked: pickedLocated, first: first??.id) {
            label(locatedName(line.located))
        } pick: { id in
            pickedLocated = id
            match(line, camera)
        }
        // Under these, the time is what the camera said.
        strip(shots.map { ($0.id, ($0.time ?? 0) - moved) }, picked: pickedShot, first: nil) {
            if all.count > 1 {
                Menu {
                    ForEach(all, id: \.self) { other in
                        Button(name(other)) { (chosenCamera, pickedShot) = (other, nil) }
                    }
                } label: {
                    label(name(camera), isCamera: true)
                }
                .buttonStyle(.plain)
            } else {
                label(name(camera), isCamera: true)
            }
        } pick: { id in
            pickedShot = id
            match(line, camera)
        }
    }

    private func match(_ line: MissingGroupDetails.Timeline, _ camera: String) {
        guard let located = line.located.first(where: { $0.id == pickedLocated }),
            let time = line.shots.first(where: { $0.id == pickedShot })?.time
        else { return }
        move(camera, by: located.time - time)
    }

    private func move(_ camera: String, by seconds: Double) {
        // The day goes with the photos.
        if shown == nil || pickedShot != nil { shown = pickedShot ?? lines.first?.day.photos.first }
        withAnimation(.snappy) { clocks[camera, default: 0] += seconds }
    }

    private func strip(
        _ photos: [(id: EntityID, time: Double)], picked: EntityID?, first: EntityID?,
        @ViewBuilder label: () -> some View, pick: @escaping (EntityID?) -> Void
    ) -> some View {
        let size: CGFloat = isWide ? 52 : 64
        let label = label()
        return VStack(alignment: .leading, spacing: 6) {
            if !isWide { label }
            labeled {
                label.frame(height: size)
            } content: {
                ScrollViewReader { scroll in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 6) {
                            ForEach(photos, id: \.id) { id, time in
                                if let photo = library.index.photos[id] {
                                    cell(photo, time, size, isPicked: id == picked) { pick(id == picked ? nil : id) }
                                }
                            }
                        }
                        // For the frame around a picked one.
                        .padding(3)
                    }
                    .scrollIndicators(.never)
                    .frame(height: size + 26)
                    .onAppear { if let first { scroll.scrollTo(first, anchor: .center) } }
                }
            }
        }
    }

    private func cell(
        _ photo: Photo, _ time: Double, _ size: CGFloat, isPicked: Bool, pick: @escaping () -> Void
    ) -> some View {
        Button(action: pick) {
            VStack(spacing: 4) {
                ThumbView(photo: photo, radius: 8)
                    .frame(width: size, height: size)
                    .overlay {
                        if isPicked {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(Design.accent, lineWidth: 3).padding(-3)
                        }
                    }
                Text(Words.clock(time)).font(.caption2).foregroundStyle(Design.ink2).lineLimit(1).fixedSize()
                    // Larger, it would run into the next one.
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .frame(width: size)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Words.clock(time))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    // MARK: The clock

    private func stepper(_ camera: String) -> some View {
        func step(_ title: String, _ symbol: String, _ seconds: Double) -> some View {
            Button(title, systemImage: symbol) { move(camera, by: seconds) }
                .labelStyle(.iconOnly)
                .fontWeight(.semibold)
                .frame(width: MainButtonStyle.height + 6, height: MainButtonStyle.height)
                .contentShape(.rect)
        }
        return HStack(spacing: 0) {
            step("15 Minutes Earlier", "minus", -900)
            Text(Self.words(clocks[camera] ?? 0)).fontWeight(.semibold).monospacedDigit().lineLimit(1)
                .frame(minWidth: 84, maxWidth: isWide ? nil : .infinity)
            step("15 Minutes Later", "plus", 900)
        }
        .buttonStyle(.plain)
        .background(Design.grouped, in: .capsule)
    }

    /// Such as "+2 h" or "−1 h 15 min".
    static func words(_ seconds: Double) -> String {
        let minutes = Int((abs(seconds) / 60).rounded())
        guard minutes > 0 else { return "0 h" }
        let parts = [(minutes / 1440, "d"), (minutes / 60 % 24, "h"), (minutes % 60, "min")]
        let text = parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " ")
        return (seconds > 0 ? "+" : "−") + text
    }

    private var correction: some View {
        Button {
            correctsTimes.toggle()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: correctsTimes ? "checkmark.square.fill" : "square").font(.title3)
                    .foregroundStyle(correctsTimes ? Design.accentText : Design.ink3)
                Text("Correct the times of these photos too")
            }
            .frame(minHeight: 32)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(correctsTimes ? .isSelected : [])
    }
}

/// A dot for each photo with a place, over pictures of the others, in the colors
/// of the places where someone was.
private struct TimelineChart: View {
    @Environment(LibraryModel.self) private var library
    let line: MissingGroupDetails.Timeline
    let picked: [EntityID]
    @State private var width: CGFloat = 0

    /// The middle of the dots, the top of the pictures, and their size.
    static let dots: CGFloat = 46, thumbs: CGFloat = 64, thumb: CGFloat = 38
    private static let height = thumbs + thumb + 10
    private static let colors = [
        Design.soft, Color(red: 0.867, green: 0.898, blue: 0.867), Color(red: 0.875, green: 0.886, blue: 0.918),
        Color(red: 0.925, green: 0.875, blue: 0.890),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Design.grouped
                bands
                ForEach(line.located) { photo in
                    let isPicked = picked.contains(photo.id)
                    let size: CGFloat = isPicked ? 18 : 12
                    Circle().fill(Design.accentText)
                        .overlay { if isPicked { Circle().strokeBorder(.white, lineWidth: 2) } }
                        .frame(width: size, height: size)
                        .offset(x: x(photo.time) - size / 2, y: Self.dots - size / 2)
                        .zIndex(isPicked ? 1 : 0)
                }
                ForEach(width > 0 ? line.spread(Int(width / 8)) : []) { shot in
                    if let photo = library.index.photos[shot.id] {
                        ThumbView(photo: photo, radius: 7)
                            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white, lineWidth: 1.5) }
                            .frame(width: Self.thumb, height: Self.thumb)
                            .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                            .offset(x: inside(x(shot.time ?? line.start), Self.thumb), y: Self.thumbs)
                    }
                }
            }
            .frame(height: Self.height)
            .clipShape(.rect(cornerRadius: 12))
            hours
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .accessibilityElement()
        .accessibilityLabel("Timeline")
        .accessibilityValue(line.bands.map { Words.place($0.place) }.joined(separator: ", "))
    }

    private func x(_ time: Double) -> CGFloat { line.spot(time) * width }

    /// Where something starts that's around a spot, but never goes past the ends.
    private func inside(_ middle: CGFloat, _ size: CGFloat) -> CGFloat {
        max(0, min(width - size, middle - size / 2))
    }

    private var bands: some View {
        let names = line.bands.map { Words.town($0.place) }
        let order = names.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return ForEach(Array(zip(line.bands, names).enumerated()), id: \.offset) { _, item in
            let (band, name) = item
            let room = x(band.end) - x(band.start)
            Self.colors[(order.firstIndex(of: name) ?? 0) % Self.colors.count]
                .overlay(alignment: .topLeading) {
                    if room > 60 {
                        Text(name).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75).padding(
                            .horizontal, 10
                        )
                        .padding(.top, 8)
                    }
                }
                .frame(width: max(0, room - 1), height: Self.height)
                .offset(x: x(band.start))
        }
    }

    private var hours: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(line.hours(max(3, Int(width / 80))), id: \.self) { time in
                let middle = x(time)
                let size: CGFloat = 60
                Text(Words.hour(time))
                    .frame(
                        width: size,
                        alignment: middle < size / 2 ? .leading : middle > width - size / 2 ? .trailing : .center
                    )
                    .offset(x: inside(middle, size))
            }
        }
        .font(.caption)
        .foregroundStyle(Design.ink2)
        .frame(height: 16)
    }
}
