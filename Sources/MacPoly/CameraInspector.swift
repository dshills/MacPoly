import PolyCore
import PolyEvaluation
import SwiftUI
import simd

@MainActor
private func change(_ editor: DocumentEditorState, _ id: ObjectID, _ camera: CameraData, _ edit: (inout CameraData) -> Void) {
    var copy = camera
    edit(&copy)
    guard copy != camera else { return }
    editor.sharing.change(.updateCamera(objectID: id, camera: copy), in: editor)
}

/// Everything about one camera, the common choices first.
struct CameraInspector: View {
    let editor: DocumentEditorState
    let id: ObjectID
    let camera: CameraData
    /// Opens the sensor details, for pictures of the interface.
    var showsSensor = false

    var body: some View {
        StudioSection("Camera", systemImage: "video", open: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    let looking = editor.editorCamera.activeSceneCameraID == id
                    Button { if looking { editor.toggleActiveSceneCameraView() } else { editor.lookThrough(id) } } label: {
                        Text(looking ? "Leave View" : "Look Through").frame(maxWidth: .infinity)
                    }
                    let final = editor.snapshot.renderSettings.activeCameraID == id
                    Button { _ = editor.commit(.setActiveCamera(id)) } label: {
                        Text(final ? "Final Shot" : "Use for Shot").frame(maxWidth: .infinity)
                    }
                    .disabled(final)
                    .help(final ? "This camera takes the final picture" : "Render the final picture with this camera")
                }
                CameraLensControls(editor: editor, objectID: id, camera: camera, showsSensor: showsSensor)
                Toggle("Move the camera with my view", isOn: bind(\.lockedToView))
                    .shared("lockedToView")
                    .help("While you look through this camera, orbiting, panning and zooming move it")
            }
            .font(.system(size: 12))
        }
        StudioSection("Focus", systemImage: "scope", open: true) {
            CameraFocusControls(editor: editor, objectID: id, camera: camera)
        }
        StudioSection("Camera View", systemImage: "viewfinder", count: camera.viewfinder.backdrops.count) {
            CameraViewControls(editor: editor, id: id, camera: camera)
        }
    }

    private func bind(_ path: WritableKeyPath<CameraData, Bool>) -> Binding<Bool> {
        Binding(get: { camera[keyPath: path] }, set: { value in change(editor, id, camera) { $0[keyPath: path] = value } })
    }
}

/// A number with a unit that commits when editing ends.
private struct LensField: View {
    let title: String
    /// What a screen reader says where the title alone needs its surroundings.
    var spokenTitle: String?
    let unit: String
    let value: Double
    let range: ClosedRange<Double>
    let identifier: String
    let commit: (Double) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 12)).fixedSize()
            Spacer(minLength: 4)
            TextField(title, value: Binding(get: { value }, set: { new in
                let clamped = min(max(new, range.lowerBound), range.upperBound)
                if clamped.isFinite, clamped != value { commit(clamped) }
            }), format: .number.precision(.fractionLength(0...3)))
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .frame(width: 72)
            .accessibilityLabel((spokenTitle ?? title) + (unit.isEmpty ? "" : ", \(unit)"))
            .accessibilityIdentifier(identifier)
            if !unit.isEmpty { Text(unit).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 22, alignment: .leading) }
        }
    }
}

// MARK: - Lens

struct CameraLensControls: View {
    let editor: DocumentEditorState
    let objectID: ObjectID
    let camera: CameraData
    @State var showsSensor = false
    @Environment(\.studioColors) private var colors

    private static let lenses = [(24.0, "Wide"), (35, "Natural"), (50, "Normal"), (85, "Portrait"), (135, "Close")]
    private static let sensors: [(name: String, width: Double, height: Double)] = [
        ("Full Frame", 36, 24), ("Super 35", 24.89, 18.66), ("APS-C", 23.6, 15.7), ("Micro Four Thirds", 17.3, 13),
        ("1 Inch", 13.2, 8.8), ("Medium Format", 43.8, 32.9), ("IMAX 70 mm", 70.41, 52.63), ("Phone", 9.8, 7.3)
    ]

    var body: some View {
        let optics = camera.optics, aspect = editor.snapshot.renderSettings.aspectRatio
        VStack(alignment: .leading, spacing: 9) {
            switch camera.projection {
            case .perspective(let length):
                // Named by what they show, so that the names hold on every sensor.
                let full = optics.fullFrameFocalLengthMM(length, aspectRatio: aspect)
                HStack(spacing: 4) {
                    ForEach(Self.lenses.indices, id: \.self) { index in
                        let lens = Self.lenses[index]
                        let own = lens.0 * length / full
                        LensButton(length: Int(own.rounded()), name: lens.1, chosen: abs(full - lens.0) < 1) { setLength(own) }
                    }
                }
                LensSlider(title: "Lens", value: length, range: 8...400, text: "\(Int(length.rounded())) mm", dragging: drag) { setLength($0) }
                    .shared("projection.perspective.focalLengthMM")
                    .help("Longer lenses show less of the scene, closer")
            case .orthographic(let width):
                LensSlider(title: "Width", value: width, range: 0.1...200, text: editor.snapshot.displayUnit.spoken(width), dragging: drag) { value in
                    change(editor, objectID, camera) { $0.projection = .orthographic(width: value) }
                }
            }
            Toggle("No perspective", isOn: Binding(
                get: { if case .orthographic = camera.projection { true } else { false } },
                set: { flat in change(editor, objectID, camera) { $0.projection = flat ? .orthographic(width: 8) : .perspective(focalLengthMM: 50) } }))
                .shared("projection")
                .help("Parallel lines stay parallel, as in a technical drawing")
            DisclosureGroup(isExpanded: $showsSensor) {
                VStack(alignment: .leading, spacing: 8) {
                    sensor(optics)
                    HStack(spacing: 14) {
                        ShiftPad(shift: SIMD2(optics.shiftX, optics.shiftY), aspect: aspect, dragging: drag) { value in
                            set { $0.shiftX = value.x; $0.shiftY = value.y }
                        }
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text("Shift").foregroundStyle(.secondary)
                                Spacer()
                                if optics.shiftX != 0 || optics.shiftY != 0 {
                                    Button { set { $0.shiftX = 0; $0.shiftY = 0 } } label: { Image(systemName: "arrow.counterclockwise") }
                                        .buttonStyle(.plain).help("Put the picture back in the middle").accessibilityLabel("Reset shift")
                                        .accessibilityIdentifier("macpoly.camera.shiftReset")
                                }
                            }
                            LensField(title: "Right", spokenTitle: "Shift right", unit: "", value: optics.shiftX, range: CameraOptics.shiftRange,
                                      identifier: "macpoly.camera.shiftX") { value in set { $0.shiftX = value } }.shared("optics.shiftX")
                            LensField(title: "Up", spokenTitle: "Shift up", unit: "", value: optics.shiftY, range: CameraOptics.shiftRange,
                                      identifier: "macpoly.camera.shiftY") { value in set { $0.shiftY = value } }.shared("optics.shiftY")
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(.top, 6)
            } label: {
                HStack {
                    Text("Sensor and Shift").font(.system(size: 12, weight: .medium))
                    Spacer()
                    Text(sensorName).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture { showsSensor.toggle() }
                // On the whole group, this name would replace the names of everything inside it.
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("macpoly.camera.sensorDetails")
            }
        }
        .font(.system(size: 12))
    }

    private var sensorName: String {
        Self.sensors.first { $0.width == camera.optics.sensorWidthMM && $0.height == camera.optics.sensorHeightMM }?.name ?? "Custom"
    }

    @ViewBuilder private func sensor(_ optics: CameraOptics) -> some View {
        if case .perspective = camera.projection {
            Menu(sensorName) {
                ForEach(Self.sensors.indices, id: \.self) { index in
                    let size = Self.sensors[index]
                    Button("\(size.name)   \(size.width.formatted()) × \(size.height.formatted()) mm") {
                        set { $0.sensorWidthMM = size.width; $0.sensorHeightMM = size.height }
                    }
                }
            }
            .help("The size of the film or chip in the real camera")
            .accessibilityIdentifier("macpoly.camera.sensor")
            LensField(title: "Width", unit: "mm", value: optics.sensorWidthMM, range: CameraOptics.sensorRange,
                      identifier: "macpoly.camera.sensorWidth") { value in set { $0.sensorWidthMM = value } }.shared("optics.sensorWidthMM")
            LensField(title: "Height", unit: "mm", value: optics.sensorHeightMM, range: CameraOptics.sensorRange,
                      identifier: "macpoly.camera.sensorHeight") { value in set { $0.sensorHeightMM = value } }.shared("optics.sensorHeightMM")
            LensField(title: "Squeeze", unit: "×", value: optics.squeeze, range: CameraOptics.squeezeRange,
                      identifier: "macpoly.camera.squeeze") { value in set { $0.squeeze = value } }.shared("optics.squeeze")
                .help("Wide-screen (anamorphic) lenses fit a wider picture on the sensor. Common ones have 2, 1.8 or 1.33. Ordinary lenses have 1")
        }
        Picker("Fits", selection: Binding(get: { optics.fit }, set: { value in set { $0.fit = value } })) {
            Text("Longer Side").tag(SensorFit.automatic)
            Text("Width").tag(SensorFit.horizontal)
            Text("Height").tag(SensorFit.vertical)
        }
        .shared("optics.fit")
        .help("Which side of the picture the sensor size is measured along")
        .accessibilityIdentifier("macpoly.camera.sensorFit")
    }

    private func drag(_ moving: Bool) { editor.sharing.drag(moving, in: editor) }

    private func setLength(_ value: Double) {
        change(editor, objectID, camera) { $0.projection = .perspective(focalLengthMM: (value * 10).rounded() / 10) }
    }

    private func set(_ edit: (inout CameraOptics) -> Void) { change(editor, objectID, camera) { edit(&$0.optics) } }
}

/// A slider whose steps feel even from the smallest to the largest value.
private struct LensSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let text: String
    var reversed = false
    let dragging: (Bool) -> Void
    let set: (Double) -> Void

    var body: some View {
        let low = log(range.lowerBound), high = log(range.upperBound)
        HStack(spacing: 8) {
            Text(title).frame(width: 58, alignment: .leading)
            Slider(value: Binding(get: {
                let part = (log(min(max(value, range.lowerBound), range.upperBound)) - low) / (high - low)
                return reversed ? 1 - part : part
            }, set: { part in set(exp(low + (reversed ? 1 - part : part) * (high - low))) }), in: 0...1, onEditingChanged: dragging)
                .controlSize(.small).accessibilityLabel(title).accessibilityValue(text)
            Text(text).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
        }
        .font(.system(size: 12))
    }
}

/// Moves the picture without turning the camera. Double-click puts it back.
private struct ShiftPad: View {
    let shift: SIMD2<Double>
    let aspect: Double
    let dragging: (Bool) -> Void
    let set: (SIMD2<Double>) -> Void
    @State private var start: SIMD2<Double>?
    @Environment(\.studioColors) private var colors

    var body: some View {
        let size = CGSize(width: 96, height: 74)
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06))
            Path { path in
                path.move(to: CGPoint(x: size.width / 2, y: 6)); path.addLine(to: CGPoint(x: size.width / 2, y: size.height - 6))
                path.move(to: CGPoint(x: 6, y: size.height / 2)); path.addLine(to: CGPoint(x: size.width - 6, y: size.height / 2))
            }
            .stroke(Color.primary.opacity(0.15), lineWidth: 1)
            RoundedRectangle(cornerRadius: 3).strokeBorder(colors.accent, lineWidth: 1.5)
                .background(colors.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 3))
                .frame(width: 40, height: min(max(40 / max(aspect, 0.1), 14), 44))
                .offset(x: Self.place(shift.x) * 28, y: -Self.place(shift.y) * 18)
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1).onChanged { drag in
            if start == nil { start = shift; dragging(true) }
            guard let start else { return }
            // Fine steps: most shots need less than a fifth of the picture.
            set(SIMD2(limit(start.x + drag.translation.width / 250), limit(start.y - drag.translation.height / 250)))
        }.onEnded { _ in
            start = nil
            dragging(false)
        })
        .onTapGesture(count: 2) { set(.zero) }
        .help("Drag to move the picture without tilting the camera, so that tall buildings stay upright. Double-click to reset.")
        .accessibilityLabel("Lens shift")
        .accessibilityValue("Right \(shift.x.formatted()), up \(shift.y.formatted())")
        .accessibilityIdentifier("macpoly.camera.shiftPad")
    }

    private func limit(_ value: Double) -> Double { (min(max(value, -1), 1) * 1000).rounded() / 1000 }

    /// Small shifts show clearly, large ones stay inside the pad.
    private static func place(_ value: Double) -> Double { min(max(value * 1.3 / (abs(value) + 0.3), -1), 1) }
}

// MARK: - Focus

struct CameraFocusControls: View {
    let editor: DocumentEditorState
    let objectID: ObjectID
    let camera: CameraData

    static func stop(_ value: Double) -> String { "f/" + value.formatted(.number.precision(.fractionLength(0...1))) }

    var body: some View {
        let focus = camera.optics.focus, on = focus?.isEnabled ?? false
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Blur what is out of focus", isOn: Binding(get: { on }, set: enable))
                .accessibilityIdentifier("macpoly.camera.focusEnabled").shared("optics.focus.isEnabled")
            if case .orthographic = camera.projection, on {
                StudioHint("A camera without perspective keeps everything sharp.")
            } else if let focus, on {
                let live = editor.cameraView.liveDistance(objectID, in: editor) ?? focus.distance
                FocusMap(editor: editor, id: objectID, camera: camera, distance: live) { value in
                    setDistance(value)
                }
                Button {
                    if editor.cameraView.focusing == objectID { editor.cameraView.stopChoosing(in: editor) }
                    else { editor.cameraView.chooseFocus(for: objectID, in: editor) }
                } label: {
                    Label(editor.cameraView.focusing == objectID ? "Now Click in the Picture" : "Click What Should Be Sharp", systemImage: "scope")
                        .frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("macpoly.camera.pickFocus")
                LensSlider(title: "Blur", value: focus.fStop, range: 0.7...22, text: Self.stop(focus.fStop), reversed: true,
                           dragging: { editor.sharing.drag($0, in: editor) }) { value in
                    set { $0.focus?.fStop = (value * 10).rounded() / 10 }
                }
                .shared("optics.focus.fStop")
                .help("Small f-stops blur more, as on a real lens")
                .accessibilityIdentifier("macpoly.render.pathTracer.fStopField")
                follow(focus, live: live)
            } else {
                StudioHint("Keep a person or product sharp and let the background melt away.")
            }
        }
        .font(.system(size: 12))
    }

    @ViewBuilder private func follow(_ focus: CameraFocus, live: Double) -> some View {
        let keys = editor.cameraView.focusCurve(objectID, in: editor)?.keys.count ?? 0
        HStack(spacing: 6) {
            if let target = focus.objectID, let name = editor.snapshot.objects[target]?.name {
                Image(systemName: "link").foregroundStyle(.secondary)
                Text("Follows \(name)").lineLimit(1)
                Button { setDistance(live) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help("Stop following and keep this distance").accessibilityLabel("Stop following \(name)")
            } else {
                LensField(title: "Distance", unit: "m", value: live, range: CameraFocus.distanceRange,
                          identifier: "macpoly.render.pathTracer.focusDistanceField") { setDistance($0) }
            }
            Spacer(minLength: 0)
            Menu {
                Button("Add a Key at Frame \(editor.currentFrame)") { editor.cameraView.addFocusKey(objectID, in: editor) }
                Divider()
                Menu("Follow") {
                    Button("Nothing") { setDistance(live) }
                    ForEach(targets, id: \.id) { target in
                        Button(target.name) { set { $0.focus?.objectID = target.id; $0.focus?.localPoint = .zero } }
                    }
                }
            } label: { Image(systemName: keys > 0 ? "diamond.fill" : "ellipsis.circle") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Follow an object, or key the focus for a focus pull")
                .accessibilityLabel("More focus options").accessibilityIdentifier("macpoly.camera.focusMore")
        }
        if keys > 0 { StudioHint("Focus pull with \(keys) \(keys == 1 ? "key" : "keys"). Setting focus adds a key at this frame.") }
    }

    private func enable(_ on: Bool) {
        let distance = subjectDistance ?? 6
        set { optics in
            if optics.focus != nil { optics.focus?.isEnabled = on }
            else if on {
                optics.focus = CameraFocus(distance: distance, fStop: editor.cameraView.softStop(
                    camera, distance: distance, aspect: editor.snapshot.renderSettings.aspectRatio))
            }
        }
    }

    private func setDistance(_ value: Double) {
        let distance = min(max(value, CameraFocus.distanceRange.lowerBound), CameraFocus.distanceRange.upperBound)
        editor.cameraView.setDistance(distance, for: objectID, in: editor)
    }

    private func set(_ edit: (inout CameraOptics) -> Void) { change(editor, objectID, camera) { edit(&$0.optics) } }

    private var targets: [SceneObject] {
        editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }.filter { $0.id != objectID }
    }

    /// The front of the nearest shape before the camera, so that turning blur on starts with something sharp.
    private var subjectDistance: Double? {
        FocusMap.shapes(editor, from: objectID).filter { abs($0.side) < $0.depth * 0.6 }.map { max($0.depth - $0.radius, 0.05) }.min()
    }
}

/// The scene from above, from the camera outward. Drag to move the focus; the bright band is what stays sharp.
private struct FocusMap: View {
    struct Shape: Identifiable {
        let id: ObjectID, name: String
        let depth: Double, side: Double, radius: Double
    }
    let editor: DocumentEditorState
    let id: ObjectID
    let camera: CameraData
    let distance: Double
    let set: (Double) -> Void
    @State private var dragged: Double?
    /// The view keeps its scale during a drag.
    @State private var held: Double?
    @Environment(\.studioColors) private var colors

    static func shapes(_ editor: DocumentEditorState, from id: ObjectID) -> [Shape] {
        guard let packet = editor.currentPacket, let eye = packet.worldMatrices[id] else { return [] }
        let back = simd_normalize(SIMD3(eye.columns.2.x, eye.columns.2.y, eye.columns.2.z))
        let right = simd_normalize(SIMD3(eye.columns.0.x, eye.columns.0.y, eye.columns.0.z))
        let origin = SIMD3(eye.columns.3.x, eye.columns.3.y, eye.columns.3.z)
        return packet.instances.prefix(400).compactMap { instance in
            guard instance.viewportVisible, let bounds = packet.meshes[instance.contentKey]?.meshHandle.bounds, bounds.isValid else { return nil }
            let world = instance.worldMatrix, middle = world * SIMD4(bounds.center, 1)
            let offset = SIMD3(middle.x, middle.y, middle.z) - origin
            let scale = max(simd_length(world.columns.0), simd_length(world.columns.1), simd_length(world.columns.2))
            let depth = -simd_dot(offset, back)
            // Floors and backdrops would hide everything else.
            let radius = bounds.diagonal * 0.5 * scale
            guard depth > 0.05, radius < depth * 0.8 else { return nil }
            return Shape(id: instance.objectID, name: editor.snapshot.objects[instance.objectID]?.name ?? "", depth: depth,
                         side: simd_dot(offset, right), radius: radius * 0.6)
        }
    }

    var body: some View {
        let shapes = Self.shapes(editor, from: id)
        let now = dragged ?? distance
        let reach = held ?? max(now * 1.5, min((shapes.map { $0.depth + $0.radius }.max() ?? 0) * 1.15, now * 4))
        let aspect = editor.snapshot.renderSettings.aspectRatio
        let length: Double = if case .perspective(let value) = camera.projection { value } else { 50 }
        let slope = camera.optics.horizontalSpanMM(aspectRatio: aspect) / length / 2
        var optics = camera.optics
        let _ = optics.focus?.distance = now
        let sharp = optics.sharpRange(focalLengthMM: length, aspectRatio: aspect)
        let target = camera.optics.focus?.objectID
        VStack(spacing: 5) {
            GeometryReader { area in
                let size = area.size, left = 26.0, scale = (size.width - left - 8) / reach
                let x = { (depth: Double) in left + depth * scale }
                let y = { (side: Double) in size.height / 2 + side * scale }
                let wedge = Path { path in
                    path.move(to: CGPoint(x: x(0), y: size.height / 2))
                    path.addLine(to: CGPoint(x: x(reach), y: y(-slope * reach)))
                    path.addLine(to: CGPoint(x: x(reach), y: y(slope * reach)))
                    path.closeSubpath()
                }
                ZStack(alignment: .topLeading) {
                    wedge.fill(Color.primary.opacity(0.07))
                    if let sharp {
                        let from = x(sharp.lowerBound), to = min(x(min(sharp.upperBound, reach)), size.width)
                        Rectangle().fill(colors.accent.opacity(0.28)).frame(width: max(to - from, 3)).offset(x: from).mask { wedge }
                    }
                    ForEach(shapes.indices, id: \.self) { index in
                        let shape = shapes[index], radius = min(max(shape.radius * scale, 3), 22)
                        Circle().fill(shape.id == target ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(0.38)))
                            .frame(width: radius * 2, height: radius * 2)
                            .position(x: x(shape.depth), y: y(shape.side))
                            .help(shape.name)
                    }
                    Path { path in
                        let half = min(slope * now * scale, size.height / 2 - 4)
                        path.move(to: CGPoint(x: x(now), y: size.height / 2 - half)); path.addLine(to: CGPoint(x: x(now), y: size.height / 2 + half))
                    }
                    .stroke(colors.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    Circle().fill(colors.accent).overlay(Circle().strokeBorder(.white, lineWidth: 1.5)).frame(width: 13, height: 13)
                        .position(x: x(now), y: size.height / 2)
                    Image(systemName: "video.fill").font(.system(size: 11)).foregroundStyle(.secondary).position(x: 13, y: size.height / 2)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    if held == nil { held = reach }
                    dragged = min(max((drag.location.x - left) / scale, 0.05), reach)
                }.onEnded { _ in
                    if let dragged { set((dragged * 100).rounded() / 100) }
                    (dragged, held) = (nil, nil)
                })
            }
            .frame(height: 116)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            HStack {
                Text("Focus at \(editor.snapshot.displayUnit.spoken(now))")
                Spacer()
                if let sharp { Text(Self.describe(sharp, unit: editor.snapshot.displayUnit)) }
            }
            .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
        }
        .help("The scene from above. Drag to move the focus. What is in the colored band stays sharp.")
        .accessibilityElement()
        .accessibilityLabel("Focus distance")
        .accessibilityValue(editor.snapshot.displayUnit.spoken(now))
        .accessibilityAdjustableAction { set(now * ($0 == .increment ? 1.1 : 1 / 1.1)) }
        .accessibilityIdentifier("macpoly.camera.focusMap")
    }

    private static func describe(_ range: ClosedRange<Double>, unit: LengthUnit) -> String {
        range.upperBound.isFinite ? "Sharp for \(unit.spoken(range.upperBound - range.lowerBound))" : "Sharp from \(unit.spoken(range.lowerBound))"
    }
}

// MARK: - Camera view

private struct CameraViewControls: View {
    let editor: DocumentEditorState
    let id: ObjectID
    let camera: CameraData
    @Environment(\.studioColors) private var colors

    var body: some View {
        let view = camera.viewfinder
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                ForEach(CameraGuide.allCases, id: \.self) { guide in
                    let on = view.guides.contains(guide)
                    Button { set { if $0.guides.remove(guide) == nil { $0.guides.insert(guide) } } } label: {
                        VStack(spacing: 3) {
                            Image(systemName: guide.symbol).font(.system(size: 13))
                            Text(guide.title).font(.system(size: 10.5)).lineLimit(1)
                        }
                        .foregroundStyle(on ? colors.onAccent : .primary)
                        .frame(maxWidth: .infinity).frame(height: 42)
                        .background(on ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(0.07)),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(guide.help).accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("macpoly.camera.guide.\(guide.rawValue)")
                }
            }
            Toggle("Darken outside the picture", isOn: Binding(get: { camera.showSafeFrame }, set: { on in
                change(editor, id, camera) { $0.showSafeFrame = on }
            }))
            if camera.showSafeFrame {
                StudioSlider(title: "Darkness", value: view.surround, range: 0...1, labelWidth: 58, dragging: { editor.sharing.drag($0, in: editor) }) { "\(Int(($0 * 100).rounded()))%" }
                    change: { value in set { $0.surround = value } }
            }
            Divider()
            if view.backdrops.isEmpty {
                StudioHint("Line the shot up with a photo, a storyboard or a movie. It never shows in renders.")
            }
            ForEach(view.backdrops) { item in backdrop(item) }
            Button("Add Picture or Movie…", systemImage: "photo.badge.plus") { editor.cameraView.chooseBackdrop(for: id, in: editor) }
                .accessibilityIdentifier("macpoly.camera.addBackdrop")
            Button("Match Video…", systemImage: "video.badge.plus") { NSApp.sendAction(#selector(StudioWindowController.matchVideoAction(_:)), to: nil, from: nil) }
                .help("Put 3D objects into your own video").accessibilityIdentifier("macpoly.camera.matchVideo")
        }
        .font(.system(size: 12))
    }

    @ViewBuilder private func backdrop(_ item: CameraBackdrop) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: item.imageID == nil ? "film" : "photo").foregroundStyle(.secondary)
                Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                Button { edit(item) { $0.isVisible.toggle() } } label: { Image(systemName: item.isVisible ? "eye" : "eye.slash") }
                    .help(item.isVisible ? "Hide" : "Show").accessibilityLabel(item.isVisible ? "Hide \(item.name)" : "Show \(item.name)")
                Button { set { $0.backdrops.removeAll { $0.id == item.id } } } label: { Image(systemName: "trash") }
                    .help("Remove").accessibilityLabel("Remove \(item.name)")
            }
            .buttonStyle(.plain)
            if case .movie(let path) = item.source, MovieBackdrops.locate(path, project: editor.mediaDirectory?()) == nil {
                StudioHint("The movie is not where it was. Put “\(URL(fileURLWithPath: path).lastPathComponent)” next to the project, or remove this and add it again.")
            }
            StudioSegments(items: [.init(value: false, title: "Behind", systemImage: nil, help: "The scene covers it"),
                                   .init(value: true, title: "In Front", systemImage: nil, help: "It covers the scene")],
                           selection: item.isInFront, height: 22, fill: true) { front in
                edit(item) {
                    $0.isInFront = front
                    // A solid picture in front would hide the scene.
                    if front, $0.opacity > 0.9 { $0.opacity = 0.5 }
                }
            }
            StudioSlider(title: "Opacity", value: item.opacity, range: 0...1, labelWidth: 58, dragging: { editor.sharing.drag($0, in: editor) }) { "\(Int(($0 * 100).rounded()))%" }
                change: { value in edit(item) { $0.opacity = value } }
            Picker("Size", selection: Binding(get: { item.fit }, set: { fit in edit(item) { $0.fit = fit } })) {
                Text("Fill the Picture").tag(CameraBackdrop.Fit.fill)
                Text("Show All of It").tag(CameraBackdrop.Fit.fit)
                Text("Stretch").tag(CameraBackdrop.Fit.stretch)
            }
            if item.imageID == nil {
                HStack {
                    Text("Starts at frame")
                    Spacer()
                    TextField("Start frame", value: Binding(get: { item.startFrame }, set: { frame in edit(item) { $0.startFrame = frame } }), format: .number)
                        .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 64)
                }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func edit(_ item: CameraBackdrop, _ change: (inout CameraBackdrop) -> Void) {
        set { view in if let index = view.backdrops.firstIndex(where: { $0.id == item.id }) { change(&view.backdrops[index]) } }
    }

    private func set(_ edit: (inout CameraViewfinder) -> Void) { change(editor, id, camera) { edit(&$0.viewfinder) } }
}
