import CryptoKit
import Foundation
import simd

private func invalidCAD(_ text: String) -> PolyCoreError { .invalidOperation("MacCad Live Link: " + text) }

/// A snapshot in assembled CAD world coordinates. Never contains a path or
/// grants access to the source file when a MacPoly project is reopened.
public struct CADLink: Codable, Equatable, Sendable {
    public let version: Int
    public let linkID, revision: UUID
    public var acceptedRevision: UUID? = nil
    public var acceptedSHA256: String? = nil
    public let units, up: String
    public let parts: [Part]
    public let frames: [Frame]

    public struct Frame: Codable, Equatable, Sendable {
        public let time: Double
        public let poses: [Pose]
    }
    public struct Pose: Codable, Equatable, Sendable {
        public let id: UUID
        public let matrix: [Double]
    }
    public struct Sculpt: Codable, Equatable, Sendable {
        public let axis, weights: [Double]
        public let limitMM: Double
    }
    public struct Finish: Codable, Equatable, Sendable {
        public var color: [Double]
        public var metallic, roughness, opacity: Double
        public init(color: [Double], metallic: Double, roughness: Double, opacity: Double) {
            self.color = color
            self.metallic = metallic
            self.roughness = roughness
            self.opacity = opacity
        }

        func validate() throws {
            guard color.count == 3, (color + [metallic,roughness,opacity]).allSatisfy({ (0...1).contains($0) }) else {
                throw invalidCAD("Supply three sRGB channels and finish values from 0 to 1.")
            }
        }

        func apply(to material: inout MaterialResource) {
            let rgb = color.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            material.baseColorFactor = [rgb[0],rgb[1],rgb[2],opacity]
            material.metallicFactor = metallic
            material.roughnessFactor = roughness
            material.alphaMode = opacity < 1 ? .blend : .opaque
        }
    }

    public struct Part: Codable, Equatable, Sendable {
        public let id: UUID
        public let name: String
        public let positions: [Double]
        public let indices: [Int]
        public let editable: Bool
        public let finish: Finish
        public let sculpt: Sculpt?
        public var objectID: ObjectID { ObjectID(id) }
        var meshID: MeshID { MeshID(id) }
        var materialID: MaterialID { MaterialID(id) }

        func check(_ amount: Double) throws {
            guard editable, let sculpt, amount.isFinite, abs(amount) <= sculpt.limitMM else {
                throw invalidCAD("This part is protected or the offset exceeds the selected region’s limit.")
            }
        }

        func coordinates(_ amount: Double) throws -> [Double] {
            var xyz = positions
            if amount != 0 {
                try check(amount)
                guard let sculpt else { throw invalidCAD("Missing control region.") }
                for (i,weight) in sculpt.weights.enumerated() where weight > 0 {
                    for k in 0..<3 { xyz[i*3+k] += amount * weight * sculpt.axis[k] }
                }
            }
            return xyz
        }

        func mesh(_ amount: Double) throws -> MeshHandle {
            let xyz = try coordinates(amount)
            var vertices = [SIMD3<Double>]()
            vertices.reserveCapacity(xyz.count / 3)
            for i in stride(from: 0, to: xyz.count, by: 3) {
                vertices.append([xyz[i]/1000, xyz[i+2]/1000, -xyz[i+1]/1000])
            }
            let mesh = try MeshHandle.buildFromRaw(id: meshID, positions: vertices,
                faceCornerCounts: Array(repeating: 3, count: indices.count / 3),
                faceVertexIndices: indices.map { UInt32($0) }).get().mesh
            guard mesh.vertexCount == vertices.count, mesh.faceCount == indices.count / 3 else {
                throw invalidCAD("Geometry changed during import of \(name).")
            }
            return mesh
        }
    }

    public static func read(from url: URL) throws -> CADLink {
        let limit = 512 * 1024 * 1024
        guard url.isFileURL, url.pathExtension.lowercased() == "cadlink",
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw invalidCAD("Choose a local .cadlink file.")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        guard size > 0, size <= limit else { throw invalidCAD("Expected a nonempty snapshot up to 512 MiB.") }
        try file.seek(toOffset: 0)
        guard let bytes = try file.read(upToCount: Int(size) + 1), bytes.count == size else {
            throw invalidCAD("Expected a nonempty snapshot up to 512 MiB.")
        }
        let link = try JSONDecoder().decode(Self.self, from: bytes)
        try link.validate()
        return link
    }

    func validate() throws {
        guard version == 1, units == "mm", up == "Z", !parts.isEmpty, parts.count <= 4096,
              Set(parts.map(\.id)).count == parts.count else {
            throw invalidCAD("Expected version 1, mm, Z up and 1–4096 unique parts.")
        }
        if acceptedRevision != nil || acceptedSHA256 != nil {
            guard acceptedRevision != nil, let digest = acceptedSHA256, digest.utf8.count == 64,
                  digest.allSatisfy({ "0123456789abcdef".contains($0) }) else {
                throw invalidCAD("Incomplete or malformed review receipt.")
            }
        }
        var vertices = 0, triangles = 0
        for part in parts {
            let n = part.positions.count / 3
            vertices += n
            triangles += part.indices.count / 3
            guard vertices <= 3_000_000, triangles <= min(5_000_000, MeshBudget.triangles),
                  n >= 3, part.positions.count.isMultiple(of: 3),
                  part.positions.allSatisfy(\.isFinite), !part.indices.isEmpty, part.indices.count.isMultiple(of: 3),
                  part.indices.allSatisfy({ (0..<n).contains($0) }),
                  !part.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, part.name.utf8.count <= 1024 else {
                throw invalidCAD("Invalid part name, mesh, index or geometry budget.")
            }
            try part.finish.validate()
            if let mask = part.sculpt {
                guard part.editable, mask.limitMM.isFinite, mask.limitMM > 0, mask.weights.count == n,
                      mask.weights.allSatisfy({ (0...1).contains($0) }), mask.weights.contains(where: { $0 > 0 }),
                      mask.axis.count == 3, abs(mask.axis.reduce(0) { $0 + $1 * $1 } - 1) < 1e-6 else {
                    throw invalidCAD("Invalid sculpt region on \(part.name).")
                }
            }
        }
    }

    // Project storage may reorder tracks and rebuild generated UUIDs.
    // Compare authored targets, timing and values rather than those IDs.
    fileprivate func validateMotion(in scene: DocumentSnapshot) throws {
        let actual = scene.clips[clipID]
        let expected = try makeClip()
        let error = invalidCAD("Motion does not match the linked revision.")
        guard actual?.fps == expected?.fps, actual?.startFrame == expected?.startFrame,
              actual?.endFrame == expected?.endFrame, actual?.tracks.count == expected?.tracks.count,
              actual?.terminalKeyFrame == nil, actual?.action == nil else { throw error }
        guard let actual, let expected else { return }
        let tracks = Dictionary(grouping: actual.tracks, by: \.target)
        for source in expected.tracks {
            guard let track = tracks[source.target]?.first, track.keyframes.count == source.keyframes.count,
                  track.extrapolation == source.extrapolation else { throw error }
            for (a,b) in zip(track.keyframes,source.keyframes) {
                guard a.tick == b.tick, a.interpolation == b.interpolation else { throw error }
                switch (a.value,b.value) {
                case let (.vec3(x), .vec3(y)) where simd_distance(x,y) < 1e-9: break
                case let (.quat(x), .quat(y)) where min(simd_length(x.xyzw-y.xyzw),simd_length(x.xyzw+y.xyzw)) < 1e-9: break
                default: throw error
                }
            }
        }
    }

    var clipID: ClipID { ClipID(linkID) }
    func makeClip() throws -> AnimationClip? {
        try Self.motion(frames, objects: Dictionary(uniqueKeysWithValues: parts.map { ($0.id, $0.objectID) }), clipID: clipID)
    }
}

/// The original snapshot and absolute displacements travel together through
/// undo, save and recovery. Only the editor keeps the user's file URL.
public struct CADBinding: Codable, Sendable, Equatable {
    public let link: CADLink
    fileprivate var amounts: [String:Double]
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
    public func validate() throws {
        try link.validate()
        for (key, amount) in amounts {
            guard let part = link.parts.first(where: { $0.id.uuidString == key }) else { throw invalidCAD("Unknown sculpt target.") }
            try part.check(amount)
        }
    }
    fileprivate func offset(_ id: UUID) -> Double { amounts[id.uuidString] ?? 0 }
}

private struct CADReturn: Encodable {
    struct Edit: Encodable {
        let id: UUID
        let finish: CADLink.Finish?
        let positions: [Double]?
    }
    let version = 1
    let linkID, revision: UUID
    let edits: [Edit]
}

public extension DocumentSnapshot {
    var cadLink: CADLink? { cadBinding?.link }

    private func cadPart(_ id: UUID) throws -> CADLink.Part {
        guard let part = cadLink?.parts.first(where: { $0.id == id }) else { throw invalidCAD("Unknown linked part.") }
        return part
    }

    func cadFinish(id: UUID) throws -> CADLink.Finish {
        try currentFinish(cadPart(id))
    }

    private func currentFinish(_ part: CADLink.Part) throws -> CADLink.Finish {
        guard let material = materials[part.materialID] else { throw invalidCAD("Missing linked material.") }
        let c = material.baseColorFactor
        let rgb = [c.x, c.y, c.z].enumerated().map { i, linear in
            let v = linear <= 0.0031308 ? linear * 12.92 : 1.055 * pow(linear, 1/2.4) - 0.055
            // Native material round trips must not manufacture a finish override.
            return abs(v - part.finish.color[i]) < 1e-7 ? part.finish.color[i] : v
        }
        func stable(_ value: Double, _ baseline: Double) -> Double {
            abs(value - baseline) <= 1e-7 ? baseline : value
        }
        let finish = CADLink.Finish(color: rgb,
            metallic: stable(material.metallicFactor, part.finish.metallic),
            roughness: stable(material.roughnessFactor, part.finish.roughness),
            opacity: stable(c.w, part.finish.opacity))
        try finish.validate()
        return finish
    }

    func cadFinishCommand(id: UUID, finish: CADLink.Finish) throws -> DocumentCommand {
        let part = try cadPart(id)
        try finish.validate()
        guard var material = materials[part.materialID] else { throw invalidCAD("Missing linked material.") }
        finish.apply(to: &material)
        return .updateMaterial(material: material)
    }

    func cadSculptAmount(id: UUID) throws -> Double {
        let part = try cadPart(id)
        let amount = cadBinding?.offset(id) ?? 0
        try part.check(amount)
        return amount
    }

    func cadSculptCommand(id: UUID, amountMM: Double) throws -> DocumentCommand {
        let part = try cadPart(id)
        try part.check(amountMM)
        var next = self
        next.meshes[part.meshID] = try part.mesh(amountMM)
        next.cadBinding?.amounts[id.uuidString] = amountMM == 0 ? nil : amountMM
        return .applyLibrary(LibraryTransition(before: self, after: next, label: "Sculpt MacCad Region"))
    }

    func cadLinkCommand(_ link: CADLink) throws -> DocumentCommand {
        try link.validate()
        if let old = cadLink {
            guard old.linkID == link.linkID else { throw invalidCAD("Choose a snapshot of the same assembly.") }
            guard old.revision != link.revision else { throw invalidCAD("This revision is already loaded.") }
        } else if clips[link.clipID] != nil { throw invalidCAD("Motion identifier already used.") }
        let motion = try link.makeClip()
        var next = self
        let prior = Dictionary(uniqueKeysWithValues: (cadLink?.parts ?? []).map { ($0.id, $0) })
        // Accepted geometry may have been retessellated. Only a byte-exact
        // receipt for the current edits permits dropping those overrides.
        let accepted = link.acceptedRevision != nil && link.acceptedRevision == cadLink?.revision
        if accepted {
            let changed = try prior.values.contains { part in
                try currentFinish(part) != part.finish || cadBinding?.offset(part.id) != 0
            }
            if changed {
                let digest = SHA256.hash(data: try cadReturnData()).map { String(format: "%02x", $0) }.joined()
                guard link.acceptedSHA256 == digest else {
                    throw invalidCAD("Local edits differ from the review accepted by MacCad. Save your changes before reconciling the two revisions.")
                }
            }
        }
        let incoming = Set(link.parts.map(\.id))
        for part in prior.values where !incoming.contains(part.id) {
            guard try accepted || (currentFinish(part) == part.finish && cadBinding?.offset(part.id) == 0) else {
                throw invalidCAD("Return or reset local changes to \(part.name) before accepting its removal.")
            }
            next.collections[rootCollectionID]?.objectIDs.removeAll { $0 == part.objectID }
            next.objects[part.objectID] = nil
            next.meshes[part.meshID] = nil
            next.meshNames[part.meshID] = nil
            next.materials[part.materialID] = nil
        }
        next.objectOrder.removeAll { prior[$0.rawValue] != nil && !incoming.contains($0.rawValue) }
        let offsets = accepted ? [:] : (cadBinding?.amounts ?? [:])
        for part in link.parts {
            let old = prior[part.id]
            let amount = offsets[part.id.uuidString] ?? 0
            if amount != 0 {
                guard old?.indices == part.indices, old?.positions.count == part.positions.count else {
                    throw invalidCAD("The sculpt topology changed on \(part.name). Return or reset the local sculpt first.")
                }
                try part.check(amount)
            }
            if old == nil {
                guard next.objects[part.objectID] == nil, next.meshes[part.meshID] == nil,
                      next.materials[part.materialID] == nil else { throw invalidCAD("Part identifier already used.") }
                let index = next.collections[rootCollectionID]?.objectIDs.count ?? 0
                next.objects[part.objectID] = SceneObject(id: part.objectID, name: part.name,
                    collectionID: rootCollectionID, childOrder: index, locked: true,
                    kind: .mesh(MeshObjectData(meshID: part.meshID, materialSlots: [part.materialID])))
                next.objectOrder.append(part.objectID)
                next.collections[rootCollectionID]?.objectIDs.append(part.objectID)
            }
            next.objects[part.objectID]?.name = part.name
            next.meshNames[part.meshID] = part.name
            if amount != cadBinding?.offset(part.id) || old?.positions != part.positions || old?.indices != part.indices || old?.sculpt != part.sculpt {
                next.meshes[part.meshID] = try part.mesh(amount)
            }
            var material = next.materials[part.materialID] ?? MaterialResource(id: part.materialID, name: part.name)
            var finish = part.finish
            if let old, !accepted {
                let local = try currentFinish(old)
                if local.color != old.finish.color { finish.color = local.color }
                if local.metallic != old.finish.metallic { finish.metallic = local.metallic }
                if local.roughness != old.finish.roughness { finish.roughness = local.roughness }
                if local.opacity != old.finish.opacity { finish.opacity = local.opacity }
            }
            finish.apply(to: &material)
            next.materials[part.materialID] = material
        }
        next.cadBinding = CADBinding(link: link, amounts: offsets)
        next.clips[link.clipID] = motion
        if motion != nil || next.renderSettings.activeClipID == link.clipID {
            next.renderSettings.activeClipID = motion?.id
        }
        try next.validateLibraryClosure()
        return .applyLibrary(LibraryTransition(before: self, after: next,
            label: cadLink == nil ? "Link MacCad Assembly" : "Refresh MacCad Assembly"))
    }

    /// Even direct mesh commands and unlock operations must respect CAD ownership.
    internal func protectCADParts(from before: DocumentSnapshot) throws {
        guard let binding = before.cadBinding, binding == cadBinding else { return }
        for part in binding.link.parts {
            let obj = objects[part.objectID]
            guard obj?.locked == true, obj?.transform == .identity, obj?.parentID == nil,
                  obj?.collectionID == rootCollectionID, obj?.kind == before.objects[part.objectID]?.kind,
                  obj?.constraints.isEmpty == true, obj?.physics == nil,
                  meshes[part.meshID] == before.meshes[part.meshID], sculpts[part.meshID] == nil,
                  geometrySources[part.meshID] == nil, materials[part.materialID] != nil else {
                throw invalidCAD("Use Live Link to edit the finish or controlled region of \(part.name).")
            }
        }
        guard clips[binding.link.clipID] == before.clips[binding.link.clipID] else {
            throw invalidCAD("Refresh the motion in MacCad.")
        }
    }

    func validateCADBinding() throws {
        guard let binding = cadBinding else { return }
        try binding.validate()
        try binding.link.validateMotion(in: self)
        try protectCADParts(from: self)
        for part in binding.link.parts {
            let data = objects[part.objectID]?.kind.meshData
            guard data == MeshObjectData(meshID: part.meshID, materialSlots: [part.materialID]),
                  let mesh = meshes[part.meshID],
                  try part.mesh(binding.offset(part.id)).contentHashHex == mesh.contentHashHex else {
                throw invalidCAD("Geometry of \(part.name) no longer matches the linked revision.")
            }
        }
    }

    func cadReturnData() throws -> Data {
        guard let binding = cadBinding else { throw invalidCAD("Link a MacCad assembly first.") }
        try validateCADBinding()
        var edits: [CADReturn.Edit] = []
        for part in binding.link.parts {
            let amount = binding.offset(part.id)
            let finish = try currentFinish(part)
            guard amount != 0 || finish != part.finish else { continue }
            edits.append(.init(id: part.id, finish: finish == part.finish ? nil : finish,
                               positions: amount == 0 ? nil : try part.coordinates(amount)))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(CADReturn(linkID: binding.link.linkID, revision: binding.link.revision, edits: edits.sorted { $0.id.uuidString < $1.id.uuidString }))
    }
}
