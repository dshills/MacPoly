import Foundation
import PolyCore
import PolyEvaluation
import simd

/// GLB and USD write references, never transformed copies. OBJ explicitly
/// flattens a bounded number of vertices only after loss approval.
enum PlacementExport {
    enum Format: String { case glb = "GLB", usd = "USD", obj = "OBJ", fbx = "FBX" }

    struct Tint: Hashable {
        let material: MaterialID?
        let color: SIMD4<Float>
    }

    static func slots(_ mesh: EvaluatedRenderMesh) -> [Int] {
        let slots = mesh.displayMesh.submeshes.filter { $0.indexCount > 0 }.map { Int($0.materialSlot) }
        return slots.isEmpty ? [0] : slots
    }

    static func material(_ instance: RenderInstance, slot: Int) -> MaterialID? {
        instance.materialSlots.indices.contains(slot) ? instance.materialSlots[slot] : nil
    }

    static let skinProfileMessage = "Skin subsurface scattering stays in MacPoly. The file omits the skin profile’s radii, mask setting and detail."

    /// Check the materials on exported faces before plain colors can be joined into one sheet.
    static func skinProfileLoss(_ snapshot: DocumentSnapshot, packet: RenderPacket, ids: Set<ObjectID>) -> ExchangeLossItem? {
        guard snapshot.materials.values.contains(where: { $0.skinProfile != nil }) else { return nil }
        var used = Set<MaterialID>()
        func collect(_ host: RenderInstance) {
            guard ids.contains(host.objectID), let mesh = packet.meshes[host.contentKey] else { return }
            for slot in slots(mesh) {
                if let id = material(host, slot: slot), snapshot.materials[id]?.skinProfile != nil { used.insert(id) }
            }
        }
        for host in packet.instances { collect(host) }
        for batch in packet.instanceBatches where !batch.placements.isEmpty { collect(batch.prototype) }
        guard !used.isEmpty else { return nil }
        return .init(code: .materials, message: skinProfileMessage, affectedEntities: used.compactMap { snapshot.materials[$0]?.name }.sorted())
    }

    // Editable geometry is conveyed through its generated mesh. Restrict the
    // examples to exported render payloads, excluding transform-only parents.
    private static func tessellationNotes(_ snapshot: DocumentSnapshot, packet: RenderPacket,
                                          ids: Set<ObjectID>) -> [String] {
        guard !snapshot.geometrySources.isEmpty else { return [] }
        var rendered = Set(packet.instances.map(\.objectID))
        rendered.formUnion(packet.instanceBatches.map { $0.prototype.objectID })
        var groups: [String:[String]] = [:]
        for id in snapshot.objectOrder where ids.contains(id) && rendered.contains(id) {
            guard let object = snapshot.objects[id], let data = object.kind.meshData,
                  let source = snapshot.geometrySources[data.meshID] else { continue }
            let kind: String
            switch source {
            case .curve: kind = "Curve"
            case .loft: kind = "Loft"
            case .metaballs: kind = "Metaball"
            case .text: kind = "Text"
            case .volume: kind = "Volume"
            case .surface: kind = "Smooth surface"
            case .splats: kind = "Gaussian splat proxy"
            }
            groups[kind, default: []].append(object.name)
        }
        return groups.keys.sorted().map { kind in
            let names = groups[kind, default: []]
            let examples = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? ", …" : "")
            return "\(kind) geometry is tessellated for export (\(names.count) object\(names.count == 1 ? "" : "s") including \(examples)). Keep the native package to edit the source controls."
        }
    }

    static func preflight(_ format: Format, snapshot: DocumentSnapshot, packet: RenderPacket,
                          ids: Set<ObjectID>, frame: Int?, notes: inout [String]) -> [DiagnosticItem] {
        notes.append(contentsOf: tessellationNotes(snapshot, packet: packet, ids: ids))
        func issue(_ id: ObjectID, _ reason: String, _ action: String) -> [DiagnosticItem] {
            let name = snapshot.objects[id]?.name ?? id.uuidString
            return [DiagnosticItem(code: format.rawValue + "_PLACEMENT_UNSUPPORTED", severity: .error,
                message: "\(format.rawValue) placement export blocked on '\(name)'. \(reason)",
                targetEntity: id.uuidString, suggestedAction: action)]
        }
        let reduce = "Reduce the scatter count or use Realize Instances to select a smaller subset."
        for id in ids.sorted() {
            guard let data = snapshot.objects[id]?.kind.meshData, let graph = data.geometryGraph,
                  graph.formatVersion >= 2 else { continue }
            if frame == nil && graph.unfolded().allNodes.contains(where: { !$0.muted && $0.fields?.usesSimulation == true }) {
                return issue(id, "Time-varying fields cannot be represented as object motion.",
                             "Choose a current pose frame to freeze the simulation.")
            }
            if packet.realizedSources[id]?.contains(where: { $0.color != .one }) == true {
                return issue(id, "Realized per-face colors need explicit material assignments.",
                             "Export the unflattened graph to GLB or USD, or assign materials before realization.")
            }
        }
        var count = 0, variants = 0, vertices = 0, triangles = 0
        var prototypes = Set<String>()
        var seenIDs: [ObjectID: Set<UInt64>] = [:]
        for batch in packet.instanceBatches where ids.contains(batch.prototype.objectID) && !batch.placements.isEmpty {
            let host = batch.prototype
            let n = batch.placements.count
            guard n <= 100_000 - count else {
                return issue(host.objectID, "This exchange profile allows at most 100,000 placement nodes.", reduce)
            }
            guard let mesh = packet.meshes[host.contentKey], mesh.displayMesh.indexCount > 0, !mesh.meshHandle.isReadOnlyPreview else {
                return issue(host.objectID, "Missing or invalid prototype.", "Repair the prototype geometry.")
            }
            // Particles only leave from the deformed mesh. They do not deform themselves.
            if let object = snapshot.objects[host.objectID], object.particles?.isEnabled != true, let data = object.kind.meshData,
               data.skinBinding != nil || !data.shapeKeys.isEmpty {
                return issue(host.objectID, "A skin or morph cannot be transferred to independent prototypes.",
                             "Bake the deformed emitter before scattering.")
            }
            count += n
            prototypes.insert(host.contentKey)
            if format == .obj {
                guard mesh.displayMesh.vertexCount <= (500_000 - vertices) / n,
                      mesh.triangleCount <= (500_000 - triangles) / n else {
                    return issue(host.objectID, "Flattening would exceed 500,000 placement vertices or triangles.", reduce)
                }
                vertices += mesh.displayMesh.vertexCount * n
                triangles += mesh.triangleCount * n
                continue
            }
            let materialSlots = slots(mesh)
            let materials = Set(materialSlots.map { material(host, slot: $0) })
            if materials.compactMap({ $0 }).contains(where: { snapshot.materials[$0] == nil }) {
                return issue(host.objectID, "The prototype has an unresolved material.",
                             "Reassign or remove the missing material before exporting.")
            }
            if format == .usd && materials.count > 1 {
                return issue(host.objectID, "USDA prototype references require a single surface binding.",
                             "Split the prototype by material, or use GLB.")
            }
            var colors = Set<SIMD4<Float>>()
            for placement in batch.placements {
                let tint = placement.color
                guard seenIDs[host.objectID, default: []].insert(placement.stableID).inserted else {
                    return issue(host.objectID, "Ambiguous stable placement ID.", "Use distinct emitter nodes for duplicate inputs.")
                }
                guard tint.min() >= 0 && tint.max() <= 1 else {
                    return issue(host.objectID, "A color channel is outside the 0–1 range.", "Normalize the tint field.")
                }
                if format == .glb || format == .fbx {
                    let m = placement.localMatrix
                    let x = simd_normalize(m.columns.0), y = simd_normalize(m.columns.1), z = simd_normalize(m.columns.2)
                    guard abs(simd_dot(x,y)) < 1e-5, abs(simd_dot(x,z)) < 1e-5, abs(simd_dot(y,z)) < 1e-5 else {
                        return issue(host.objectID, "\(format == .fbx ? "FBX" : "glTF") node matrices cannot contain shear.", "Apply the nested scale or use USD.")
                    }
                }
                if colors.insert(tint).inserted {
                    guard materialSlots.count <= 4096 - variants else {
                        return issue(host.objectID, "More than 4,096 material variants would be needed.",
                                     "Quantize the tint field or reduce the number of materials.")
                    }
                    variants += materialSlots.count
                }
            }
        }
        if count > 0 {
            if format == .obj {
                notes.append("Static OBJ bake of \(count) placements into \(vertices) vertices and \(triangles) triangles.")
            } else {
                notes.append("Preserved \(count) placements with shared geometry for \(prototypes.count) prototypes.")
            }
        }
        return []
    }
}
