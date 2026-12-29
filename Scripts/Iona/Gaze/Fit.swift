import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

extension Arch {
    // Forehead frame from the frontal blonde portrait, scaled by the 63.42 mm IPD.
    init() {
        level = -2.6
        halfWidth = 3.35
        rise = 7.55
        drop = 6.6
        taper = 0.93
        calibre = 0.89
        seed = 62_351_094
    }
}

// Apply the same field on both sides of the skull in the unposed mesh.
// Keep the corneal apex in place. Build volume around the globe and blend
// into the malar pad without pulling either cheek or the nasal bridge in.
func orbitSupport(_ scene: inout DocumentSnapshot, _ id: ObjectID) throws {
    var actor = scene.objects[id]!
    var body = actor.kind.meshData!
    let mesh = scene.meshes[body.meshID]!
    let vv = mesh.vertices
    let cs = mesh.corners
    var skin = Set<UInt64>()
    var fringe = Set<UInt64>()
    for f in mesh.faces where f.materialSlot == 0 || f.materialSlot == 13 {
        for j in f.cornerStart..<(f.cornerStart + f.cornerCount) {
            let k = cs[Int(j)].vertexID
            if f.materialSlot == 0 { skin.insert(k) } else { fringe.insert(k) }
        }
    }
    var slant = [UInt64: V]()
    var orbit = slant
    func values(_ p: V) -> (V, V) {
        let x = abs(p.x)
        let y = p.y
        let side = p.x < 0 ? -1.0 : 1.0
        let mask = ease(8, 18, x) * ease(60, 46, x) * ease(99, 113, y) * ease(151, 134, y) * ease(55, 78, p.z)
        if mask == 0 { return (.zero, .zero) }
        let t = (x - 32) / 15
        let nasal = bell((x - 18) / 5.5)
        let outer = bell((x - 45.5) / 6.7)
        let top = ease(118 + 2 * t, 124 + 2 * t, y)
        let lid = bell((y - 120 - 1.5 * t) / 9)
        let middle = bell(t * 1.42)
        // A fuller arch over the pupil, a tapered outer third, and a
        // descending lacrimal corner below the pupil in frontal projection.
        let up = 0.54 * t + 0.35 * middle * top + 0.45 * outer * (1 - top) - 0.22 * nasal
        let sweep = V(side * (0.79 * nasal - 1.17 * outer), up, -0.31 * outer - 0.26 * nasal)
        let arch = bell((y - 135.2 - 1.8 * t + 3.0 * t * t) / 6.0)
        let archDepth = 2.05 * arch * bell((x - 31) / 19)
        let lower = y - 114.0 - 1.42 * t - 3.5 * t * t
        let pad = (0.75 * bell(lower / 2.9) + 0.48 * bell((lower + 6) / 4.6)) * bell((x - 32) / 14.5)
        // Wrap the temporal return toward the side of the globe. The lateral
        // canthus is behind the iris, even when it is higher in the front view.
        let orbitalRim = -1.54 * outer * bell((y - 122) / 8.5)
        let hood = 1.26 * bell((y - 127.1) / 2.9) * bell((x - 30) / 11)
        let fold = bell((y - 129.8 - 1.38 * t + 4.7 * t * t) / 1.63) * bell(t * 1.08)
        return (
            sweep * (mask * lid / 1000),
            V(0, -0.46 * arch, archDepth + pad + orbitalRim - hood - 0.12 * fold) * (mask / 1000)
        )
    }
    func apply(_ k: UInt64, _ d: (V, V)) {
        if simd_length_squared(d.0) > 1e-18 { slant[k] = d.0 }
        if simd_length_squared(d.1) > 1e-18 { orbit[k] = d.1 }
    }
    for v in vv where skin.contains(v.id) {
        apply(v.id, values((V(pgVec3d: v.position) - chin) * 1000))
    }
    let hairs = vv.filter { fringe.contains($0.id) }
    try require(hairs.count == 2016, "Unexpected lash layout")
    let curl = body.shapeKeys.firstIndex { $0.name == "Lash curl" }!
    var adjustments = body.shapeKeys[curl].vertexDeltas
    for i in stride(from: 0, to: hairs.count, by: 18) {
        let d = values((V(pgVec3d: hairs[i].position) - chin) * 1000)
        let root = (0..<3).map { V(pgVec3d: hairs[i + $0].position) }.reduce(.zero, +) / 3
        let spread = 0.115 + 0.115 * ease(0.023, 0.044, abs(root.x)) + 0.048 * sin(Double(i / 18) * 2.13)
        for j in i..<(i + 18) {
            let k = hairs[j].id
            apply(k, d)
            guard j >= i + 3 else { continue }
            let offset = V(pgVec3d: hairs[j].position) + (adjustments[k] ?? .zero) - root
            adjustments[k, default: .zero] -= spread * offset
        }
    }
    body.shapeKeys[curl].vertexDeltas = adjustments
    for (label, d) in [("Canthal tilt", slant), ("Orbital support", orbit)] {
        body.shapeKeys.append(ShapeKey(name: label, weight: 1, vertexDeltas: d))
        print(label, d.count)
    }
    actor.kind = .mesh(body)
    scene.objects[id] = actor
}

// Ease the transition from vascular lid skin to the orbital rim in the
// existing surface UVs. This follows the eyelid when the actor blinks.
func lidSkin(_ s: inout DocumentSnapshot, _ body: MeshObjectData) throws {
    guard let m = body.materialSlots[0], let id = s.materials[m]?.baseColorTexture?.imageID,
        let img = s.images[id], let map = ColorService.decodeRGBA8(data: img.encodedBytes, isSRGB: true)
    else { throw fail("Expected Iona skin") }
    let w = map.width
    let h = map.height
    var bytes = map.bytes
    for j in 0..<h {
        let y = 192.64 * (1 - (Double(j) + 0.5) / Double(h))
        guard (104...143).contains(y) else { continue }
        for i in 0..<w {
            let x = abs(192.64 * ((Double(i) + 0.5) / Double(w) - 0.5))
            guard x > 9 && x < 59 else { continue }
            let t = (x - 32) / 15
            let edge = ease(9, 21, x) * ease(57, 43, x)
            let fold = 129.6 + 1.36 * t - 5 * t * t
            let mantle = bell((y - fold - 0.85) / 5.3)
            let crease = bell((y - fold) / 1.08)
            let lower = bell((y - 113.6 - 1.25 * t - 2.65 * t * t) / 2.5) * bell(t * 0.93)
            let temple = bell((x - 43) / 7) * bell((y - 125) / 6)
            let tone =
                V(0.135, 0.186, 0.177) * mantle + V(0.086, 0.119, 0.121) * crease
                + V(0.069, 0.124, 0.099) * lower + V(0.058, 0.073, 0.073) * temple
            let amount = edge * ease(104, 109, y) * ease(143, 137, y)
            for c in 0...2 {
                let k = (j * w + i) * 4 + c
                bytes[k] = UInt8(clamping: Int((Double(bytes[k]) * (1 - amount * tone[c])).rounded()))
            }
        }
    }
    let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: w, height: h, isSRGB: true).get()
    let atlas = ImageResource(name: "Iona • orbital skin", format: .png, width: w, height: h, encodedBytes: png)
    s.images[atlas.id] = atlas
    for slot in [0, 6] {
        if let m = body.materialSlots[slot], s.materials[m]?.baseColorTexture?.imageID == id {
            s.materials[m]!.baseColorTexture?.imageID = atlas.id
        }
    }
}

@main struct Fit {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3 else { throw fail("gazepass SOURCE.macpoly OUTPUT.macpoly") }
        let url = URL(fileURLWithPath: args[2])
        try require(!FileManager.default.fileExists(atPath: url.path), "Choose a new output package")
        let original = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
        guard let actor = original.objects.values.first(where: { $0.name == "Iona" }),
            let old = actor.kind.meshData, StudioCranialDepth(in: original, person: actor.id) != nil
        else { throw fail("Missing master") }
        let id = actor.id
        var s = original
        try rebuild(&s, id, aperture: nil)
        try orbitSupport(&s, id)
        try fit(&s, id, Arch())
        try lidSkin(&s, s.objects[id]!.kind.meshData!)
        s = try refine(s)
        try frameCameras(&s)
        fflush(stdout)
        _ = try PackageWriter().write(snapshot: s, to: url)
        let saved = try PackageReader().read(at: url).snapshot
        try require(!saved.isReadOnly && saved.semanticHash() == s.semanticHash(), "Project reopen mismatch")
        try require(StudioCranialDepth(in: saved, person: id) != nil, "Lost Studio controls")
        let new = saved.objects[id]!.kind.meshData!
        try require(new.shapeKeys.count == old.shapeKeys.count + 6, "Missing keys")
        for (a, b) in zip(old.shapeKeys, new.shapeKeys) {
            try require(
                a.id == b.id && a.weight == b.weight
                    && a.vertexDeltas.allSatisfy { b.vertexDeltas[$0.key] == $0.value },
                "Changed original key " + a.name)
        }
        for (k, c) in original.clips {
            try require(saved.clips[k]!.tracks.starts(with: c.tracks), "Changed original motion")
        }
        for (key, m) in original.meshes where key != old.meshID {
            try require(saved.meshes[key]!.vertices.map(\.id) == m.vertices.map(\.id), "Changed mesh IDs")
        }
        print("PASS editable master, native keys, motion and reopen", saved.semanticHash())
    }
}
