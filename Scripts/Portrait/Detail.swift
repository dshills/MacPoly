import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

extension Study {
    // Emitter slightly under the actual skin. Vary both density and the
    // takeoff angle across the transition instead of tracing the cap edge.
    mutating func feather() throws {
        let scalp = Scalp(mira: mira, index: index)
        let female = mira
        func offset(_ a: Double) -> Double {
            scalp.edge(a) + 0.019 * sin(13 * a + 0.4) + 0.013 * cos(37 * a) + 0.007 * sin(83 * a)
        }
        var roots = Patch()
        try roots.grid(200, 16) { u, v in
            let a = (2 * u - 1) * 1.19
            let b = offset(a) - 0.161 + 0.212 * v
            let d = V(sin(a) * cos(b), sin(b), cos(a) * cos(b))
            guard let h = index.raycast(origin: scalp.center * mm, direction: d) else {
                throw PolyCoreError.invalidOperation("Missing hairline surface")
            }
            return h.point / mm - d * 0.17
        }
        let mesh = try roots.mesh()
        let shade = material("Fine roots", female ? [0.174, 0.073, 0.041] : [0.121, 0.061, 0.035], 0.65)
        let id = host("Soft hairline", mesh, base: shade, hair: shade)
        try grow(
            id, mesh, count: 4200, segments: 5, radius: 0.036, children: 0,
            mask: { p in
                let d = simd_normalize(p - scalp.center)
                let a = atan2(d.x, d.z)
                let height = asin(d.y) - offset(a)
                return (0.004 + 0.996 * ramp(-0.115, 0.01, height)) * (0.82 + 0.18 * sin(124 * a))
            }
        ) { p, _, n, t in
            let d = simd_normalize(p - scalp.center)
            let a = atan2(d.x, d.z)
            let u = ramp(-0.137, 0.016, asin(d.y) - offset(a))
            let sign = a < (female ? -0.27 : -0.47) ? -1.0 : 1.0
            let side = ramp(0.61, 1.15, abs(a))
            let wave = sin(17 * a + t * 3.7 + 0.37 * n.y)
            let length = (0.082 + 0.32 * u) * (1 + n.x * 0.35)
            let rise = (female ? 0.48 : 0.59) - side * 1.39
            let flow = V(
                sign * (0.71 + wave * 0.24 + 0.42 * n.z), rise + 0.47 * n.y, -0.23 - 0.61 * side - 0.38 * t)
            let out = simd_normalize(d + flow * t * length)
            let lift = (1.4 + u * 6.6 + n.z * 1.2 + wave * 0.65) * sin(t * 2.34)
            return scalp.center + out * (simd_length(p - scalp.center) + lift)
        }
    }

    mutating func taper() throws {
        let scalp = Scalp(mira: mira, index: index)
        var patch = Patch()
        for s in [-1.0, 1.0] {
            try patch.grid(96, 12, reverse: s < 0) { u, v in
                let a = s * (1.15 + 1.99 * u)
                let b = scalp.edge(a) - 0.145 + 0.24 * v
                let dir = V(sin(a) * cos(b), sin(b), cos(a) * cos(b))
                guard let hit = index.raycast(origin: scalp.center * mm, direction: dir) else {
                    throw PolyCoreError.invalidOperation("Missing neck surface")
                }
                return hit.point / mm - dir * 0.4
            }
        }
        let mesh = try patch.mesh()
        let tint = material("Nape strands", [0.058, 0.029, 0.015], 0.65)
        let id = host("Taper", mesh, base: tint, hair: tint)
        try grow(
            id, mesh, count: 2750, segments: 4, radius: 0.064, children: 0,
            mask: { p in
                let d = simd_normalize(p - scalp.center)
                let a = abs(atan2(d.x, d.z))
                let b = asin(d.y) - scalp.edge(a)
                return ramp(-0.132, 0.056, b) * (0.34 + 0.66 * ramp(1.7, 2.0, a))
            }
        ) { p, _, n, t in
            let d = simd_normalize(p - scalp.center)
            let a = abs(atan2(d.x, d.z))
            let back = ramp(1.7, 2.35, a)
            let dir = V(n.z * 0.31, -0.44 - back * 0.46 + n.y * 0.22, -0.98 + 0.89 * back)
            let len = 0.159 + 0.059 * n.x + 0.024 * cos(44 * a)
            return scalp.center + simd_normalize(d + dir * len * t)
                * (simd_length(p - scalp.center) + (3 + n.z) * sin(2 * t))
        }
    }

    // Sweep overlapping locks away from the part. Sample on the actual
    // fitted cap so its height, part width and local silhouette are retained.
    mutating func cover() throws {
        let female = mira
        let scalp = Scalp(mira: female, index: index)
        guard let hostMesh = doc.objects.values.first(where: { $0.name == "Scalp" })?.kind.meshData,
            let mesh = doc.meshes[hostMesh.meshID]
        else { throw PolyCoreError.invalidOperation("Expected a groomed study") }
        let cap = try mesh.makeSurfaceIndex().get()
        let split = female ? -0.227 : -0.43
        var patch = Patch()
        try patch.grid(26, 94, reverse: true) { u, v in
            let angle = (female ? 1.007 : 0.84) - v * 1.85
            let s = split + (u - 0.5) * 0.36 + 0.05 * v + 0.011 * sin(v * 23)
            let r = sqrt(1 - s * s)
            let dir = V(s, r * cos(angle), r * sin(angle))
            guard let h = cap.raycast(origin: scalp.center * mm, direction: dir) else {
                throw PolyCoreError.invalidOperation("Missing crown at the part")
            }
            return h.point / mm - dir * 0.29
        }
        let emitter = try patch.mesh()
        let tint = material("Crown ribbons", female ? [0.128, 0.044, 0.022] : [0.063, 0.033, 0.020], 0.57)
        let id = host("Layered part", emitter, base: tint, hair: tint)
        try grow(
            id, emitter, count: 1600, segments: female ? 11 : 8, radius: 0.084, children: 1,
            mask: { p in
                // Concentrate short crossing roots at the visible end of the part.
                let d = simd_normalize(p - scalp.center)
                let center = bell((d.x - split) / 0.085)
                return 0.19 + 0.81 * center * ramp(0.04, 0.76, d.z)
            }
        ) { p, _, n, t in
            let v = p - scalp.center
            let d = simd_normalize(v)
            let phase = 0.145 * v.z + 0.081 * v.x
            let part = split + 0.038 * sin(phase) + n.z * 0.062
            let sign = d.x < part ? -1.0 : 1.0
            let w = sin(phase + 3.3 * t)
            let direction = atan2(v.x, v.y)
            let length = (female ? 1.0 : (sign > 0 ? 0.80 : 0.32)) * (1 + 0.18 * n.y)
            let front = ramp(0.25, 0.78, d.z)
            let angle = direction + sign * t * length * (1 - 0.61 * front * (1 - t))
            let arc = sin(Double.pi * min(1.0, 1.48 * t))
            let depth =
                v.z - (female ? 18 : 14) * t * t + 5 * sin(2.8 * t) + 2.4 * t * n.x + front * arc
                * (10 + 2 * w + 1.9 * n.x)
            let lift = (9 + 3 * w + n.z * 2.8) * sin(2.81 * t) + 4 * t
            let width = hypot(v.x, v.y)
            let reach = width + lift + (0.55 * max(0, 94 - width) + 3 * w) * t
            return scalp.center + V(sin(angle) * reach, cos(angle) * (width + lift) + 2 * t, depth)
        }
    }
}
extension Study {
    mutating func frameFace() throws {
        // Group the locks by scalp azimuth. Adjacent roots share the arc,
        // but each strand gets its own length, curl and lift.
        let female = mira
        let scalp = Scalp(mira: female, index: index)
        var patch = Patch()
        try patch.grid(100, 16) { u, v in
            let a = -0.89 + 1.73 * u
            let b = scalp.edge(a) + 0.018 + 0.18 * v
            let dir = V(sin(a) * cos(b), sin(b), cos(a) * cos(b))
            guard let hit = index.raycast(origin: scalp.center * mm, direction: dir) else {
                throw PolyCoreError.invalidOperation("Missing fringe surface")
            }
            return hit.point / mm - dir * 0.45
        }
        let mesh = try patch.mesh()
        let shade = material("Loose strands", female ? [0.135, 0.044, 0.020] : [0.073, 0.036, 0.018], 0.57)
        let id = host("Swept fringe", mesh, base: shade, hair: shade)
        try grow(
            id, mesh, count: female ? 1760 : 1890, segments: female ? 16 : 10, radius: female ? 0.074 : 0.070,
            children: 0,
            mask: { p in
                let a = atan2(p.x, p.z + 76)
                return (0.09 + 0.91 * pow(0.5 + 0.5 * cos(48 * a + sin(13 * a)), 3))
                    * (female ? 1.0 : 0.13 + 0.87 * ramp(-0.56, -0.31, a))
            }
        ) { p, _, n, t in
            let a = atan2(p.x, p.z + 76)
            let s = a < (female ? -0.27 : -0.48) ? -1.0 : 1.0
            let phase = 0.031 * (p.y - 70) + 48 * a + sin(13 * a)
            let curl = sin(phase * 0.5 + 0.12 * n.y)
            let bundle = cos(phase) + 0.3 * n.x
            let fly = pow(max(0, n.z), 10)
            let side = ramp(0.2, 0.8, s * a)
            let u = t * (0.89 + 0.075 * n.y + 0.07 * curl)
            let arch = sin(Double.pi * u)
            if female {
                let reach = 67 + 9 * curl + 2 * bundle + 1.4 * n.x
                let x = p.x + (s * reach - p.x) * sin(min(1.0, u * 1.56) * 1.57)
                let fall = (167 + 33 * curl + 20 * side + 10 * n.x) * u * u
                let w = sin(10 * u + phase * 0.47 + n.x * 0.18)
                let y = p.y + arch * (3 + 13 * curl + 3 * n.z) - fall
                let z = p.z + (12 + 3 * bundle + 2 * n.z + fly * 5) * sin(u * 4.3) - u * (6 + 18 * side) + 9 * u * w
                return V(x + s * u * (11 * w + 6 * fly), y, z)
            }
            let reach = s < 0 ? 68 + 6 * curl : 43 + 17 * curl + 5 * n.x
            let x = p.x + (s * reach - p.x) * u
            let fall = s < 0 ? 15 + 5 * bundle : 29 + 6 * bundle + 6 * side + 8 * fly
            let y = p.y + (2 + 6 * curl + 3 * n.y) * arch - fall * u * u
            let z =
                p.z + (15 + 5 * bundle + 3 * n.z + 6 * fly) * sin(2.46 * u) + (2 - 17 * side - 0.39 * (reach - 47))
                * u * u
            return V(x + 4 * arch * curl, y, z)
        }
    }
}

@main enum Detail {
    static func main() throws {
        let args = CommandLine.arguments
        let allViews = ["front", "threeQuarter", "profile"]
        let views = args.count > 3 ? Array(args.dropFirst(3)) : allViews
        guard args.count >= 3, Set(views).isSubset(of: Set(allViews)), Set(views).count == views.count else {
            throw PolyCoreError.invalidOperation(
                "Expected Portrait Studio scenes, a new destination and optional views")
        }
        let input = URL(fileURLWithPath: args[1])
        let output = URL(fileURLWithPath: args[2])
        let files = FileManager.default
        try files.createDirectory(at: output, withIntermediateDirectories: false)
        for file in ["CREDIT.md", "Infinite-Scan_License.txt"] {
            try files.copyItem(at: input.appending(path: file), to: output.appending(path: file))
        }
        let credit = output.appending(path: "CREDIT.md")
        let original = try String(contentsOf: credit, encoding: .utf8)
        try
            (original
            + "Both hairstyles have fine roots, layered parts, swept fringes and rougher undercoats. Lee has a tapered nape.\n")
            .write(to: credit, atomically: true, encoding: .utf8)
        for (i, name) in ["Lee", "Mira"].enumerated() {
            for view in views {
                let file = name + "-" + view + "-Rim.macpoly"
                var study = try Study(
                    input.appending(path: file), mira: i == 1, seed: UInt64(215 + i), options: Options())
                let initial = study.doc
                guard let coat = initial.materials.values.first(where: { $0.name == "Undercoat" }),
                    !initial.objects.values.contains(where: {
                        ["Soft hairline", "Layered part", "Swept fringe", "Taper"].contains($0.name)
                    })
                else { throw PolyCoreError.invalidOperation("Expected the original Portrait Studio groom") }
                try study.feather()
                try study.cover()
                try study.frameFace()
                if !study.mira { try study.taper() }
                study.doc.materials[coat.id]?.roughnessFactor = 0.94
                precondition(study.doc.grooms.count == initial.grooms.count + (study.mira ? 3 : 4))
                for (id, groom) in initial.grooms { precondition(study.doc.grooms[id] == groom) }
                for (id, object) in initial.objects { precondition(study.doc.objects[id] == object) }
                for (id, material) in initial.materials where id != coat.id {
                    precondition(study.doc.materials[id] == material)
                }
                try study.save(output.appending(path: file))
            }
        }
    }
}
