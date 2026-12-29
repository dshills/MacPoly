import Foundation
import simd
import PolyCore
import PolyStorage
import PolyEvaluation

// Rebuild the registered facial family from an approved editable Iona and
// the previous neutral Iona. The second input makes skin edits differential.
// No photo names, skin colours, haircut selections or actor-specific tuning.
typealias Point = SIMD3<Double>
func require(_ value: Bool, _ message: String) throws {
    if !value { throw PolyCoreError.invalidOperation(message) }
}

func actor(_ scene: DocumentSnapshot) throws -> ObjectID {
    let ids = scene.objectOrder.filter { id in
        guard let body = scene.objects[id]?.kind.meshData, let skin = body.skinBinding else { return false }
        return scene.skeletons[skin.skeletonID]?.carrier?.objectID == id && body.materialSlots.count == 21
    }
    try require(ids.count == 1, "Choose a single registered Iona portrait.")
    return ids[0]
}

struct Transfer {
    let master: DocumentSnapshot
    let neutral: DocumentSnapshot
    let id: ObjectID
    init(_ master: DocumentSnapshot, _ neutral: DocumentSnapshot) throws {
        self.master = master
        self.neutral = neutral
        id = try actor(master)
        try require(try actor(neutral) == id, "Different base rig.")
        _ = try checkedMesh(master)
        _ = try checkedMesh(neutral)
        let keys = master.objects[id]!.kind.meshData!.shapeKeys
        try require(StudioPortraitFoundation.controls(in: keys).map(\.name) == StudioPortraitFoundation.names,
                    "Incomplete master sculpt.")
    }

    // Reuse the complete topology signature, including cornea and wet margins.
    // Brows use different pigment slots on individual portraits.
    func checkedMesh(_ scene: DocumentSnapshot) throws -> MeshHandle {
        guard let data = scene.objects[id]?.kind.meshData, data.materialSlots.count == 21, let mesh = scene.meshes[data.meshID],
              mesh.vertexCount == 59_808, mesh.faceCount == 75_892,
              data.skinBinding?.vertexWeights.count == mesh.vertexCount,
              Set(data.shapeKeys.map(\.name)).count == data.shapeKeys.count,
              data.materialSlots.allSatisfy({ $0 != nil && scene.materials[$0!] != nil }) else {
            throw PolyCoreError.invalidOperation("Unregistered body or incomplete skin.")
        }
        return mesh
    }

    func build(_ fit: DocumentSnapshot) throws -> DocumentSnapshot {
        try require(try actor(fit) == id && !fit.isReadOnly && !fit.effectiveLocked(objectID: id), "Need an editable fitted Iona.")
        var result = fit
        let head = try checkedMesh(master), target = try checkedMesh(fit)
        let vertices = target.vertices, ref = head.vertices
        try require(ref.map(\.id) == vertices.map(\.id) &&
                    head.corners.map(\.vertexID) == target.corners.map(\.vertexID), "Different facial topology.")
        var body = fit.objects[id]!.kind.meshData!
        let model = master.objects[id]!.kind.meshData!
        let reference = Dictionary(uniqueKeysWithValues: model.shapeKeys.map { ($0.name, $0) })
        let existing = Set(body.shapeKeys.map(\.name))
        try require(existing.isSuperset(of: ["Photo eyes","Photo nose","Photo mouth","Photo jaw","Lash curl"]) &&
                    existing.isDisjoint(with: ["Eye alignment","Upper lid fold","Lower lid to cheek"]),
                    "Use an original fitted portrait. Do not stack foundation passes.")
        for name in StudioPortraitFoundation.names where !existing.contains(name) {
            body.shapeKeys.append(reference[name]!)
        }
        let corners = head.corners
        var lashes = Set<UInt64>()
        for face in head.faces where face.materialSlot == 13 {
            for j in face.cornerStart..<(face.cornerStart + face.cornerCount) {
                lashes.insert(corners[Int(j)].vertexID)
            }
        }
        try require(lashes.count == 112 * 18, "Unregistered lash roots.")
        // Replace the old fans as a unit. Shared eyelid motion and closed-eye
        // offsets come from the new attachments. Keep the fitted identity and
        // shorter lash setting of each subject.
        let coords = zip(vertices, ref).map { Point(pgVec3d: lashes.contains($0.id) ? $1.position : $0.position) }
        guard let newMesh = target.deformedKeepingFolds(to: coords), newMesh.faceCount == target.faceCount else {
            throw PolyCoreError.invalidOperation("Lid attachment would change topology.")
        }
        result.meshes[body.meshID] = newMesh
        try rebind(head, lashes, &body.shapeKeys, reference)
        result.objects[id]!.kind = .mesh(body)
        try surfaces(&result)
        try stage(&result)
        try require(result.grooms == fit.grooms && result.skeletons == fit.skeletons &&
                    body.skinBinding == fit.objects[id]!.kind.meshData!.skinBinding, "Lost rig or hair.")
        return result
    }

    // The old fitted identity keys were sampled on a different lash fan.
    // Rebind each tube to the skin triangle under its new root, retaining
    // only the master's relative curl and blink motion. Never reuse a
    // displacement taken from the other fan's tip as a displacement here.
    func rebind(_ head: MeshHandle, _ lashes: Set<UInt64>, _ keys: inout [ShapeKey],
                _ reference: [String: ShapeKey]) throws {
        let rest = Dictionary(uniqueKeysWithValues: head.vertices.map { ($0.id, Point(pgVec3d: $0.position)) })
        let ids = head.vertices.map(\.id).filter { lashes.contains($0) }
        let corners = head.corners
        var skin = [[UInt64]]()
        for f in head.faces where f.materialSlot == 0 {
            let v = (0..<Int(f.cornerCount)).map { corners[Int(f.cornerStart) + $0].vertexID }
            let p = rest[v[0]]!
            if p.z > 0.061 && abs(p.x) < 0.058 && p.y > 1.58 && p.y < 1.625 {
                for i in 2..<v.count { skin.append([v[0], v[i-1], v[i]]) }
            }
        }
        var worst = 0.0
        for start in stride(from: 0, to: ids.count, by: 18) {
            let root = ids[start..<start+3].map { rest[$0]! }.reduce(.zero,+) / 3
            var support: ([UInt64], Point)?
            var z = -Double.infinity
            for t in skin {
                let a = rest[t[0]]!, u = rest[t[1]]! - a, v = rest[t[2]]! - a, b = root - a
                let det = u.x*v.y - u.y*v.x
                if abs(det) < 1e-15 { continue }
                let r = (b.x*v.y - b.y*v.x)/det, s = (b.y*u.x - b.x*u.y)/det
                if r < 0 || s < 0 || r+s > 1 { continue }
                let depth = a.z + r*u.z + s*v.z
                if depth > z { z = depth; support = (t, Point(1-r-s,r,s)) }
            }
            guard let (triangle, w) = support, abs(root.z-z) < 0.0003 else {
                throw PolyCoreError.invalidOperation("Missing lash support at \(start/18).")
            }
            func shift(_ key: ShapeKey?) -> Point {
                var d = Point.zero
                for i in 0..<3 { d += (key?.vertexDeltas[triangle[i]] ?? .zero) * w[i] }
                return d
            }
            for k in keys.indices {
                let source = reference[keys[k].name]
                let correction = shift(keys[k]) - shift(source)
                var center = Point.zero
                for (j,id) in ids[start..<start+18].enumerated() {
                    var displacement = correction + (source?.vertexDeltas[id] ?? .zero)
                    if keys[k].name == "Natural lashes" && j >= 3 {
                        let local = rest[id]! - root
                        displacement -= (local + (reference["Lash curl"]?.vertexDeltas[id] ?? .zero)) * 0.28
                    }
                    if j < 3 { center += displacement / 3 }
                    keys[k].vertexDeltas[id] = displacement == .zero ? nil : displacement
                }
                worst = max(worst, simd_length(center - shift(keys[k])))
            }
        }
        print("Maximum attachment residual per ring center/key", worst)
        try require(worst < 1e-8, "A shape detaches a lash root.")
    }

    func surfaces(_ result: inout DocumentSnapshot) throws {
        let model = master.objects[id]!.kind.meshData!, body = result.objects[id]!.kind.meshData!
        for slot in [5,8,9,13,19,20] {
            let mid = body.materialSlots[slot]!, old = result.materials[mid]!
            var m = master.materials[model.materialSlots[slot]!]!.copy(id: mid, name: old.name)
            if slot == 5 {
                m.baseColorFactor = old.baseColorFactor
                m.emissiveFactor = old.emissiveFactor
            }
            for map in m.allTextureBindings {
                guard let image = master.images[map.imageID],
                      result.images[map.imageID].map({$0 == image}) ?? true else {
                    throw PolyCoreError.invalidOperation("Optical atlas conflict.")
                }
                result.images[map.imageID] = image
            }
            result.materials[mid] = m
        }
        let skin = body.materialSlots[0]!, lips = body.materialSlots[6]!
        var material = result.materials[skin]!
        let base = neutral.materials[neutral.objects[id]!.kind.meshData!.materialSlots[0]!]!
        let finish = master.materials[model.materialSlots[0]!]!
        for path in [\MaterialResource.baseColorTexture, \.normalTexture, \.metallicRoughnessTexture] {
            let color = path == \MaterialResource.baseColorTexture
            func decode(_ source: DocumentSnapshot, _ m: MaterialResource) throws -> [UInt8] {
                guard let map = m[keyPath: path], let image = source.images[map.imageID],
                      map.uvLayerID == finish[keyPath: path]?.uvLayerID,
                      let p = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: color),
                      p.width == 2048 && p.height == 2048 else { throw PolyCoreError.invalidOperation("Wrong skin atlas.") }
                return p.bytes
            }
            let before = try decode(neutral, base), after = try decode(master, finish)
            var pixels = try decode(result, material)
            for i in pixels.indices where i % 4 != 3 {
                pixels[i] = UInt8(clamping: Int(pixels[i]) + Int(after[i]) - Int(before[i]))
            }
            let encoded = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: 2048, height: 2048, isSRGB: color).get()
            let previous = material[keyPath: path]!.imageID
            let image = ImageResource(name: "Foundation • " + result.images[previous]!.name, format: .png,
                                      width: 2048, height: 2048, encodedBytes: encoded)
            result.images[image.id] = image
            material[keyPath: path]!.imageID = image.id
            if result.materials[lips]?[keyPath: path]?.imageID == previous {
                result.materials[lips]![keyPath: path]!.imageID = image.id
            }
        }
        material.skinProfile = finish.skinProfile
        material.subsurfaceFactor = finish.subsurfaceFactor
        result.materials[skin] = material
    }

    func stage(_ scene: inout DocumentSnapshot) throws {
        let root = scene.rootCollectionID
        guard let source = scene.clips.values.first(where: { $0.name == "Light • Studio" }),
              var animation = scene.propertyAnimation else { throw PolyCoreError.invalidOperation("Missing studio take.") }
        for key in master.objectOrder {
            let item = master.objects[key]!
            guard item.kind.cameraData != nil || item.name.hasPrefix("Photo ") else { continue }
            guard scene.objects[key] == nil, !scene.objects.values.contains(where: {$0.name == item.name}) else { continue }
            var copy = item
            copy.collectionID = root
            scene.objects[key] = copy
            scene.objectOrder.append(key)
            scene.collections[root]!.objectIDs.append(key)
        }
        animation.custom.removeAll { $0.path.key == "Studio.ReflectionSource" }
        guard let lighting = master.propertyAnimation else { throw PolyCoreError.invalidOperation("Missing catchlights.") }
        animation.custom += lighting.custom.filter { $0.path.key == "Studio.ReflectionSource" }
        func clone(_ k: Keyframe) -> Keyframe {
            Keyframe(tick:k.tick,value:k.value,interpolation:k.interpolation,inTangent:k.inTangent,outTangent:k.outTangent)
        }
        for name in ["Portrait • Front", "Portrait • Profile"] {
            guard let preset = master.clips.values.first(where: { $0.name == name }) else {
                throw PolyCoreError.invalidOperation("Missing portrait lights.")
            }
            var tracks = [AnimationTrack]()
            for t in source.tracks {
                if case .lightIntensity = t.target { continue }
                tracks.append(AnimationTrack(target:t.target,keyframes:t.keyframes.map(clone),extrapolation:t.extrapolation))
            }
            for t in preset.tracks {
                guard case let .lightIntensity(lamp) = t.target, let item = master.objects[lamp],
                      let match = scene.objects.values.first(where: { $0.name == item.name }) else { continue }
                tracks.append(AnimationTrack(target:.lightIntensity(match.id),keyframes:t.keyframes.map(clone)))
            }
            let clip = AnimationClip(name:name,fps:source.fps,startFrame:source.startFrame,endFrame:source.endFrame,
                                     terminalKeyFrame:source.terminalKeyFrame,tracks:tracks)
            for c in scene.propertyAnimation!.curves where c.clipID == source.id {
                animation.curves.append(PropertyCurve(clipID:clip.id,target:c.target,keys:c.keys.map(clone),
                                                       extrapolation:c.extrapolation,channel:c.channel))
            }
            scene.clips[clip.id] = clip
            if name == "Portrait • Front" { scene.renderSettings.activeClipID = clip.id }
        }
        scene.propertyAnimation = animation
        scene.environment = master.environment
        scene.renderSettings.activeCameraID = master.renderSettings.activeCameraID
        scene.renderSettings.width = master.renderSettings.width
        scene.renderSettings.height = master.renderSettings.height
        scene.renderSettings.realistic = master.renderSettings.realistic
    }
}
func read(_ path: String) throws -> DocumentSnapshot {
    print("Reading",path,Date());fflush(stdout)
    return try PackageReader().read(at: URL(fileURLWithPath: path)).snapshot
}
let args = CommandLine.arguments
try require(args.count >= 6, "Use MASTER.macpoly NEUTRAL.macpoly FITS OUTPUT NAME [NAME ...].")
let transfer = try Transfer(read(args[1]), read(args[2]))
for name in args.dropFirst(5) {
    try autoreleasepool {
        try require(name == URL(fileURLWithPath: name).lastPathComponent && !name.isEmpty, "Use a simple portrait name.")
        let fit = try read(args[3]+"/"+name+"/"+name+".macpoly")
        let url = URL(fileURLWithPath:args[4]).appendingPathComponent(name+".macpoly")
        try require(!FileManager.default.fileExists(atPath:url.path), "Output already exists.")
        let result = try transfer.build(fit)
        print("Ready",name,Date());fflush(stdout)
        let id = transfer.id
        let style = StudioPortraitAppearance(in:result,person:id)
        print("Studio",StudioCranialDepth(in:result,person:id) != nil,style.irisColor as Any,style.strands?.guideCount as Any)
        let digest = result.semanticHash()
        _ = try PackageWriter().write(snapshot: result, to: url, options: .init(isSaveCopy: true))
        let saved = try read(url.path)
        try require(!saved.isReadOnly && saved.documentID != result.documentID && saved.semanticHash() == digest, "Reopen mismatch.")
        try require(StudioCranialDepth(in: saved, person: id) != nil, "Missing portrait controls.")
        print("Wrote", name, digest, Date()); fflush(stdout)
    }
}
