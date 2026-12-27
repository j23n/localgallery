import CoreImage
import GalleryModel
import Observation
import SwiftUI

/// Holds the steps while they change and draws the picture again after each one.
@MainActor @Observable
final class EditorModel {
    private struct Base: @unchecked Sendable { let image: CIImage }

    let photo: Photo
    /// The finished picture the steps start from, or nil for the original.
    let base: EditID?
    var steps: EditSteps { didSet { if steps != oldValue { draw() } } }
    /// While cropping, the whole picture shows under the frame.
    var showsWhole = false { didSet { if showsWhole != oldValue { draw() } } }
    /// While someone holds the button, the picture shows without the steps.
    var showsOriginal = false { didSet { if showsOriginal != oldValue { draw() } } }
    private(set) var bitmap: Bitmap?
    private(set) var failure: String?
    private(set) var isSaving = false
    /// The steps that are saved.
    private var start: EditSteps

    @ObservationIgnored private var image: Base?
    @ObservationIgnored private var drawing: Task<Void, Never>?
    @ObservationIgnored private var isStale = false

    init(photo: Photo) {
        self.photo = photo
        let shown = photo.shown
        // A finished picture has no steps to go on with, so it becomes the base.
        base = shown.map { $0.steps == nil ? $0.id : $0.base } ?? nil
        start = shown?.steps ?? EditSteps()
        steps = shown?.steps ?? EditSteps()
    }

    var isChanged: Bool { steps.cleaned != start.cleaned }
    /// Whether changes would be lost if the editor closed now.
    var isUnsaved: Bool { isChanged && !isSaving }

    /// Returns whether the library has the changes now. It says itself why not.
    func save(to library: LibraryModel) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        let saved = steps
        let cleaned = saved.cleaned
        // Without steps the photo looks like its base again, so no new version is needed.
        let change: LibraryChange =
            cleaned.isEmpty ? .showEdit(photo.id, base) : .saveEdit(photo.id, cleaned, base: base)
        guard await library.perform(change) else { return false }
        start = saved
        return true
    }

    func discard() { steps = start }

    func load(from library: any Library) async {
        guard image == nil else { return }
        do {
            let data = try await library.picture(of: photo.id, edit: base, size: .preview)
            image = await Task.detached { Renderer.image(from: data).map(Base.init) }.value
            if image == nil { failure = "This picture can’t be read." }
            draw()
        } catch {
            failure = error.localizedDescription
        }
    }

    /// Draws the newest steps, and skips the ones in between while it's busy.
    private func draw() {
        isStale = true
        guard drawing == nil, let image else { return }
        drawing = Task {
            while isStale {
                isStale = false
                var steps = showsOriginal ? EditSteps() : steps
                if showsWhole { steps.crop = nil }
                let wanted = steps
                bitmap = await Task.detached { Renderer.bitmap(wanted, of: image.image, longestSide: 1600) }.value
            }
            drawing = nil
        }
    }
}

struct EditorView: View {
    enum Tool: String, CaseIterable {
        case light = "Light"
        case color = "Color"
        case crop = "Crop"
    }

    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(SectionChoice.self) private var choice
    @Environment(\.horizontalSizeClass) private var width
    let close: () -> Void
    @State private var editor: EditorModel
    @State private var tool = Tool.light

    init(photo: Photo, close: @escaping () -> Void) {
        self.close = close
        _editor = State(initialValue: EditorModel(photo: photo))
    }

    var body: some View {
        let layout = width == .compact ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            canvas
            panel
                .frame(maxWidth: width == .compact ? .infinity : 300)
                .background(Design.darkPanel, ignoresSafeAreaEdges: Design.darkEdges)
                .environment(\.colorScheme, .dark)
        }
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: close)
                    #if os(iOS)
                        .foregroundStyle(.white)
                    #endif
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(action: save) { Text("Done").foregroundStyle(Design.ink) }
                    .buttonStyle(.glassProminent)
                    .tint(Design.accent)
                    .disabled(!editor.isUnsaved)
            }
        }
        .task { await editor.load(from: library.library) }
        .onChange(of: tool) { editor.showsWhole = tool == .crop }
        .onChange(of: editor.isChanged) { if editor.isChanged { app.editorChanged(editor) } }
        .onAppear { choice.editorOpened(editor) }
        .onDisappear {
            app.editorClosed(editor)
            choice.editorClosed(editor)
        }
    }

    private var canvas: some View {
        VStack(spacing: 14) {
            picture.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("Hold to See Original")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(.white.opacity(editor.showsOriginal ? 0.3 : 0.16), in: .capsule)
                .onLongPressGesture(minimumDuration: 60) {
                } onPressingChanged: {
                    editor.showsOriginal = $0
                }
                .accessibilityAddTraits(.isToggle)
                .accessibilityAction { editor.showsOriginal.toggle() }
        }
        .padding([.horizontal, .top], 24)
        .padding(.bottom, 14)
        .background(Design.dark, ignoresSafeAreaEdges: Design.darkEdges)
    }

    private var picture: some View {
        ZStack {
            if let bitmap = editor.bitmap {
                Image(decorative: bitmap.image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .overlay {
                        if tool == .crop, !editor.showsOriginal { CropFrame(crop: crop) }
                    }
            } else if let failure = editor.failure {
                Text(failure).foregroundStyle(.white)
            } else {
                ProgressView().tint(.white)
            }
        }
    }

    private var panel: some View {
        VStack(spacing: 18) {
            Picker("Tool", selection: $tool) {
                ForEach(Tool.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            ZStack(alignment: .top) {
                // The tallest one keeps the photo above in its place.
                if width == .compact { controls(.light).hidden() }
                controls(tool)
            }
            if width != .compact { Spacer(minLength: 0) }
            Button("Back to the Original") { editor.steps = EditSteps() }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Design.accent)
                .disabled(editor.steps.cleaned.isEmpty)
            if width != .compact {
                Text("Done saves a new version. The original and every earlier version stay.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.65))
            }
        }
        .padding(18)
        .foregroundStyle(.white)
    }

    private func controls(_ tool: Tool) -> some View {
        VStack(spacing: 18) {
            switch tool {
            case .light:
                slider("Exposure", light(\.exposure))
                slider("Contrast", light(\.contrast))
                slider("Highlights", light(\.highlights))
                slider("Shadows", light(\.shadows))
            case .color:
                slider("Warmth", color(\.warmth))
                slider("Saturation", color(\.saturation))
                Toggle("Black and White", isOn: isMono).tint(Design.accent)
            case .crop:
                slider("Straighten", degrees, in: -45...45)
                HStack {
                    Button("Turn", systemImage: "rotate.right") { editor.steps = editor.steps.turned }
                    Spacer()
                    Menu("Shape", systemImage: "aspectratio") {
                        Button("Original") { shape(nil) }
                        Button("Square") { shape(1) }
                        Button("4 : 3") { shape(4.0 / 3) }
                        Button("16 : 9") { shape(16.0 / 9) }
                    }
                    .fixedSize()
                }
            }
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>, in range: ClosedRange<Double> = -1...1) -> some View
    {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(
                    range.upperBound > 1
                        ? "\(value.wrappedValue.formatted(sign.precision(.fractionLength(1))))°"
                        : (value.wrappedValue * 100).formatted(sign.precision(.fractionLength(0)))
                )
                .monospacedDigit()
                .foregroundStyle(Design.accent)
            }
            .font(.subheadline)
            // Filled from the middle, where nothing changes.
            Slider(value: value, in: range, neutralValue: 0) { Text(title) }
                .labelsHidden()
                .tint(Design.accent)
                // A double tap puts it back.
                .simultaneousGesture(TapGesture(count: 2).onEnded { value.wrappedValue = 0 })
        }
    }

    private var sign: FloatingPointFormatStyle<Double> { .number.sign(strategy: .always(includingZero: false)) }

    private func light(_ path: WritableKeyPath<EditSteps.Light, Double> & Sendable) -> Binding<Double> {
        Binding {
            (editor.steps.light ?? .init())[keyPath: path]
        } set: { value in
            var light = editor.steps.light ?? .init()
            light[keyPath: path] = rounded(value)
            editor.steps.light = light
        }
    }

    private func color(_ path: WritableKeyPath<EditSteps.Color, Double> & Sendable) -> Binding<Double> {
        Binding {
            (editor.steps.color ?? .init())[keyPath: path]
        } set: { value in
            var color = editor.steps.color ?? .init()
            color[keyPath: path] = rounded(value)
            editor.steps.color = color
        }
    }

    private var degrees: Binding<Double> {
        Binding {
            editor.steps.angle?.degrees ?? 0
        } set: { value in
            editor.steps.angle = .init(turns: editor.steps.angle?.turns ?? 0, degrees: (value * 10).rounded() / 10)
        }
    }

    private var isMono: Binding<Bool> {
        Binding {
            editor.steps.mono != nil
        } set: {
            editor.steps.mono = $0 ? .init() : nil
        }
    }

    private var crop: Binding<EditSteps.Crop> {
        Binding {
            editor.steps.crop ?? .init(x: 0, y: 0, width: 1, height: 1)
        } set: {
            editor.steps.crop = $0
        }
    }

    private func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    /// The largest frame of this shape, in the middle.
    private func shape(_ ratio: Double?) {
        guard let ratio, let image = editor.bitmap?.image else {
            editor.steps.crop = nil
            return
        }
        let picture = Double(image.width) / Double(image.height)
        let width = min(1, ratio / picture)
        let height = min(1, picture / ratio)
        editor.steps.crop = .init(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }

    private func save() {
        Task { if await choice.save(to: library) { close() } }
    }
}

/// The frame around the part to keep. Drag a corner to change it, or the middle to move it.
private struct CropFrame: View {
    @Binding var crop: EditSteps.Crop
    @State private var start: EditSteps.Crop?

    private enum Corner: CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }
    private static let smallest = 0.08

    var body: some View {
        GeometryReader { space in
            let size = space.size
            let frame = CGRect(
                x: crop.x * size.width, y: crop.y * size.height, width: crop.width * size.width,
                height: crop.height * size.height)
            ZStack {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addRect(frame)
                }
                .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
                Rectangle()
                    .strokeBorder(.white, lineWidth: 1.5)
                    .contentShape(.rect)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
                    .gesture(drag(in: size, move))
                ForEach(Corner.allCases, id: \.self) { corner in
                    Circle()
                        .fill(.white)
                        .frame(width: 16, height: 16)
                        .padding(14)
                        .contentShape(.rect)
                        .position(point(corner, of: frame))
                        .gesture(drag(in: size) { resize(corner, $0, $1, $2) })
                }
            }
        }
        .accessibilityLabel("Crop frame")
    }

    private func point(_ corner: Corner, of frame: CGRect) -> CGPoint {
        switch corner {
        case .topLeft: CGPoint(x: frame.minX, y: frame.minY)
        case .topRight: CGPoint(x: frame.maxX, y: frame.minY)
        case .bottomLeft: CGPoint(x: frame.minX, y: frame.maxY)
        case .bottomRight: CGPoint(x: frame.maxX, y: frame.maxY)
        }
    }

    private func drag(
        in size: CGSize, _ change: @escaping (EditSteps.Crop, Double, Double) -> EditSteps.Crop
    ) -> some Gesture {
        DragGesture(coordinateSpace: .global)
            .onChanged { value in
                let from = start ?? crop
                start = from
                crop = change(from, value.translation.width / size.width, value.translation.height / size.height)
            }
            .onEnded { _ in start = nil }
    }

    private func move(_ from: EditSteps.Crop, _ x: Double, _ y: Double) -> EditSteps.Crop {
        var crop = from
        crop.x = min(1 - from.width, max(0, from.x + x))
        crop.y = min(1 - from.height, max(0, from.y + y))
        return crop
    }

    private func resize(_ corner: Corner, _ from: EditSteps.Crop, _ x: Double, _ y: Double) -> EditSteps.Crop {
        var left = from.x
        var top = from.y
        var right = from.x + from.width
        var bottom = from.y + from.height
        switch corner {
        case .topLeft, .bottomLeft: left = min(right - Self.smallest, max(0, left + x))
        case .topRight, .bottomRight: right = max(left + Self.smallest, min(1, right + x))
        }
        switch corner {
        case .topLeft, .topRight: top = min(bottom - Self.smallest, max(0, top + y))
        case .bottomLeft, .bottomRight: bottom = max(top + Self.smallest, min(1, bottom + y))
        }
        return .init(x: left, y: top, width: right - left, height: bottom - top)
    }
}
