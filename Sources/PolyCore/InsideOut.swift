import Foundation
import os
import PolyGeometry
import simd

/// A part of a mesh whose faces all look inward, closed or open only at small ends, like a blade without a face in its hilt. Lamps skip the back of a closed surface in final pictures, and games do not draw it at all.
public struct InsideOutPart: Sendable, Hashable {
    /// The faces to turn, with those of a cavity that was turned along with the part.
    public let faceIDs: [UInt64]
    public let volume: Double
    public let bounds: BoundingBox3d
}

/// What a mesh knows about itself. A mesh never changes, so one search is enough.
enum InsideOutSearch: Sendable { case notStarted, running, done([InsideOutPart]) }

extension MeshHandle {
    /// Up to this many faces the search takes a few milliseconds.
    static let quickInsideOutFaces = 50_000

    /// Parts that are inside out. Cloth, leaves and other open surfaces and the inner walls of hollow shapes do not count.
    public var insideOutParts: [InsideOutPart] {
        if case .done(let parts) = foundInsideOut.withLock({ $0 }) { return parts }
        var raw = PGInsideOutParts()
        defer { pg_inside_out_parts_free(&raw) }
        var parts: [InsideOutPart] = []
        if pg_mesh_inside_out_parts(rawRef, &raw) == PG_OK, let ids = raw.faces.ids {
            parts = UnsafeBufferPointer(start: raw.parts, count: raw.count).map { part in
                InsideOutPart(faceIDs: Array(UnsafeBufferPointer(start: ids + part.firstFace, count: part.faceCount)), volume: part.volume, bounds: BoundingBox3d(pgBounds: part.bounds))
            }
        }
        foundInsideOut.withLock { [parts] in $0 = .done(parts) }
        return parts
    }

    /// The same for a view that must not wait. Nil while a large mesh is still being looked at beside the drawing.
    public var insideOutPartsIfReady: [InsideOutPart]? {
        if faceCount <= Self.quickInsideOutFaces { return insideOutParts }
        let (parts, starts) = foundInsideOut.withLock { search -> ([InsideOutPart]?, Bool) in
            switch search {
            case .done(let parts): return (parts, false)
            case .running: return (nil, false)
            case .notStarted: search = .running; return (nil, true)
            }
        }
        if starts { Task.detached(priority: .utility) { _ = self.insideOutParts } }
        return parts
    }

    /// Every closed part looks outward and every cavity inward. Nil when nothing has to turn.
    public func rightSideOut() throws -> MeshHandle? {
        let faces = insideOutParts.flatMap(\.faceIDs)
        return faces.isEmpty ? nil : try flipNormals(faceIDs: faces).get().mesh
    }

    /// For a shape MacPoly has just made. A preview that can't be edited stays as it is.
    public func withPartsRightSideOut() throws -> MeshHandle {
        isReadOnlyPreview ? self : try rightSideOut() ?? self
    }
}

/// Looks for parts that are inside out in a scene, and turns them.
public struct InsideOutCheck: Sendable, Hashable {
    public static let code = "MESH_INSIDE_OUT"

    public let objectID: ObjectID
    public let name: String
    /// How many parts of the object are inside out, and whether that is all of it.
    public let count: Int, isWhole: Bool
    /// The material of the part, when only one part is inside out.
    public let material: String?

    public var message: String {
        let what = isWhole ? "‘\(name)’ is" : count > 1 ? "\(count) parts of ‘\(name)’ are" : material.map { "The part of ‘\(name)’ in ‘\($0)’ is" } ?? "A part of ‘\(name)’ is"
        return "\(what) inside out, so lamps can't light \(isWhole || count == 1 ? "it" : "them") in final pictures."
    }

    public var diagnostic: DiagnosticItem {
        DiagnosticItem(code: Self.code, severity: .warning, message: message, targetEntity: objectID.uuidString, suggestedAction: "Turn it right side out. The shape stays the same.")
    }

    /// - Parameter waits: Look at every mesh now, however large. Without it a large mesh is reported a moment later.
    public static func findings(for ids: [ObjectID], in snapshot: DocumentSnapshot, waits: Bool = true) -> [InsideOutCheck] {
        var surroundings: Surroundings?
        return ids.compactMap { id in
            guard let object = snapshot.objects[id], let data = object.kind.meshData, let mesh = snapshot.meshes[data.meshID] else { return nil }
            guard let all = waits ? mesh.insideOutParts : mesh.insideOutPartsIfReady, !all.isEmpty else { return nil }
            if surroundings == nil { surroundings = Surroundings(snapshot) }
            let world = snapshot.worldMatrix(objectID: id), parts = all.filter { !surroundings!.isRoom($0.bounds.transformed(by: world), id) }
            guard !parts.isEmpty else { return nil }
            var material: String?
            if parts.count == 1, let face = mesh.findFace(id: parts[0].faceIDs[0]) {
                let slot = Int(face.materialSlot)
                material = data.materialSlots.indices.contains(slot) ? data.materialSlots[slot].flatMap { snapshot.materials[$0]?.name } : nil
            }
            return InsideOutCheck(objectID: id, name: object.name, count: parts.count, isWhole: parts.reduce(0) { $0 + $1.faceIDs.count } == mesh.faceCount, material: material)
        }
    }

    /// Turns the parts of these objects and of their detail levels, as one undo step. Nil when nothing is inside out.
    public static func command(for ids: [ObjectID], in snapshot: DocumentSnapshot) throws -> DocumentCommand? {
        var commands: [DocumentCommand] = [], done = Set<MeshID>()
        for id in ids.flatMap({ [$0] + levels(of: $0, in: snapshot) }) {
            guard let meshID = snapshot.objects[id]?.kind.meshData?.meshID, done.insert(meshID).inserted, let turned = try snapshot.meshes[meshID]?.rightSideOut() else { continue }
            commands.append(.replaceMesh(meshID: meshID, newMesh: turned, label: Self.label))
        }
        return commands.isEmpty ? nil : commands.count == 1 ? commands[0] : .batch(commands: commands, label: label)
    }

    private static let label = "Turn Right Side Out"

    /// Simpler copies that stand in for an object. Those that are made from it turn along by themselves.
    public static func levels(of id: ObjectID, in snapshot: DocumentSnapshot) -> [ObjectID] {
        snapshot.objects[id]?.gameAsset?.levels.compactMap(\.source.objectID) ?? []
    }

    /// A room or a sky looks inward on purpose, around the camera or most of what is there.
    private struct Surroundings {
        var eyes: [SIMD3<Double>] = [], things: [(id: ObjectID, bounds: BoundingBox3d)] = []

        init(_ snapshot: DocumentSnapshot) {
            for id in snapshot.objectOrder {
                guard let object = snapshot.objects[id], object.viewportVisible || object.renderVisible else { continue }
                let world = snapshot.worldMatrix(objectID: id)
                if object.kind.cameraData != nil { eyes.append(SIMD3(world.columns.3.x, world.columns.3.y, world.columns.3.z)) }
                if let mesh = object.kind.meshData.flatMap({ snapshot.meshes[$0.meshID] }), mesh.faceCount > 0 { things.append((id, mesh.bounds.transformed(by: world))) }
            }
        }

        func isRoom(_ bounds: BoundingBox3d, _ id: ObjectID) -> Bool {
            func holds(_ low: SIMD3<Double>, _ high: SIMD3<Double>) -> Bool { all(bounds.min .<= low) && all(bounds.max .>= high) }
            if eyes.contains(where: { holds($0, $0) }) { return true }
            let inside = things.count { $0.id != id && holds($0.bounds.min, $0.bounds.max) }
            return inside >= 2 && inside * 2 > things.count - 1
        }
    }
}
