import Foundation
import PolyCore
import PolyGeometry
import simd

// What the physics controls decide, without interface code, so that the unit tests can check it.

extension ObjectPhysics.Kind {
    var title: String {
        switch self {
        case .rigid: "Falls"
        case .obstacle: "Obstacle"
        case .cloth: "Cloth"
        case .soft: "Soft"
        }
    }

    var line: String {
        switch self {
        case .rigid: "Drops, tumbles and bumps into things"
        case .obstacle: "Stays put, or follows its keys, and others hit it"
        case .cloth: "Folds and drapes like fabric"
        case .soft: "Squashes and springs back like jelly"
        }
    }

    var symbol: String {
        switch self {
        case .rigid: "arrow.down.to.line"
        case .obstacle: "shield.fill"
        case .cloth: "wind"
        case .soft: "drop.fill"
        }
    }
}

extension ObjectPhysics.Shape {
    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .box: "Box"
        case .sphere: "Sphere"
        case .capsule: "Capsule"
        case .cylinder: "Cylinder"
        case .hull: "Hull"
        case .mesh: "Exact Surface"
        case .gameAsset: "Game Asset Shapes"
        }
    }
}

extension ObjectPhysics {
    /// A first version of this kind that behaves well, or the present settings made to fit it.
    static func starting(as kind: Kind, from old: ObjectPhysics?) -> ObjectPhysics {
        var next = old ?? ObjectPhysics()
        if kind == .soft, old?.kind != .soft { next.fabric = next.fabric.applying(.jelly) }
        if kind == .cloth, old?.kind == .soft { next.fabric = next.fabric.applying(.cotton) }
        if kind != .obstacle, next.shape == .mesh { next.shape = .automatic }
        next.kind = kind
        return next
    }
}

extension PhysicsFabric {
    var preset: Preset? { Preset.allCases.first { applying($0) == self } }
}

/// The mesh objects that the section edits together.
struct PhysicsSelection {
    let objects: [SceneObject]
    /// Selected cameras, lights and empties.
    let skipped: Int
    let locked: String?

    init(_ snapshot: DocumentSnapshot, selected: [ObjectID], active: ObjectID?) {
        var ids = selected
        if let active, !ids.contains(active) { ids.append(active) }
        let found = ids.compactMap { snapshot.objects[$0] }
        objects = found.filter { $0.kind.meshData != nil }
        skipped = found.count - objects.count
        locked = objects.first { snapshot.effectiveLocked(objectID: $0.id) }?.name
    }

    var ids: [ObjectID] { objects.map(\.id) }
    var settings: [ObjectPhysics] { objects.compactMap(\.physics) }
    var hasPhysics: Bool { !settings.isEmpty }

    /// The one kind that every object has. Nil when they differ or when some have none.
    var kind: ObjectPhysics.Kind? {
        guard settings.count == objects.count else { return nil }
        return common(\.kind)
    }

    /// The value all objects with physics share. Nil when they differ.
    func common<Value: Equatable>(_ path: KeyPath<ObjectPhysics, Value>) -> Value? {
        guard let first = settings.first?[keyPath: path] else { return nil }
        return settings.allSatisfy { $0[keyPath: path] == first } ? first : nil
    }

    /// Why the settings are not shown for all of the selection.
    var note: String? {
        guard objects.count > 1, hasPhysics else { return nil }
        let without = objects.count - settings.count
        if without > 0 { return "\(settings.count) of \(objects.count) objects \(settings.count == 1 ? "takes" : "take") part. Choose one above to make them all the same." }
        if kind == nil { return "These \(objects.count) objects take part in different ways. Choose one above to make them the same." }
        return objects.count == 2 ? "Changes apply to both objects." : "Changes apply to all \(objects.count) objects."
    }

    func choosing(_ kind: ObjectPhysics.Kind) -> [ObjectID: ObjectPhysics?] {
        Dictionary(uniqueKeysWithValues: objects.map { ($0.id, .starting(as: kind, from: $0.physics)) })
    }

    /// Gives every object this kind. A flat sheet that becomes cloth is shaded smooth too, or its folds would look like tiles.
    func command(choosing kind: ObjectPhysics.Kind, in snapshot: DocumentSnapshot) -> DocumentCommand {
        let settings = DocumentCommand.setObjectPhysics(settings: choosing(kind))
        guard kind == .cloth else { return settings }
        var smoothed = [DocumentCommand](), seen = Set<MeshID>()
        for object in objects where object.physics?.kind != .cloth {
            guard let id = object.kind.meshData?.meshID, seen.insert(id).inserted, let mesh = snapshot.meshes[id], Self.isFlatSheet(mesh),
                  let smooth = try? mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), smooth: true).get().mesh else { continue }
            let command = DocumentCommand.replaceMesh(meshID: id, newMesh: smooth, label: "Shade Smooth")
            // Some meshes, such as text, cannot be edited directly. They still become cloth.
            if case .success = DocumentReducer.apply(command: command, to: snapshot, selection: .init()) { smoothed.append(command) }
        }
        return smoothed.isEmpty ? settings : .batch(commands: [settings] + smoothed, label: "Edit Physics")
    }

    /// Below this many faces, cloth and soft bodies can hardly bend.
    static let fewFaces = 64

    /// The cloth and soft shapes that have too few faces to bend, once for each mesh.
    private func coarse(in snapshot: DocumentSnapshot) -> [(id: MeshID, mesh: MeshHandle)] {
        var seen = Set<MeshID>()
        return objects.compactMap { object in
            guard object.physics?.isDeformable == true, let id = object.kind.meshData?.meshID, let mesh = snapshot.meshes[id],
                  (1..<Self.fewFaces).contains(mesh.faceCount), snapshot.geometrySources[id] == nil, snapshot.sculpts[id] == nil,
                  seen.insert(id).inserted else { return nil }
            return (id, mesh)
        }
    }

    /// Said next to the button that adds faces. Nil when every shape can bend.
    func coarseNote(in snapshot: DocumentSnapshot) -> String? {
        let found = coarse(in: snapshot)
        guard let first = found.first else { return nil }
        if found.count > 1 { return "\(found.count) shapes have too few faces to bend well." }
        return "It has only \(first.mesh.faceCount) \(first.mesh.faceCount == 1 ? "face, so it cannot bend." : "faces, so it can hardly bend.")"
    }

    /// Splits the faces of those shapes until they can fold. The outline and the pinned points stay as they are.
    func refining(in snapshot: DocumentSnapshot) throws -> DocumentCommand? {
        let commands = try coarse(in: snapshot).map { id, mesh in
            var fine = mesh
            while fine.faceCount < 4 * Self.fewFaces {
                let next = try fine.subdivideFaces(faceIDs: nil, cuts: 1).get()
                guard next.faceCount > fine.faceCount else { break }
                fine = next
            }
            if Self.isFlatSheet(fine) { fine = try fine.setFaceAttributes(faceIDs: fine.faces.map(\.id), smooth: true).get().mesh }
            return DocumentCommand.replaceMesh(meshID: id, newMesh: fine, label: "Make It Finer")
        }
        return commands.isEmpty ? nil : .batch(commands: commands, label: "Make It Finer")
    }

    /// All faces are shaded flat and lie in one plane, so that smooth shading changes nothing until it folds.
    private static func isFlatSheet(_ mesh: MeshHandle) -> Bool {
        withExtendedLifetime(mesh) {
            guard mesh.faces.count > 1, mesh.faces.allSatisfy({ $0.flags & UInt32(PG_FACE_SMOOTH.rawValue) == 0 }) else { return false }
            let points = mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }, start = points[0]
            func far(_ measure: (SIMD3<Double>) -> Double) -> SIMD3<Double> { points.max { measure($0) < measure($1) }! - start }
            let along = far { simd_length_squared($0 - start) }
            let across = simd_cross(along, far { simd_length_squared(simd_cross($0 - start, along)) }), size = simd_length(across)
            guard size > 0 else { return false }
            return points.allSatisfy { abs(simd_dot($0 - start, across)) <= 1e-4 * size * simd_length(along) }
        }
    }

    func changing(_ change: (inout ObjectPhysics) -> Void) -> [ObjectID: ObjectPhysics?] {
        var result = [ObjectID: ObjectPhysics?]()
        for object in objects {
            guard var next = object.physics else { continue }
            change(&next)
            if next != object.physics { result[object.id] = .some(next) }
        }
        return result
    }

    var removing: [ObjectID: ObjectPhysics?] {
        Dictionary(uniqueKeysWithValues: objects.filter { $0.physics != nil }.map { ($0.id, .none) })
    }
}

/// A number with a unit: how it is written, read and checked.
struct PhysicsQuantity {
    struct Problem: Error, Equatable { let message: String }

    let name: String
    var unit = ""
    /// Stored value of one shown unit, such as radians in a degree.
    var scale = 1.0
    let range: ClosedRange<Double>
    var isWhole = false
    /// Other units that may be typed, with their size in the shown unit.
    var others: [String: Double] = [:]

    static func length(_ name: String, in unit: LengthUnit, range: ClosedRange<Double>) -> Self {
        .init(name: name, unit: unit.symbol, scale: unit.metersPerUnit, range: range,
              others: Dictionary(uniqueKeysWithValues: LengthUnit.allCases.map { ($0.symbol, $0.metersPerUnit / unit.metersPerUnit) }))
    }
    static func degrees(_ name: String, range: ClosedRange<Double>, unit: String = "°") -> Self {
        .init(name: name, unit: unit, scale: .pi / 180, range: range)
    }
    static func percent(_ name: String, range: ClosedRange<Double> = 0...1) -> Self {
        .init(name: name, unit: "%", scale: 0.01, range: range)
    }
    static let mass = Self(name: "Mass", unit: "kg", range: ObjectPhysics.massRange, others: ["g": 0.001, "t": 1000])

    func text(_ value: Double) -> String { Self.plain(value / scale) }

    func check(_ text: String) -> Result<Double, Problem> {
        var number = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), factor = 1.0
        let suffixes = others.merging([unit: 1]) { old, _ in old }.filter { !$0.key.isEmpty }.sorted { $0.key.count > $1.key.count }
        if let (suffix, size) = suffixes.first(where: { number.hasSuffix($0.key.lowercased()) }) {
            number = number.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)
            factor = size
        }
        guard !number.isEmpty else { return .failure(.init(message: "Type a number.")) }
        // Double also reads hexadecimal and "nan", which nobody means here.
        guard number.allSatisfy({ $0.isASCII && ($0.isNumber || "+-.e".contains($0)) }), let shown = Double(number), shown.isFinite else {
            return .failure(.init(message: "‘\(text)’ is not a number."))
        }
        if isWhole, shown != shown.rounded() { return .failure(.init(message: "\(name) must be a whole number.")) }
        var value = shown * factor * scale
        // A limit that was typed as it is shown may miss the stored one by rounding.
        let slack = 1e-9 * max(abs(range.lowerBound), abs(range.upperBound), 1e-9)
        if value < range.lowerBound, value > range.lowerBound - min(slack, max(1e-9, 1e-9 * abs(range.lowerBound))) { value = range.lowerBound }
        if value > range.upperBound, value < range.upperBound + slack { value = range.upperBound }
        guard range.contains(value) else { return .failure(.init(message: outside(value))) }
        return .success(value)
    }

    private func outside(_ value: Double) -> String {
        let space = unit == "°" || unit == "%" || unit.isEmpty ? "" : " "
        func shown(_ bound: Double) -> String { "\(Self.plain(bound / scale, grouping: true))\(space)\(unit)" }
        return value < range.lowerBound ? "\(name) must be \(shown(range.lowerBound)) or more."
            : "\(name) must be \(shown(range.upperBound)) or less."
    }

    private static func plain(_ value: Double, grouping: Bool = false) -> String {
        let value = value == 0 ? 0 : value
        let style = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US"))
            .grouping(grouping ? .automatic : .never)
        let text = value.formatted(style.precision(.fractionLength(0...4)))
        let isZero = text == "0" || text == "-0"
        return isZero ? (value == 0 ? "0" : value.formatted(style.precision(.significantDigits(1...3)))) : text
    }
}

/// What the scene's physics is doing, in words.
enum PhysicsRunState: Equatable {
    case empty, neverRun, current, outOfDate
    case running(Double)
    case failed(PhysicsFailure)

    var title: String {
        switch self {
        case .empty: "Nothing can move yet"
        case .neverRun: "Ready to simulate"
        case .current: "Up to date"
        case .outOfDate: "Out of date"
        case .running: "Simulating…"
        case .failed: "Physics could not run"
        }
    }

    var detail: String {
        switch self {
        case .empty: "Choose Falls, Cloth or Soft for at least one object."
        case .neverRun: "Works out the motion, then plays it."
        case .current: "The motion matches the scene."
        case .outOfDate: "Something changed after the motion was made."
        case .running: "You can keep looking around. Editing the scene stops the result from being used."
        case .failed(let failure): failure.message
        }
    }

    var symbol: String {
        switch self {
        case .empty: "circle.dashed"
        case .neverRun: "play.circle"
        case .current: "checkmark.circle.fill"
        case .outOfDate: "exclamationmark.triangle.fill"
        case .running: "gearshape.2"
        case .failed: "xmark.octagon.fill"
        }
    }

    /// The button that starts a run. Nil when there is nothing to run or no need to.
    var runTitle: String? {
        switch self {
        case .neverRun: "Simulate"
        case .outOfDate: "Update"
        case .failed: "Try Again"
        case .empty, .current, .running: nil
        }
    }
}

struct PhysicsFailure: Error, Equatable {
    var message: String
    var objectID: ObjectID?

    static let changed = PhysicsFailure(message: "The scene changed while physics was running, so nothing was applied.")

    /// Finds the object that an engine message is about. The engine writes names as ‘Name’.
    static func about(_ message: String, in snapshot: DocumentSnapshot) -> PhysicsFailure {
        let named = snapshot.objectOrder.filter { id in
            snapshot.objects[id].map { !$0.name.isEmpty && message.contains("‘\($0.name)’") } ?? false
        }
        // Two objects may share a name. Selecting the wrong one would mislead.
        return .init(message: message, objectID: named.count == 1 ? named[0] : nil)
    }
}

/// Points of the edited meshes that can be pinned.
enum PhysicsPins {
    /// The points of the present component selection, in ascending order.
    static func chosen(on id: ObjectID, selection: SelectionState, in snapshot: DocumentSnapshot) -> [UInt64] {
        guard selection.mode == .edit, let meshID = snapshot.objects[id]?.kind.meshData?.meshID, let mesh = snapshot.meshes[meshID] else { return [] }
        let ids = selection.components(for: id)[selection.domain].sorted()
        guard !ids.isEmpty, selection.domain != .vertex else { return ids }
        return ((try? mesh.convertSelection(from: MeshDomain(componentDomain: selection.domain), ids: ids, to: .vertex).get()) ?? []).sorted()
    }

    /// New settings for every edited cloth or soft body whose pins change.
    static func edits(pin: Bool, selection: SelectionState, in snapshot: DocumentSnapshot) -> [ObjectID: ObjectPhysics?] {
        var result = [ObjectID: ObjectPhysics?]()
        for id in selection.selectedObjectIDs {
            guard var physics = snapshot.objects[id]?.physics, physics.isDeformable else { continue }
            let points = chosen(on: id, selection: selection, in: snapshot)
            let old = Set(physics.fabric.pinnedVertexIDs)
            let new = pin ? old.union(points) : old.subtracting(points)
            guard new != old else { continue }
            physics.fabric.pinnedVertexIDs = new.sorted()
            result[id] = .some(physics)
        }
        return result
    }

    static func countText(_ count: Int) -> String {
        count == 0 ? "No points pinned" : count == 1 ? "1 point pinned" : "\(count.formatted()) points pinned"
    }
}

extension PhysicsWorld {
    enum Pull: CaseIterable {
        case earth, moon, zero
        var title: String { switch self { case .earth: "Earth"; case .moon: "Moon"; case .zero: "Zero" } }
        var strength: Double { switch self { case .earth: 9.81; case .moon: 1.62; case .zero: 0 } }
    }

    enum Quality: CaseIterable {
        case draft, normal, fine, finest
        var title: String { switch self { case .draft: "Draft"; case .normal: "Normal"; case .fine: "Fine"; case .finest: "Finest" } }
        var steps: Int { switch self { case .draft: 4; case .normal: 8; case .fine: 16; case .finest: 32 } }
        var line: String {
            switch self {
            case .draft: "Quick, for finding the motion. Tall stacks may wobble."
            case .normal: "Right for most scenes."
            case .fine: "Steadier stacks and firmer cloth. Takes about four times as long as Normal."
            case .finest: "For what still shakes or stretches. Takes about sixteen times as long as Normal."
            }
        }
    }

    var gravityStrength: Double {
        get { simd_length(gravity) }
        set { gravity = (gravityStrength > 0 ? simd_normalize(gravity) : [0, -1, 0]) * newValue }
    }
    /// Nil for any other strength or direction.
    var pull: Pull? { Pull.allCases.first { simd_distance(gravity, [0, -$0.strength, 0]) < 1e-6 } }
    var pullsStraightDown: Bool { gravity.x == 0 && gravity.z == 0 && gravity.y <= 0 }

    var quality: Quality? { Quality.allCases.first { $0.steps == substeps && $0.steps == iterations } }
    mutating func apply(_ quality: Quality) { (substeps, iterations) = (quality.steps, quality.steps) }

    func lengthText(fps: Double) -> String {
        let frames = endFrame - startFrame + 1
        let seconds = (Double(frames) / max(fps, 0.001)).formatted(.number.precision(.fractionLength(0...1)))
        return "\(frames.formatted()) frames, \(seconds) \(seconds == "1" ? "second" : "seconds") at \(fps.formatted(.number.precision(.fractionLength(0...3)))) frames a second"
    }
}
