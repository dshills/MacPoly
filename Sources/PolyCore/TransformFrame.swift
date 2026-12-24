import Foundation
import simd

// Where Move, Rotate and Scale happen: the directions they follow, the point they turn around, and what they do to objects.

public extension simd_double3x3 {
    /// The same directions at right angles and of length one. X stays, Y is turned as little as needed.
    var orthonormalAxes: simd_double3x3 {
        guard let x = columns.0.normalized(), let z = simd_cross(x, columns.1).normalized() else { return matrix_identity_double3x3 }
        let y = simd_cross(z, x)
        return simd_double3x3(columns: (x, y, simd_dot(z, columns.2) < 0 ? -z : z))
    }

    /// A frame whose Z points along `normal`, and whose Y follows `along` when that is given.
    static func frame(normal: SIMD3<Double>, along: SIMD3<Double>? = nil) -> simd_double3x3? {
        guard let z = normal.normalized() else { return nil }
        for hint in [along, SIMD3(0, 1, 0), SIMD3(0, 0, -1)].compactMap({ $0 }) {
            let y = hint - z * simd_dot(hint, z)
            if simd_length(y) > 1e-6 * simd_length(hint), let y = y.normalized() {
                return simd_double3x3(columns: (simd_cross(y, z), y, z))
            }
        }
        return nil
    }
}

public extension DocumentSnapshot {
    /// The directions that Move, Rotate and Scale follow, as columns.
    /// `view` holds the directions right, up and toward the viewer.
    func transformAxes(_ space: TransformSpace, selection: SelectionState, worldMatrices: [ObjectID: simd_double4x4] = [:],
                       view: simd_double3x3 = matrix_identity_double3x3, custom: simd_double3x3? = nil) -> simd_double3x3 {
        func world(_ id: ObjectID) -> simd_double4x4 { worldMatrices[id] ?? worldMatrix(objectID: id) }
        func object() -> simd_double3x3 {
            selection.activeObjectID.flatMap { objects[$0] == nil ? nil : world($0).upperLeft3x3.orthonormalAxes } ?? matrix_identity_double3x3
        }
        switch space {
        case .world: return matrix_identity_double3x3
        case .local: return object()
        case .custom: return custom ?? matrix_identity_double3x3
        case .view: return view.orthonormalAxes
        case .cursor:
            return (selection.cursorRotation.map { Transform(rotation: $0).matrix.upperLeft3x3 } ?? matrix_identity_double3x3).orthonormalAxes
        case .parent:
            guard let id = selection.activeObjectID, let parent = objects[id]?.parentID, objects[parent] != nil else { return matrix_identity_double3x3 }
            return world(parent).upperLeft3x3.orthonormalAxes
        case .normal:
            guard selection.mode == .edit else { return object() }
            return surfaceAxes(selection, world: world) ?? object()
        }
    }

    /// Z points out of the selected parts, and Y follows the active edge or the first edge of the active face.
    private func surfaceAxes(_ selection: SelectionState, world: (ObjectID) -> simd_double4x4) -> simd_double3x3? {
        var normal = SIMD3<Double>.zero, along: SIMD3<Double>?
        for id in selection.selectedObjectIDs {
            guard let key = objects[id]?.kind.meshData?.meshID, let mesh = meshes[key] else { continue }
            let picked = selection.components(for: id), ids = picked[selection.domain], matrix = world(id)
            guard !ids.isEmpty else { continue }
            let corners = mesh.corners
            for face in mesh.faces {
                let range = Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)
                let isUsed = switch selection.domain {
                case .face: ids.contains(face.id)
                case .edge: range.contains { ids.contains(corners[$0].edgeID) }
                case .vertex: range.contains { ids.contains(corners[$0].vertexID) }
                }
                if isUsed, let direction = matrix.transformNormal(mesh.faceNormal(faceID: face.id)).normalized() { normal += direction }
            }
            guard id == selection.activeObjectID, let active = picked.active ?? ids.min(), ids.contains(active) else { continue }
            switch selection.domain {
            case .edge:
                if let edge = mesh.findEdge(id: active), let a = mesh.findVertex(id: edge.v0), let b = mesh.findVertex(id: edge.v1) {
                    along = matrix.transformDirection(SIMD3<Double>(pgVec3d: b.position) - SIMD3<Double>(pgVec3d: a.position))
                }
            case .face: along = (try? mesh.orientation(faceID: active, world: matrix))?.columns.1
            case .vertex: break
            }
        }
        return .frame(normal: normal, along: along)
    }

    /// The point that Rotate and Scale turn around. Nil while nothing is selected.
    func transformPivot(_ mode: PivotMode, selection: SelectionState, worldMatrices: [ObjectID: simd_double4x4] = [:]) -> SIMD3<Double>? {
        func world(_ id: ObjectID) -> simd_double4x4 { worldMatrices[id] ?? worldMatrix(objectID: id) }
        let ids = selection.selectedObjectIDs.filter { objects[$0] != nil }
        if selection.mode != .edit {
            guard !ids.isEmpty else { return nil }
            if mode == .cursor3D { return selection.cursor3D }
            if mode == .activeElement, let active = selection.activeObjectID, objects[active] != nil { return world(active).transformPoint(.zero) }
            if mode == .bounds {
                var box = BoundingBox3d.empty
                for id in ids {
                    if let key = objects[id]?.kind.meshData?.meshID, let bounds = meshes[key]?.bounds, bounds.isValid {
                        box = box.union(bounds.transformed(by: world(id)))
                    } else {
                        let point = world(id).transformPoint(.zero)
                        box = box.union(BoundingBox3d(min: point, max: point, isValid: true))
                    }
                }
                if box.isValid { return (box.min + box.max) / 2 }
            }
            return ids.reduce(SIMD3<Double>.zero) { $0 + world($1).transformPoint(.zero) } / Double(ids.count)
        }
        var sum = SIMD3<Double>.zero, count = 0, low = SIMD3<Double>(repeating: .infinity), high = -low
        for id in ids {
            guard let key = objects[id]?.kind.meshData?.meshID, let mesh = meshes[key] else { continue }
            let parts = selection.components(for: id), picked = parts[selection.domain], matrix = world(id)
            guard !picked.isEmpty else { continue }
            if mode == .activeElement, id == selection.activeObjectID, let active = parts.active, picked.contains(active),
               let vertices = try? mesh.componentVertices(selection.domain, ids: [active]) {
                return mesh.componentCenter(vertices, world: matrix)
            }
            guard let vertices = try? mesh.componentVertices(selection.domain, ids: picked.sorted()) else { continue }
            if mode == .bounds {
                for vertex in vertices.compactMap({ mesh.findVertex(id: $0) }) {
                    let point = matrix.transformPoint(SIMD3<Double>(pgVec3d: vertex.position))
                    low = simd_min(low, point)
                    high = simd_max(high, point)
                }
            } else {
                sum += mesh.componentCenter(vertices, world: matrix) * Double(vertices.count)
            }
            count += vertices.count
        }
        guard count > 0 else { return nil }
        if mode == .cursor3D { return selection.cursor3D }
        return mode == .bounds ? (low + high) / 2 : sum / Double(count)
    }
}

public extension MeshEditTransform {
    /// The same move, turn or resize for whole objects. Objects inside another selected object follow it, so they are left out.
    /// `frames` holds what the transforms of objects on a bone are relative to, in place of their parents.
    func objectTransforms(_ ids: [ObjectID], in scene: DocumentSnapshot, frames: [ObjectID: simd_double4x4] = [:]) throws -> [ObjectID: Transform] {
        guard pivot.isFinite, basis.determinant.isFinite, abs(basis.determinant) > 1e-12 else {
            throw PolyCoreError.invalidOperation("Choose a finite transform.")
        }
        let request = try resolved(), chosen = Set(ids)
        var result: [ObjectID: Transform] = [:]
        for id in ids {
            guard let object = scene.objects[id] else { throw PolyCoreError.objectNotFound(id) }
            if chosen.contains(where: { $0 != id && scene.isAncestor($0, of: id) }) { continue }
            // What a chosen character holds goes with its hand.
            if frames[id] != nil, let holder = object.constraints.last(where: { $0.enabled && $0.kind.attachment != nil })?.kind.attachment?.bone.characterID,
               chosen.contains(where: { $0 == holder || scene.isAncestor($0, of: holder) }) { continue }
            let parent = frames[id] ?? object.parentID.map { scene.worldMatrix(objectID: $0) } ?? matrix_identity_double4x4
            let inverse = parent.inverse
            guard inverse.isFinite else { throw TransformError.singularParentMatrix }
            var next = object.transform
            let origin = parent.transformPoint(next.translation), center = individualOrigins ? origin : pivot
            switch request.motion {
            case .move(let delta):
                guard delta.isFinite else { throw PolyCoreError.invalidOperation("The distance must be finite.") }
                next.translation += inverse.transformDirection(delta)
            case .rotate(let degrees, let axis):
                guard degrees.isFinite, let axis = axis.normalized() else { throw PolyCoreError.invalidOperation("Rotation needs a valid axis and angle.") }
                // A mirrored parent turns the other way around.
                let own = inverse.transformDirection(axis) * (parent.upperLeft3x3.determinant < 0 ? -1 : 1)
                guard let own = own.normalized() else { throw TransformError.singularParentMatrix }
                next.rotation = (Quatd(axis: own, angleDegrees: degrees) * next.rotation).normalized() ?? next.rotation
                next.translation = inverse.transformPoint(center + Quatd(axis: axis, angleDegrees: degrees).rotate(origin - center))
            case .scale(let factors):
                guard factors.isFinite else { throw PolyCoreError.invalidOperation("Scale must be finite.") }
                let change = basis * simd_double3x3(diagonal: factors) * basis.inverse
                for (i, side) in [SIMD3<Double>(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)].enumerated() {
                    guard let side = parent.transformDirection(next.rotation.rotate(side)).normalized() else { continue }
                    // Objects cannot be skewed, so each side takes the share of the change that lies along it.
                    let factor = simd_dot(side, change * side)
                    next.scale[i] *= abs(factor) < 1e-4 ? (factor < 0 ? -1e-4 : 1e-4) : factor
                }
                next.translation = inverse.transformPoint(center + change * (origin - center))
            }
            result[id] = next
        }
        return result
    }
}
