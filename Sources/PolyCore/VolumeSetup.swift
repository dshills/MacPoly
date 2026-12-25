import Foundation
import simd

// What smoke, fire and fog do when they are added, resized or made finer. The inspector, the canvas and the MCP tools share it.

extension SceneVolume.Kind {
    public var title: String { rawValue.capitalized }
}

/// How finely smoke is worked out.
public enum VolumeDetail: String, CaseIterable, Sendable {
    case draft, normal, fine, finest

    public var title: String { rawValue.capitalized }

    public func cells(for size: SIMD3<Double>) -> Int {
        let most = Self.largestCells(for: size)
        return switch self {
        case .draft: min(32, most)
        case .normal: min(64, most)
        case .fine: min(128, most)
        case .finest: most
        }
    }

    /// The most cells the longest side may have before the whole box has too many.
    public static func largestCells(for size: SIMD3<Double>) -> Int {
        let probe = GasSettings()
        func fits(_ cells: Int) -> Bool {
            var settings = probe
            settings.cells = cells
            let d = settings.dimensions(for: size)
            return Int(d.x) * Int(d.y) * Int(d.z) <= SceneVolume.maximumCells
        }
        return stride(from: SceneVolume.maximumSide, to: 8, by: -1).first(where: fits) ?? 8
    }
}

extension SceneVolume {
    /// Nil when the cells were typed in.
    public var detail: VolumeDetail? {
        guard let cells = simulation?.cells else { return nil }
        return VolumeDetail.allCases.first { $0.cells(for: size) == cells }
    }

    /// The same volume in another box. A box that would get too many cells gets fewer.
    public func resized(to new: SIMD3<Double>) -> SceneVolume {
        var next = self
        for axis in 0..<3 { next.size[axis] = min(max(new[axis], Self.sizeRange.lowerBound), Self.sizeRange.upperBound) }
        next.limitCells()
        return next
    }

    public mutating func limitCells() {
        if let cells = simulation?.cells { simulation?.cells = min(cells, VolumeDetail.largestCells(for: size)) }
    }
}

extension GasSettings.Side {
    public var title: String { rawValue.capitalized }
    public var axis: Int {
        switch self {
        case .left, .right: 0
        case .bottom, .top: 1
        case .back, .front: 2
        }
    }
    public var sign: Double {
        switch self {
        case .left, .bottom, .back: -1
        case .right, .top, .front: 1
        }
    }
}

public enum VolumeResize {
    /// Something else decides where the object or what hangs on it is, so the middle has to stay.
    public static func keepsMiddle(_ id: ObjectID, in snapshot: DocumentSnapshot) -> Bool {
        guard let object = snapshot.objects[id] else { return true }
        return !object.constraints.isEmpty || snapshot.hasTransformAnimationTracks(for: id) || snapshot.objects.values.contains {
            $0.parentID == id && (snapshot.effectiveLocked(objectID: $0.id) || snapshot.hasTransformAnimationTracks(for: $0.id))
        }
    }

    /// Where the object goes so that some sides of its box stay in place. What hangs on the box keeps its place in the world.
    /// Both sides of an axis move when neither or both are named.
    public static func transforms(_ id: ObjectID, to size: SIMD3<Double>, keeping sides: Set<GasSettings.Side>, in snapshot: DocumentSnapshot) -> [ObjectID: Transform] {
        guard let object = snapshot.objects[id], let volume = object.volume else { return [:] }
        var shift = SIMD3<Double>.zero
        for side in sides { shift[side.axis] -= side.sign * (size[side.axis] - volume.size[side.axis]) / 2 }
        guard shift != .zero else { return [:] }
        var moved = [id: object.transform]
        moved[id]!.translation += object.transform.rotation.rotate(object.transform.scale * shift)
        for child in snapshot.objects.values where child.parentID == id {
            moved[child.id] = child.transform
            moved[child.id]!.translation -= shift
        }
        return moved
    }

    /// Gives one axis a new length. `side` moves and the one across from it stays, or both move when `side` is nil.
    public static func command(_ id: ObjectID, axis: Int, to length: Double, moving side: GasSettings.Side?, in snapshot: DocumentSnapshot) -> DocumentCommand? {
        guard let volume = snapshot.objects[id]?.volume else { return nil }
        var size = volume.size
        size[axis] = length
        let next = volume.resized(to: size)
        guard next != volume else { return nil }
        let label = "Resize \(volume.kind.title)"
        var commands = [DocumentCommand.setVolume(objectID: id, next)]
        if let side, !keepsMiddle(id, in: snapshot) {
            let across = Set(GasSettings.Side.allCases.filter { $0.axis == side.axis && $0 != side })
            let moved = transforms(id, to: next.size, keeping: across, in: snapshot)
            if !moved.isEmpty { commands.append(.transformObjects(transforms: moved, label: label)) }
        }
        return .batch(commands: commands, label: label)
    }

    /// Gives the gas a quarter more room where it can leave the box. Smoke stands on its floor, so a closed floor stays.
    /// Nil when nothing can grow: every side is closed, or the box is as large as it may be.
    public static func larger(_ id: ObjectID, in snapshot: DocumentSnapshot) -> DocumentCommand? {
        guard let volume = snapshot.objects[id]?.volume, let open = volume.simulation?.openSides, !open.isEmpty else { return nil }
        var size = volume.size
        for axis in Set(open.map(\.axis)) { size[axis] *= 1.25 }
        let next = volume.resized(to: size)
        guard next.size != volume.size else { return nil }
        let label = "Make Box Larger"
        var commands = [DocumentCommand.setVolume(objectID: id, next)]
        if !keepsMiddle(id, in: snapshot) {
            // The side across from the only open one stays.
            let still = Set(GasSettings.Side.allCases.filter { side in !open.contains(side) && open.contains { $0.axis == side.axis } })
            let moved = transforms(id, to: next.size, keeping: still, in: snapshot)
            if !moved.isEmpty { commands.append(.transformObjects(transforms: moved, label: label)) }
        }
        return .batch(commands: commands, label: label)
    }
}

/// A new volume that looks right with one bake: it has something to rise from, and room to rise.
public struct VolumeAddition: Sendable {
    /// A small shape that gives off the smoke when nothing else does.
    public struct Source: Sendable {
        public let object: SceneObject
        public let mesh: MeshHandle
    }

    public let object: SceneObject
    public let source: Source?
    /// What the artist should read next.
    public private(set) var message: String
    private var timing: VolumeTiming?

    public var id: ObjectID { object.id }

    /// Larger things, and the ground, would fill the whole box with smoke.
    public static func canEmit(_ bounds: BoundingBox3d) -> Bool {
        guard bounds.isValid else { return false }
        let e = bounds.extents
        return simd_reduce_max(e) <= 20 && !isGround(bounds)
    }
    private static func isGround(_ bounds: BoundingBox3d) -> Bool {
        let e = bounds.extents
        return max(e.x, e.z) > 4 && e.y < 0.02 * max(e.x, e.z)
    }

    /// `bounds` holds every visible mesh of the scene. The bake and the timeline fit each other.
    public init(_ kind: SceneVolume.Kind, selected: [ObjectID], bounds: [ObjectID: BoundingBox3d], in snapshot: DocumentSnapshot, name: (String) -> String) {
        self.init(placing: kind, selected: selected, bounds: bounds, in: snapshot, name: name)
        timing = object.volume.map { snapshot.timing(of: $0) }
        if let more = timing?.message { message += " " + more }
    }

    private init(placing kind: SceneVolume.Kind, selected: [ObjectID], bounds: [ObjectID: BoundingBox3d], in snapshot: DocumentSnapshot, name: (String) -> String) {
        let id = ObjectID(), title = kind.title, collection = snapshot.rootCollectionID
        func object(_ volume: SceneVolume, at place: SIMD3<Double>) -> SceneObject {
            SceneObject(id: id, name: name(title), collectionID: collection, transform: Transform(translation: place), kind: .empty, volume: volume)
        }
        let most = SceneVolume.sizeRange.upperBound

        if kind == .fog {
            let all = bounds.values.filter(\.isValid).reduce(BoundingBox3d.empty) { $0.union($1) }
            let e = all.extents
            let size = simd_min(SIMD3(max(10, e.x * 1.3), max(3, e.y * 1.3), max(10, e.z * 1.3)), SIMD3(repeating: most))
            var volume = SceneVolume(kind: .fog, size: size)
            // A wide box should not hide the far side of the scene.
            volume.look.density = min(volume.look.density, 1.5 / simd_reduce_max(size))
            let floor = all.isValid ? all.min.y : 0
            self.object = object(volume, at: [all.center.x, floor + size.y / 2, all.center.z])
            self.source = nil
            message = "Fog fills the scene. Drag the dots on its sides to change where it hangs."
            return
        }

        let emitters = selected.filter { id in snapshot.objects[id]?.kind.meshData != nil && bounds[id].map(Self.canEmit) == true }
            .prefix(SceneVolume.maximumSources)
        let around = emitters.compactMap { bounds[$0] }.reduce(BoundingBox3d.empty) { $0.union($1) }
        if !emitters.isEmpty, simd_reduce_max(around.extents) <= 20 {
            let e = around.extents, wide = max(e.x, e.z, 0.4), side = max(0.4 * wide, 0.3), below = 0.05 * max(e.y, wide)
            let size = SIMD3(e.x + 2 * side, e.y + below + max(1.8 * wide, 0.8 * e.y), e.z + 2 * side)
            var volume = SceneVolume(kind: kind, size: size)
            volume.simulation?.emitters = emitters.map { GasEmitter(objectID: $0, for: kind) }
            self.object = object(volume.resized(to: size), at: [around.center.x, around.min.y - below + size.y / 2, around.center.z])
            self.source = nil
            let what = emitters.count == 1 ? "‘\(snapshot.objects[emitters[0]]?.name ?? "")’" : "the \(emitters.count) selected shapes"
            message = "\(title) rises from \(what). Choose Bake on the right to see it."
            return
        }

        // A small source of its own, on the ground beside whatever stands in the middle.
        var volume = SceneVolume(kind: kind)
        let size = volume.size, radius = 0.25
        var place = SIMD3<Double>(0, size.y / 2, 0)
        let solids = bounds.values.filter { $0.isValid && !Self.isGround($0) && simd_reduce_max($0.extents) <= 20 }
        for _ in 0..<32 {
            guard let hit = solids.first(where: { b in
                (0..<3).allSatisfy { b.min[$0] < place[$0] + size[$0] / 2 && b.max[$0] > place[$0] - size[$0] / 2 }
            }) else { break }
            place.x = hit.max.x + size.x / 2 + 0.2
        }
        let mesh = MeshHandle.uvSphere(radius: radius, segments: 24, rings: 12)
        let source = SceneObject(name: name("\(title) Source"), collectionID: collection, parentID: id,
                                 transform: Transform(translation: [0, -size.y / 2 + 0.15, 0], scale: [1, 0.4, 1]), renderVisible: false,
                                 kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [nil])))
        volume.simulation?.emitters = [GasEmitter(objectID: source.id, for: kind)]
        self.object = object(volume, at: place)
        self.source = Source(object: source, mesh: mesh)
        message = "\(title) rises from a small source that pictures do not show. Choose Bake on the right to see it."
    }

    /// The commands that add it, with these settings in place of its own.
    public func commands(with volume: SceneVolume) -> [DocumentCommand] {
        var added = object
        added.volume = volume
        guard let source else { return [.addObject(object: added, mesh: nil)] }
        // The object has to exist before the list can name it.
        added.volume?.simulation?.emitters = []
        return [.addObject(object: added, mesh: nil), .addObject(object: source.object, mesh: source.mesh), .setVolume(objectID: id, volume)]
    }

    /// The volume as `command` adds it.
    public var fittedVolume: SceneVolume? { timing?.volume ?? object.volume }

    /// Makes the timeline and the bake as long as a new volume usually is, in one undo step. Nil when nothing was cut short.
    public var fullLength: (command: DocumentCommand, message: String)? {
        guard let whole = timing?.whole else { return nil }
        return (.batch(commands: [whole.timeline, .setVolume(objectID: id, whole.volume)], label: "Use Full Length"),
                "The timeline and the \(whole.volume.kind.title.lowercased()) now both run to frame \(whole.lastFrame).")
    }

    /// One undo step that also selects it.
    public var command: DocumentCommand {
        guard let volume = fittedVolume else { return .batch(commands: [], label: "") }
        return .batch(commands: commands(with: volume) + (timing?.commands ?? []) + [.selectObjects(ids: [id])], label: "Add \(volume.kind.title)")
    }
}
