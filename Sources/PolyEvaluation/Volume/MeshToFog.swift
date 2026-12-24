import Foundation
import PolyCore
import PolyGeometry
import simd

/// Turns meshes into fog of the same shape.
public struct MeshToFog: Sendable, Hashable {
    public static let softnessRange = 0.0...1.0, detailRange = 16...160

    /// 0 keeps a crisp outline. 1 leaves only a soft cloud.
    public var softness: Double
    /// Cells along the longest side.
    public var detail: Int
    /// Hides the meshes, which would stand in their own fog.
    public var hidesSource: Bool

    public init(softness: Double = 0.3, detail: Int = 96, hidesSource: Bool = true) {
        self.softness = softness
        self.detail = detail
        self.hidesSource = hidesSource
    }

    public struct Result: Sendable {
        /// One undo step that adds the fog and selects it.
        public let command: DocumentCommand
        public let objectID: ObjectID
        public let volume: SceneVolume
        public let bake: VolumeBake
    }

    var problem: String? {
        guard Self.softnessRange.contains(softness) else { return "Choose a softness from 0 to 1." }
        guard Self.detailRange.contains(detail) else { return "Choose a detail from \(Self.detailRange.lowerBound) to \(Self.detailRange.upperBound)." }
        return nil
    }
}

extension DocumentSnapshot {
    /// Why these objects cannot become fog, or nil when they can.
    public func refusesMeshToFog(_ ids: [ObjectID]) -> String? {
        guard !ids.isEmpty, ids.allSatisfy({ objects[$0]?.kind.meshData != nil }) else { return "Select one or more meshes first." }
        if let hidden = ids.first(where: { !effectiveViewportVisible(objectID: $0) }) { return "‘\(objects[hidden]!.name)’ is hidden. Show it first." }
        return nil
    }

    /// Fog in the shape that these meshes have in an evaluated scene, with their pose and modifiers.
    public func meshToFog(_ ids: [ObjectID], in packet: RenderPacket, _ settings: MeshToFog = .init(), objectID: ObjectID = ObjectID()) throws -> MeshToFog.Result {
        if let reason = refusesMeshToFog(ids) ?? settings.problem { throw PolyCoreError.invalidOperation(reason) }
        var points = [SIMD3<Double>](), indices = [Int32]()
        for id in ids {
            let part = try VolumeShapes.triangles(of: id, in: packet, name: objects[id]!.name), base = Int32(points.count)
            points += part.points
            indices += part.indices.map { $0 + base }
        }
        let bounds = points.reduce(BoundingBox3d.empty) { $0.union(BoundingBox3d(min: $1, max: $1)) }
        let longest = simd_reduce_max(bounds.extents)
        guard longest.isFinite, longest >= SceneVolume.sizeRange.lowerBound / 2 else { throw PolyCoreError.invalidOperation("This shape is too small. Fog needs a shape of at least 5 centimetres.") }

        // The blur is a share of the shape, so that another detail looks alike. The box leaves room for it.
        let blur = settings.softness * settings.softness * 0.08 * longest
        var cell = longest / Double(settings.detail), counts = SIMD3<Double>.zero
        while true {
            let margin = 2.5 * blur + 2.5 * cell
            // A thin sheet gets a box that is thick enough.
            let sides = simd_max(bounds.extents + 2 * margin, SIMD3(repeating: SceneVolume.sizeRange.lowerBound * 1.01))
            counts = simd_max((sides / cell).rounded(.up), SIMD3(repeating: 4))
            if simd_reduce_max(counts) <= Double(SceneVolume.maximumSide), counts.x * counts.y * counts.z <= Double(SceneVolume.maximumCells) { break }
            cell *= 1.05
        }
        let size = counts * cell
        guard simd_reduce_max(size) <= SceneVolume.sizeRange.upperBound else { throw PolyCoreError.invalidOperation("This shape is too large. Fog fills a box of up to 100 metres.") }
        let corner = bounds.center - size / 2, d = SIMD3<Int32>(Int32(counts.x), Int32(counts.y), Int32(counts.z))
        let local = points.map { (($0 - corner) / cell).pgVec3d }
        var values = [Float](repeating: 0, count: Int(d.x) * Int(d.y) * Int(d.z))
        // Two passes at least, so that the cells themselves never show.
        let passes = UInt32(min(512, 2 + (2 * (blur / cell) * (blur / cell)).rounded()))
        let status = pg_volume_fill(local, local.count, indices, indices.count / 3, d.x, d.y, d.z, passes, &values)
        guard status == PG_OK else { throw PolyCoreError.invalidOperation("This shape could not become fog.") }
        let filled = values.reduce(0.0) { $0 + Double($1) }
        guard filled > 0 else { throw PolyCoreError.invalidOperation("This shape is empty.") }

        var writer = try VolumeBake.Writer(dimensions: d, fps: 24, startFrame: 0, frameCount: 1, inputs: String(repeating: "0", count: 64))
        let cells = values.map { UInt32(Float16($0).bitPattern).littleEndian }
        try cells.withUnsafeBytes { try writer.append($0) }
        let bake = try writer.finish()

        // Thick enough to read as the shape, and thin enough to see that it is fog. Slow patches keep it alive.
        let thickness = cbrt(filled * cell * cell * cell)
        var volume = SceneVolume(kind: .fog, size: size, fog: FogShape(edge: 0, noise: 0.45, noiseSize: longest / 7, drift: [0, longest / 40, 0], isShaped: true))
        volume.look.density = min(1_000, 6 / thickness)
        // A shape is mostly seen with the light in front of it, so it throws light back. That makes it bright mist instead of a murky shade.
        volume.look.anisotropy = -0.3
        volume.look.color = [1, 1, 1]

        let base = ids.count == 1 ? objects[ids[0]]!.name + " Fog" : "Fog Shape", names = Set(objects.values.map(\.name))
        let name = names.contains(base) ? (2...).lazy.map { "\(base) \($0)" }.first { !names.contains($0) }! : base
        let object = SceneObject(id: objectID, name: name, collectionID: objects[ids[0]]!.collectionID, transform: Transform(translation: bounds.center), kind: .empty, volume: volume)
        var commands: [DocumentCommand] = [.addObject(object: object), .setVolumeBake(objectID: objectID, bake)]
        if settings.hidesSource { commands += [.setVisibility(objectIDs: ids, viewportVisible: false), .setRenderIncluded(objectIDs: ids, renderVisible: false)] }
        commands.append(.selectObjects(ids: [objectID]))
        return .init(command: .batch(commands: commands, label: "Mesh to Fog"), objectID: objectID, volume: volume, bake: bake)
    }
}
