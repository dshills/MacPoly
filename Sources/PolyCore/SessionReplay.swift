import Foundation

/// A review is tied to a particular history owner and serial, including selection
/// changes, undo/redo and preview lifecycle. No free-form command is accepted.
public struct SessionReplayReview: Sendable {
    public let reportID: UUID
    public let explanation: String
    fileprivate let token: HistoryRequest
    fileprivate let operation: DocumentCommand
}

extension TransactionHistory {
    public func reviewReplay(_ id: UUID) throws -> SessionReplayReview {
        guard !hasActivePreview else { throw PolyCoreError.invalidPreviewState("Apply or cancel the active preview first.") }
        guard !committedSnapshot.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        guard let record = reports?.entry(id), let recipe = record.recipe else {
            throw PolyCoreError.invalidOperation("That report is unavailable or does not support replay.")
        }
        let (operation, explanation) = try recipe.propose(in:committedSnapshot)
        return SessionReplayReview(reportID:id,explanation:explanation,token:request,operation:operation)
    }

    /// Call synchronously on the document owner immediately before executeCommand.
    public func commandForReplay(_ review: SessionReplayReview) throws -> DocumentCommand {
        guard accepts(review.token), let report = reports?.entry(review.reportID), report.recipe != nil,
              !hasActivePreview, !committedSnapshot.isReadOnly else {
            throw PolyCoreError.invalidOperation("The document, selection or report changed. Review the operation again.")
        }
        return .batch(commands:[
            .requireRevision(documentID:review.token.documentID,revision:review.token.revision),
            review.operation
        ], label:"Replay \(report.title)")
    }
}

/// A closed set of small value payloads. Never retain a source command, arbitrary
/// string, snapshot, mesh, URL, automation request, or history delta.
enum SessionReplay: Sendable {
    struct Target: Sendable {
        var id: ObjectID
        var parent: ObjectID?
        var collection: CollectionID
        var mesh: MeshID?
        init(_ object: SceneObject) {
            id = object.id
            parent = object.parentID
            collection = object.collectionID
            mesh = object.kind.meshData?.meshID
        }

        func resolve(_ scene: DocumentSnapshot) throws -> SceneObject {
            guard let object = scene.objects[id], object.parentID == parent,
                  object.collectionID == collection, object.kind.meshData?.meshID == mesh else {
                throw PolyCoreError.invalidOperation("A recorded object is missing or its hierarchy or mesh has changed.")
            }
            guard !scene.effectiveLocked(objectID:id) else { throw PolyCoreError.objectLocked(id) }
            return object
        }
    }

    struct Motion: Sendable {
        let target: Target
        let from: Transform
        let to: Transform
        var translationOnly: Bool { from.rotation == to.rotation && from.scale == to.scale }
    }

    case primitive(PrimitiveKind,Transform,CollectionID,MaterialID?)
    case transforms([Motion])
    case visibility([Target],render:Bool,value:Bool)
    case material(Target,slot:Int,old:MaterialID?,new:MaterialID?)
    case unit(LengthUnit,LengthUnit)

    init?(_ command: DocumentCommand, outcome: TransactionOutcome) {
        let before = outcome.inversePatch.previousSnapshot, after = outcome.snapshot
        func motions(_ ids: [ObjectID]) -> [Motion] {
            ids.sorted().compactMap { id in
                guard let a = before.objects[id], let b = after.objects[id], a.transform != b.transform else { return nil }
                return Motion(target:Target(a),from:a.transform,to:b.transform)
            }
        }
        switch command {
        case .addPrimitive(_, let kind, _, _, let material, let id, _):
            guard let value = after.objects[id] else { return nil }
            self = .primitive(kind,value.transform,value.collectionID,material)
        case .setTransform(let id,_):
            let values = motions([id])
            guard !values.isEmpty else { return nil }
            self = .transforms(values)
        case .transformObjects(let transforms,_):
            guard transforms.count <= 16 else { return nil }
            let values = motions(Array(transforms.keys))
            guard !values.isEmpty else { return nil }
            self = .transforms(values)
        case .setVisibility(let ids,let flag), .setRenderIncluded(let ids,let flag):
            guard ids.count <= 16 else { return nil }
            let render: Bool
            if case .setRenderIncluded = command { render = true } else { render = false }
            let changed = Set(ids).sorted().compactMap { id -> Target? in
                guard let obj = before.objects[id],
                      (render ? obj.renderVisible : obj.viewportVisible) != flag else { return nil }
                return Target(obj)
            }
            guard !changed.isEmpty else { return nil }
            self = .visibility(changed,render:render,value:flag)
        case .assignMaterial(let id, let slot, let material):
            guard let obj = before.objects[id], let data = obj.kind.meshData,
                  data.materialSlots.indices.contains(slot), data.materialSlots[slot] != material else { return nil }
            self = .material(Target(obj),slot:slot,old:data.materialSlots[slot],new:material)
        case .setDisplayUnit(let unit):
            guard before.displayUnit != unit else { return nil }
            self = .unit(before.displayUnit,unit)
        default: return nil
        }
    }

    var parameters: String {
        switch self {
        case .primitive(let kind,let pose,let collection,let material):
            return "\(kind.dimensions) · \(pose.numericSummary)\nCollection \(collection.uuidString) · material \(material?.uuidString ?? "none")"
        case .transforms(let changes):
            return changes.map { item in
                "\(item.target.id.uuidString) · \(item.to.numericSummary)"
            }.joined(separator:"\n")
        case .visibility(let targets,let render,let flag):
            return "\(render ? "Render" : "Viewport") visibility \(flag ? "on" : "off")\n" + targets.map(\.id.uuidString).joined(separator:"\n")
        case .material(let target,let slot,_,let new):
            return "Object \(target.id.uuidString) · slot \(slot+1) · material \(new?.uuidString ?? "none")"
        case .unit(let a,let b):
            return "Display units \(a.symbol) → \(b.symbol)"
        }
    }

    func propose(in snapshot: DocumentSnapshot) throws -> (DocumentCommand,String) {
        let changed = PolyCoreError.invalidOperation("The recorded values no longer match. Undo the original edit or restore its starting values.")
        switch self {
        case .primitive(let kind,let pose,let collection,let material):
            guard snapshot.collections[collection] != nil, !snapshot.collectionChainLocked(collection) else {
                throw PolyCoreError.invalidOperation("The recorded collection is unavailable or locked.")
            }
            if let material, snapshot.materials[material] == nil { throw PolyCoreError.materialNotFound(material) }
            let command = DocumentCommand.addPrimitive(kind:kind,transform:pose,collectionID:collection,materialID:material)
            return (command,"Create a new \(kind.defaultName) with a new ID and automatic name at the recorded position. It may overlap the original.\n"+parameters)
        case .transforms(let motions):
            var values = [ObjectID:Transform]()
            var details = [String]()
            for motion in motions {
                let obj = try motion.target.resolve(snapshot)
                var next = motion.to
                if motion.translationOnly && obj.transform == motion.to {
                    let delta = motion.to.translation-motion.from.translation
                    next.translation += delta
                    guard next.translation.isFinite else { throw PolyCoreError.invalidOperation("The repeated move would overflow.") }
                    details.append("Repeat local move \(delta.triplet) on \(obj.id.uuidString).")
                } else {
                    guard obj.transform == motion.from else { throw changed }
                    details.append("Reapply the recorded local transform to \(obj.id.uuidString).")
                }
                details.append(next.numericSummary)
                values[obj.id] = next
            }
            return (.transformObjects(transforms:values),details.joined(separator:"\n"))
        case .visibility(let targets,let render,let value):
            for target in targets {
                let obj = try target.resolve(snapshot)
                guard (render ? obj.renderVisible : obj.viewportVisible) != value else { throw changed }
            }
            let ids = targets.map(\.id)
            let operation = render ? DocumentCommand.setRenderIncluded(objectIDs:ids,renderVisible:value) :
                DocumentCommand.setVisibility(objectIDs:ids,viewportVisible:value)
            return (operation,parameters)
        case .material(let target,let slot,let old,let new):
            let obj = try target.resolve(snapshot)
            guard let data = obj.kind.meshData, data.materialSlots.indices.contains(slot),
                  data.materialSlots[slot] == old else { throw changed }
            if let new, snapshot.materials[new] == nil { throw PolyCoreError.materialNotFound(new) }
            return (.assignMaterial(objectID:target.id,slotIndex:slot,materialID:new),parameters)
        case .unit(let old,let new):
            guard snapshot.displayUnit == old else { throw changed }
            return (.setDisplayUnit(new),parameters)
        }
    }
}

private extension SIMD3 where Scalar == Double {
    var triplet: String { "(\(x), \(y), \(z))" }
}

private extension Transform {
    var numericSummary: String {
        "Position \(translation.triplet) m · rotation XYZW (\(rotation.x), \(rotation.y), \(rotation.z), \(rotation.w)) · scale \(scale.triplet)"
    }
}

private extension PrimitiveKind {
    var dimensions: String {
        switch self {
        case .cube(let size): return "Size \(size.triplet) m"
        case .plane(let w,let d,let x,let z): return "\(w) × \(d) m · \(x) × \(z) segments"
        case .uvSphere(let r,let n,let k): return "Radius \(r) m · \(n) segments · \(k) rings"
        case .cylinder(let r,let h,let n,let caps): return "Radius \(r) m · height \(h) m · \(n) segments · caps \(caps)"
        case .cone(let a,let b,let h,let n,let caps): return "Radii \(a), \(b) m · height \(h) m · \(n) segments · caps \(caps)"
        case .torus(let a,let b,let x,let y): return "Radii \(a), \(b) m · \(x) × \(y) segments"
        case .circle(let r,let n,let fan): return "Radius \(r) m · \(n) segments · \(fan ? "triangles" : "one face")"
        case .geoSphere(let r,let n): return "Radius \(r) m · \(n) divisions"
        }
    }
}
