import Foundation
import simd

public extension CurveSource {
    /// Only the path, for text that follows this curve: no profile and no handle types.
    var baselineCopy: CurveSource {
        var copy = self
        copy.profile = nil
        for i in copy.points.indices {
            copy.points[i].incomingKind = nil
            copy.points[i].outgoingKind = nil
        }
        return copy
    }

    var usesCurveTools: Bool {
        profile != nil || points.contains { $0.incomingKind != nil || $0.outgoingKind != nil }
    }
}

public extension GeometrySource {
    /// Whether an older version would lose something. Lofts and text hold curves of their own.
    var usesCurveTools: Bool {
        switch self {
        case .curve(let curve): curve.usesCurveTools
        case .text(let text): text.baselineLink != nil || text.baseline?.usesCurveTools == true
        case .loft(let loft): loft.sections.contains(where: \.usesCurveTools)
        default: false
        }
    }

    /// The curve this source follows with a copy.
    var curveLink: MeshID? {
        switch self {
        case .curve(let curve): curve.profile?.link
        case .text(let text): text.baselineLink
        default: nil
        }
    }

    /// Memory for undo, without writing the source out.
    internal var estimatedBytes: Int {
        func bytes(_ curve: CurveSource) -> Int { (curve.points.count + (curve.profile?.points.count ?? 0)) * MemoryLayout<CurvePoint>.stride + 256 }
        switch self {
        case .curve(let curve): return bytes(curve)
        case .text(let text): return text.text.utf8.count + 256 + (text.baseline.map(bytes) ?? 0)
        case .loft(let loft): return loft.sections.reduce(64) { $0 + bytes($1) }
        default: return (try? encoded().count) ?? 0
        }
    }

    internal func pointingLink(to id: MeshID?) -> GeometrySource {
        switch self {
        case .curve(var curve):
            curve.profile?.link = id
            return .curve(curve)
        case .text(var text):
            text.baselineLink = id
            return .text(text)
        default: return self
        }
    }

    /// The same source with a new copy of the curve it follows.
    internal func following(_ curve: CurveSource) throws -> GeometrySource {
        switch self {
        case .curve(var user):
            guard let old = user.profile else { return self }
            user.profile = try CurveProfile(copying: curve, link: old.link, scale: old.scale)
            return .curve(user)
        case .text(var user):
            user.baseline = curve.baselineCopy
            return .text(user)
        default: return self
        }
    }
}

public extension DocumentSnapshot {
    /// The profile of a curve object, following another curve object.
    func linkedProfile(from objectID: ObjectID, tubeRadius: Double) throws -> CurveProfile {
        guard let curve = curveSource(for: objectID), let id = objects[objectID]?.kind.meshData?.meshID else {
            throw PolyCoreError.invalidOperation("Choose a curve object for the profile.")
        }
        return try CurveProfile(copying: curve, link: id, tubeRadius: tubeRadius)
    }

    /// Splits a curve object. The second part becomes a new object with the same place, materials and modifiers.
    /// A closed curve only opens, and no object is made.
    func splitCurve(_ objectID: ObjectID, at index: Int) throws -> (command: DocumentCommand, created: ObjectID?) {
        guard let object = objects[objectID], case .mesh(var data) = object.kind, let curve = curveSource(for: objectID) else {
            throw PolyCoreError.invalidOperation("Select a curve object to split.")
        }
        let (first, second) = try curve.split(at: index)
        let revise = DocumentCommand.reviseGeometry(objectID: objectID, source: .curve(first))
        guard let second else { return (.batch(commands: [revise], label: "Split Curve"), nil) }
        data.meshID = MeshID()
        let names = Set(objects.values.map(\.name))
        let name = (1...).lazy.map { "\(object.name) Part \($0 + 1)" }.first { !names.contains($0) }!
        // Wear belongs to one object only, and its original materials return through the slots below.
        for slot in object.surfaceWear?.slots ?? [] where data.materialSlots.indices.contains(slot.index) { data.materialSlots[slot.index] = slot.original }
        let copy = SceneObject(name: name, collectionID: object.collectionID, parentID: object.parentID, childOrder: objectOrder.count,
                               transform: object.transform, viewportVisible: object.viewportVisible, renderVisible: object.renderVisible,
                               kind: .mesh(data), constraints: object.constraints)
        return (.batch(commands: [revise, .addGeometry(object: copy, source: .curve(second))], label: "Split Curve"), copy.id)
    }

    /// Joins an end of another curve object to an end of this one, and removes the other object.
    func joinCurves(_ objectID: ObjectID, end: Bool, to otherID: ObjectID, otherEnd: Bool) throws -> DocumentCommand {
        guard let curve = curveSource(for: objectID), let other = curveSource(for: otherID) else {
            throw PolyCoreError.invalidOperation("Join needs two curve objects.")
        }
        if objectID == otherID {
            guard end != otherEnd else { throw PolyCoreError.invalidOperation("Choose two different ends.") }
            let closed = try curve.applying(.close(true), to: .init()).0
            return .reviseGeometry(objectID: objectID, source: .curve(closed))
        }
        guard objects[objectID]?.kind.meshData?.meshID != objects[otherID]?.kind.meshData?.meshID else {
            throw PolyCoreError.invalidOperation("These objects share one curve. Make one of them unique before joining.")
        }
        let matrix = worldMatrix(objectID: objectID).inverse * worldMatrix(objectID: otherID)
        let joined = try curve.joined(end: end, to: other.transformed(by: matrix), otherEnd: otherEnd)
        return .batch(commands: [.reviseGeometry(objectID: objectID, source: .curve(joined)),
                                 .deleteObjects(objectIDs: [otherID], keepChildren: true)], label: "Join Curves")
    }
}

extension DocumentSnapshot {
    /// Copies of curves inside profiles and text follow their curve within the same command.
    /// A user that cannot follow keeps its last shape and is named. A copy whose curve is gone lets go of it.
    /// A link copies only a path, so one pass is enough and nothing can loop.
    mutating func reconcileCurveLinks(from before: DocumentSnapshot) -> [DiagnosticItem] {
        let users = geometrySources.compactMap { id, source in source.curveLink.map { (id, $0) } }
        guard !users.isEmpty else { return [] }
        let used = referencedMeshes()
        var notes: [DiagnosticItem] = []
        for (id, link) in users.sorted(by: { $0.0 < $1.0 }) {
            guard let source = geometrySources[id] else { continue }
            guard used.contains(link), case .curve(let curve) = geometrySources[link] else {
                // An object that is itself unused keeps its data as it was.
                if used.contains(id) { geometrySources[id] = source.pointingLink(to: nil) }
                continue
            }
            // A copy that failed before is tried again when either side changes, not with every command.
            guard before.geometrySources[link] != geometrySources[link] || before.geometrySources[id] != source else { continue }
            let hosts = objectsUsingMesh(id)
            do {
                let next = try source.following(curve)
                guard next != source else { continue }
                for host in hosts {
                    guard !effectiveLocked(objectID: host) else { throw PolyCoreError.invalidOperation("The object is locked.") }
                    guard let data = objects[host]?.kind.meshData, data.shapeKeys.isEmpty, data.skinBinding == nil else {
                        throw PolyCoreError.invalidOperation("The object has shape keys or a skin.")
                    }
                }
                let mesh = try next.generateMesh(id: id)
                guard mesh.validateForModifierApplication().isValid else { throw PolyCoreError.invalidOperation("The new shape is not valid.") }
                meshes[id] = mesh
                geometrySources[id] = next
            } catch {
                let name = hosts.first.flatMap { objects[$0]?.name } ?? meshNames[id] ?? "An object"
                notes.append(DiagnosticItem(code: "CURVE_LINK_KEPT", severity: .warning,
                    message: "‘\(name)’ kept its last shape. \(error.localizedDescription)", targetEntity: hosts.first?.uuidString ?? id.uuidString,
                    suggestedAction: "Change the curve it follows, or edit ‘\(name)’ and choose another curve."))
            }
        }
        return notes
    }

    /// Copies made together follow each other, not the originals.
    mutating func retargetCurveLinks(_ copies: [MeshID: MeshID]) {
        for id in copies.values {
            if let link = geometrySources[id]?.curveLink, let copy = copies[link] { geometrySources[id] = geometrySources[id]?.pointingLink(to: copy) }
        }
    }
}
