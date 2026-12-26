import PolyCore
import SwiftUI

/// The settings of one basic shape, for making it and for changing it afterwards.
struct ShapeSettingsForm: View {
    let kind: PrimitiveKind
    let unit: LengthUnit
    let change: (PrimitiveKind) -> Void
    let refuse: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(kind.settings) { item in
                switch item.kind {
                case .length:
                    TypedValueField(title: item.title, suffix: unit.symbol, value: unit.fromMeters(item.value), identifier: "macpoly.shape.\(item.id)",
                                    help: "\(item.title) of the shape.") { apply(item, unit.toMeters($0)) }
                case .count(let range):
                    TypedValueField(title: item.title, suffix: "", value: item.value, identifier: "macpoly.shape.\(item.id)",
                                    help: "From \(range.lowerBound) to \(range.upperBound). More gives a smoother shape with more faces.", steps: range) { apply(item, $0) }
                case .flag:
                    Toggle(item.title, isOn: Binding(get: { item.value != 0 }, set: { apply(item, $0 ? 1 : 0) }))
                        .font(.caption).accessibilityIdentifier("macpoly.shape.\(item.id)")
                }
            }
        }
    }

    private func apply(_ item: ShapeSetting, _ value: Double) {
        do {
            let next = try kind.setting([item.id: value])
            _ = try next.makeMesh(id: MeshID())
            change(next)
        } catch { refuse(error.localizedDescription) }
    }
}

/// Lets a basic shape be adjusted until its surface is edited.
struct ShapeSection: View {
    let editor: DocumentEditorState
    let object: SceneObject
    @MainActor private static var last: (mesh: MeshHandle, kind: PrimitiveKind?)?

    var body: some View {
        if editor.selection.mode == .object, let kind = current {
            StudioSection("Shape", systemImage: "square.on.circle", open: true) {
                VStack(alignment: .leading, spacing: 8) {
                    ShapeSettingsForm(kind: kind, unit: editor.snapshot.displayUnit) { next in
                        do { _ = editor.commit(try editor.snapshot.reshaping(object.id, to: next, selection: editor.selection)) }
                        catch { editor.reportTransientError(error.localizedDescription) }
                    } refuse: { editor.reportTransientError($0) }
                    StudioHint("These stay adjustable until you edit the surface itself.")
                }
            }
        }
    }

    /// Reads the shape once per mesh, since the inspector redraws often.
    private var current: PrimitiveKind? {
        guard let data = object.kind.meshData, let mesh = editor.snapshot.meshes[data.meshID] else { return nil }
        if let last = Self.last, last.mesh === mesh { return last.kind }
        let kind = editor.snapshot.shape(of: object.id)
        Self.last = (mesh, kind)
        return kind
    }
}

extension DocumentEditorState {
    /// Adds a basic shape that stands on the ground, in the next of a few calm colors.
    @discardableResult
    func addShape(_ kind: PrimitiveKind, name: String? = nil, objectID: ObjectID = ObjectID()) -> Bool {
        do {
            let bounds = try kind.makeMesh(id: MeshID()).bounds
            // Only interactive additions request a free spot. Keep the resolved transform in
            // the command so even an explicit origin survives adjustments and history replay.
            let place = name == "Ground" ? [0, -bounds.min.y, 0] : restingPlace(for: bounds)
            let finish = BeautifulView.shared.look == nil ? ShapeFinish.next(in: snapshot, ground: name == "Ground") : nil
            let add = DocumentCommand.addPrimitive(name: name.map(uniqueObjectName), kind: kind, transform: Transform(translation: place),
                                                    materialID: finish?.material.id, objectID: objectID)
            guard let finish, finish.isNew else { return commit(add) }
            return commit(.batch(commands: [.createMaterial(material: finish.material), add], label: "Add \(name ?? kind.defaultName)"))
        } catch {
            reportTransientError("The shape could not be made: \(error.localizedDescription)")
            return false
        }
    }
}

/// Colors for new shapes, so that a scene looks good before anyone picks materials.
enum ShapeFinish {
    private static let colors: [(name: String, color: SIMD3<Double>)] = [
        ("Coral", [0.78, 0.20, 0.13]), ("Teal", [0.05, 0.36, 0.38]), ("Honey", [0.84, 0.47, 0.08]),
        ("Iris", [0.22, 0.20, 0.62]), ("Leaf", [0.20, 0.42, 0.14]), ("Rose", [0.70, 0.22, 0.36])
    ]

    static func next(in scene: DocumentSnapshot, ground: Bool = false) -> (material: MaterialResource, isNew: Bool) {
        let used = scene.objects.values.filter { $0.kind.meshData != nil }.count
        let pick = ground ? ("Sand", SIMD3(0.56, 0.49, 0.40)) : colors[used % colors.count]
        let id = MaterialID()
        func made(_ id: MaterialID) -> MaterialResource {
            // Open shapes show their inside too.
            MaterialResource(id: id, name: pick.0, baseColorFactor: SIMD4(pick.1, 1), roughnessFactor: ground ? 0.8 : 0.42, doubleSided: true)
        }
        // A color that was changed by hand is the artist's own and is left out.
        if let same = scene.materials.values.filter({ $0 == made($0.id) }).min(by: { $0.id < $1.id }) { return (same, false) }
        return (made(id), true)
    }
}
