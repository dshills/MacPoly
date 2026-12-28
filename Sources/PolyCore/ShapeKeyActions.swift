import Foundation
import PolyGeometry
import simd

/// What an artist can do with the shape keys of a mesh. The panel and automation both go through here.
public enum ShapeKeyAction: Sendable {
    /// Starts as the base shape, or as a mix of the existing keys by weight.
    case add(name: String?, mix: [ShapeKeyID: Double])
    case rename(ShapeKeyID, String)
    case move(ShapeKeyID, to: Int)
    case duplicate(ShapeKeyID)
    case mute(ShapeKeyID, Bool)
    case solo(ShapeKeyID, Bool)
    case setRange(ShapeKeyID, ClosedRange<Double>)
    /// The full shape stays. What the key adds becomes its difference from the other key.
    case build(ShapeKeyID, on: ShapeKeyID?)
    /// A new key for the other side of the face, across the object's X axis.
    case mirror(ShapeKeyID)
    /// Adds a share of the key to another key, or to the base shape.
    case blend(ShapeKeyID, into: ShapeKeyID?, amount: Double)
    /// Gives other objects these keys. An empty list means every key.
    case copy([ShapeKeyID], to: [ObjectID])
    /// Moves points of one key. The base shape and the other keys stay.
    case movePoints(ShapeKeyID, [UInt64: SIMD3<Double>])
    case clear(ShapeKeyID)
    /// Lets the key work in one part of the mesh only.
    case limit(ShapeKeyID, to: ShapeKeyLimit)
    case remove([ShapeKeyID])
}

public struct ShapeKeyEdit: Sendable {
    public let command: DocumentCommand
    public var created: [ShapeKeyID] = []
    /// Something the artist should know about the result.
    public var note: String?
    /// The vertex group that a new area made.
    public var group: VertexGroupID?
}

public extension DocumentSnapshot {
    func prepareShapeKeys(_ action: ShapeKeyAction, on objectID: ObjectID) throws -> ShapeKeyEdit {
        func fail(_ text: String) -> PolyCoreError { .invalidOperation(text) }
        guard let object = objects[objectID], let data = object.kind.meshData, let mesh = meshes[data.meshID] else {
            throw fail("Shape keys need a mesh object.")
        }
        // `shown` has the areas worked in. Edits of a key change `keys`, and results that outlive the area read `shown`.
        var keys = data.shapeKeys, created = [ShapeKeyID](), note: String?
        let shown = data.shownShapeKeys()
        func index(_ id: ShapeKeyID) throws -> Int {
            guard let i = keys.firstIndex(where: { $0.id == id }) else { throw fail("This shape key no longer exists.") }
            return i
        }
        func insert(_ key: ShapeKey, at i: Int) { keys.insert(key, at: i); created.append(key.id) }
        func done(_ label: String) -> ShapeKeyEdit {
            ShapeKeyEdit(command: .setShapeKeys(objectID: objectID, keys: keys, label: label), created: created, note: note)
        }

        switch action {
        case .add(let name, let mix):
            var deltas = [UInt64: SIMD3<Double>]()
            for key in shown {
                guard let weight = mix[key.id], weight.isFinite, abs(weight) > 1e-9 else { continue }
                deltas.merge(key.vertexDeltas.mapValues { $0 * weight }, uniquingKeysWith: +)
            }
            deltas = deltas.filter { $0.value != .zero }
            let title = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            insert(ShapeKey(name: keys.uniqueName(title.isEmpty ? "Key" : title), vertexDeltas: deltas), at: keys.count)
            return done("Add Shape Key")

        case .rename(let id, let text):
            let i = try index(id), name = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw fail("Give the shape key a name.") }
            keys[i].name = keys.uniqueName(name, except: id)
            return done("Rename Shape Key")

        case .move(let id, let place):
            let key = keys.remove(at: try index(id))
            keys.insert(key, at: max(0, min(keys.count, place)))
            return done("Reorder Shape Keys")

        case .duplicate(let id):
            let i = try index(id), key = keys[i]
            insert(ShapeKey(name: keys.uniqueName(key.name), weight: key.weight, vertexDeltas: key.vertexDeltas, range: key.range,
                            isMuted: key.isMuted, basis: key.basis, area: key.area), at: i + 1)
            return done("Duplicate Shape Key")

        case .mute(let id, let on):
            keys[try index(id)].isMuted = on
            return done(on ? "Mute Shape Key" : "Unmute Shape Key")

        case .solo(let id, let on):
            let i = try index(id)
            for k in keys.indices { keys[k].isSolo = on && k == i }
            return done(on ? "Show Shape Key Alone" : "Show All Shape Keys")

        case .setRange(let id, let range):
            let i = try index(id)
            keys[i].range = range
            keys[i].weight = keys[i].limited(keys[i].weight)
            return done("Set Shape Key Range")

        case .build(let id, let basis):
            let i = try index(id)
            if let basis {
                _ = try index(basis)
                guard !keys.chain(basis).contains(where: { $0.id == id }) else {
                    throw fail("‘\(keys[i].name)’ cannot be built on itself or on a key that is built on it.")
                }
            }
            var difference = shown.fullShape(id)
            if let basis { difference.merge(shown.fullShape(basis).mapValues { -$0 }, uniquingKeysWith: +) }
            // The same look with another start leaves nothing for the area to do.
            if keys[i].area != nil { note = "‘\(keys[i].name)’ looks the same. Its area is now part of the shape." }
            keys[i].area = nil
            keys[i].basis = basis
            keys[i].vertexDeltas = difference.filter { simd_length_squared($0.value) > 1e-20 }
            return done("Build Shape Key on Another")

        case .mirror(let id):
            let i = try index(id), key = shown[i]
            let mirrored = mesh.mirroringShape(key.vertexDeltas)
            guard mirrored.missing == 0 || mirrored.missing * 4 <= key.vertexDeltas.count else {
                throw fail("The two sides of this mesh do not match, so ‘\(key.name)’ has nowhere to go on the other side. Center the mesh on its X axis first.")
            }
            if mirrored.missing > 0 { note = "\(mirrored.missing) points have no partner on the other side and stay as they are." }
            func opposite(_ name: String) -> String? { SkeletonResource.oppositeSideName(name) }
            let name = opposite(key.name) ?? "\(key.name) Mirrored"
            // A key built on "Smile Left" mirrors to one built on "Smile Right", when that exists.
            let basis = key.basis.flatMap { keys.key($0) }.map { b in opposite(b.name).flatMap { n in keys.first { $0.name == n } }?.id ?? b.id }
            insert(ShapeKey(name: keys.uniqueName(name), weight: key.weight, vertexDeltas: mirrored.deltas, range: key.range,
                            isMuted: key.isMuted, basis: basis), at: i + 1)
            return done("Mirror Shape Key")

        case .blend(let id, let target, let amount):
            let key = shown[try index(id)]
            guard amount.isFinite, ShapeKey.limits.contains(amount), amount != 0 else { throw fail("Choose how much of the key to blend.") }
            guard target != id else { throw fail("Choose another key, or the base shape.") }
            let share = key.vertexDeltas.mapValues { $0 * amount }
            if let target {
                keys[try index(target)].vertexDeltas.merge(share, uniquingKeysWith: +)
                return done("Blend Shape Keys")
            }
            let positions = mesh.vertices.map { SIMD3(pgVec3d: $0.position) + (share[$0.id] ?? .zero) }
            guard let bent = mesh.bent(to: positions) else { throw fail("This much of the key would fold the shape flat. Blend a smaller amount.") }
            // A move of nothing cuts the faces that are no longer flat, as the point tools do, and leaves the others whole.
            let moved = try bent.transformVertices(vertexIDs: bent.vertices.map(\.id), transform: matrix_identity_double4x4, pivot: .zero).get().mesh
            return ShapeKeyEdit(command: .replaceMesh(meshID: data.meshID, newMesh: moved.clone(withNewID: data.meshID), label: "Blend into Base Shape"),
                                note: "The base shape now includes ‘\(key.name)’. Every key keeps adding its own difference on top.")

        case .copy(let chosen, let targets):
            // The other object has groups of its own, so the copy carries the shape as it shows.
            let source = chosen.isEmpty ? shown : shown.filter { chosen.contains($0.id) }
            guard !source.isEmpty, source.count == (chosen.isEmpty ? keys.count : Set(chosen).count) else { throw fail("Choose shape keys to copy.") }
            let receivers = targets.filter { $0 != objectID }
            guard !receivers.isEmpty else { throw fail("Select another object to copy the shape keys to.") }
            var commands = [DocumentCommand]()
            for target in receivers {
                guard let other = objects[target], let receiving = other.kind.meshData, let place = meshes[receiving.meshID] else {
                    throw fail("‘\(objects[target]?.name ?? "The object")’ is not a mesh.")
                }
                guard let match = mesh.matchingVertices(in: place) else {
                    throw fail("‘\(other.name)’ does not have the same points as ‘\(object.name)’.")
                }
                let ids = Dictionary(uniqueKeysWithValues: source.map { ($0.id, ShapeKeyID()) })
                var list = receiving.shapeKeys
                for key in source {
                    // What a key was built on may stay behind. Then the copy carries the whole shape.
                    let basis = key.basis.flatMap { ids[$0] }, deltas = basis == nil ? shown.fullShape(key.id) : key.vertexDeltas
                    list.append(ShapeKey(id: ids[key.id]!, name: list.uniqueName(key.name), weight: key.weight,
                        vertexDeltas: Dictionary(uniqueKeysWithValues: deltas.compactMap { id, d in match[id].map { ($0, d) } }),
                        range: key.range, isMuted: key.isMuted, basis: basis))
                }
                created += source.compactMap { ids[$0.id] }
                commands.append(.setShapeKeys(objectID: target, keys: list, label: "Copy Shape Keys"))
            }
            return ShapeKeyEdit(command: commands.count == 1 ? commands[0] : .batch(commands: commands, label: "Copy Shape Keys"), created: created)

        case .movePoints(let id, let steps):
            let i = try index(id)
            guard !steps.isEmpty, steps.values.allSatisfy(\.isFinite) else { throw fail("Choose points to move.") }
            guard Set(mesh.vertices.map(\.id)).isSuperset(of: steps.keys) else { throw fail("‘\(object.name)’ does not have all of these points.") }
            keys[i].vertexDeltas.merge(steps, uniquingKeysWith: +)
            keys[i].vertexDeltas = keys[i].vertexDeltas.filter { simd_length_squared($0.value) > 1e-24 }
            return done("Move Points of \(keys[i].name)")

        case .clear(let id):
            keys[try index(id)].vertexDeltas = [:]
            return done("Reset Shape Key")

        case .limit(let id, let limit):
            let i = try index(id)
            switch limit {
            case .everywhere:
                keys[i].area = nil
                return done("Show Shape Everywhere")
            case .group(let group, let inverted):
                guard data.vertexGroups.contains(where: { $0.id == group }) else { throw fail("‘\(object.name)’ does not have this vertex group.") }
                keys[i].area = ShapeKeyArea(group, inverted: inverted)
                return done("Limit \(keys[i].name)")
            case .points(let points, let fade, let inverted):
                guard points.keys.allSatisfy({ mesh.findVertex(id: $0) != nil }) else { throw fail("‘\(object.name)’ does not have all of these points.") }
                guard fade.map({ $0.isFinite && $0 >= 0 }) ?? true else { throw fail("The soft edge needs a width of 0 or more.") }
                var weights = VertexWeights(points)
                weights = weights.softened(by: fade ?? weights.fittingFade(on: mesh), on: mesh)
                let name = VertexGroup.freeName(String(keys[i].name.prefix(120)), in: data.vertexGroups), group = VertexGroup(name: name, weights: weights)
                keys[i].area = ShapeKeyArea(group.id, inverted: inverted)
                return ShapeKeyEdit(command: .batch(commands: [.setVertexGroups(objectID: objectID, groups: data.vertexGroups + [group]),
                                                               .setShapeKeys(objectID: objectID, keys: keys, label: "Limit Shape Key")], label: "Limit \(keys[i].name)"),
                                    note: note, group: group.id)
            }

        case .remove(let ids):
            guard !ids.isEmpty else { throw fail("Choose shape keys to remove.") }
            for id in ids {
                let gone = keys.remove(at: try index(id))
                for i in keys.indices where keys[i].basis == id { keys[i].basis = gone.basis }
            }
            return done(ids.count == 1 ? "Remove Shape Key" : "Remove Shape Keys")
        }
    }

    /// The one place that changes a list of keys. Motion and links of removed keys go with them.
    internal mutating func replaceShapeKeys(on objectID: ObjectID, with keys: [ShapeKey]) throws {
        guard var object = objects[objectID], var data = object.kind.meshData else { throw PolyCoreError.objectNotFound(objectID) }
        try keys.validateShapeKeys()
        var next = data
        next.shapeKeys = keys
        try next.validateShapeAreas()
        let gone = Set(data.shapeKeys.map(\.id)).subtracting(keys.map(\.id))
        if !gone.isEmpty {
            let name = data.shapeKeys.first { gone.contains($0.id) }?.name ?? ""
            guard !skeletons.values.contains(where: { $0.rigAuthoring?.correctives.contains { gone.contains($0.shapeKeyID) } == true }) else {
                throw PolyCoreError.invalidOperation("Remove the pose corrective before deleting its shape key.")
            }
            for id in clips.keys {
                clips[id]?.tracks.removeAll { if case .shapeKeyWeight(objectID, let key) = $0.target { return gone.contains(key) }; return false }
            }
            func lost(_ path: AnimatedPath) -> Bool {
                path.channel == .shapeWeight && path.owner == objectID.rawValue && path.element.map { gone.contains(ShapeKeyID(rawValue: $0)) } == true
            }
            if var animation = propertyAnimation {
                animation.curves.removeAll { lost($0.target) }
                animation.drivers.removeAll { lost($0.target) }
                guard !animation.drivers.contains(where: { $0.variables.values.contains(where: lost) }) else {
                    throw PolyCoreError.invalidOperation("A driver reads ‘\(name)’. Remove the driver first.")
                }
                propertyAnimation = animation.isEmpty ? nil : animation
            }
            for i in data.faceControls.indices { data.faceControls[i].links.removeAll { gone.contains($0.shapeKeyID) } }
            data.blinking?.keys.removeAll(where: gone.contains)
            if data.blinking?.keys.isEmpty == true { data.blinking = nil }
        }
        data.shapeKeys = keys
        object.kind = .mesh(data)
        objects[objectID] = object
    }

    /// A control that goes takes its keyframes along.
    internal mutating func replaceFaceControls(on objectID: ObjectID, with controls: [FaceControl]) throws {
        guard var object = objects[objectID], var data = object.kind.meshData else { throw PolyCoreError.objectNotFound(objectID) }
        let known = Set(data.faceControls.map(\.id))
        data.faceControls = controls
        try data.validateFaceControls()
        let gone = known.subtracting(controls.map(\.id))
        if !gone.isEmpty, var animation = propertyAnimation {
            func lost(_ path: AnimatedPath) -> Bool { path.channel.isFaceControl && path.element.map(gone.contains) == true }
            animation.curves.removeAll { lost($0.target) }
            animation.drivers.removeAll { lost($0.target) || $0.variables.values.contains(where: lost) }
            propertyAnimation = animation.isEmpty ? nil : animation
        }
        object.kind = .mesh(data)
        objects[objectID] = object
    }

    /// Sets the knob and, with a clip, keys both of its axes at `tick`.
    func movingFaceControl(_ id: UUID, of objectID: ObjectID, to value: SIMD2<Double>, key: (clip: ClipID, tick: Int64)? = nil,
                           keyOnly: Bool = false) throws -> DocumentCommand {
        guard var controls = objects[objectID]?.kind.meshData?.faceControls, let i = controls.firstIndex(where: { $0.id == id }) else {
            throw PolyCoreError.invalidOperation("This face slider no longer exists.")
        }
        guard value.x.isFinite, value.y.isFinite else { throw PolyCoreError.invalidOperation("Choose a finite slider value.") }
        controls[i].value = controls[i].limited(value)
        let set = DocumentCommand.setFaceControls(objectID: objectID, controls: controls, label: "Move \(controls[i].name)")
        guard let key else {
            guard !keyOnly else { throw PolyCoreError.invalidOperation("Choose a clip and frame to key this expression.") }
            return set
        }
        var animation = propertyAnimation ?? .init()
        if keyOnly {
            guard !isReadOnly else { throw PolyCoreError.readOnlyDocument }
            guard !effectiveLocked(objectID: objectID) else { throw PolyCoreError.objectLocked(objectID) }
            guard let clip = clips[key.clip], clip.action?.layers.isEmpty != false,
                  key.tick >= clip.tick(atFrame: clip.startFrame), key.tick <= clip.tick(atFrame: clip.endFrame) else {
                throw PolyCoreError.invalidOperation("Choose a playable frame in an unlayered clip to key this expression.")
            }
            guard controls[i].value == value,
                  !animation.drivers.contains(where: { driver in
                      driver.target.owner == objectID.rawValue && driver.target.element == id && driver.target.channel.isFaceControl
                  }) else {
                throw PolyCoreError.invalidOperation("Use an undriven face slider within its range.")
            }
        }
        let reach = controls[i].reach
        for (channel, number, range) in [(AnimatedChannel.faceControlX, controls[i].value.x, reach.x), (.faceControlY, controls[i].value.y, reach.y)]
            where range.lowerBound < range.upperBound {
            let path = AnimatedPath(objectID.rawValue, channel, element: id)
            var curve = animation.curves.first { $0.target == path && $0.clipID == key.clip } ?? PropertyCurve(clipID: key.clip, target: path, keys: [])
            if let k = curve.keys.firstIndex(where: { $0.tick == key.tick }) { curve.keys[k].value = .scalar(number) } else {
                curve.keys.append(.init(tick: key.tick, value: .scalar(number), interpolation: .linear))
                curve.keys.sort { $0.tick < $1.tick }
            }
            animation.curves.removeAll { $0.id == curve.id }
            animation.curves.append(curve)
        }
        // Expression editing in a shot must not change the rest face of other clips.
        if keyOnly { return .setPropertyAnimation(animation) }
        return .batch(commands: [set, .setPropertyAnimation(animation)], label: "Key \(controls[i].name)")
    }

    /// First glance on an unkeyed two-axis control. Keep the same direction before
    /// and after the gesture, including outside the keyed span. An existing take
    /// may have custom tangents, so never splice a template into one of its curves.
    func faceGlance(_ id: UUID, of objectID: ObjectID, to point: SIMD2<Double>,
                    clipID: ClipID, frame: Int) throws -> [(frame: Int, value: SIMD2<Double>)] {
        guard let clip = clips[clipID], let control = objects[objectID]?.kind.meshData?.faceControls.first(where: { $0.id == id }),
              control.reach.x == (-1.0...1.0), control.reach.y == (-1.0...1.0), point != control.value else {
            throw PolyCoreError.invalidOperation("Choose a new direction on a two-axis face control.")
        }
        if let reason = keyEditRefusal(clipID: clipID) { throw PolyCoreError.invalidOperation(reason) }
        let fps = clip.preciseFPS
        guard fps.isFinite, (0.1...10000).contains(fps) else {
            throw PolyCoreError.invalidOperation("Choose a clip with a supported frame rate.")
        }
        let enter = max(1, Int((fps * 0.10).rounded()))
        let hold = max(1, Int((fps * 0.20).rounded()))
        let exit = max(1, Int((fps * 0.13).rounded()))
        let start = frame.subtractingReportingOverflow(enter)
        let end = frame.addingReportingOverflow(hold + exit)
        guard !start.overflow, !end.overflow,
              start.partialValue >= clip.startFrame, end.partialValue <= clip.endFrame else {
            throw PolyCoreError.invalidOperation("Leave room for the approach and return inside the clip.")
        }
        guard propertyAnimation?.curves.contains(where: {
            $0.clipID == clipID && $0.target.owner == objectID.rawValue &&
            $0.target.element == id && $0.target.channel.isFaceControl && !$0.keys.isEmpty
        }) != true else {
            throw PolyCoreError.invalidOperation("This control already has keys in this clip. Edit them individually.")
        }
        _ = try movingFaceControl(id, of: objectID, to: point, key: (clipID, clip.tick(atFrame: frame)), keyOnly: true)
        return [(start.partialValue, control.value), (frame, point), (frame + hold, point), (end.partialValue, control.value)]
    }

    func isFaceControlKeyed(_ id: UUID, of objectID: ObjectID, clip: ClipID, tick: Int64? = nil) -> Bool {
        propertyAnimation?.curves.contains { curve in
            curve.clipID == clip && curve.target.channel.isFaceControl && curve.target.element == id && curve.target.owner == objectID.rawValue
                && (tick == nil || curve.keys.contains { $0.tick == tick })
        } == true
    }
}

public extension AnimatedChannel {
    var isFaceControl: Bool { self == .faceControlX || self == .faceControlY }
}

public extension MeshHandle {
    /// Offsets moved to the point on the other side of the X axis. `missing` counts offsets without such a point.
    func mirroringShape(_ deltas: [UInt64: SIMD3<Double>]) -> (deltas: [UInt64: SIMD3<Double>], missing: Int) {
        let reach = max(1e-6, bounds.isValid ? bounds.diagonal * 0.002 : 1e-6)
        func cell(_ p: SIMD3<Double>) -> SIMD3<Int> { SIMD3(Int((p.x / reach).rounded(.down)), Int((p.y / reach).rounded(.down)), Int((p.z / reach).rounded(.down))) }
        let points = vertices.map { (id: $0.id, position: SIMD3<Double>(pgVec3d: $0.position)) }
        let places = Dictionary(uniqueKeysWithValues: points.enumerated().map { ($1.id, $0) })
        var cells = [SIMD3<Int>: [Int]](minimumCapacity: points.count)
        for (i, point) in points.enumerated() { cells[cell(point.position), default: []].append(i) }
        /// The point closest to a place. There can be several in one place, as along a seam, and those keep their order.
        func nearest(_ place: SIMD3<Double>) -> [Int] {
            let center = cell(place)
            var near = [(index: Int, distance: Double)](), best = reach
            for x in -1...1 { for y in -1...1 { for z in -1...1 {
                for j in cells[center &+ SIMD3(x, y, z)] ?? [] {
                    let d = simd_distance(points[j].position, place)
                    guard d <= best + 1e-9 else { continue }
                    best = min(best, d)
                    near.append((j, d))
                }
            } } }
            return near.filter { $0.distance <= best + 1e-9 }.map(\.index).sorted()
        }
        var touched = Set<Int>(), missing = 0
        for id in deltas.keys {
            guard let i = places[id] else { continue }
            let p = points[i].position, target = SIMD3(-p.x, p.y, p.z), center = cell(target)
            if nearest(target).isEmpty { missing += 1; continue }
            for x in -1...1 { for y in -1...1 { for z in -1...1 { touched.formUnion(cells[center &+ SIMD3(x, y, z)] ?? []) } } }
        }
        // Each point asks its own partner, so every point of a seam gets a move and the seam stays closed.
        var result = [UInt64: SIMD3<Double>]()
        for i in touched {
            let p = points[i].position, partners = nearest(SIMD3(-p.x, p.y, p.z))
            guard !partners.isEmpty else { continue }
            let place = nearest(p).firstIndex(of: i) ?? 0
            guard let delta = deltas[points[partners[min(place, partners.count - 1)]].id] else { continue }
            result[points[i].id] = SIMD3(-delta.x, delta.y, delta.z)
        }
        return (result, missing)
    }

    /// For each point the one with the same role in `other`, or nil when the two shapes are built differently.
    func matchingVertices(in other: MeshHandle) -> [UInt64: UInt64]? {
        let a = vertices, b = other.vertices
        guard a.count == b.count, faceCount == other.faceCount, cornerCount == other.cornerCount else { return nil }
        let match = Dictionary(uniqueKeysWithValues: zip(a.lazy.map(\.id), b.lazy.map(\.id)))
        return zip(corners, other.corners).allSatisfy { match[$0.vertexID] == $1.vertexID } ? match : nil
    }
}

extension MeshObjectData {
    /// Gives a copy keys of its own, so that moving one object's face leaves the other alone. Returns old and new identities.
    @discardableResult
    public mutating func renewShapeKeys() -> [ShapeKeyID: ShapeKeyID] {
        guard !shapeKeys.isEmpty else { return [:] }
        let ids = Dictionary(uniqueKeysWithValues: shapeKeys.map { ($0.id, ShapeKeyID()) })
        shapeKeys = shapeKeys.map {
            ShapeKey(id: ids[$0.id]!, name: $0.name, weight: $0.weight, vertexDeltas: $0.vertexDeltas, range: $0.range,
                     isMuted: $0.isMuted, isSolo: $0.isSolo, basis: $0.basis.flatMap { ids[$0] })
        }
        faceControls = faceControls.map { old in
            FaceControl(name: old.name, position: old.position, links: old.links.compactMap { link in
                ids[link.shapeKeyID].map { FaceControl.Link($0, link.direction, amount: link.amount) }
            }, value: old.value)
        }
        blinking = blinking.map { Blinking(keys: $0.keys.compactMap { ids[$0] }) }
        return ids
    }
}

extension SkeletonResource {
    /// A copied mesh follows the same bones, so its new keys need the same pose correctives.
    mutating func copyCorrectives(_ ids: [ShapeKeyID: ShapeKeyID]) {
        guard !ids.isEmpty, let known = rigAuthoring?.correctives else { return }
        rigAuthoring?.correctives += known.compactMap { old in
            ids[old.shapeKeyID].map {
                RigCorrective(shapeKeyID: $0, jointID: old.jointID, rotation: old.rotation, falloffDegrees: old.falloffDegrees, amplitude: old.amplitude)
            }
        }
    }
}

public extension MeshObjectData {
    func validateFaceControls() throws {
        func fail(_ text: String) -> PolyCoreError { .invalidOperation(text) }
        guard faceControls.count <= 256, Set(faceControls.map(\.id)).count == faceControls.count else { throw fail("An object can have 256 face sliders, each with its own identity.") }
        let keys = Set(shapeKeys.map(\.id))
        for control in faceControls {
            guard !control.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, control.name.utf8.count <= 256 else { throw fail("Give the face slider a name.") }
            guard control.position.isFinite, control.value.x.isFinite, control.value.y.isFinite, control.limited(control.value) == control.value else {
                throw fail("The face slider ‘\(control.name)’ is outside its range.")
            }
            guard control.links.count <= 64, control.links.allSatisfy({ keys.contains($0.shapeKeyID) && ShapeKey.limits.contains($0.amount) }),
                  Set(control.links.map { "\($0.shapeKeyID.uuidString)\($0.direction)" }).count == control.links.count else {
                throw fail("The face slider ‘\(control.name)’ needs shape keys of this object, each once per direction.")
            }
        }
    }
}

public extension MeshObjectData {
    /// Sliders for keys that have none yet, set out beside the mesh. A left and a right key share one pad.
    func suggestedFaceControls(for keys: [ShapeKeyID], mesh: MeshHandle) -> [FaceControl] {
        let taken = Set(faceControls.flatMap { $0.links.map(\.shapeKeyID) })
        var waiting = keys.compactMap(shapeKeys.key).filter { !taken.contains($0.id) }
        let bounds = mesh.bounds, size = max(bounds.isValid ? bounds.diagonal : 1, 1e-6), step = size * 0.13
        let corner = bounds.isValid ? SIMD3(bounds.max.x + size * 0.12, bounds.max.y - step * 0.5, bounds.max.z) : .zero
        var used = Set(faceControls.map(\.name)), place = faceControls.count, result = [FaceControl]()
        while !waiting.isEmpty {
            let key = waiting.removeFirst()
            var links = [FaceControl.Link(key.id, .up, amount: key.range.upperBound)], name = key.name
            if key.range.lowerBound < 0 { links.append(.init(key.id, .down, amount: key.range.lowerBound)) }
            // Left and right halves of one shape share a pad: up moves both, sideways only the half on that side.
            if let other = SkeletonResource.oppositeSideName(key.name), let i = waiting.firstIndex(where: { $0.name == other }) {
                let partner = waiting.remove(at: i)
                func side(_ key: ShapeKey) -> Double { mesh.vertices.reduce(0) { $0 + $1.position.x * simd_length(key.vertexDeltas[$1.id] ?? .zero) } }
                let (left, right) = side(key) <= side(partner) ? (key, partner) : (partner, key)
                links = [.init(left.id, .up, amount: left.range.upperBound), .init(right.id, .up, amount: right.range.upperBound),
                         .init(left.id, .left, amount: left.range.upperBound), .init(right.id, .right, amount: right.range.upperBound)]
                let words = key.name.split(separator: " "), others = partner.name.split(separator: " ")
                let shared = words.count == others.count ? zip(words, others).filter { $0 == $1 }.map(\.0).joined(separator: " ") : ""
                name = shared.isEmpty ? "\(key.name) and \(partner.name)" : shared
            }
            let title = name
            var n = 2
            while used.contains(name) { name = "\(title) \(n)"; n += 1 }
            used.insert(name)
            result.append(FaceControl(name: name, position: corner + SIMD3(Double(place / 6) * step * 1.4, -Double(place % 6) * step, 0), links: links))
            place += 1
        }
        return result
    }
}
