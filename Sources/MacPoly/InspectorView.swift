import SwiftUI
import AppKit
import UniformTypeIdentifiers
import simd
import PolyCore
import PolyEvaluation
import PolyExchange

/// Keep the authored values behind the abbreviated inspector text. Only edited cells are parsed.
struct InspectorTransformFields {
    struct Vector {
        var x, y, z: String

        init(_ values: SIMD3<Double>, format: (Double) -> String) {
            x = format(values.x)
            y = format(values.y)
            z = format(values.z)
        }

        func edited(_ values: SIMD3<Double>, format: (Double) -> String,
                    parse: (String) -> Double?) throws -> SIMD3<Double> {
            var result = values
            for (axis, text) in [x, y, z].enumerated() where text != format(values[axis]) {
                guard let value = parse(text.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite else {
                    throw PolyCoreError.invalidOperation("Enter a finite transform value. Positions also accept m, cm and mm.")
                }
                result[axis] = value
            }
            return result
        }
    }

    private let objectID: ObjectID
    private let revision: UInt64
    private let unit: LengthUnit
    private let local: Transform
    private let displayed: Transform
    private let parent: simd_double4x4?
    let world: Bool
    var position, rotation, scale: Vector

    init(snapshot: DocumentSnapshot, object: SceneObject, world: Bool) throws {
        objectID = object.id
        revision = snapshot.revision
        unit = snapshot.displayUnit
        local = object.transform
        self.world = world
        if world, let id = object.parentID {
            parent = snapshot.worldMatrix(objectID: id)
        } else if world, let placement = snapshot.placementTransform(for: object.collectionID), placement != .identity {
            parent = placement.matrix
        } else {
            parent = nil
        }
        if let parent {
            displayed = try Transform.decompose(matrix: parent * local.matrix)
        } else {
            displayed = local
        }
        position = Vector(displayed.translation, format: Self.lengthFormat(unit))
        rotation = Vector(displayed.rotation.toEulerXYZDegrees(), format: Self.angleFormat)
        scale = Vector(displayed.scale, format: Self.scaleFormat)
    }

    private static func lengthFormat(_ unit: LengthUnit) -> (Double) -> String {
        { value in
            let text = unit.format(value, maxFractionDigits: 4, includeUnit: false)
            return value != 0 && text == "0" ? String(unit.fromMeters(value)) : text
        }
    }

    private static func angleFormat(_ degrees: Double) -> String { String(format: "%.2f", degrees) }
    private static func scaleFormat(_ value: Double) -> String {
        abs(value) < 0.0001 ? String(value) : String(format: "%.4f", value)
    }

    func editedTransform() throws -> Transform? {
        var desired = displayed
        desired.translation = try position.edited(displayed.translation, format: Self.lengthFormat(unit)) {
            LengthUnit.parse($0, defaultUnit: unit)
        }
        desired.scale = try scale.edited(displayed.scale, format: Self.scaleFormat, parse: Double.init)
        let originalAngles = displayed.rotation.toEulerXYZDegrees()
        let angles = try rotation.edited(originalAngles, format: Self.angleFormat, parse: Double.init)
        if (0..<3).contains(where: { (angles[$0] - originalAngles[$0]).truncatingRemainder(dividingBy: 360) != 0 }) {
            desired.rotation = Quatd.fromEulerXYZDegrees(angles).ensuredSignContinuity(relativeTo: displayed.rotation)
        }
        guard desired != displayed else { return nil }
        try desired.validate()
        guard let parent else { return desired }

        // Apply translation as a delta so unaffected local axes do not round-trip through the parent.
        var result = local
        if desired.translation != displayed.translation {
            let inverse = parent.inverse
            guard inverse.isFinite else { throw TransformError.singularParentMatrix }
            result.translation += inverse.transformDirection(desired.translation - displayed.translation)
        }
        // Scaling a world basis column by a factor scales the same local column by that factor.
        // This preserves the original quaternion and which local axes were mirrored.
        result.scale *= desired.scale / displayed.scale
        if desired.rotation != displayed.rotation {
            // A rotated basis under nonuniform parent scale may require shear. Keep the local
            // scale signs on their authored axes instead of moving every reflection to X.
            let signs = SIMD3<Double>(result.scale.x.sign == .minus ? -1 : 1,
                                      result.scale.y.sign == .minus ? -1 : 1,
                                      result.scale.z.sign == .minus ? -1 : 1)
            desired.scale *= signs
            let converted = try Transform.reparent(worldMatrix: desired.matrix, newParentWorld: parent)
            result.rotation = converted.rotation.ensuredSignContinuity(relativeTo: local.rotation)
            let convertedScale = converted.scale * signs
            for i in 0..<3 where abs(result.scale[i] - convertedScale[i]) > 32 * result.scale[i].ulp {
                result.scale[i] = convertedScale[i]
            }
        }
        try result.validate()
        return result == local ? nil : result
    }

    @MainActor
    func commit(to editor: DocumentEditorState) throws -> Bool {
        guard editor.activeObject?.id == objectID, editor.snapshot.revision == revision,
              editor.snapshot.displayUnit == unit, let transform = try editedTransform() else { return false }
        return editor.commit(.setTransform(objectID: objectID, transform: transform))
    }
}

// MARK: - Trailing Context-Aware Inspector (SCN-01..04 / GEO-02 / GEO-03 / SURF-02 / SURF-03)

public struct InspectorView: View {
    @Environment(\.studioColors) private var colors
    @Bindable var editorState: DocumentEditorState

    // V8.2 Apple-Native Tabbed Inspector Sections (eliminates the vertical scroll wall!)
    private enum InspectorTab: String, CaseIterable, Identifiable {
        case object = "Object"
        case surface = "Surface"
        case scene = "Scene"
        case create = "Create"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .object: return "cube.fill"
            case .surface: return "paintpalette.fill"
            case .scene: return "globe.americas.fill"
            case .create: return "plus.circle.fill"
            }
        }
    }
    @State private var showSimulationBake = false
    @State private var activeTab: InspectorTab = .object

    // Transform numeric input text buffers (accept signed decimals + explicit m/cm/mm)
    @State private var useWorldTransformFields: Bool = false
    @State private var printPrepReport: PrintPrepReport? = nil
    @State private var printPrepExportMessage: String? = nil
    @State private var transformFields: InspectorTransformFields?
    @State private var transformIssue: String?

    // Primitive creator pre-creation parameters (GEO-02)
    @State private var primitiveChoice: Int = 0
    @State private var primSizeX: Double = 2.0
    @State private var primSizeY: Double = 2.0
    @State private var primSizeZ: Double = 2.0
    @State private var primRadius: Double = 1.0
    @State private var primMinorRadius: Double = 0.25
    @State private var primHeight: Double = 2.0
    @State private var primSegments: Int = 32
    @State private var primRings: Int = 16
    @State private var primCapEnds: Bool = true

    // V1.3 Advanced Modeling Card state
    @State private var isAdvancedModelingExpanded: Bool = false
    @State private var booleanSecondaryID: ObjectID? = nil
    @State private var booleanDeleteSecondary: Bool = false
    @State private var bisectAxis: Axis3D = .y
    @State private var bisectClearInner: Bool = false
    @State private var bisectClearOuter: Bool = true
    @State private var bisectFillCap: Bool = true
    @State private var remeshVoxelSize: Double = 0.08
    @State private var decimateRatio: Double = 0.5
    @State private var decimatePreserveBoundaries: Bool = true
    @State private var bakeHighPolyID: ObjectID? = nil
    @State private var bakeMapType: BakeMapType = .tangentNormal
    @State private var bakeResolution: Int = 1024
    @State private var bakeCage: ObjectID?
    @State private var bakeMargin = 4
    @State private var bakeUDIM = false
    @State private var bakeReach = 0.15

    // V1.5 Rigging & Shape Keys Card state
    @State private var isRiggingExpanded: Bool = false
    @State private var selectedSkeletonID: SkeletonID? = nil
    @State private var showRigEditor = false
    @State private var bindUseDualQuaternion: Bool = false
    @State private var isShapeKeysExpanded: Bool = false

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Apple Keynote / Reality Composer Pro-style Top Inspector Tab Bar
            HStack(spacing: 3) {
                ForEach(InspectorTab.allCases) { tab in
                    let isSelected = activeTab == tab
                    Button {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                            activeTab = tab
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            Text(tab.rawValue)
                                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                        }
                        .foregroundStyle(isSelected ? colors.accent : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? colors.accent.opacity(0.13) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.75)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    // Active Live Tool Preview Parameters (always visible regardless of tab!)
                    if let session = editorState.modalSession {
                        liveToolParametersSection(session)
                    }

                    switch activeTab {
                    case .object:
                        if let obj = editorState.activeObject {
                            objectHeaderSection(obj)
                            if editorState.canArrangeObjects {
                                Button(action: editorState.beginArrangeObjects) {
                                    Label("Align & Distribute…", systemImage: "align.horizontal.center")
                                        .frame(maxWidth: .infinity)
                                }
                                .help("Align bounds or space selected meshes on a world axis")
                                .accessibilityIdentifier("macpoly.inspector.arrange")
                            }
                            transformSection(obj)
                            switch obj.kind {
                            case .mesh(let mData):
                                modifierStackSection(obj: obj, meshData: mData)
                                sharedMeshSection(obj: obj, meshData: mData)
                                if mData.geometryGraph != nil {
                                    geometryNodesSection(obj: obj, meshData: mData)
                                } else {
                                    DisclosureGroup("Geometry Nodes") {
                                        geometryNodesSection(obj: obj, meshData: mData)
                                    }
                                    .id(obj.id)
                                }
                                GroomInspector(editor: editorState, host: obj.id).id(obj.id)
                                advancedModelingSection(obj: obj)
                                shapeKeysSection(obj: obj, meshData: mData)
                            case .camera(let cam):
                                cameraSection(obj: obj, camera: cam)
                            case .light(let light):
                                lightSection(obj: obj, light: light)
                            case .empty:
                                EmptyView()
                            }
                            if obj.kind.meshData != nil { GameAssetSection(editor: editorState, object: obj) }
                            objectConstraintsSection(obj)
                            PropertyAnimationInspector(editor: editorState, host: obj.id).id(obj.id)
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "cursorarrow.click.2")
                                    .font(.system(size: 24, weight: .light))
                                    .foregroundStyle(.secondary)
                                Text("Nothing Selected")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("Click any object in the 3D canvas or Scene Outliner to inspect its transform, geometry, and modifiers.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                            .padding(.horizontal, 12)
                        }

                    case .surface:
                        if let obj = editorState.activeObject, case .mesh(let mData) = obj.kind {
                            objectHeaderSection(obj)
                            materialSlotsSection(obj: obj, meshData: mData)
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "paintpalette")
                                    .font(.system(size: 24, weight: .light))
                                    .foregroundStyle(.secondary)
                                Text("Select a Mesh Surface")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("Choose any mesh object to edit material slots, PBR 2.0 properties, or assign any of MacPoly's 62 built-in 3D Metal shaders.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                            .padding(.horizontal, 12)
                        }

                    case .scene:
                        Button("Simulation Cache…", systemImage: "waveform.path.ecg") { showSimulationBake = true }
                            .accessibilityIdentifier("macpoly.inspector.simulationCache")
                            .sheet(isPresented: $showSimulationBake) { SimulationBakeView(editor: editorState) }
                        environmentSection
                        riggingAndSkinningSection(activeObject: editorState.activeObject)
                        measurementsSection

                    case .create:
                        primitiveCreatorSection
                    }
                }
                .padding(11)
            }
            .groupBoxStyle(AppleStudioGroupBoxStyle())
        }
        .background(colors.sidebar)
        .onAppear { syncTransformFields() }
        .onChange(of: editorState.selection.activeObjectID) { _, _ in syncTransformFields() }
        .onChange(of: editorState.snapshot.revision) { _, _ in syncTransformFields() }
        .onChange(of: editorState.snapshot.displayUnit) { _, _ in syncTransformFields() }
        .onChange(of: useWorldTransformFields) { _, _ in syncTransformFields() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.inspector.root")
    }

    // MARK: - Live Tool Parameters (UI-01 / GEO-02)

    private func editFactor(_ title: String, _ value: Double, range: ClosedRange<Double>,
                            onChange: @escaping @MainActor @Sendable (Double) -> Void) -> some View {
        let binding = Binding(get: { value }, set: { onChange($0) })
        return HStack {
            Text(title)
            Slider(value: binding, in: range)
            TextField(title, value: binding, format: .number.precision(.fractionLength(0...5)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 72)
        }
    }

    @ViewBuilder
    private func liveToolParametersSection(_ session: ModalToolSession) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(session.title, systemImage: "slider.horizontal.3")
                        .font(.headline)
                    Spacer()
                }

                switch session {
                case .extrude(_, _, let dist, let individual):
                    if individual {
                        Text("Each face moves along its local normal. Adjacent faces get separate walls.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Distance")
                        Slider(value: Binding(
                            get: { dist },
                            set: { editorState.updateExtrudePreview(distance: $0) }
                        ), in: -2.0...2.0)
                        Text(editorState.snapshot.displayUnit.format(dist))
                            .font(.caption.monospacedDigit())
                    }
                case .inset(_, _, let thick, let depth):
                    HStack {
                        Text("Thickness")
                        Slider(value: Binding(
                            get: { thick },
                            set: { editorState.updateInsetPreview(thickness: $0, depth: depth) }
                        ), in: 0.005...0.8)
                        Text(editorState.snapshot.displayUnit.format(thick))
                            .font(.caption.monospacedDigit())
                    }
                    HStack {
                        Text("Depth")
                        Slider(value: Binding(
                            get: { depth },
                            set: { editorState.updateInsetPreview(thickness: thick, depth: $0) }
                        ), in: -1.0...1.0)
                        Text(editorState.snapshot.displayUnit.format(depth))
                            .font(.caption.monospacedDigit())
                    }
                case .bevel(_, _, let width, let segs):
                    let unit = editorState.snapshot.displayUnit
                    editFactor("Width (\(unit.symbol))", unit.fromMeters(width),
                               range: unit.fromMeters(0.00001)...unit.fromMeters(max(0.5, width))) {
                        editorState.updateBevelPreview(width: unit.toMeters($0), segments: segs)
                    }
                    Text("Drag in the viewport or type a width such as 2mm. Use [ and ] to change segments.")
                        .font(.caption).foregroundStyle(.secondary)
                    Stepper("Segments: \(segs)", value: Binding(
                        get: { segs },
                        set: { editorState.updateBevelPreview(width: width, segments: $0) }
                    ), in: 1...8)
                case .knife(let first, let active):
                    editFactor("First", first, range: 0.001...0.999) { editorState.updateKnifePreview(first: $0, active: active) }
                    editFactor("Active", active, range: 0.001...0.999) { editorState.updateKnifePreview(first: first, active: $0) }
                case .vertexSlide(let factor, let neighbor, let count):
                    Stepper("Neighbor \(neighbor + 1) of \(count)", value: Binding(
                        get: { neighbor },
                        set: { editorState.updateVertexSlidePreview(factor: factor, neighbor: $0) }
                    ), in: 0...(count - 1))
                    editFactor("Factor", factor, range: 0...0.999) {
                        editorState.updateVertexSlidePreview(factor: $0, neighbor: neighbor)
                    }
                case .slide(let factor):
                    editFactor("Factor", factor, range: -0.999...0.999) { editorState.updateEdgeSlidePreview(factor: $0) }
                case .loopCut(_, _, let cuts, let slide):
                    Stepper("Cuts: \(cuts)", value: Binding(
                        get: { cuts },
                        set: { editorState.updateLoopCutPreview(cutCount: $0, slide: slide) }
                    ), in: 1...32)
                    HStack {
                        Text("Slide")
                        Slider(value: Binding(
                            get: { slide },
                            set: { editorState.updateLoopCutPreview(cutCount: cuts, slide: $0) }
                        ), in: -0.9...0.9)
                    }
                case .transform(let kind, _, let text, let val, _, _, _, _, _, _):
                    if kind == .extrudeEdges {
                        Text("Move across the selected boundary. Press X, Y or Z and type a signed distance.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Axis: \(session.axisConstraintLabel ?? "Free")")
                        .font(.caption)
                    Text("Value: \(text.isEmpty ? String(format: "%.3f", val) : text) (\(kind.rawValue))")
                        .font(.caption.monospacedDigit())
                }

                HStack {
                    Button("Cancel") { editorState.cancelModalSession() }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Apply") { _ = editorState.commitModalSession() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .accessibilityIdentifier("macpoly.inspector.liveTool")
    }

    // MARK: - Object Header & Transform (SCN-01 / SCN-03 / SCN-04)

    // MARK: - V9.2 Object Constraints Card

    private func objectConstraintsSection(_ obj: SceneObject) -> some View {
        let otherObjects = editorState.snapshot.objectOrder
            .compactMap { editorState.snapshot.objects[$0] }
            .filter { $0.id != obj.id }

        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Object Constraints")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        Menu("Child Of") {
                            ForEach(otherObjects, id: \.id) { target in
                                Button(target.name) {
                                    ChildOfControls.bind(editor: editorState, owner: obj.id, target: target.id)
                                }
                            }
                        }
                        .disabled(otherObjects.isEmpty)
                        .help("Choose a target and preserve this pose with Set Inverse.")
                        Button("Track To (Aim At Target)") {
                            let c = ObjectConstraint(kind: .trackTo(targetObjectID: otherObjects.first?.id, trackAxis: .negZ, upAxis: .y))
                            _ = editorState.commit(.addConstraint(objectID: obj.id, constraint: c))
                        }
                        Button("Copy Location") {
                            let c = ObjectConstraint(kind: .copyLocation(targetObjectID: otherObjects.first?.id, useX: true, useY: true, useZ: true, offset: .zero))
                            _ = editorState.commit(.addConstraint(objectID: obj.id, constraint: c))
                        }
                        Button("Copy Rotation") {
                            let c = ObjectConstraint(kind: .copyRotation(targetObjectID: otherObjects.first?.id, useX: true, useY: true, useZ: true))
                            _ = editorState.commit(.addConstraint(objectID: obj.id, constraint: c))
                        }
                        Button("Copy Scale") {
                            let c = ObjectConstraint(kind: .copyScale(targetObjectID: otherObjects.first?.id, useX: true, useY: true, useZ: true))
                            _ = editorState.commit(.addConstraint(objectID: obj.id, constraint: c))
                        }
                        Divider()
                        Button("Limit Location") {
                            let c = ObjectConstraint(kind: .limitLocation(min: SIMD3(-10, 0, -10), max: SIMD3(10, 10, 10)))
                            _ = editorState.commit(.addConstraint(objectID: obj.id, constraint: c))
                        }
                        Button("Limit Rotation") {
                            let c = ObjectConstraint(kind: .limitRotation(minDegrees: SIMD3(-90, -180, -90), maxDegrees: SIMD3(90, 180, 90)))
                            _ = editorState.commit(.addConstraint(objectID: obj.id, constraint: c))
                        }
                        Menu("Follow Curve") {
                            ForEach(otherObjects, id: \.id) { target in
                                if editorState.snapshot.curveSource(for: target.id) != nil {
                                    Button(target.name) {
                                        let c = ObjectConstraint(kind: .followCurve(targetObjectID: target.id,
                                            speed: 0.25, phase: 0, alignToTangent: true))
                                        _ = editorState.commit(.addConstraint(objectID: obj.id, constraint: c))
                                    }
                                }
                            }
                        }
                        .disabled(!otherObjects.contains { editorState.snapshot.curveSource(for: $0.id) != nil })
                        Button("Orbit Around Target") {
                            let c = ObjectConstraint(kind: .orbitAround(targetObjectID: otherObjects.first?.id, radius: 3.0, speedDegreesPerSecond: 45.0, axis: .y, phaseDegrees: 0.0))
                            _ = editorState.commit(.addConstraint(objectID: obj.id, constraint: c))
                        }
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .controlSize(.mini)
                    .accessibilityIdentifier("macpoly.inspector.addConstraintButton")
                }

                if !obj.constraints.isEmpty {
                    ForEach(obj.constraints) { c in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Toggle("", isOn: Binding(
                                    get: { c.enabled },
                                    set: { on in
                                        var updated = c
                                        updated.enabled = on
                                        _ = editorState.commit(.updateConstraint(objectID: obj.id, constraint: updated))
                                    }
                                ))
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                                .accessibilityLabel("Enable \(c.name)")
                                Text(c.name)
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Button {
                                    _ = editorState.commit(.removeConstraint(objectID: obj.id, constraintID: c.id))
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }

                            // Target Object Picker for target-based constraints
                            switch c.kind {
                            case .childOf(let target, let inverse):
                                ChildOfControls(editor: editorState, owner: obj.id, constraint: c,
                                                target: target, inverse: inverse, choices: otherObjects)
                            case .trackTo(let tid, let ta, let ua):
                                Picker("Target", selection: Binding<ObjectID?>(
                                    get: { tid },
                                    set: { newT in
                                        var updated = c
                                        updated.kind = .trackTo(targetObjectID: newT, trackAxis: ta, upAxis: ua)
                                        _ = editorState.commit(.updateConstraint(objectID: obj.id, constraint: updated))
                                    }
                                )) {
                                    Text("None").tag(ObjectID?.none)
                                    ForEach(otherObjects, id: \.id) { o in Text(o.name).tag(ObjectID?.some(o.id)) }
                                }
                                .controlSize(.mini)

                            case .copyLocation(let tid, let ux, let uy, let uz, let off):
                                Picker("Target", selection: Binding<ObjectID?>(
                                    get: { tid },
                                    set: { newT in
                                        var updated = c
                                        updated.kind = .copyLocation(targetObjectID: newT, useX: ux, useY: uy, useZ: uz, offset: off)
                                        _ = editorState.commit(.updateConstraint(objectID: obj.id, constraint: updated))
                                    }
                                )) {
                                    Text("None").tag(ObjectID?.none)
                                    ForEach(otherObjects, id: \.id) { o in Text(o.name).tag(ObjectID?.some(o.id)) }
                                }
                                .controlSize(.mini)

                            case .followCurve(let id, let speed, let phase, let align):
                                FollowCurveControls(name: editorState.snapshot.objects[id]?.name ?? "Missing curve",
                                                    speed: speed, phase: phase, align: align) { speed, phase, align in
                                    var updated = c
                                    updated.kind = .followCurve(targetObjectID: id, speed: speed,
                                                                phase: phase, alignToTangent: align)
                                    _ = editorState.commit(.updateConstraint(objectID: obj.id, constraint: updated))
                                }

                            case .orbitAround(let tid, let rad, let spd, let ax, let ph):
                                Picker("Center", selection: Binding<ObjectID?>(
                                    get: { tid },
                                    set: { newT in
                                        var updated = c
                                        updated.kind = .orbitAround(targetObjectID: newT, radius: rad, speedDegreesPerSecond: spd, axis: ax, phaseDegrees: ph)
                                        _ = editorState.commit(.updateConstraint(objectID: obj.id, constraint: updated))
                                    }
                                )) {
                                    Text("World Origin").tag(ObjectID?.none)
                                    ForEach(otherObjects, id: \.id) { o in Text(o.name).tag(ObjectID?.some(o.id)) }
                                }
                                .controlSize(.mini)
                                HStack(spacing: 6) {
                                    Text(String(format: "R: %.1fm", rad)).font(.caption2.monospacedDigit())
                                    Slider(value: Binding(
                                        get: { rad },
                                        set: { v in
                                            var updated = c
                                            updated.kind = .orbitAround(targetObjectID: tid, radius: v, speedDegreesPerSecond: spd, axis: ax, phaseDegrees: ph)
                                            _ = editorState.commit(.updateConstraint(objectID: obj.id, constraint: updated))
                                        }
                                    ), in: 0.2...20.0)
                                }

                            default:
                                EmptyView()
                            }

                            HStack(spacing: 6) {
                                Text("Influence").font(.caption2).foregroundStyle(.secondary)
                                Slider(value: Binding(
                                    get: { c.influence },
                                    set: { v in
                                        var updated = c
                                        updated.influence = v
                                        _ = editorState.commit(.updateConstraint(objectID: obj.id, constraint: updated))
                                    }
                                ), in: 0...1)
                                .accessibilityLabel("\(c.name) influence")
                                Text("\(Int((c.influence * 100).rounded()))%")
                                    .font(.caption2.monospacedDigit())
                                    .frame(width: 32, alignment: .trailing)
                            }
                        }
                        .padding(6)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }
            .padding(4)
        }
    }

    private func objectHeaderSection(_ obj: SceneObject) -> some View {
        let (icon, tint, kindTitle): (String, Color, String) = {
            switch obj.kind {
            case .mesh(let data):
                switch editorState.snapshot.geometrySources[data.meshID] {
                case .curve: return ("point.topleft.down.to.point.bottomright.curvepath", AppleStudioPalette.meshTint, "Curve")
                case .loft: return ("square.stack.3d.up", AppleStudioPalette.meshTint, "Loft")
                case .text: return ("textformat", AppleStudioPalette.meshTint, "Text")
                case .splats: return ("circle.hexagongrid.fill", AppleStudioPalette.meshTint, "Gaussian splat proxy")
                case .volume: return ("cube", AppleStudioPalette.meshTint, "Volume")
                case .metaballs: return ("circle.hexagongrid", AppleStudioPalette.meshTint, "Metaballs")
                case nil: return ("cube.fill", AppleStudioPalette.meshTint, "Mesh")
                }
            case .light: return ("sun.max.fill", AppleStudioPalette.lightTint, "Light")
            case .camera: return ("video.fill", AppleStudioPalette.cameraTint, "Camera")
            case .empty: return ("point.topleft.down.curvedto.point.bottomright.up", AppleStudioPalette.emptyTint, "Empty")
            }
        }()
        return HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(obj.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                Text(kindTitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker("Unit", selection: Binding(
                get: { editorState.snapshot.displayUnit },
                set: { _ = editorState.commit(.setDisplayUnit($0)) }
            )) {
                ForEach(LengthUnit.allCases, id: \.self) { unit in
                    Text(unit.symbol).tag(unit)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 60)
            .help("Display Length Unit (does not rescale authored data)")
            .accessibilityLabel("Display Length Unit")
            .accessibilityIdentifier("macpoly.inspector.displayUnit")
        }
        .padding(.horizontal, 2)
    }

    private func transformSection(_ obj: SceneObject) -> some View {
        StudioSectionCard("Transform", systemImage: "move.3d", tint: colors.accent) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Transform space", selection: $useWorldTransformFields) {
                    Text("Local").tag(false)
                    Text("World").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Transform space")
                .accessibilityIdentifier("macpoly.inspector.transformSpace")

                if let fields = Binding($transformFields) {
                    vectorRow(label: "Position (\(editorState.snapshot.displayUnit.symbol))", values: fields.position)
                    vectorRow(label: "Rotation (°)", values: fields.rotation)
                    vectorRow(label: "Scale", values: fields.scale)
                } else if let issue = transformIssue {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("macpoly.inspector.transformIssue")
                }

                if case .mesh = obj.kind {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 5) { transformActions(obj) }
                        VStack(alignment: .leading, spacing: 5) { transformActions(obj) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .padding(.top, 2)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.inspector.transform")
    }

    @ViewBuilder
    private func transformActions(_ obj: SceneObject) -> some View {
        Button("Apply Scale") {
            _ = editorState.commit(.applyObjectTransform(objectID: obj.id, rotation: false, scale: true))
        }
        Button("Apply Rot") {
            _ = editorState.commit(.applyObjectTransform(objectID: obj.id, rotation: true, scale: false))
        }
        .accessibilityLabel("Apply rotation")
        Button("Center Origin") {
            let bounds = editorState.evaluatedBounds([obj.id])
            if bounds.isValid {
                _ = editorState.commit(.setOrigin(objectID: obj.id, newWorldOrigin: bounds.center))
            }
        }
    }

    private func vectorRow(label: String, values: Binding<InspectorTransformFields.Vector>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            HStack(spacing: 5) {
                axisField(label, "X", text: values.x, color: AppleStudioPalette.axisX, onCommit: commitTransformFields)
                axisField(label, "Y", text: values.y, color: AppleStudioPalette.axisY, onCommit: commitTransformFields)
                axisField(label, "Z", text: values.z, color: AppleStudioPalette.axisZ, onCommit: commitTransformFields)
            }
        }
    }

    private func axisField(_ property: String, _ axis: String, text: Binding<String>, color: Color, onCommit: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            StudioAxisTag(axis, color: color)
            TextField(axis, text: text)
                .accessibilityLabel("\(property) \(axis)")
                .textFieldStyle(.plain)
                .font(.system(size: 11, design: .monospaced))
                .onSubmit { onCommit() }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3.5)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
        )
    }

    private func syncTransformFields() {
        guard let object = editorState.activeObject else {
            transformFields = nil
            transformIssue = nil
            return
        }
        do {
            transformFields = try InspectorTransformFields(snapshot: editorState.snapshot, object: object,
                                                           world: useWorldTransformFields)
            transformIssue = nil
        } catch TransformError.unrepresentableShear {
            transformFields = nil
            transformIssue = "This world transform includes shear. Switch to Local to edit the object."
        } catch {
            transformFields = nil
            transformIssue = "World values unavailable. \(error.localizedDescription)"
        }
    }

    private func commitTransformFields() {
        defer { syncTransformFields() }
        guard let fields = transformFields, fields.world == useWorldTransformFields,
              let obj = editorState.activeObject else { return }
        do {
            guard try fields.commit(to: editorState) else { return }
        } catch TransformError.unrepresentableShear {
            editorState.reportTransientError("This world edit would require shear. Switch to Local to edit the object.")
            return
        } catch {
            editorState.reportTransientError(error.localizedDescription)
            return
        }

        // ANIM-02: if object has transform animation tracks and Auto Key is OFF, notify user to insert key or revert
        if editorState.snapshot.hasTransformAnimationTracks(for: obj.id) {
            if editorState.autoKeyEnabled {
                editorState.insertKeyframeForActiveSelection()
            } else {
                editorState.pendingTemporaryPoseWarning = "Modified keyed object '\(obj.name)' with Auto Key OFF. Press K to keyframe."
            }
        }
    }

    // MARK: - Shared Mesh Info (SCN-02)

    @ViewBuilder
    private func sharedMeshSection(obj: SceneObject, meshData: MeshObjectData) -> some View {
        let count = editorState.snapshot.meshInstanceCount(meshID: meshData.meshID)
        if count > 1 {
            GroupBox {
                HStack {
                    Image(systemName: "link")
                        .foregroundStyle(.orange)
                    Text("Shared by \(count) instances")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Button("Make Unique") {
                        _ = editorState.commit(.makeMeshUnique(objectID: obj.id))
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("macpoly.inspector.makeUnique")
                }
            }
        }
    }

    // MARK: - Procedural Geometry Nodes (V1.6 / Track C)

    private func geometryNodesSection(obj: SceneObject, meshData: MeshObjectData) -> some View {
        let graph = meshData.geometryGraph
        let hasCycle: Bool = {
            if let g = graph, case .failure = g.topologicalOrder() { return true }
            return false
        }()

        return GroupBox {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Label("Procedural Geometry Nodes", systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if graph != nil {
                        Button("Clear") {
                            editorState.setGeometryGraph(nil, for: obj.id)
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("macpoly.inspector.geometryNodes.clear")
                    }
                }

                if let graph {
                    HStack(spacing: 6) {
                        Image(systemName: hasCycle ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(hasCycle ? .red : .cyan)
                        Text("\(graph.name) · \(graph.nodes.count) nodes · \(graph.links.count) links")
                            .font(.caption)
                            .foregroundStyle(hasCycle ? .red : .secondary)
                            .lineLimit(1)
                    }
                } else {
                    Text("Attach a non-destructive procedural node graph to displace or scatter geometry.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    Button {
                        editorState.openNodeEditor(mode: .geometry)
                    } label: {
                        Label("Open Node Editor", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("macpoly.inspector.geometryNodes.openEditor")

                    Spacer()
                }

                HStack(spacing: 5) {
                    Button("Noise Displace") {
                        editorState.applyGeometryNodePreset(.makeNoiseDisplacePreset())
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("macpoly.inspector.geometryNodes.presetNoise")

                    Button("Scatter Instances") {
                        editorState.applyGeometryNodePreset(.makeScatterPreset())
                    }
                    .controlSize(.mini)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("macpoly.inspector.geometryNodes.presetScatter")
                }
            }
        }
        .accessibilityIdentifier("macpoly.inspector.geometryNodes")
    }

    // MARK: - Modifier Stack (GEO-03)

    private func modifierStackSection(obj: SceneObject, meshData: MeshObjectData) -> some View {
        let instance = editorState.currentPacket?.instances.first(where: { $0.objectID == obj.id })
        let failingID = instance?.firstFailingModifierID

        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Modifiers (\(meshData.modifiers.count))")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Menu("Add") {
                        Section("Generate") {
                            Button("Mirror (X)") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .mirror(axis: .x, weldCenter: true, weldTolerance: 1e-4, bisect: false))))
                            }
                            Button("Array") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .array(count: 3, offset: SIMD3<Double>(2.5, 0, 0), rotationDegrees: .zero, scale: .one))))
                            }
                            Button("Bevel") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .bevel(width: 0.05, segments: 2, filter: .angle, angleDegrees: 30.0))))
                            }
                            Button("Solidify") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .solidify(thickness: 0.05, offset: 0.0, createRim: true))))
                            }
                            Button("Subdivide") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))))
                            }
                            Button("Boolean (Live CSG)") {
                                let firstTarget = editorState.snapshot.objectOrder.first { oid in
                                    oid != obj.id && editorState.snapshot.objects[oid]?.kind.meshData != nil
                                }
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .boolean(operation: .difference, targetObjectID: firstTarget))))
                            }
                            Button("Wireframe Struts") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .wireframe(thickness: 0.05, replaceOriginal: true))))
                            }
                            Button("Screw / Lathe") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .screw(angleDegrees: 360.0, steps: 24, screwOffset: 0.0, axis: .y))))
                            }
                            Divider()
                            Button("Hair / Fur / Grass Strands") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .hairStrands(count: 260, length: 0.45, rootRadius: 0.025, segments: 4, gravity: 0.28, curl: 0.12, seed: 42, keepBase: true))))
                            }
                            Button("Particle Emitter (Fountain)") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .particleEmitter(preset: .fountain, count: 160, speed: 3.2, spreadDegrees: 28.0, gravity: -9.8, particleSize: 0.09, lifetime: 2.4, seed: 101, keepBase: false))))
                            }
                        }
                        Section("Deform & Surface") {
                            let target = editorState.snapshot.objectOrder.first { id in
                                id != obj.id && editorState.snapshot.objects[id]?.kind.meshData != nil
                            }
                            Button("Weighted Normal") {
                                let kind = ModifierKind.surface(.weightedNormal(.init()))
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: kind)))
                            }
                            Button("Weld") {
                                let kind = ModifierKind.surface(.weld(.init()))
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: kind)))
                            }
                            Button("Shrinkwrap") {
                                let kind = ModifierKind.surface(.shrinkwrap(.init(target: target)))
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: kind)))
                            }
                            Button("Transfer Attributes") {
                                let kind = ModifierKind.surface(.transfer(.init(target: target)))
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: kind)))
                            }
                            Button("Lattice") {
                                guard let mesh = editorState.snapshot.meshes[meshData.meshID] else { return }
                                do {
                                    let fit = try LatticeSource.fitting(mesh)
                                    let kind = ModifierKind.surface(.lattice(.init(source: fit.lattice, transform: fit.transform)))
                                    _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: kind)))
                                } catch { editorState.reportTransientError(error.localizedDescription) }
                            }
                            Button("Simple Deform (Twist)") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .simpleDeform(mode: .twist, axis: .y, angleDegrees: 90.0, factor: 0.0))))
                            }
                            Button("Simple Deform (Bend)") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .simpleDeform(mode: .bend, axis: .y, angleDegrees: 60.0, factor: 0.0))))
                            }
                            Button("Simple Deform (Taper)") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .simpleDeform(mode: .taper, axis: .y, angleDegrees: 0.0, factor: -0.45))))
                            }
                            Button("Noise Displace") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .displace(strength: 0.12, scale: 2.5, octaves: 4, seed: 421))))
                            }
                            Button("Laplacian Smooth") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .smooth(factor: 0.5, iterations: 3))))
                            }
                            Button("Voxel Remesh") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .remesh(voxelSize: 0.08, maxResolution: 96))))
                            }
                            Button("Decimate (QEM)") {
                                _ = editorState.commit(.addModifier(objectID: obj.id, modifier: ModifierSpec(kind: .decimate(ratio: 0.5, preserveBoundaries: true))))
                            }
                        }
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("macpoly.inspector.addModifier")
                }

                if !meshData.modifiers.isEmpty {
                    ForEach(Array(meshData.modifiers.enumerated()), id: \.element.id) { idx, mod in
                        modifierCard(
                            obj: obj,
                            modifier: mod,
                            index: idx,
                            total: meshData.modifiers.count,
                            isFailing: failingID == mod.id
                        )
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.inspector.modifiers")
    }

    private func modifierCard(
        obj: SceneObject,
        modifier: ModifierSpec,
        index: Int,
        total: Int,
        isFailing: Bool
    ) -> some View {
        let isHighlighted = editorState.highlightedModifierID == modifier.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Toggle("", isOn: Binding(
                    get: { modifier.enabled },
                    set: { enabled in
                        var copy = modifier
                        copy.enabled = enabled
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ))
                .labelsHidden()
                .controlSize(.mini)

                Text(modifier.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isFailing ? .red : .primary)

                if isFailing {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                        .font(.caption)
                }

                Spacer()

                Button {
                    if index > 0 {
                        _ = editorState.commit(.reorderModifier(objectID: obj.id, modifierID: modifier.id, toIndex: index - 1))
                    }
                } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless)
                .disabled(index == 0)

                Button {
                    if index + 1 < total {
                        _ = editorState.commit(.reorderModifier(objectID: obj.id, modifierID: modifier.id, toIndex: index + 1))
                    }
                } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless)
                .disabled(index + 1 >= total)

                Button {
                    _ = editorState.commit(.duplicateModifier(objectID: obj.id, modifierID: modifier.id))
                } label: { Image(systemName: "plus.square.on.square") }
                .buttonStyle(.borderless)
                .help("Duplicate Modifier")

                Button {
                    _ = editorState.commit(.removeModifier(objectID: obj.id, modifierID: modifier.id))
                } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Remove Modifier")
            }

            modifierParametersBody(obj: obj, modifier: modifier)

            HStack {
                Spacer()
                Button("Apply Through Here") {
                    editorState.applyModifiersThrough(modifier.id)
                }
                .controlSize(.mini)
                .help("Bakes modifiers up through '\(modifier.name)' into a unique editable base mesh while keeping later modifiers.")
                .accessibilityIdentifier("macpoly.inspector.modifier.applyThrough.\(modifier.name)")
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isFailing ? Color.red.opacity(0.1) : (isHighlighted ? Color.accentColor.opacity(0.12) : Color(nsColor: .textBackgroundColor).opacity(0.5)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isFailing ? Color.red : (isHighlighted ? Color.accentColor : Color.secondary.opacity(0.25)), lineWidth: isFailing || isHighlighted ? 1.5 : 0.75)
        )
    }

    @ViewBuilder
    private func modifierParametersBody(obj: SceneObject, modifier: ModifierSpec) -> some View {
        switch modifier.kind {
        case .mirror(let axis, let weld, let tol, let bisect):
            HStack {
                Picker("Axis", selection: Binding(
                    get: { axis },
                    set: { newAxis in
                        var copy = modifier
                        copy.kind = .mirror(axis: newAxis, weldCenter: weld, weldTolerance: tol, bisect: bisect)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                )) {
                    ForEach(Axis3D.allCases, id: \.self) { a in Text(a.rawValue.uppercased()).tag(a) }
                }
                .pickerStyle(.segmented)
                .controlSize(.mini)
                Toggle("Weld", isOn: Binding(
                    get: { weld },
                    set: { w in
                        var copy = modifier
                        copy.kind = .mirror(axis: axis, weldCenter: w, weldTolerance: tol, bisect: bisect)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ))
                .controlSize(.mini)
            }

        case .array(let count, let offset, let rot, let scl):
            Stepper("Copies: \(count)", value: Binding(
                get: { count },
                set: { c in
                    var copy = modifier
                    copy.kind = .array(count: c, offset: offset, rotationDegrees: rot, scale: scl)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ), in: 1...MeshBudget.arrayCopies)
            .font(.caption)
            HStack {
                Text("Offset X")
                    .font(.caption2)
                Slider(value: Binding(
                    get: { offset.x },
                    set: { nx in
                        var copy = modifier
                        copy.kind = .array(count: count, offset: SIMD3<Double>(nx, offset.y, offset.z), rotationDegrees: rot, scale: scl)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: -10...10)
                Text(String(format: "%.2f", offset.x)).font(.caption2.monospacedDigit())
            }

        case .bevel(let width, let segs, let filter, let angle):
            HStack {
                Text("Width").font(.caption2)
                Slider(value: Binding(
                    get: { width },
                    set: { w in
                        var copy = modifier
                        copy.kind = .bevel(width: w, segments: segs, filter: filter, angleDegrees: angle)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 0.005...0.4)
                Text(String(format: "%.3f", width)).font(.caption2.monospacedDigit())
            }
            Stepper("Segments: \(segs)", value: Binding(
                get: { segs },
                set: { s in
                    var copy = modifier
                    copy.kind = .bevel(width: width, segments: s, filter: filter, angleDegrees: angle)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ), in: 1...8)
            .font(.caption)

        case .solidify(let thickness, let offset, let rim):
            HStack {
                Text("Thick").font(.caption2)
                Slider(value: Binding(
                    get: { thickness },
                    set: { t in
                        var copy = modifier
                        copy.kind = .solidify(thickness: t, offset: offset, createRim: rim)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 0.005...1.0)
                Text(String(format: "%.3f", thickness)).font(.caption2.monospacedDigit())
            }
            Toggle("Create Rim", isOn: Binding(
                get: { rim },
                set: { r in
                    var copy = modifier
                    copy.kind = .solidify(thickness: thickness, offset: offset, createRim: r)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ))
            .font(.caption)

        case .subdivide(let levels, let vpLevels, let preserve, let pin):
            Stepper("Full Levels: \(levels)", value: Binding(
                get: { levels },
                set: { l in
                    var copy = modifier
                    copy.kind = .subdivide(levels: l, viewportLevels: vpLevels, preserveBoundaries: preserve, pinBoundaryCorners: pin)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ), in: 0...MeshBudget.subdivisionLevels)
            .font(.caption)
            Stepper("Viewport Levels: \(vpLevels ?? levels)", value: Binding(
                get: { vpLevels ?? levels },
                set: { v in
                    var copy = modifier
                    copy.kind = .subdivide(levels: levels, viewportLevels: v == levels ? nil : v, preserveBoundaries: preserve, pinBoundaryCorners: pin)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ), in: 0...MeshBudget.subdivisionLevels)
            .font(.caption)

            Toggle("Pin Boundary Corners", isOn: Binding(
                get: { pin },
                set: { value in
                    var copy = modifier
                    copy.kind = .subdivide(levels: levels, viewportLevels: vpLevels,
                                           preserveBoundaries: preserve, pinBoundaryCorners: value)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ))
            if !editorState.selection.selectedEdgeIDs.isEmpty {
                HStack {
                    Button("Crease") { editorState.creaseSelectedEdges(true) }
                    Menu("Weight") {
                        ForEach([25, 50, 75], id: \.self) { percent in
                            Button("\(percent)%") {
                                editorState.applyMeshOperation(.edgeCrease(Float(percent) / 100), label: "Set Edge Crease")
                            }
                        }
                    }
                    Button("Clear Crease") { editorState.creaseSelectedEdges(false) }
                }
            }

        case .simpleDeform(let mode, let axis, let angleDegrees, let factor):
            Picker("Mode", selection: Binding(
                get: { mode },
                set: { m in
                    var copy = modifier
                    copy.kind = .simpleDeform(mode: m, axis: axis, angleDegrees: angleDegrees, factor: factor)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            )) {
                ForEach(SimpleDeformMode.allCases, id: \.self) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .font(.caption)

            Picker("Axis", selection: Binding(
                get: { axis },
                set: { a in
                    var copy = modifier
                    copy.kind = .simpleDeform(mode: mode, axis: a, angleDegrees: angleDegrees, factor: factor)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            )) {
                Text("X").tag(Axis3D.x)
                Text("Y").tag(Axis3D.y)
                Text("Z").tag(Axis3D.z)
            }
            .pickerStyle(.segmented)
            .font(.caption)

            if mode == .taper {
                HStack {
                    Text("Taper: \(String(format: "%.2f", factor))").font(.caption)
                    Slider(value: Binding(
                        get: { factor },
                        set: { f in
                            var copy = modifier
                            copy.kind = .simpleDeform(mode: mode, axis: axis, angleDegrees: angleDegrees, factor: f)
                            _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                        }
                    ), in: -0.9...2.0)
                }
            } else {
                HStack {
                    Text("Angle: \(Int(angleDegrees.rounded()))°").font(.caption)
                    Slider(value: Binding(
                        get: { angleDegrees },
                        set: { deg in
                            var copy = modifier
                            copy.kind = .simpleDeform(mode: mode, axis: axis, angleDegrees: deg, factor: factor)
                            _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                        }
                    ), in: -360...360)
                }
            }

        case .displace(let strength, let scale, let octaves, let seed):
            HStack {
                Text("Strength: \(String(format: "%.3f", strength))m").font(.caption)
                Slider(value: Binding(
                    get: { strength },
                    set: { s in
                        var copy = modifier
                        copy.kind = .displace(strength: s, scale: scale, octaves: octaves, seed: seed)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: -1.0...1.0)
            }
            HStack {
                Text("Scale: \(String(format: "%.2f", scale))").font(.caption)
                Slider(value: Binding(
                    get: { scale },
                    set: { sc in
                        var copy = modifier
                        copy.kind = .displace(strength: strength, scale: sc, octaves: octaves, seed: seed)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 0.2...12.0)
            }
            Stepper("Octaves: \(octaves)", value: Binding(
                get: { octaves },
                set: { o in
                    var copy = modifier
                    copy.kind = .displace(strength: strength, scale: scale, octaves: o, seed: seed)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ), in: 1...6)
            .font(.caption)

        case .surface(let settings):
            let candidates = editorState.snapshot.objectOrder.compactMap { editorState.snapshot.objects[$0] }
                .filter { $0.id != obj.id && $0.kind.meshData != nil }
            SurfaceModifierView(operation: settings, candidates: candidates) { next in
                var copy = modifier
                copy.kind = .surface(next)
                _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
            }.id(modifier.id)
        case .boolean(let operation, let targetObjectID):
            let candidates: [SceneObject] = editorState.snapshot.objectOrder.compactMap { oid in
                guard oid != obj.id, let c = editorState.snapshot.objects[oid], c.kind.meshData != nil else { return nil }
                return c
            }
            Picker("Operation", selection: Binding(
                get: { operation },
                set: { op in
                    var copy = modifier
                    copy.kind = .boolean(operation: op, targetObjectID: targetObjectID)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            )) {
                ForEach(BooleanOperation.allCases, id: \.self) { op in
                    Text(op.displayName).tag(op)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.mini)
            Picker("Target Object", selection: Binding<ObjectID?>(
                get: { targetObjectID },
                set: { tid in
                    var copy = modifier
                    copy.kind = .boolean(operation: operation, targetObjectID: tid)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            )) {
                Text("None").tag(Optional<ObjectID>.none)
                ForEach(candidates, id: \.id) { c in
                    Text(c.name).tag(Optional(c.id))
                }
            }
            .controlSize(.small)

        case .remesh(let voxelSize, let maxResolution):
            HStack {
                Text("Voxel: \(String(format: "%.3f", voxelSize))m").font(.caption)
                Slider(value: Binding(
                    get: { voxelSize },
                    set: { v in
                        var copy = modifier
                        copy.kind = .remesh(voxelSize: v, maxResolution: maxResolution)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 0.015...0.35)
            }
            Stepper("Max Res: \(maxResolution)", value: Binding(
                get: { maxResolution },
                set: { r in
                    var copy = modifier
                    copy.kind = .remesh(voxelSize: voxelSize, maxResolution: r)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ), in: 24...160, step: 16)
            .font(.caption)

        case .decimate(let ratio, let preserveBoundaries):
            HStack {
                Text("Ratio: \(Int((ratio * 100).rounded()))%").font(.caption)
                Slider(value: Binding(
                    get: { ratio },
                    set: { r in
                        var copy = modifier
                        copy.kind = .decimate(ratio: r, preserveBoundaries: preserveBoundaries)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 0.05...1.0)
            }
            Toggle("Preserve Boundaries", isOn: Binding(
                get: { preserveBoundaries },
                set: { pb in
                    var copy = modifier
                    copy.kind = .decimate(ratio: ratio, preserveBoundaries: pb)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ))
            .font(.caption)

        case .smooth(let factor, let iterations):
            HStack {
                Text("Factor: \(String(format: "%.2f", factor))").font(.caption)
                Slider(value: Binding(
                    get: { factor },
                    set: { f in
                        var copy = modifier
                        copy.kind = .smooth(factor: f, iterations: iterations)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 0.05...1.0)
            }
            Stepper("Iterations: \(iterations)", value: Binding(
                get: { iterations },
                set: { it in
                    var copy = modifier
                    copy.kind = .smooth(factor: factor, iterations: it)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ), in: 1...30)
            .font(.caption)

        case .wireframe(let thickness, let replaceOriginal):
            HStack {
                Text("Thickness: \(String(format: "%.3f", thickness))m").font(.caption)
                Slider(value: Binding(
                    get: { thickness },
                    set: { th in
                        var copy = modifier
                        copy.kind = .wireframe(thickness: th, replaceOriginal: replaceOriginal)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 0.005...0.30)
            }
            Toggle("Replace Original Surface", isOn: Binding(
                get: { replaceOriginal },
                set: { rep in
                    var copy = modifier
                    copy.kind = .wireframe(thickness: thickness, replaceOriginal: rep)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ))
            .font(.caption)

        case .screw(let angleDegrees, let steps, let screwOffset, let axis):
            Picker("Axis", selection: Binding(
                get: { axis },
                set: { ax in
                    var copy = modifier
                    copy.kind = .screw(angleDegrees: angleDegrees, steps: steps, screwOffset: screwOffset, axis: ax)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            )) {
                Text("X").tag(Axis3D.x); Text("Y").tag(Axis3D.y); Text("Z").tag(Axis3D.z)
            }
            .pickerStyle(.segmented)
            .controlSize(.mini)
            HStack {
                Text("Angle: \(Int(angleDegrees.rounded()))°").font(.caption)
                Slider(value: Binding(
                    get: { angleDegrees },
                    set: { a in
                        var copy = modifier
                        copy.kind = .screw(angleDegrees: a, steps: steps, screwOffset: screwOffset, axis: axis)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: -720...720)
            }
            HStack {
                Text("Screw: \(String(format: "%.2f", screwOffset))m").font(.caption)
                Slider(value: Binding(
                    get: { screwOffset },
                    set: { off in
                        var copy = modifier
                        copy.kind = .screw(angleDegrees: angleDegrees, steps: steps, screwOffset: off, axis: axis)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: -6.0...6.0)
            }
            Stepper("Steps: \(steps)", value: Binding(
                get: { steps },
                set: { st in
                    var copy = modifier
                    copy.kind = .screw(angleDegrees: angleDegrees, steps: st, screwOffset: screwOffset, axis: axis)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ), in: 3...64)
            .font(.caption)

        case .hairStrands(let count, let length, let rootRadius, let segments, let gravity, let curl, let seed, let keepBase):
            HStack {
                Text("Strands: \(count)").font(.caption.monospacedDigit())
                Slider(value: Binding(
                    get: { Double(count) },
                    set: { v in
                        var copy = modifier
                        copy.kind = .hairStrands(count: Int(v.rounded()), length: length, rootRadius: rootRadius, segments: segments, gravity: gravity, curl: curl, seed: seed, keepBase: keepBase)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 16...1200)
            }
            HStack {
                Text("Length: \(String(format: "%.2fm", length))").font(.caption.monospacedDigit())
                Slider(value: Binding(
                    get: { length },
                    set: { v in
                        var copy = modifier
                        copy.kind = .hairStrands(count: count, length: v, rootRadius: rootRadius, segments: segments, gravity: gravity, curl: curl, seed: seed, keepBase: keepBase)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 0.05...2.5)
            }
            HStack {
                Text("Curl: \(String(format: "%.2f", curl))").font(.caption.monospacedDigit())
                Slider(value: Binding(
                    get: { curl },
                    set: { v in
                        var copy = modifier
                        copy.kind = .hairStrands(count: count, length: length, rootRadius: rootRadius, segments: segments, gravity: gravity, curl: v, seed: seed, keepBase: keepBase)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 0.0...1.0)
            }
            Toggle("Keep Emitter Surface", isOn: Binding(
                get: { keepBase },
                set: { kb in
                    var copy = modifier
                    copy.kind = .hairStrands(count: count, length: length, rootRadius: rootRadius, segments: segments, gravity: gravity, curl: curl, seed: seed, keepBase: kb)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            ))
            .font(.caption)

        case .particleEmitter(let preset, let count, let speed, let spreadDegrees, let gravity, let particleSize, let lifetime, let seed, let keepBase):
            Picker("Preset", selection: Binding(
                get: { preset },
                set: { p in
                    var copy = modifier
                    copy.kind = .particleEmitter(preset: p, count: count, speed: speed, spreadDegrees: spreadDegrees, gravity: gravity, particleSize: particleSize, lifetime: lifetime, seed: seed, keepBase: keepBase)
                    _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                }
            )) {
                ForEach(ParticlePresetKind.allCases, id: \.self) { pk in
                    Text(pk.displayName).tag(pk)
                }
            }
            .controlSize(.mini)
            HStack {
                Text("Count: \(count)").font(.caption.monospacedDigit())
                Slider(value: Binding(
                    get: { Double(count) },
                    set: { v in
                        var copy = modifier
                        copy.kind = .particleEmitter(preset: preset, count: Int(v.rounded()), speed: speed, spreadDegrees: spreadDegrees, gravity: gravity, particleSize: particleSize, lifetime: lifetime, seed: seed, keepBase: keepBase)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 16...600)
            }
            HStack {
                Text("Speed: \(String(format: "%.1f", speed))").font(.caption.monospacedDigit())
                Slider(value: Binding(
                    get: { speed },
                    set: { v in
                        var copy = modifier
                        copy.kind = .particleEmitter(preset: preset, count: count, speed: v, spreadDegrees: spreadDegrees, gravity: gravity, particleSize: particleSize, lifetime: lifetime, seed: seed, keepBase: keepBase)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 0.2...10.0)
            }
            HStack {
                Text("Size: \(String(format: "%.2fm", particleSize))").font(.caption.monospacedDigit())
                Slider(value: Binding(
                    get: { particleSize },
                    set: { v in
                        var copy = modifier
                        copy.kind = .particleEmitter(preset: preset, count: count, speed: speed, spreadDegrees: spreadDegrees, gravity: gravity, particleSize: v, lifetime: lifetime, seed: seed, keepBase: keepBase)
                        _ = editorState.commit(.updateModifier(objectID: obj.id, modifier: copy))
                    }
                ), in: 0.02...0.5)
            }
        }
    }

    // MARK: - V1.3 Advanced Modeling Card (Boolean, Bisect, Remesh, Decimate, Bake)

    private func advancedModelingSection(obj: SceneObject) -> some View {
        let otherMeshes: [SceneObject] = editorState.snapshot.objectOrder.compactMap { oid in
            guard oid != obj.id,
                  let candidate = editorState.snapshot.objects[oid],
                  candidate.kind.meshData != nil else { return nil }
            return candidate
        }
        let effectiveBoolTarget = booleanSecondaryID.flatMap { id in otherMeshes.contains(where: { $0.id == id }) ? id : nil } ?? otherMeshes.first?.id
        let effectiveHighPoly = bakeHighPolyID.flatMap { id in otherMeshes.contains(where: { $0.id == id }) ? id : nil } ?? otherMeshes.first?.id

        return GroupBox {
            DisclosureGroup("Advanced Modeling", isExpanded: $isAdvancedModelingExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    // 1. CSG Boolean
                    VStack(alignment: .leading, spacing: 5) {
                        Text("CSG Boolean")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Picker("Operand B", selection: Binding<ObjectID?>(
                            get: { effectiveBoolTarget },
                            set: { booleanSecondaryID = $0 }
                        )) {
                            if otherMeshes.isEmpty {
                                Text("No other mesh").tag(ObjectID?.none)
                            }
                            ForEach(otherMeshes, id: \.id) { m in
                                Text(m.name).tag(ObjectID?.some(m.id))
                            }
                        }
                        .controlSize(.small)
                        .disabled(otherMeshes.isEmpty)

                        Toggle("Delete Operand B", isOn: $booleanDeleteSecondary)
                            .font(.caption2)

                        HStack(spacing: 4) {
                            Button("Union") {
                                if let targetID = effectiveBoolTarget {
                                    editorState.applyBoolean(secondaryObjectID: targetID, operation: .union, deleteSecondary: booleanDeleteSecondary)
                                }
                            }
                            .controlSize(.small)
                            .disabled(effectiveBoolTarget == nil)

                            Button("Difference") {
                                if let targetID = effectiveBoolTarget {
                                    editorState.applyBoolean(secondaryObjectID: targetID, operation: .difference, deleteSecondary: booleanDeleteSecondary)
                                }
                            }
                            .controlSize(.small)
                            .disabled(effectiveBoolTarget == nil)

                            Button("Intersect") {
                                if let targetID = effectiveBoolTarget {
                                    editorState.applyBoolean(secondaryObjectID: targetID, operation: .intersection, deleteSecondary: booleanDeleteSecondary)
                                }
                            }
                            .controlSize(.small)
                            .disabled(effectiveBoolTarget == nil)
                        }
                    }

                    Divider()

                    // 2. Plane Bisect
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Plane Bisect")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Picker("Axis", selection: $bisectAxis) {
                            ForEach(Axis3D.allCases, id: \.self) { axis in
                                Text(axis.rawValue.uppercased()).tag(axis)
                            }
                        }
                        .pickerStyle(.segmented)
                        .controlSize(.small)

                        HStack(spacing: 8) {
                            Toggle("Clear Inner", isOn: $bisectClearInner).font(.caption2)
                            Toggle("Clear Outer", isOn: $bisectClearOuter).font(.caption2)
                        }
                        HStack {
                            Toggle("Fill Cap", isOn: $bisectFillCap).font(.caption2)
                            Spacer()
                            Button("Bisect") {
                                editorState.applyBisect(
                                    axis: bisectAxis,
                                    clearInner: bisectClearInner,
                                    clearOuter: bisectClearOuter,
                                    fillCap: bisectFillCap
                                )
                            }
                            .controlSize(.small)
                            .buttonStyle(.bordered)
                        }
                    }

                    Divider()

                    // 3. Voxel Remesh
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Voxel Remesh (SDF)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack {
                            Text("Voxel").font(.caption2)
                            Slider(value: $remeshVoxelSize, in: 0.02...0.40)
                            Text(String(format: "%.2fm", remeshVoxelSize))
                                .font(.caption2.monospacedDigit())
                                .frame(width: 40, alignment: .trailing)
                        }
                        Button("Voxel Remesh") {
                            editorState.applyVoxelRemesh(voxelSize: remeshVoxelSize)
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Retopology")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("Quad Remesh…") { editorState.executeCommand(id: "model.quadRemesh") }
                                .accessibilityIdentifier("macpoly.inspector.quadRemesh")
                            Button(editorState.quadDraw.isActive ? "Stop Quad Draw" : "Quad Draw") {
                                editorState.executeCommand(id: "model.quadDraw")
                            }
                            .help("Draw a cage on this mesh. To continue a cage, select the sculpt first, then the cage.")
                            .accessibilityIdentifier("macpoly.inspector.quadDraw")
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        if editorState.quadDraw.isActive {
                            Text(QuadDrawTool.help).font(.caption2).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Divider()

                    // 4. QEM Decimate
                    VStack(alignment: .leading, spacing: 5) {
                        Text("QEM Decimate")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack {
                            Text("Keep").font(.caption2)
                            Slider(value: $decimateRatio, in: 0.10...0.90)
                            Text(String(format: "%.0f%%", decimateRatio * 100.0))
                                .font(.caption2.monospacedDigit())
                                .frame(width: 34, alignment: .trailing)
                        }
                        HStack {
                            Toggle("Preserve Bounds", isOn: $decimatePreserveBoundaries).font(.caption2)
                            Spacer()
                            Button("Decimate") {
                                editorState.applyDecimateQEM(targetRatio: decimateRatio, preserveBoundaries: decimatePreserveBoundaries)
                            }
                            .controlSize(.small)
                            .buttonStyle(.bordered)
                        }
                    }

                    Divider()

                    // 5. High-to-Low Map Baker
                    VStack(alignment: .leading, spacing: 5) {
                        Text("High-to-Low Map Baker")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Picker("High-Poly", selection: Binding<ObjectID?>(
                            get: { effectiveHighPoly },
                            set: { bakeHighPolyID = $0 }
                        )) {
                            if otherMeshes.isEmpty {
                                Text("No high-poly mesh").tag(ObjectID?.none)
                            }
                            ForEach(otherMeshes, id: \.id) { m in
                                Text(m.name).tag(ObjectID?.some(m.id))
                            }
                        }
                        .controlSize(.small)
                        .disabled(otherMeshes.isEmpty)

                        Picker("Map Type", selection: $bakeMapType) {
                            Text("Normal").tag(BakeMapType.tangentNormal)
                            Text("AO").tag(BakeMapType.ambientOcclusion)
                            Text("Curvature").tag(BakeMapType.curvature)
                            Text("Height").tag(BakeMapType.height)
                        }
                        .controlSize(.small)

                        Picker("Resolution", selection: $bakeResolution) {
                            Text("512²").tag(512)
                            Text("1024²").tag(1024)
                            Text("2048²").tag(2048)
                        }
                        .pickerStyle(.segmented)
                        .controlSize(.small)

                        Picker("Cage", selection: $bakeCage) {
                            Text("Normal offset").tag(ObjectID?.none)
                            ForEach(otherMeshes, id: \.id) { m in
                                Text(m.name).tag(ObjectID?.some(m.id))
                            }
                        }
                        .controlSize(.small)
                        if bakeCage == nil {
                            TextField("Distance", value: $bakeReach, format: .number)
                                .textFieldStyle(.roundedBorder).controlSize(.small)
                        }
                        Stepper("Margin  \(bakeMargin) px", value: $bakeMargin, in: 0...64)
                        Toggle("Bake 2 × 2 UDIM on active UVs", isOn: $bakeUDIM)
                        if editorState.isBakingMap {
                            Button("Cancel Bake") { editorState.cancelMapBake() }
                        }
                        Button("Bake & Assign to Material") {
                            if let highID = effectiveHighPoly {
                                editorState.bakeHighToLowAndAssign(
                                    highPolyObjectID: highID,
                                    mapType: bakeMapType,
                                    resolution: bakeResolution, cageDistance: bakeReach, cageID: bakeCage,
                                    margin: bakeMargin, tiles: bakeUDIM ? [1001,1002,1011,1012] : [1001]
                                )
                            }
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .disabled(effectiveHighPoly == nil || editorState.isBakingMap)
                        .accessibilityIdentifier("macpoly.inspector.bakeAndAssign")
                    }

                    Divider()

                    // V1.9 One-Click Mesh Auto-Repair
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Mesh Diagnostics & Auto-Repair")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("Welds coincident vertices, removes degenerate/duplicate faces, caps open holes, and orients outward normals in one undoable step.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Button {
                            _ = editorState.autoRepairActiveMesh()
                        } label: {
                            Label("Auto-Repair Mesh", systemImage: "wrench.and.screwdriver")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("macpoly.inspector.autoRepairMesh")
                    }

                    Divider()

                    // V2.4 One-Click Smart UV Auto-Seam, LSCM Unwrap & Texel Equalizer
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Smart UV Auto-Seam & Equalize")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("Automatically marks sharp-angle seams (45°), runs LSCM unwrap, equalizes texel density, and packs UV islands cleanly.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Button {
                            editorState.smartUnwrapActiveMesh()
                        } label: {
                            Label("Smart UV Unwrap & Pack", systemImage: "square.grid.3x3.topleft.filled")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("macpoly.inspector.smartUVUnwrap")
                    }

                    Divider()

                    // V3.0 Live 3D Print-Prep Readiness Validator & 1-Click STL Export
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("3D Print Readiness (STL)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let report = printPrepReport {
                                Label(
                                    report.isPrintReady ? "Print Ready" : "Needs Repair",
                                    systemImage: report.isPrintReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                                )
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(report.isPrintReady ? .green : .orange)
                            }
                        }

                        if let report = printPrepReport {
                            let d = report.combinedDimensionsMM
                            VStack(alignment: .leading, spacing: 3) {
                                Text(String(format: "Size: %.1f × %.1f × %.1f mm", d.x, d.y, d.z))
                                    .font(.caption2.monospacedDigit())
                                Text(String(format: "Volume: %.1f cm³  ·  Est. PLA: %.1f g (20%% infill)", report.totalVolumeCubicCM, report.estimatedPLAMassGrams))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text("Triangles: \(report.totalTriangles)  ·  Plate (256 mm): \(report.fitsBuildVolume ? "Fits" : "Oversize")")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(report.fitsBuildVolume ? Color.secondary : Color.orange)
                            }
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        }

                        HStack(spacing: 6) {
                            Button {
                                printPrepReport = STLExchange.analyze3DPrintReadiness(snapshot: editorState.snapshot)
                                printPrepExportMessage = nil
                            } label: {
                                Label("Check Print", systemImage: "cube.transparent")
                                    .frame(maxWidth: .infinity)
                            }
                            .controlSize(.small)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("macpoly.inspector.checkPrintPrep")

                            Button {
                                let panel = NSSavePanel()
                                panel.title = "Export 3D Print STL (mm)"
                                panel.nameFieldStringValue = "\(editorState.snapshot.name).stl"
                                if let stlType = UTType(filenameExtension: "stl") {
                                    panel.allowedContentTypes = [stlType]
                                }
                                if panel.runModal() == .OK, let dest = panel.url {
                                    do {
                                        let stats = try STLExchange.exportSTL(
                                            snapshot: editorState.snapshot,
                                            to: dest,
                                            options: STLExportOptions(unitScale: 1000.0, ascii: false)
                                        )
                                        printPrepExportMessage = "Exported \(stats.triangleCount) tris to \(dest.lastPathComponent)"
                                    } catch {
                                        printPrepExportMessage = "Export failed: \(error.localizedDescription)"
                                    }
                                }
                            } label: {
                                Label("Export STL", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("macpoly.inspector.exportSTL")
                        }

                        if let msg = printPrepExportMessage {
                            Text(msg)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Divider()

                    // V2.0 Deterministic Physics Simulation (Rigid Body & Cloth)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Physics Simulation")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Button {
                                editorState.simulateAndBakeRigidBodies()
                            } label: {
                                Label("Bake Rigid Drop", systemImage: "cube.transparent")
                                    .frame(maxWidth: .infinity)
                            }
                            .controlSize(.small)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("macpoly.inspector.physicsRigidDrop")

                            Button {
                                editorState.drapeActiveMeshAsCloth()
                            } label: {
                                Label("Drape Cloth", systemImage: "wind")
                                    .frame(maxWidth: .infinity)
                            }
                            .controlSize(.small)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("macpoly.inspector.physicsClothDrape")
                        }
                    }
                }
                .padding(.top, 6)
            }
            .font(.subheadline.weight(.semibold))
        }
        .accessibilityIdentifier("macpoly.inspector.advancedModeling")
    }

    // MARK: - V1.5 Rigging & Skinning Card

    private func riggingAndSkinningSection(activeObject: SceneObject?) -> some View {
        let allSkeletons: [SkeletonResource] = Array(editorState.snapshot.skeletons.values)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let activeMeshData = activeObject?.kind.meshData
        let boundSkeletonID = activeMeshData?.skinBinding?.skeletonID

        let effectiveSelectedID: SkeletonID? = {
            if let sel = selectedSkeletonID, editorState.snapshot.skeletons[sel] != nil {
                return sel
            }
            if let bound = boundSkeletonID, editorState.snapshot.skeletons[bound] != nil {
                return bound
            }
            return allSkeletons.first?.id
        }()
        let activeSkeleton: SkeletonResource? = effectiveSelectedID.flatMap { editorState.snapshot.skeletons[$0] }

        return GroupBox {
            DisclosureGroup("Rigging & Skinning (\(allSkeletons.count))", isExpanded: $isRiggingExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    // 1. Document Skeletons List & Creation
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Armatures")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Create 2-Bone Armature") {
                                if let newID = editorState.createTwoBoneArmature() {
                                    selectedSkeletonID = newID
                                }
                            }
                            .controlSize(.small)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("macpoly.inspector.rigging.createTwoBone")
                        }

                        if allSkeletons.isEmpty {
                            Text("No armatures in scene. Create a 2-Bone Armature to rig and pose meshes.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(allSkeletons, id: \.id) { skel in
                                let isSelected = (skel.id == effectiveSelectedID)
                                HStack(spacing: 6) {
                                    Image(systemName: "figure.stand")
                                        .font(.caption)
                                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                    Text(skel.name)
                                        .font(.caption.weight(isSelected ? .semibold : .regular))
                                    Text("(\(skel.joints.count) joints)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if boundSkeletonID == skel.id {
                                        Text("Bound")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                                    }
                                    Button {
                                        if selectedSkeletonID == skel.id {
                                            selectedSkeletonID = nil
                                        }
                                        editorState.deleteSkeleton(skel.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Delete Armature")
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(isSelected ? Color.accentColor.opacity(0.14) : Color(nsColor: .textBackgroundColor).opacity(0.45))
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    selectedSkeletonID = skel.id
                                }
                            }
                        }
                    }

                    // 2. Active Mesh Skinning Controls
                    if let obj = activeObject, let mData = activeMeshData {
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Mesh Skinning (\(obj.name))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)

                            Picker("Skeleton", selection: Binding<SkeletonID?>(
                                get: { effectiveSelectedID },
                                set: { selectedSkeletonID = $0 }
                            )) {
                                if allSkeletons.isEmpty {
                                    Text("No armature").tag(SkeletonID?.none)
                                }
                                ForEach(allSkeletons, id: \.id) { skel in
                                    Text(skel.name).tag(SkeletonID?.some(skel.id))
                                }
                            }
                            .controlSize(.small)
                            .disabled(allSkeletons.isEmpty)
                            .accessibilityIdentifier("macpoly.inspector.rigging.skeletonPicker")

                            let isBound = (mData.skinBinding != nil)
                            let dqsEnabled = mData.skinBinding?.useDualQuaternion ?? bindUseDualQuaternion

                            HStack {
                                Toggle("Dual-Quaternion Skinning", isOn: Binding<Bool>(
                                    get: { dqsEnabled },
                                    set: { newValue in
                                        bindUseDualQuaternion = newValue
                                        if isBound {
                                            editorState.setActiveMeshSkinDualQuaternion(newValue)
                                        }
                                    }
                                ))
                                .font(.caption)
                                .accessibilityIdentifier("macpoly.inspector.rigging.dqsToggle")
                                Spacer()
                                Text(dqsEnabled ? "DQS" : "LBS")
                                    .font(.caption2.monospaced().weight(.semibold))
                                    .foregroundStyle(dqsEnabled ? Color.accentColor : .secondary)
                            }

                            HStack(spacing: 6) {
                                Button("Bind Automatic Weights") {
                                    if let targetID = effectiveSelectedID {
                                        editorState.bindActiveMeshToSkeleton(targetID, useDualQuaternion: dqsEnabled)
                                    }
                                }
                                .controlSize(.small)
                                .buttonStyle(.borderedProminent)
                                .disabled(effectiveSelectedID == nil)
                                .accessibilityIdentifier("macpoly.inspector.rigging.bindAutoWeights")

                                Button("Unbind") {
                                    editorState.unbindActiveMeshSkeleton()
                                }
                                .controlSize(.small)
                                .buttonStyle(.bordered)
                                .disabled(!isBound)
                                .accessibilityIdentifier("macpoly.inspector.rigging.unbind")
                            }
                        }
                    }

                    // 3. Joint Pose & Inverse Kinematics for Active / Bound Skeleton
                    if let skel = activeSkeleton {
                        Button("Edit Rig, Poses & Weights…", systemImage: "figure.arms.open") {
                            showRigEditor = true
                        }
                        .accessibilityIdentifier("macpoly.inspector.rigging.editor")
                        .sheet(isPresented: $showRigEditor) {
                            RigWorkspace(editor: editorState, skeletonID: skel.id)
                        }
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Joint Pose — \(skel.name)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Reset Pose") {
                                    editorState.resetSkeletonPose(skeletonID: skel.id)
                                }
                                .controlSize(.mini)
                                .disabled(skel.poseOverrides.isEmpty)
                            }

                            ForEach(skel.joints, id: \.id) { joint in
                                jointPoseCard(skeleton: skel, joint: joint)
                            }
                        }

                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Inverse Kinematics (\(skel.ikConstraints.count))")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Add 2-Bone IK Target") {
                                    editorState.addTwoBoneIKTarget(skeletonID: skel.id)
                                }
                                .controlSize(.small)
                                .buttonStyle(.bordered)
                                .disabled(skel.joints.count < 2)
                                .accessibilityIdentifier("macpoly.inspector.rigging.addIK")
                            }

                            if skel.ikConstraints.isEmpty {
                                Text("No IK constraints. Add a 2-Bone IK Target to drive the chain.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(skel.ikConstraints, id: \.id) { ik in
                                    ikConstraintCard(skeleton: skel, constraint: ik)
                                }
                            }

                            Divider()

                            // V1.9 Weight Heatmap Overlay Inspection
                            VStack(alignment: .leading, spacing: 5) {
                                Toggle("Show Vertex Weight Heatmap", isOn: Binding(
                                    get: { editorState.showWeightHeatmap },
                                    set: { v in
                                        editorState.showWeightHeatmap = v
                                        editorState.reevaluateScene()
                                    }
                                ))
                                .font(.caption)
                                if editorState.showWeightHeatmap && !skel.joints.isEmpty {
                                    Picker("Inspect Joint", selection: Binding(
                                        get: { min(max(editorState.weightHeatmapJointIndex, 0), skel.joints.count - 1) },
                                        set: { idx in
                                            editorState.weightHeatmapJointIndex = idx
                                            editorState.reevaluateScene()
                                        }
                                    )) {
                                        ForEach(Array(skel.joints.enumerated()), id: \.offset) { idx, joint in
                                            Text("\(idx): \(joint.name)").tag(idx)
                                        }
                                    }
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 6)
            }
            .font(.subheadline.weight(.semibold))
        }
        .accessibilityIdentifier("macpoly.inspector.rigging")
    }

    private func jointPoseCard(skeleton: SkeletonResource, joint: JointNode) -> some View {
        let currentTransform = skeleton.poseOverrides[joint.id] ?? joint.restLocalTransform
        let euler = currentTransform.rotation.toEulerXYZDegrees()

        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(joint.parentJointID == nil ? joint.name : "↳ \(joint.name)")
                    .font(.caption.weight(.medium))
                Spacer()
                Text(String(format: "%.0f°, %.0f°, %.0f°", euler.x, euler.y, euler.z))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            jointEulerSliderRow(axis: "X", color: .red, value: euler.x) { nx in
                editorState.poseJointEulerDegrees(
                    skeletonID: skeleton.id,
                    jointID: joint.id,
                    eulerDegrees: SIMD3<Double>(nx, euler.y, euler.z)
                )
            }
            jointEulerSliderRow(axis: "Y", color: .green, value: euler.y) { ny in
                editorState.poseJointEulerDegrees(
                    skeletonID: skeleton.id,
                    jointID: joint.id,
                    eulerDegrees: SIMD3<Double>(euler.x, ny, euler.z)
                )
            }
            jointEulerSliderRow(axis: "Z", color: .blue, value: euler.z) { nz in
                editorState.poseJointEulerDegrees(
                    skeletonID: skeleton.id,
                    jointID: joint.id,
                    eulerDegrees: SIMD3<Double>(euler.x, euler.y, nz)
                )
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.45))
        )
    }

    private func jointEulerSliderRow(
        axis: String,
        color: Color,
        value: Double,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        HStack(spacing: 4) {
            Text(axis)
                .font(.caption2.weight(.bold))
                .foregroundStyle(color)
                .frame(width: 12)
            Slider(
                value: Binding(
                    get: { max(-180.0, min(180.0, value)) },
                    set: { onChange($0) }
                ),
                in: -180.0...180.0
            )
            .controlSize(.mini)
            Text(String(format: "%+.0f°", value))
                .font(.caption2.monospacedDigit())
                .frame(width: 36, alignment: .trailing)
        }
    }

    private func ikConstraintCard(skeleton: SkeletonResource, constraint: IKConstraint) -> some View {
        let target = constraint.targetWorldPosition
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(constraint.name)
                    .font(.caption.weight(.semibold))
                Spacer()
                Button {
                    editorState.removeIKConstraint(skeletonID: skeleton.id, constraintID: constraint.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .help("Remove IK Constraint")
            }

            ikAxisSliderRow(axis: "X", color: .red, value: target.x) { nx in
                var copy = constraint
                copy.targetWorldPosition = SIMD3<Double>(nx, target.y, target.z)
                editorState.updateIKConstraint(skeletonID: skeleton.id, constraint: copy)
            }
            ikAxisSliderRow(axis: "Y", color: .green, value: target.y) { ny in
                var copy = constraint
                copy.targetWorldPosition = SIMD3<Double>(target.x, ny, target.z)
                editorState.updateIKConstraint(skeletonID: skeleton.id, constraint: copy)
            }
            ikAxisSliderRow(axis: "Z", color: .blue, value: target.z) { nz in
                var copy = constraint
                copy.targetWorldPosition = SIMD3<Double>(target.x, target.y, nz)
                editorState.updateIKConstraint(skeletonID: skeleton.id, constraint: copy)
            }

            HStack(spacing: 4) {
                Text("Wt")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { constraint.weight },
                        set: { w in
                            var copy = constraint
                            copy.weight = w
                            editorState.updateIKConstraint(skeletonID: skeleton.id, constraint: copy)
                        }
                    ),
                    in: 0.0...1.0
                )
                .controlSize(.mini)
                Text(String(format: "%.0f%%", constraint.weight * 100.0))
                    .font(.caption2.monospacedDigit())
                    .frame(width: 34, alignment: .trailing)
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.5))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.secondary.opacity(0.22), lineWidth: 0.75)
        )
    }

    private func ikAxisSliderRow(
        axis: String,
        color: Color,
        value: Double,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        HStack(spacing: 4) {
            Text(axis)
                .font(.caption2.weight(.bold))
                .foregroundStyle(color)
                .frame(width: 12)
            Slider(
                value: Binding(
                    get: { max(-5.0, min(5.0, value)) },
                    set: { onChange($0) }
                ),
                in: -5.0...5.0
            )
            .controlSize(.mini)
            Text(String(format: "%.2f", value))
                .font(.caption2.monospacedDigit())
                .frame(width: 36, alignment: .trailing)
        }
    }

    // MARK: - V1.5 Shape Keys (Morph Targets) Card

    private func shapeKeysSection(obj: SceneObject, meshData: MeshObjectData) -> some View {
        return GroupBox {
            DisclosureGroup("Shape Keys (Morph Targets) (\(meshData.shapeKeys.count))", isExpanded: $isShapeKeysExpanded) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Button("+ Add Inflate Morph") {
                            editorState.addInflateShapeKeyToActiveMesh()
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("macpoly.inspector.shapeKeys.addInflate")

                        Button("+ Add Taper Morph") {
                            editorState.addTaperShapeKeyToActiveMesh()
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("macpoly.inspector.shapeKeys.addTaper")
                    }

                    if meshData.shapeKeys.isEmpty {
                        Text("No shape keys. Add an Inflate or Taper morph target to blend vertex deformations.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(meshData.shapeKeys, id: \.id) { key in
                            let isKeyed = editorState.hasShapeKeyKeyframeAtCurrentFrame(objectID: obj.id, shapeKeyID: key.id)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(key.name)
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    Text(String(format: "%.0f%%", key.weight * 100.0))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)

                                    Button {
                                        editorState.insertShapeKeyKeyframe(
                                            objectID: obj.id,
                                            shapeKeyID: key.id,
                                            weight: key.weight
                                        )
                                    } label: {
                                        Image(systemName: isKeyed ? "diamond.fill" : "diamond")
                                            .font(.caption)
                                            .foregroundStyle(isKeyed ? Color.orange : Color.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Insert Shape Key Weight Keyframe at Frame \(editorState.currentFrame)")
                                    .accessibilityIdentifier("macpoly.inspector.shapeKeys.keyframe.\(key.name)")

                                    Button {
                                        editorState.removeShapeKey(objectID: obj.id, shapeKeyID: key.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption2)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Remove Shape Key")
                                    .accessibilityIdentifier("macpoly.inspector.shapeKeys.remove.\(key.name)")
                                }

                                Slider(
                                    value: Binding(
                                        get: { key.weight },
                                        set: { w in
                                            editorState.setShapeKeyWeight(
                                                objectID: obj.id,
                                                shapeKeyID: key.id,
                                                weight: w
                                            )
                                        }
                                    ),
                                    in: 0.0...1.0
                                )
                                .controlSize(.small)
                                .accessibilityIdentifier("macpoly.inspector.shapeKeys.slider.\(key.name)")
                            }
                            .padding(6)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.5))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.secondary.opacity(0.22), lineWidth: 0.75)
                            )
                        }
                    }
                }
                .padding(.top, 6)
            }
            .font(.subheadline.weight(.semibold))
        }
        .accessibilityIdentifier("macpoly.inspector.shapeKeys")
    }

    // MARK: - Material Slots (SURF-02)

    private func materialSlotsSection(obj: SceneObject, meshData: MeshObjectData) -> some View {
        let allMaterials = Array(editorState.snapshot.materials.values).sorted { $0.name < $1.name }
        return GroupBox("Material Slots") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(meshData.materialSlots.enumerated()), id: \.offset) { idx, matID in
                    HStack {
                        Text("Slot \(idx)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("", selection: Binding<MaterialID?>(
                            get: { matID },
                            set: { newID in
                                _ = editorState.commit(.assignMaterial(objectID: obj.id, slotIndex: idx, materialID: newID))
                            }
                        )) {
                            Text("Default Neutral").tag(MaterialID?.none)
                            ForEach(allMaterials, id: \.id) { mat in
                                Text(mat.name).tag(MaterialID?.some(mat.id))
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                    }
                }
                HStack {
                    Button("+ New Material") {
                        let mat = MaterialResource(name: "Material \(editorState.snapshot.materials.count + 1)")
                        if editorState.commit(.createMaterial(material: mat)) {
                            _ = editorState.commit(.assignMaterial(objectID: obj.id, slotIndex: 0, materialID: mat.id))
                        }
                    }
                    .controlSize(.small)
                    Spacer()
                    Button("Open Material Editor") {
                        editorState.setWorkspace(.uvMaterials)
                    }
                    .controlSize(.small)
                }

                if let activeMatID = meshData.materialSlots.compactMap({ $0 }).first,
                   let activeMat = editorState.snapshot.materials[activeMatID] {
                    Divider().padding(.vertical, 2)
                    MaterialPresetsGridView(material: activeMat) { updated in
                        _ = editorState.commit(.updateMaterial(material: updated))
                    }
                    Divider().padding(.vertical, 2)
                    AdvancedPBRMaterialSectionView(material: activeMat) { updated in
                        _ = editorState.commit(.updateMaterial(material: updated))
                    }
                }
            }
        }
    }

    // MARK: - Camera & Light Sections (SURF-03)

    private func cameraSection(obj: SceneObject, camera: CameraData) -> some View {
        let isPersp: Bool = {
            if case .perspective = camera.projection { return true }
            return false
        }()

        return GroupBox("Camera") {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Projection", selection: Binding(
                    get: { isPersp },
                    set: { persp in
                        var copy = camera
                        copy.projection = persp ? .perspective(focalLengthMM: 36.0) : .orthographic(width: 8.0)
                        _ = editorState.commit(.updateCamera(objectID: obj.id, camera: copy))
                    }
                )) {
                    Text("Perspective").tag(true)
                    Text("Orthographic").tag(false)
                }
                .pickerStyle(.segmented)
                .controlSize(.small)

                switch camera.projection {
                case .perspective(let fl):
                    HStack {
                        Text("Focal (36mm)").font(.caption)
                        Slider(value: Binding(
                            get: { fl },
                            set: { v in
                                var copy = camera
                                copy.projection = .perspective(focalLengthMM: v)
                                _ = editorState.commit(.updateCamera(objectID: obj.id, camera: copy))
                            }
                        ), in: 12...200)
                        Text(String(format: "%.0f mm", fl)).font(.caption.monospacedDigit())
                    }
                case .orthographic(let w):
                    HStack {
                        Text("Ortho Width").font(.caption)
                        Slider(value: Binding(
                            get: { w },
                            set: { v in
                                var copy = camera
                                copy.projection = .orthographic(width: v)
                                _ = editorState.commit(.updateCamera(objectID: obj.id, camera: copy))
                            }
                        ), in: 0.5...100)
                        Text(String(format: "%.1f m", w)).font(.caption.monospacedDigit())
                    }
                }

                Toggle("Show Safe Frame", isOn: Binding(
                    get: { camera.showSafeFrame },
                    set: { v in
                        var copy = camera
                        copy.showSafeFrame = v
                        _ = editorState.commit(.updateCamera(objectID: obj.id, camera: copy))
                    }
                ))
                .font(.caption)

                Toggle("Lock Camera to View", isOn: Binding(
                    get: { camera.lockedToView },
                    set: { v in
                        var copy = camera
                        copy.lockedToView = v
                        _ = editorState.commit(.updateCamera(objectID: obj.id, camera: copy))
                    }
                ))
                .font(.caption)

                HStack {
                    Button(editorState.snapshot.renderSettings.activeCameraID == obj.id ? "Active Shot Camera" : "Set Active Camera") {
                        _ = editorState.commit(.setActiveCamera(obj.id))
                    }
                    .controlSize(.small)
                    .disabled(editorState.snapshot.renderSettings.activeCameraID == obj.id)

                    Button("Look Through") {
                        editorState.editorCamera.activeSceneCameraID = obj.id
                        editorState.reevaluateScene()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func lightSection(obj: SceneObject, light: LightData) -> some View {
        let kindIndex: Int = {
            switch light.kind {
            case .directional: return 0
            case .point: return 1
            case .spot: return 2
            case .area: return 3
            }
        }()

        return GroupBox("Light") {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Type", selection: Binding(
                    get: { kindIndex },
                    set: { idx in
                        var copy = light
                        switch idx {
                        case 0: copy.kind = .directional
                        case 1: copy.kind = .point
                        case 2: copy.kind = .spot(innerConeDegrees: 20, outerConeDegrees: 35)
                        default: copy.kind = .area(width: 2.0, height: 1.5)
                        }
                        _ = editorState.commit(.updateLight(objectID: obj.id, light: copy))
                    }
                )) {
                    Text("Dir").tag(0)
                    Text("Point").tag(1)
                    Text("Spot").tag(2)
                    Text("Area").tag(3)
                }
                .pickerStyle(.segmented)
                .controlSize(.small)

                let unitLabel = (kindIndex == 0) ? "lux" : "cd"
                HStack {
                    Text("Intensity (\(unitLabel))").font(.caption)
                    Slider(value: Binding(
                        get: { light.intensity },
                        set: { v in
                            var copy = light
                            copy.intensity = v
                            _ = editorState.commit(.updateLight(objectID: obj.id, light: copy))
                        }
                    ), in: 0...100)
                    Text(String(format: "%.1f", light.intensity)).font(.caption.monospacedDigit())
                }

                if case .spot(let inner, let outer) = light.kind {
                    HStack {
                        Text("Inner °").font(.caption2)
                        Slider(value: Binding(
                            get: { inner },
                            set: { v in
                                var copy = light
                                copy.kind = .spot(innerConeDegrees: min(v, outer - 1), outerConeDegrees: outer)
                                _ = editorState.commit(.updateLight(objectID: obj.id, light: copy))
                            }
                        ), in: 1...85)
                        Text(String(format: "%.0f°", inner)).font(.caption2.monospacedDigit())
                    }
                    HStack {
                        Text("Outer °").font(.caption2)
                        Slider(value: Binding(
                            get: { outer },
                            set: { v in
                                var copy = light
                                copy.kind = .spot(innerConeDegrees: min(inner, v - 1), outerConeDegrees: v)
                                _ = editorState.commit(.updateLight(objectID: obj.id, light: copy))
                            }
                        ), in: 2...89)
                        Text(String(format: "%.0f°", outer)).font(.caption2.monospacedDigit())
                    }
                } else if case .area(let width, let height) = light.kind {
                    HStack {
                        Text("Width (m)").font(.caption2)
                        Slider(value: Binding(
                            get: { width },
                            set: { v in
                                var copy = light
                                copy.kind = .area(width: max(0.05, v), height: height)
                                _ = editorState.commit(.updateLight(objectID: obj.id, light: copy))
                            }
                        ), in: 0.1...10.0)
                        Text(String(format: "%.2f", width)).font(.caption2.monospacedDigit())
                    }
                    HStack {
                        Text("Height (m)").font(.caption2)
                        Slider(value: Binding(
                            get: { height },
                            set: { v in
                                var copy = light
                                copy.kind = .area(width: width, height: max(0.05, v))
                                _ = editorState.commit(.updateLight(objectID: obj.id, light: copy))
                            }
                        ), in: 0.1...10.0)
                        Text(String(format: "%.2f", height)).font(.caption2.monospacedDigit())
                    }
                }

                Toggle("Cast Shadows", isOn: Binding(
                    get: { light.castsShadows },
                    set: { v in
                        var copy = light
                        copy.castsShadows = v
                        _ = editorState.commit(.updateLight(objectID: obj.id, light: copy))
                    }
                ))
                .font(.caption)
            }
        }
    }

    // MARK: - Primitive Creator with Dimensions Before Creation (GEO-02)

    private var primitiveCreatorSection: some View {
        GroupBox("Create Primitive") {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Kind", selection: $primitiveChoice) {
                    Text("Cube").tag(0)
                    Text("Plane").tag(1)
                    Text("Sphere").tag(2)
                    Text("Cylinder").tag(3)
                    Text("Cone").tag(4)
                    Text("Torus").tag(5)
                }
                .controlSize(.small)

                if primitiveChoice == 0 {
                    HStack {
                        Text("Size (m)").font(.caption)
                        TextField("X", value: $primSizeX, format: .number).textFieldStyle(.roundedBorder).controlSize(.small)
                        TextField("Y", value: $primSizeY, format: .number).textFieldStyle(.roundedBorder).controlSize(.small)
                        TextField("Z", value: $primSizeZ, format: .number).textFieldStyle(.roundedBorder).controlSize(.small)
                    }
                } else if primitiveChoice == 1 {
                    HStack {
                        Text("W/D (m)").font(.caption)
                        TextField("W", value: $primSizeX, format: .number).textFieldStyle(.roundedBorder).controlSize(.small)
                        TextField("D", value: $primSizeZ, format: .number).textFieldStyle(.roundedBorder).controlSize(.small)
                    }
                } else {
                    HStack {
                        Text("Radius").font(.caption)
                        TextField("R", value: $primRadius, format: .number).textFieldStyle(.roundedBorder).controlSize(.small)
                        if primitiveChoice == 3 || primitiveChoice == 4 {
                            Text("H").font(.caption)
                            TextField("H", value: $primHeight, format: .number).textFieldStyle(.roundedBorder).controlSize(.small)
                        } else if primitiveChoice == 5 {
                            Text("Minor").font(.caption)
                            TextField("r", value: $primMinorRadius, format: .number).textFieldStyle(.roundedBorder).controlSize(.small)
                        }
                    }
                    Stepper("Segments: \(primSegments)", value: $primSegments, in: 3...128).font(.caption)
                    if primitiveChoice == 2 || primitiveChoice == 5 {
                        Stepper("Rings: \(primRings)", value: $primRings, in: 3...64).font(.caption)
                    }
                    if primitiveChoice == 3 || primitiveChoice == 4 {
                        Toggle("Cap Ends", isOn: $primCapEnds).font(.caption)
                    }
                }

                Button("Add Primitive at Origin") {
                    let kind: PrimitiveKind
                    switch primitiveChoice {
                    case 0: kind = .cube(size: SIMD3<Double>(primSizeX, primSizeY, primSizeZ))
                    case 1: kind = .plane(width: primSizeX, depth: primSizeZ, segX: 1, segZ: 1)
                    case 2: kind = .uvSphere(radius: primRadius, segments: UInt32(primSegments), rings: UInt32(primRings))
                    case 3: kind = .cylinder(radius: primRadius, height: primHeight, segments: UInt32(primSegments), capEnds: primCapEnds)
                    case 4: kind = .cone(radiusBottom: primRadius, radiusTop: 0, height: primHeight, segments: UInt32(primSegments), capEnds: primCapEnds)
                    default: kind = .torus(majorRadius: primRadius, minorRadius: primMinorRadius, majorSegments: UInt32(primSegments), minorSegments: UInt32(primRings))
                    }
                    let defaultMat = editorState.snapshot.materials.keys.sorted().first
                    _ = editorState.commit(.addPrimitive(kind: kind, materialID: defaultMat))
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("macpoly.inspector.addPrimitiveButton")
            }
        }
    }

    // MARK: - Environment & HDRI Look-Dev (SURF-03 / V1.1)

    private var environmentSection: some View {
        let env = editorState.snapshot.environment
        let activeHDRI = env.hdriImageID.flatMap { editorState.snapshot.images[$0] }

        return GroupBox("Environment & HDRI") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Preset", selection: Binding(
                    get: { env.preset },
                    set: { p in
                        var copy = env
                        copy.preset = p
                        _ = editorState.commit(.updateEnvironment(copy))
                    }
                )) {
                    Text("Studio").tag(EnvironmentPreset.studio)
                    Text("Daylight").tag(EnvironmentPreset.daylight)
                    Text("Key/Fill/Rim").tag(EnvironmentPreset.keyFillRim)
                    Text("Sunset").tag(EnvironmentPreset.sunset)
                    Text("Courtyard").tag(EnvironmentPreset.courtyard)
                    Text("Aurora Night").tag(EnvironmentPreset.auroraNight)
                    Text("Cosmic Nebula").tag(EnvironmentPreset.cosmicNebula)
                    Text("Martian Dust Sky").tag(EnvironmentPreset.marsDustSky)
                    Text("Emerald Canopy").tag(EnvironmentPreset.emeraldForest)
                    Text("Alpine Dawn").tag(EnvironmentPreset.alpineDawn)
                    Text("Imperial Dusk").tag(EnvironmentPreset.imperialTwilight)
                    Text("Tropical Lagoon").tag(EnvironmentPreset.tropicalLagoon)
                    Text("Cyber Storm").tag(EnvironmentPreset.cyberRainStorm)
                    Text("Andean Cloud Sea").tag(EnvironmentPreset.andeanCloudSea)
                    Text("Golden Sahara Dunes").tag(EnvironmentPreset.goldenSaharaDunes)
                    Text("Bioluminescent Twilight").tag(EnvironmentPreset.bioluminescentTwilight)
                    Text("Sunlit Coral Atoll").tag(EnvironmentPreset.sunlitCoralAtoll)
                    Text("Snowy Mountain Peak").tag(EnvironmentPreset.snowyMountainPeak)
                    Text("Enchanted Biolum Forest").tag(EnvironmentPreset.enchantedBiolumForest)
                    Text("Transparent").tag(EnvironmentPreset.transparent)
                }
                .controlSize(.small)
                .accessibilityLabel("Environment Preset")
                .accessibilityIdentifier("macpoly.inspector.env.preset")

                HStack {
                    Text("Exposure (EV)")
                        .font(.caption)
                    Slider(value: Binding(
                        get: { env.exposureStops },
                        set: { v in
                            var copy = env
                            copy.exposureStops = v
                            _ = editorState.commit(.updateEnvironment(copy))
                        }
                    ), in: -4.0...4.0)
                    .accessibilityLabel("Exposure Stops")
                    .accessibilityIdentifier("macpoly.inspector.env.exposure")
                    Text(String(format: "%+.1f", env.exposureStops))
                        .font(.caption.monospacedDigit())
                        .frame(width: 34, alignment: .trailing)
                }

                Divider()

                // HDRI Import & Status
                HStack(spacing: 6) {
                    Button {
                        editorState.importHDRIWithOpenPanel()
                    } label: {
                        Label("Import HDRI (.hdr)…", systemImage: "photo.badge.plus")
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Import HDRI Environment Map")
                    .accessibilityIdentifier("macpoly.inspector.env.importHDRI")

                    Spacer()

                    if activeHDRI != nil {
                        Button("Clear") {
                            var copy = env
                            copy.hdriImageID = nil
                            copy.hdriVisibleInBackground = false
                            _ = editorState.commit(.updateEnvironment(copy))
                        }
                        .controlSize(.mini)
                        .accessibilityLabel("Clear HDRI Map")
                        .accessibilityIdentifier("macpoly.inspector.env.clearHDRI")
                    }
                }

                if let hdri = activeHDRI {
                    HStack(spacing: 4) {
                        Image(systemName: "globe.americas.fill")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                        Text("\(hdri.name) (\(hdri.width)×\(hdri.height))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Toggle("Show HDRI Skybox", isOn: Binding(
                    get: { env.hdriVisibleInBackground },
                    set: { v in
                        var copy = env
                        copy.hdriVisibleInBackground = v
                        _ = editorState.commit(.updateEnvironment(copy))
                    }
                ))
                .font(.caption)
                .accessibilityLabel("Show HDRI Skybox")
                .accessibilityIdentifier("macpoly.inspector.env.showSkybox")

                HStack {
                    Text("HDRI Rotation")
                        .font(.caption)
                        .frame(width: 82, alignment: .leading)
                    Slider(value: Binding(
                        get: { env.hdriRotationDegrees },
                        set: { v in
                            var copy = env
                            copy.hdriRotationDegrees = v
                            _ = editorState.commit(.updateEnvironment(copy))
                        }
                    ), in: 0.0...360.0)
                    .accessibilityLabel("HDRI Rotation Degrees")
                    .accessibilityIdentifier("macpoly.inspector.env.hdriRotation")
                    Text(String(format: "%.0f°", env.hdriRotationDegrees))
                        .font(.caption.monospacedDigit())
                        .frame(width: 34, alignment: .trailing)
                }

                HStack {
                    Text("BG Blur")
                        .font(.caption)
                        .frame(width: 82, alignment: .leading)
                    Slider(value: Binding(
                        get: { env.hdriBackgroundBlur },
                        set: { v in
                            var copy = env
                            copy.hdriBackgroundBlur = v
                            _ = editorState.commit(.updateEnvironment(copy))
                        }
                    ), in: 0.0...1.0)
                    .accessibilityLabel("HDRI Background Blur")
                    .accessibilityIdentifier("macpoly.inspector.env.hdriBlur")
                    Text(String(format: "%.0f%%", env.hdriBackgroundBlur * 100.0))
                        .font(.caption.monospacedDigit())
                        .frame(width: 34, alignment: .trailing)
                }

                Divider()

                Toggle("Studio Preview Override", isOn: Binding(
                    get: { env.studioPreviewOverride },
                    set: { v in
                        var copy = env
                        copy.studioPreviewOverride = v
                        _ = editorState.commit(.updateEnvironment(copy))
                    }
                ))
                .font(.caption)
                .help("Temporarily preview with neutral studio lighting without changing authored scene lights.")
                .accessibilityIdentifier("macpoly.inspector.env.studioOverride")
            }
        }
        .accessibilityIdentifier("macpoly.inspector.environment")
    }

    // MARK: - Precision Measurements (SCN-04)

    private var measurementsSection: some View {
        let unit = editorState.snapshot.displayUnit
        return GroupBox("Measurements") {
            VStack(alignment: .leading, spacing: 4) {
                if let obj = editorState.activeObject {
                    let bounds = editorState.evaluatedBounds([obj.id])
                    if bounds.isValid {
                        let ext = bounds.extents
                        Text("Bounds: \(unit.format(ext.x)) × \(unit.format(ext.y)) × \(unit.format(ext.z))")
                            .font(.caption.monospacedDigit())
                    }
                    if editorState.selection.mode == .edit, let mesh = editorState.activeMeshHandle,
                       let wm = editorState.currentPacket?.worldMatrices[obj.id] {
                        if let edgeID = editorState.selection.selectedEdgeIDs.first,
                           let len = MeasurementTools.edgeLength(mesh: mesh, edgeID: edgeID, worldMatrix: wm) {
                            Text("Edge #\(edgeID) Length: \(unit.format(len))")
                                .font(.caption.monospacedDigit())
                        }
                        if let faceID = editorState.selection.selectedFaceIDs.first,
                           let area = MeasurementTools.faceArea(mesh: mesh, faceID: faceID, worldMatrix: wm) {
                            Text(String(format: "Face #%llu Area: %.4f m²", faceID, area))
                                .font(.caption.monospacedDigit())
                        }
                        if editorState.selection.selectedVertexIDs.count == 2 {
                            let ids = Array(editorState.selection.selectedVertexIDs).sorted()
                            if let v0 = mesh.findVertex(id: ids[0]), let v1 = mesh.findVertex(id: ids[1]) {
                                let p0 = wm.transformPoint(SIMD3<Double>(pgVec3d: v0.position))
                                let p1 = wm.transformPoint(SIMD3<Double>(pgVec3d: v1.position))
                                Text("Vertex Distance: \(unit.format(MeasurementTools.distance(from: p0, to: p1)))")
                                    .font(.caption.monospacedDigit())
                            }
                        }
                    }
                } else {
                    Text("Select an object or component to inspect dimensions.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
