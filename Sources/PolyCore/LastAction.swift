import Foundation
import simd

/// One value of the last action that can still be changed.
public struct ActionField: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case length, angle, number, count, toggle
        case choice([String])
    }

    public let id: String
    public let title: String
    public let kind: Kind
    public let value: Double
    public let range: ClosedRange<Double>

    public init(_ id: String, _ title: String, _ kind: Kind, _ value: Double, _ range: ClosedRange<Double>) {
        self.id = id
        self.title = title
        self.kind = kind
        self.value = value
        self.range = range
    }

    /// Whole numbers, switches and choices are rounded. Values outside the range move to its end.
    func accepted(_ requested: Double) throws -> Double {
        guard requested.isFinite else { throw PolyCoreError.invalidOperation("Enter a number for \(title).") }
        let limited = min(max(requested, range.lowerBound), range.upperBound)
        switch kind {
        case .length, .angle, .number: return limited
        case .count, .toggle, .choice: return limited.rounded()
        }
    }
}

/// A ready-made shape with its measurements, so that they can be changed right after it was added.
public enum GeneratedShape: Sendable, Equatable {
    case roundedBox(width: Double = 2, height: Double = 1.2, depth: Double = 1.6, bevel: Double = 0.22, segments: Int = 3)
    case gear(teeth: Int = 16, outer: Double = 1, inner: Double = 0.78, thickness: Double = 0.28, bore: Double = 0.25)
    case spring(radius: Double = 0.65, pitch: Double = 0.45, turns: Double = 4, wire: Double = 0.08)
    case column(height: Double = 3.2, radius: Double = 0.28, flutes: Int = 20, fluteDepth: Double = 0.022)
    case staircase(steps: Int = 16, height: Double = 3.2, outer: Double = 1.35, inner: Double = 0.24, turns: Double = 1, handrail: Bool = true)
    case tree(height: Double = 3.6, trunk: Double = 0.16, branches: Int = 2, seed: UInt32 = 421)
    case terrain(style: TerrainStyle = .alpinePeaks, width: Double = 14, depth: Double = 14, height: Double = 3.2, seed: UInt32 = 421)

    public func makeMesh(id: MeshID) throws -> MeshHandle {
        switch self {
        case .roundedBox(let w, let h, let d, let bevel, let segments):
            try ParametricMeshGenerators.roundedBox(id: id, width: w, height: h, depth: d, bevelRadius: bevel, segments: segments)
        case .gear(let teeth, let outer, let inner, let thickness, let bore):
            try ParametricMeshGenerators.mechanicalGear(id: id, teeth: teeth, outerRadius: outer, innerRadius: inner,
                                                        thickness: thickness, boreRadius: bore)
        case .spring(let radius, let pitch, let turns, let wire):
            try ParametricMeshGenerators.helixSpring(id: id, radius: radius, pitch: pitch, turns: turns, wireRadius: wire)
        case .column(let height, let radius, let flutes, let depth):
            try ArchitecturalGenerators.flutedColumn(id: id, height: height, radius: radius, fluteCount: flutes, fluteDepth: depth)
        case .staircase(let steps, let height, let outer, let inner, let turns, let handrail):
            try ArchitecturalGenerators.spiralStaircase(id: id, stepCount: steps, totalHeight: height, outerRadius: outer,
                                                        innerRadius: inner, totalTurns: turns, includeHandrail: handrail)
        case .tree(let height, let trunk, let branches, let seed):
            try ArchitecturalGenerators.proceduralTree(id: id, height: height, trunkRadius: trunk, branchDepth: branches, seed: seed)
        case .terrain(let style, let width, let depth, let height, let seed):
            try TerrainGenerator.generate(id: id, style: style, width: width, depth: depth, maxHeight: height, seed: seed)
        }
    }

    /// How far the origin sits above the ground when the shape stands on it.
    public var restHeight: Double {
        switch self {
        case .roundedBox(_, let height, _, _, _): height / 2
        case .gear(_, _, _, let thickness, _): thickness / 2
        default: 0
        }
    }

    var width: Double {
        switch self {
        case .roundedBox(let width, _, _, _, _), .terrain(_, let width, _, _, _): width
        case .gear(_, let outer, _, _, _), .staircase(_, _, let outer, _, _, _): outer * 2
        case .spring(let radius, _, _, let wire): (radius + wire) * 2
        case .column(_, let radius, _, _): radius * 3
        case .tree(let height, _, _, _): height
        }
    }

    var fields: [ActionField] {
        let size = 0.05...1000.0
        switch self {
        case .roundedBox(let w, let h, let d, let bevel, let segments):
            return [.init("width", "Width", .length, w, size), .init("height", "Height", .length, h, size), .init("depth", "Depth", .length, d, size),
                    .init("bevel", "Corner radius", .length, bevel, 0.005...500), .init("segments", "Corner steps", .count, Double(segments), 1...12)]
        case .gear(let teeth, let outer, let inner, let thickness, let bore):
            return [.init("teeth", "Teeth", .count, Double(teeth), 6...64), .init("outer", "Radius", .length, outer, 0.1...1000),
                    .init("inner", "Tooth base", .length, inner, size), .init("thickness", "Thickness", .length, thickness, 0.02...1000),
                    .init("bore", "Hole radius", .length, bore, 0...1000)]
        case .spring(let radius, let pitch, let turns, let wire):
            return [.init("radius", "Radius", .length, radius, size), .init("pitch", "Rise per turn", .length, pitch, size),
                    .init("turns", "Turns", .number, turns, 0.5...20), .init("wire", "Wire radius", .length, wire, 0.008...450)]
        case .column(let height, let radius, let flutes, let depth):
            return [.init("height", "Height", .length, height, 0.5...1000), .init("radius", "Radius", .length, radius, 0.06...1000),
                    .init("flutes", "Grooves", .count, Double(flutes), 8...36), .init("fluteDepth", "Groove depth", .length, depth, 0...200)]
        case .staircase(let steps, let height, let outer, let inner, let turns, let handrail):
            return [.init("steps", "Steps", .count, Double(steps), 4...64), .init("height", "Height", .length, height, 0.6...1000),
                    .init("outer", "Radius", .length, outer, 0.45...1000), .init("inner", "Post radius", .length, inner, 0.08...450),
                    .init("turns", "Turns", .number, turns, 0.25...8), .init("handrail", "Handrail", .toggle, handrail ? 1 : 0, 0...1)]
        case .tree(let height, let trunk, let branches, let seed):
            return [.init("height", "Height", .length, height, 1...200), .init("trunk", "Trunk radius", .length, trunk, 0.04...50),
                    .init("branches", "Branching", .count, Double(branches), 1...3), .init("seed", "Variation", .count, Double(seed), 0...999_999)]
        case .terrain(let style, let width, let depth, let height, let seed):
            return [.init("style", "Landscape", .choice(TerrainStyle.allCases.map(\.displayName)),
                          Double(TerrainStyle.allCases.firstIndex(of: style) ?? 0), 0...Double(TerrainStyle.allCases.count - 1)),
                    .init("width", "Width", .length, width, 1...10_000), .init("depth", "Depth", .length, depth, 1...10_000),
                    .init("height", "Height", .length, height, 0.1...10_000), .init("seed", "Variation", .count, Double(seed), 0...999_999)]
        }
    }

    func setting(_ id: String, _ v: Double) -> Self {
        func pick(_ key: String, _ old: Double) -> Double { id == key ? v : old }
        func pick(_ key: String, _ old: Int) -> Int { id == key ? Int(v) : old }
        func pick(_ key: String, _ old: UInt32) -> UInt32 { id == key ? UInt32(v) : old }
        switch self {
        case .roundedBox(let w, let h, let d, let bevel, let segments):
            return .roundedBox(width: pick("width", w), height: pick("height", h), depth: pick("depth", d), bevel: pick("bevel", bevel), segments: pick("segments", segments))
        case .gear(let teeth, let outer, let inner, let thickness, let bore):
            return .gear(teeth: pick("teeth", teeth), outer: pick("outer", outer), inner: pick("inner", inner), thickness: pick("thickness", thickness), bore: pick("bore", bore))
        case .spring(let radius, let pitch, let turns, let wire):
            return .spring(radius: pick("radius", radius), pitch: pick("pitch", pitch), turns: pick("turns", turns), wire: pick("wire", wire))
        case .column(let height, let radius, let flutes, let depth):
            return .column(height: pick("height", height), radius: pick("radius", radius), flutes: pick("flutes", flutes), fluteDepth: pick("fluteDepth", depth))
        case .staircase(let steps, let height, let outer, let inner, let turns, let handrail):
            return .staircase(steps: pick("steps", steps), height: pick("height", height), outer: pick("outer", outer), inner: pick("inner", inner),
                              turns: pick("turns", turns), handrail: id == "handrail" ? v > 0.5 : handrail)
        case .tree(let height, let trunk, let branches, let seed):
            return .tree(height: pick("height", height), trunk: pick("trunk", trunk), branches: pick("branches", branches), seed: pick("seed", seed))
        case .terrain(let style, let width, let depth, let height, let seed):
            return .terrain(style: id == "style" ? TerrainStyle.allCases[Int(v)] : style, width: pick("width", width), depth: pick("depth", depth),
                            height: pick("height", height), seed: pick("seed", seed))
        }
    }
}

/// The newest change, kept so that its values can still be corrected and the same change can be made again.
public struct LastAction: Sendable {
    enum Work: Sendable {
        /// `whole` edits every part of the active object from Object mode.
        case mesh(MeshEditOperation, worldMatrices: [ObjectID: simd_double4x4], whole: Bool)
        case add(DocumentCommand, GeneratedShape?)
        case duplicate([ObjectID], linked: Bool, offset: SIMD3<Double>)
        case objects(MeshEditTransform, [ObjectID])
    }

    public let label: String
    let work: Work

    public init(_ operation: MeshEditOperation, label: String, worldMatrices: [ObjectID: simd_double4x4] = [:], wholeObject: Bool = false) throws {
        self.label = label
        var kept = operation
        if case .transform(let request) = operation { kept = .transform(try request.resolved()) }
        work = .mesh(kept, worldMatrices: worldMatrices, whole: wholeObject)
    }

    /// Move, Rotate or Scale of whole objects.
    public init(_ request: MeshEditTransform, objects: [ObjectID], label: String) throws {
        self.label = label
        work = .objects(try request.resolved(), objects)
    }

    /// Recognizes the commands that add one thing or make copies. Everything else has nothing to adjust.
    public init?(_ command: DocumentCommand, shape: GeneratedShape? = nil) {
        label = command.undoLabel
        if case .duplicateObjects(let ids, let linked, let offset) = command {
            work = .duplicate(ids, linked: linked, offset: offset)
        } else if Self.placement(of: command) != nil {
            work = .add(command, shape)
        } else { return nil }
    }

    private init(label: String, work: Work) {
        self.label = label
        self.work = work
    }

    // MARK: Values

    public var fields: [ActionField] {
        switch work {
        case .mesh(let operation, _, _): return operation.actionFields
        case .objects(let request, _): return MeshEditOperation.transform(request).actionFields
        case .duplicate(_, let linked, let offset):
            return Self.vector("move", "Move", offset) + [.init("linked", "Share the same shape", .toggle, linked ? 1 : 0, 0...1)]
        case .add(let command, let shape):
            let own = shape?.fields ?? Self.primitive(in: command)?.actionFields ?? []
            return own + Self.vector("position", "Position", Self.placement(of: command)?.translation ?? .zero)
        }
    }

    public func setting(_ id: String, to requested: Double) throws -> LastAction {
        guard let field = fields.first(where: { $0.id == id }) else {
            let known = fields.map(\.id).joined(separator: ", ")
            throw PolyCoreError.invalidOperation(known.isEmpty ? "\(label) has no values to change." : "\(label) has no value named \(id). Use one of: \(known).")
        }
        let value = try field.accepted(requested)
        switch work {
        case .mesh(let operation, let matrices, let whole):
            return .init(label: label, work: .mesh(operation.settingActionField(id, value), worldMatrices: matrices, whole: whole))
        case .objects(let request, let ids): return .init(label: label, work: .objects(request.settingActionField(id, value), ids))
        case .duplicate(let ids, let linked, let offset):
            return .init(label: label, work: .duplicate(ids, linked: id == "linked" ? value > 0.5 : linked, offset: Self.setting(offset, "move", id, value)))
        case .add(let command, let shape):
            if id.hasPrefix("position") {
                return .init(label: label, work: .add(Self.placing(command) { $0.translation = Self.setting($0.translation, "position", id, value) }, shape))
            }
            if let shape {
                let next = shape.setting(id, value)
                let mesh = try next.makeMesh(id: MeshID())
                let rise = next.restHeight - shape.restHeight
                return .init(label: label, work: .add(Self.changingAdd(command) {
                    guard case .addObject(var object, _, let name) = $0 else { return $0 }
                    object.transform.translation.y += rise
                    return .addObject(object: object, mesh: mesh, meshName: name)
                }, next))
            }
            return .init(label: label, work: .add(Self.changingAdd(command) {
                guard case .addPrimitive(let name, let kind, var transform, let collection, let material, let object, let mesh) = $0 else { return $0 }
                let next = kind.settingActionField(id, value)
                // A shape that stands on the ground stays standing when its size changes.
                if transform.rotation == .identity, transform.scale == .one,
                   let old = try? kind.makeMesh(id: mesh).bounds, abs(old.min.y + transform.translation.y) < 1e-6,
                   let new = try? next.makeMesh(id: mesh).bounds { transform.translation.y = -new.min.y }
                return .addPrimitive(name: name, kind: next, transform: transform, collectionID: collection,
                                     materialID: material, objectID: object, meshID: mesh)
            }, nil))
        }
    }

    // MARK: Running

    /// The objects that this moves, turns or resizes.
    public var movedObjects: [ObjectID] { if case .objects(_, let ids) = work { ids } else { [] } }

    /// The command that makes this change to `scene`.
    public func command(in scene: DocumentSnapshot, selection: SelectionState, frames: [ObjectID: simd_double4x4] = [:]) throws -> DocumentCommand {
        switch work {
        case .duplicate(let ids, let linked, let offset):
            return .duplicateObjects(objectIDs: ids, linked: linked, offset: offset)
        case .objects(let request, let ids):
            return .transformObjects(transforms: try request.objectTransforms(ids, in: scene, frames: frames), label: label)
        case .mesh(let operation, let matrices, false):
            return try operation.prepare(label: label, snapshot: scene, selection: selection, worldMatrices: matrices).command
        case .mesh(let operation, let matrices, true):
            guard let active = selection.activeObjectID, scene.objects[active]?.kind.meshData != nil else {
                throw PolyCoreError.invalidOperation("Select a mesh object first.")
            }
            var after = selection
            after.clearComponentSelection()
            var input = after
            input.selectedObjectIDs = [active]
            input.activeObjectID = active
            input.mode = .edit
            let prepared = try operation.prepare(label: label, snapshot: scene, selection: input, worldMatrices: matrices).command
            guard case .batch(let commands, let title) = prepared else { return prepared }
            return .batch(commands: commands.map {
                guard case .replaceMesh(let id, let mesh, let label, _) = $0 else { return $0 }
                return .replaceMesh(meshID: id, newMesh: mesh, label: label, newSelection: after)
            }, label: title)
        case .add(let command, _):
            let named = Self.changingAdd(command) { part in
                func free(_ name: String) -> String {
                    scene.objects.values.contains { $0.name == name } ? DocumentReducer.makeUniqueObjectName(base: name, in: scene) : name
                }
                switch part {
                case .addObject(var object, let mesh, let meshName):
                    object.name = free(object.name)
                    return .addObject(object: object, mesh: mesh, meshName: meshName)
                case .addGeometry(var object, let source):
                    object.name = free(object.name)
                    return .addGeometry(object: object, source: source)
                default: return part
                }
            }
            guard case .batch(let commands, let title) = named else { return named }
            // A second tree uses the bark and leaves of the first.
            return .batch(commands: commands.filter {
                if case .createMaterial(let material) = $0 { return scene.materials[material.id] == nil }
                return true
            }, label: title)
        }
    }

    /// Whether the same change makes sense on another selection.
    public var canRepeat: Bool {
        guard case .mesh(let operation, _, _) = work else { return true }
        switch operation {
        case .cutPath: return false
        case .edgeRoute(_, let paths): return paths.isEmpty
        default: return true
        }
    }

    /// The same change for what is selected now. Added things get a place of their own beside the last one.
    public func again(selection: SelectionState, worldMatrices: [ObjectID: simd_double4x4] = [:], pivot: SIMD3<Double>? = nil) throws -> LastAction {
        guard canRepeat else { throw PolyCoreError.invalidOperation("\(label) followed a path you drew, so it cannot be repeated.") }
        switch work {
        case .mesh(let operation, _, let whole):
            guard whole == (selection.mode != .edit) else {
                throw PolyCoreError.invalidOperation(whole ? "Return to Object mode to repeat \(label)." : "Enter Edit mode and select parts to repeat \(label).")
            }
            var next = operation
            if case .transform(let request) = operation, let pivot { next = .transform(request.moved(to: pivot)) }
            return .init(label: label, work: .mesh(next, worldMatrices: worldMatrices, whole: whole))
        case .objects(let request, _):
            guard selection.mode == .object, !selection.selectedObjectIDs.isEmpty else {
                throw PolyCoreError.invalidOperation("Select objects in Object mode to repeat \(label).")
            }
            return .init(label: label, work: .objects(pivot.map(request.moved) ?? request, selection.selectedObjectIDs))
        case .duplicate(_, let linked, let offset):
            guard !selection.selectedObjectIDs.isEmpty else { throw PolyCoreError.invalidOperation("Select objects to duplicate first.") }
            return .init(label: label, work: .duplicate(selection.selectedObjectIDs, linked: linked, offset: offset))
        case .add(let command, let shape):
            let aside = (shape?.width ?? Self.primitive(in: command)?.actionWidth ?? 1) * 1.1
            let fresh = Self.changingAdd(command) { part in
                switch part {
                case .addPrimitive(let name, let kind, let transform, let collection, let material, _, _):
                    return .addPrimitive(name: name, kind: kind, transform: transform, collectionID: collection, materialID: material)
                case .addObject(let object, let mesh, let name):
                    return .addObject(object: Self.renewed(object, meshID: mesh == nil ? nil : MeshID()), mesh: mesh, meshName: name)
                case .addGeometry(let object, let source): return .addGeometry(object: Self.renewed(object, meshID: MeshID()), source: source)
                default: return part
                }
            }
            return .init(label: label, work: .add(Self.placing(fresh) { $0.translation.x += aside }, shape))
        }
    }

    // MARK: Parts of an Add command

    private static func isAdd(_ command: DocumentCommand) -> Bool {
        switch command {
        case .addPrimitive, .addObject, .addGeometry: true
        default: false
        }
    }

    /// Changes the one add inside a command.
    private static func changingAdd(_ command: DocumentCommand, _ change: (DocumentCommand) -> DocumentCommand) -> DocumentCommand {
        if isAdd(command) { return change(command) }
        guard case .batch(let commands, let label) = command else { return command }
        return .batch(commands: commands.map { isAdd($0) ? change($0) : $0 }, label: label)
    }

    /// Nil unless the command adds exactly one thing, with nothing beside it but its new materials.
    private static func placement(of command: DocumentCommand) -> Transform? {
        switch command {
        case .addPrimitive(_, _, let transform, _, _, _, _): return transform
        case .addObject(let object, _, _), .addGeometry(let object, _): return object.transform
        case .batch(let commands, _):
            let others = commands.filter {
                if case .createMaterial = $0 { return false }
                return true
            }
            guard others.count == 1, isAdd(others[0]) else { return nil }
            return placement(of: others[0])
        default: return nil
        }
    }

    private static func placing(_ command: DocumentCommand, _ change: (inout Transform) -> Void) -> DocumentCommand {
        changingAdd(command) { part in
            switch part {
            case .addPrimitive(let name, let kind, var transform, let collection, let material, let object, let mesh):
                change(&transform)
                return .addPrimitive(name: name, kind: kind, transform: transform, collectionID: collection, materialID: material, objectID: object, meshID: mesh)
            case .addObject(var object, let mesh, let name):
                change(&object.transform)
                return .addObject(object: object, mesh: mesh, meshName: name)
            case .addGeometry(var object, let source):
                change(&object.transform)
                return .addGeometry(object: object, source: source)
            default: return part
            }
        }
    }

    private static func primitive(in command: DocumentCommand) -> PrimitiveKind? {
        if case .addPrimitive(_, let kind, _, _, _, _, _) = command { return kind }
        return nil
    }

    private static func renewed(_ object: SceneObject, meshID: MeshID?) -> SceneObject {
        var kind = object.kind
        if case .mesh(var data) = kind, let meshID {
            data.meshID = meshID
            kind = .mesh(data)
        }
        var copy = SceneObject(id: ObjectID(), name: object.name, collectionID: object.collectionID, parentID: object.parentID,
                               childOrder: object.childOrder, transform: object.transform, kind: kind)
        copy.viewportVisible = object.viewportVisible
        copy.renderVisible = object.renderVisible
        copy.constraints = object.constraints
        return copy
    }

    fileprivate static func vector(_ id: String, _ title: String, _ value: SIMD3<Double>, _ kind: ActionField.Kind = .length) -> [ActionField] {
        zip(["X", "Y", "Z"], [value.x, value.y, value.z]).map { .init(id + $0, "\(title) \($0)", kind, $1, -1e6...1e6) }
    }

    fileprivate static func setting(_ old: SIMD3<Double>, _ prefix: String, _ id: String, _ value: Double) -> SIMD3<Double> {
        var next = old
        if id == prefix + "X" { next.x = value }
        if id == prefix + "Y" { next.y = value }
        if id == prefix + "Z" { next.z = value }
        return next
    }
}

extension PrimitiveKind {
    var actionWidth: Double {
        switch self {
        case .cube(let size): size.x
        case .plane(let width, _, _, _): width
        case .uvSphere(let radius, _, _), .cylinder(let radius, _, _, _): radius * 2
        case .cone(let bottom, let top, _, _, _): max(bottom, top) * 2
        case .torus(let major, let minor, _, _): (major + minor) * 2
        case .circle(let radius, _, _), .geoSphere(let radius, _): radius * 2
        }
    }

    var actionFields: [ActionField] {
        let size = 0.001...10_000.0
        func segments(_ value: UInt32) -> ActionField { .init("segments", "Segments", .count, Double(value), 3...256) }
        func caps(_ value: Bool) -> ActionField { .init("capEnds", "Closed ends", .toggle, value ? 1 : 0, 0...1) }
        switch self {
        case .cube(let s):
            return [.init("width", "Width", .length, s.x, size), .init("height", "Height", .length, s.y, size), .init("depth", "Depth", .length, s.z, size)]
        case .plane(let w, let d, let x, let z):
            return [.init("width", "Width", .length, w, size), .init("depth", "Depth", .length, d, size),
                    .init("columns", "Columns", .count, Double(x), 1...256), .init("rows", "Rows", .count, Double(z), 1...256)]
        case .uvSphere(let r, let s, let rings):
            return [.init("radius", "Radius", .length, r, size), segments(s), .init("rings", "Rings", .count, Double(rings), 3...256)]
        case .cylinder(let r, let h, let s, let closed):
            return [.init("radius", "Radius", .length, r, size), .init("height", "Height", .length, h, size), segments(s), caps(closed)]
        case .cone(let bottom, let top, let h, let s, let closed):
            return [.init("radius", "Radius", .length, bottom, size), .init("top", "Top radius", .length, top, 0...10_000),
                    .init("height", "Height", .length, h, size), segments(s), caps(closed)]
        case .torus(let major, let minor, let s, let rings):
            return [.init("radius", "Radius", .length, major, size), .init("thickness", "Thickness", .length, minor, size), segments(s),
                    .init("rings", "Rings", .count, Double(rings), 3...256)]
        case .circle(let r, let s, let fan):
            return [.init("radius", "Radius", .length, r, size), segments(s), .init("fan", "Triangles from the center", .toggle, fan ? 1 : 0, 0...1)]
        case .geoSphere(let r, let detail):
            return [.init("radius", "Radius", .length, r, size), .init("detail", "Detail", .count, Double(detail), 1...64)]
        }
    }

    func settingActionField(_ id: String, _ v: Double) -> Self {
        func pick(_ key: String, _ old: Double) -> Double { id == key ? v : old }
        func pick(_ key: String, _ old: UInt32) -> UInt32 { id == key ? UInt32(v) : old }
        func pick(_ key: String, _ old: Bool) -> Bool { id == key ? v > 0.5 : old }
        switch self {
        case .cube(let s): return .cube(size: SIMD3(pick("width", s.x), pick("height", s.y), pick("depth", s.z)))
        case .plane(let w, let d, let x, let z):
            return .plane(width: pick("width", w), depth: pick("depth", d), segX: pick("columns", x), segZ: pick("rows", z))
        case .uvSphere(let r, let s, let rings): return .uvSphere(radius: pick("radius", r), segments: pick("segments", s), rings: pick("rings", rings))
        case .cylinder(let r, let h, let s, let closed):
            return .cylinder(radius: pick("radius", r), height: pick("height", h), segments: pick("segments", s), capEnds: pick("capEnds", closed))
        case .cone(let bottom, let top, let h, let s, let closed):
            return .cone(radiusBottom: pick("radius", bottom), radiusTop: pick("top", top), height: pick("height", h), segments: pick("segments", s), capEnds: pick("capEnds", closed))
        case .torus(let major, let minor, let s, let rings):
            return .torus(majorRadius: pick("radius", major), minorRadius: pick("thickness", minor), majorSegments: pick("segments", s), minorSegments: pick("rings", rings))
        case .circle(let r, let s, let fan): return .circle(radius: pick("radius", r), segments: pick("segments", s), fan: pick("fan", fan))
        case .geoSphere(let r, let detail): return .geoSphere(radius: pick("radius", r), divisions: pick("detail", detail))
        }
    }
}

private extension MeshToolParameter {
    func actionField(_ value: Double) -> ActionField {
        switch kind {
        case .length(let range): .init(id, title, .length, value, range)
        case .degrees(let range): .init(id, title, .angle, value, range)
        case .fraction: .init(id, title, .number, value, 0...1)
        case .count(let range): .init(id, title, .count, value, Double(range.lowerBound)...Double(range.upperBound))
        case .flag: .init(id, title, .toggle, value, 0...1)
        case .choice(let names): .init(id, title, .choice(names), value, 0...Double(names.count - 1))
        }
    }
}

extension MeshEditOperation {
    var actionFields: [ActionField] {
        let any = -1e6...1e6
        func factor(_ value: Double, _ range: ClosedRange<Double> = -1...1) -> ActionField { .init("factor", "Amount", .number, value, range) }
        switch self {
        case .transform(let request):
            var result: [ActionField]
            switch request.motion {
            case .move(let delta): result = LastAction.vector("move", "Move", delta)
            case .rotate(let degrees, _): result = [.init("angle", "Angle", .angle, degrees, -36_000...36_000)]
            case .scale(let factors): result = LastAction.vector("scale", "Scale", factors, .number)
            }
            if let radius = request.proportionalRadius { result.append(.init("reach", "Soft Select reach", .length, radius, 0.001...10_000)) }
            return result
        case .extrudeEdges(let delta): return LastAction.vector("move", "Move", delta)
        case .vertexSlide(let value, let neighbor):
            return [factor(value), .init("neighbor", "Direction", .count, Double(neighbor + 1), 1...64)]
        case .extrude(let distance, let individual):
            return [.init("distance", "Distance", .length, distance, any), .init("individual", "Each face on its own", .toggle, individual ? 1 : 0, 0...1)]
        case .inset(let thickness, let depth, let individual):
            return [.init("thickness", "Width", .length, thickness, 0...1e6), .init("depth", "Depth", .length, depth, any),
                    .init("individual", "Each face on its own", .toggle, individual ? 1 : 0, 0...1)]
        case .bevel(let width, let segments, let profile, let corner):
            return [.init("width", "Width", .length, width, 1e-6...1e6), .init("segments", "Steps", .count, Double(segments), 1...32),
                    .init("profile", "Profile", .number, profile, 0...1),
                    .init("corner", "Corner", .choice(MeshBevelCorner.allCases.map(\.title)), Double(MeshBevelCorner.allCases.firstIndex(of: corner)!), 0...Double(MeshBevelCorner.allCases.count - 1))]
        case .tool(let tool, let values): return tool.parameters.map { $0.actionField(values[$0]) }
        case .edgeValues: return []
        case .loopCut(let count, let slide):
            return [.init("cuts", "Cuts", .count, Double(count), 1...32), .init("slide", "Slide", .number, slide, -0.95...0.95)]
        case .knife(let first, let second):
            return [.init("first", "Place on first edge", .number, first, 0.001...0.999), .init("second", "Place on second edge", .number, second, 0.001...0.999)]
        case .slide(let value): return [factor(value)]
        case .gridFill(let span, let offset, let simple):
            return [.init("span", "Columns (0 fits)", .count, Double(span), 0...1024), .init("offset", "Turn", .count, Double(offset), -1024...1024),
                    .init("smooth", "Follow the curve around it", .toggle, simple ? 0 : 1, 0...1)]
        case .bridge(let twist, let cuts):
            return [.init("twist", "Twist", .count, Double(twist), -1024...1024), .init("cuts", "Cuts", .count, Double(cuts), 0...64)]
        case .merge(let toActive): return [.init("target", "Merge at", .choice(["Center", "Last selected"]), toActive ? 1 : 0, 0...1)]
        case .weld(let distance): return [.init("distance", "Distance", .length, distance, 0...1e6)]
        case .poke(let offset): return [.init("offset", "Height", .length, offset, any)]
        case .subdivide(let cuts): return [.init("cuts", "Cuts", .count, Double(cuts), 1...4)]
        case .spin(let axis, let degrees, let steps):
            return [.init("axis", "Around", .choice(["X", "Y", "Z"]), Double([Axis3D.x, .y, .z].firstIndex(of: axis)!), 0...2),
                    .init("angle", "Angle", .angle, degrees, -360...360), .init("steps", "Steps", .count, Double(steps), 2...64)]
        case .shrinkFatten(let distance): return [.init("distance", "Distance", .length, distance, any)]
        case .smooth(let value, let iterations):
            return [factor(value, 0...1), .init("iterations", "Repeat", .count, Double(iterations), 1...50)]
        case .sphere(let value): return [factor(value, 0...1)]
        case .edgeCrease(let value): return [.init("crease", "Crease", .number, Double(value), 0...1)]
        case .mergeFaces(let settings):
            return [.init("faceAngle", "Face angle", .angle, settings.faceAngleDegrees, 0...180), .init("shapeAngle", "Shape angle", .angle, settings.shapeAngleDegrees, 0...180)]
        case .edgeRoute, .connect, .cutPath, .fill, .split, .dissolve, .dissolveVertices, .flipNormals, .recalculateNormals,
             .edgeFlags, .shading, .triangulate, .delete, .deleteLoose: return []
        }
    }

    func settingActionField(_ id: String, _ v: Double) -> Self {
        func pick(_ key: String, _ old: Double) -> Double { id == key ? v : old }
        func pick(_ key: String, _ old: Int) -> Int { id == key ? Int(v) : old }
        func pick(_ key: String, _ old: Int32) -> Int32 { id == key ? Int32(v) : old }
        func pick(_ key: String, _ old: UInt32) -> UInt32 { id == key ? UInt32(v) : old }
        switch self {
        case .transform(let request): return .transform(request.settingActionField(id, v))
        case .extrudeEdges(let delta): return .extrudeEdges(worldDelta: LastAction.setting(delta, "move", id, v))
        case .vertexSlide(let factor, let neighbor): return .vertexSlide(factor: pick("factor", factor), neighborIndex: id == "neighbor" ? Int(v) - 1 : neighbor)
        case .extrude(let distance, let individual): return .extrude(distance: pick("distance", distance), individual: id == "individual" ? v > 0.5 : individual)
        case .inset(let thickness, let depth, let individual):
            return .inset(thickness: pick("thickness", thickness), depth: pick("depth", depth), individual: id == "individual" ? v > 0.5 : individual)
        case .bevel(let width, let segments, let profile, let corner):
            return .bevel(width: pick("width", width), segments: pick("segments", segments), profile: pick("profile", profile),
                          corner: id == "corner" ? MeshBevelCorner.allCases[Int(v)] : corner)
        case .tool(let tool, var values):
            if let parameter = tool.parameter(id) { values[parameter] = v }
            return .tool(tool, values)
        case .loopCut(let count, let slide): return .loopCut(count: pick("cuts", count), slide: pick("slide", slide))
        case .knife(let first, let second): return .knife(firstFraction: pick("first", first), secondFraction: pick("second", second))
        case .slide(let factor): return .slide(factor: pick("factor", factor))
        case .gridFill(let span, let offset, let simple): return .gridFill(span: pick("span", span), offset: pick("offset", offset), simple: id == "smooth" ? v < 0.5 : simple)
        case .bridge(let twist, let cuts): return .bridge(twist: pick("twist", twist), cuts: pick("cuts", cuts))
        case .merge: return .merge(toActive: v > 0.5)
        case .weld: return .weld(distance: v)
        case .poke: return .poke(offset: v)
        case .subdivide: return .subdivide(cuts: Int(v))
        case .spin(let axis, let degrees, let steps):
            return .spin(axis: id == "axis" ? [.x, .y, .z][Int(v)] : axis, degrees: pick("angle", degrees), steps: pick("steps", steps))
        case .shrinkFatten: return .shrinkFatten(distance: v)
        case .smooth(let factor, let iterations): return .smooth(factor: pick("factor", factor), iterations: pick("iterations", iterations))
        case .sphere: return .sphere(factor: v)
        case .edgeCrease: return .edgeCrease(Float(v))
        case .mergeFaces(var settings):
            settings.faceAngleDegrees = pick("faceAngle", settings.faceAngleDegrees)
            settings.shapeAngleDegrees = pick("shapeAngle", settings.shapeAngleDegrees)
            return .mergeFaces(settings)
        default: return self
        }
    }
}

extension MeshEditTransform {
    /// The motion with its axis lock and typed number worked in, so that each part of it can be changed on its own.
    func resolved() throws -> MeshEditTransform {
        let next: Motion
        switch motion {
        case .move(let delta):
            var requested = delta
            if let value = numericOverride {
                switch constraint {
                case .none: requested = basis.columns.0 * value
                case .axis(let axis): requested = basis * axis.unitVector * value
                case .plane(let normal): requested = basis * (SIMD3(repeating: 1) - normal.unitVector) * value
                }
            }
            next = .move(SnapEngine.projectOntoConstraint(target: requested, origin: .zero, constraint: constraint, basis: basis))
        case .rotate(let degrees, let axis):
            var direction = axis
            switch constraint {
            case .none: break
            case .axis(let a), .plane(let a): direction = basis * a.unitVector
            }
            next = .rotate(degrees: numericOverride ?? degrees, axis: direction)
        case .scale(let factors):
            var scale = numericOverride.map { SIMD3<Double>(repeating: $0) } ?? factors
            switch constraint {
            case .none: break
            case .axis(let a): scale = 1 + (scale - 1) * a.unitVector
            case .plane(let n): scale = 1 + (scale - 1) * (SIMD3(repeating: 1) - n.unitVector)
            }
            next = .scale(scale)
        }
        return with(next, pivot: pivot, radius: proportionalRadius)
    }

    func moved(to pivot: SIMD3<Double>) -> MeshEditTransform { with(motion, pivot: pivot, radius: proportionalRadius) }

    func settingActionField(_ id: String, _ value: Double) -> MeshEditTransform {
        if id == "reach" { return with(motion, pivot: pivot, radius: value) }
        switch motion {
        case .move(let delta): return with(.move(LastAction.setting(delta, "move", id, value)), pivot: pivot, radius: proportionalRadius)
        case .rotate(_, let axis): return with(.rotate(degrees: value, axis: axis), pivot: pivot, radius: proportionalRadius)
        case .scale(let factors): return with(.scale(LastAction.setting(factors, "scale", id, value)), pivot: pivot, radius: proportionalRadius)
        }
    }

    private func with(_ motion: Motion, pivot: SIMD3<Double>, radius: Double?) -> MeshEditTransform {
        .init(motion, pivot: pivot, individualOrigins: individualOrigins, basis: basis, proportionalRadius: radius, falloff: falloff)
    }
}
