import CryptoKit
import Foundation
import PolyCore
import PolyGeometry
import os
import simd

/// Puts solved cloth, soft bodies and cached points in place of their base meshes, before shape keys, skinning and modifiers.
/// The evaluator calls it for every frame, so everything downstream sees the moved mesh.
final class MeshMotionPlayback: Sendable {
    struct Result {
        var snapshot: DocumentSnapshot
        /// In-memory cache addresses that stand for the digest of a moved mesh.
        var keys = [ObjectID: String]()
        var diagnostics = [DiagnosticItem]()
    }

    private struct Entry: Sendable {
        /// Kept alive, so that its address identifies the mesh.
        let source: MeshHandle
        let motion: String
        let fits: Bool
        /// Retain the undeformed split selection across frames, including zero weights.
        var subdivisionCage: MeshHandle?
        /// The last moved mesh. Camera and selection changes ask for the same frame again.
        var key: String?
        var mesh: MeshHandle?
        /// False when the points had to be put on a repaired copy, which needs its own digest.
        var isClone = false
    }

    private let entries = OSAllocatedUnfairLock(initialState: [ObjectID: Entry]())

    func clear() { entries.withLock { $0.removeAll() } }

    func playing(_ snapshot: DocumentSnapshot, clipID: ClipID?, tick: Int64, reference: Bool) -> Result {
        var result = Result(snapshot: snapshot)
        let solves = !snapshot.meshMotions.isEmpty && clipID != nil && snapshot.physics?.result?.clipID == clipID
        guard solves || !snapshot.meshCaches.isEmpty else { return result }
        for id in Set(solves ? Array(snapshot.meshMotions.keys) : []).union(snapshot.meshCaches.keys).sorted() {
            guard let played = snapshot.pointMotion(for: id, clipID: clipID), case let motion = played.motion, let object = snapshot.objects[id],
                  var data = object.kind.meshData, let source = snapshot.meshes[data.meshID] else { continue }
            let known = reference ? nil : entries.withLock { $0[id] }.flatMap {
                $0.source.rawRef == source.rawRef && $0.motion == motion.digest ? $0 : nil
            }
            var entry = known ?? Entry(source: source, motion: motion.digest, fits: motion.matches(source))
            // Sculpted levels replace the base mesh, so the motion has nothing to move.
            let isSculpted = snapshot.sculpts[data.meshID] != nil
            if entry.fits, !isSculpted {
                let place = played.cache?.place(at: TimeClock.ticksToSeconds(tick)) ?? Self.place(of: tick, in: motion)
                // Only a point cache replaces all deformation. Solved physics can still
                // have shape keys and skinning between playback and subdivision.
                let keepsFolds = played.cache != nil && data.geometryGraph == nil &&
                    ModifierStackEvaluator.keepsFoldsUntilSubdivision(data.modifiers, quality: .full)
                let key = Self.key(source: source, motion: motion, place: place, keepsFolds: keepsFolds)
                // Linked objects keep the authored mesh, so the moved one gets an address of its own.
                let address = Self.address(for: id)
                if entry.key != key || entry.mesh == nil {
                    if keepsFolds, source.hasQuadSplits, entry.subdivisionCage == nil {
                        // Select parents before moving the points. The transient ID keeps
                        // static edits with identical positions out of this stack's cache.
                        let rest = source.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
                        entry.subdivisionCage = source.deformedKeepingFolds(to: rest)?.clone(withNewID: address)
                    }
                    let cage = keepsFolds ? entry.subdivisionCage ?? source : source
                    let moved = SkinningEvaluator.moving(cage, to: motion.positions(at: place)) { points in
                        // Keep the ordinary transport of authored corner normals. If a quad
                        // folds, try a certified moving surface before triangulating the cage.
                        let ordinary = cage.moving(to: points)
                        if keepsFolds, case .failure = ordinary, let folded = cage.deformedKeepingFolds(to: points) {
                            return .success(folded)
                        }
                        return ordinary
                    }
                    (entry.key, entry.mesh, entry.isClone) = (key, moved.mesh, moved.positionClone)
                }
                result.snapshot.meshes[address] = entry.mesh
                result.snapshot.geometrySources[address] = snapshot.geometrySources[data.meshID]
                data.meshID = address
                if played.cache != nil {
                    // The points already hold what bones and shape keys did.
                    data.skinBinding = nil
                    data.shapeKeys = []
                }
                result.snapshot.objects[id]?.kind = .mesh(data)
                if entry.isClone { result.keys[id] = key }
            } else {
                if played.cache != nil {
                    result.diagnostics.append(.init(code: "MOTION_CACHE_MISMATCH", severity: .warning,
                        message: isSculpted ? "‘\(object.name)’ has sculpt levels, which hide its motion cache. It shows the mesh as sculpted."
                            : "‘\(object.name)’ no longer has the points of its motion cache, so the cache does not play.",
                        targetEntity: id.uuidString, suggestedAction: isSculpted ? "Apply the sculpt levels, then load the motion again."
                            : "Undo the change to the mesh, or load the motion again."))
                } else { result.diagnostics.append(.init(code: "PHYSICS_MESH_CHANGED", severity: .warning,
                    message: isSculpted ? "‘\(object.name)’ has sculpt levels, which hide its physics. It shows the mesh as sculpted."
                        : "‘\(object.name)’ was edited after physics ran, so it shows the mesh as modelled.",
                    targetEntity: id.uuidString, suggestedAction: isSculpted ? "Apply the sculpt levels, then simulate again."
                        : "Simulate again to move the edited mesh."))
                }
            }
            if !reference { entries.withLock { [entry] in $0[id] = entry } }
        }
        if !reference {
            let motions = snapshot.meshMotions, caches = snapshot.meshCaches
            entries.withLock { if $0.count > motions.count + caches.count { $0 = $0.filter { motions[$0.key] != nil || caches[$0.key] != nil } } }
        }
        return result
    }

    /// Fractional rates round to whole ticks. A whole frame must still show exactly that frame.
    static func place(of tick: Int64, in motion: MeshMotion) -> Double {
        let frame = Double(tick) * motion.fps / Double(TimeClock.ticksPerSecond), whole = frame.rounded()
        let place = abs(frame - whole) <= motion.fps / Double(TimeClock.ticksPerSecond) + abs(frame) * 1e-12 ? whole : frame
        // Every time before and after the run shows the same mesh and shares its buffers.
        return max(Double(motion.startFrame), min(Double(motion.startFrame + motion.frameCount - 1), place))
    }

    private static func key(source: MeshHandle, motion: MeshMotion, place: Double, keepsFolds: Bool) -> String {
        let text = (keepsFolds ? "motion/subdivide/" : "motion/") + source.contentHashHex + "/" + motion.digest + "/" + String(place.bitPattern)
        return EvaluatedRenderMesh.positionNamespace + Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString()
    }

    private static func address(for id: ObjectID) -> MeshID {
        MeshID(bytes16: Array(SHA256.hash(data: Data(("moved mesh " + id.uuidString).utf8)).prefix(16)))
    }
}
