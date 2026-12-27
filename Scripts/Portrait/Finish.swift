import Foundation
import PolyCore
import PolyStorage
import simd

// Work in head-local millimetres on the already combed guide paths.
enum Finish {
    static func crown(_ p: V, root: V, t: Double, random: V, part: Bool) -> V {
        let weight = ramp(74, 116, p.y) * ramp(0, 0.61, t)
        if weight == 0 { return p }
        let axis = V(16, 0, -104)
        let d = p - axis
        let r = hypot(d.x, d.z)
        let angle = 0.28 * bell(r / 64) * weight
        let twist = V(d.x * cos(angle) + d.z * sin(angle) - d.x, 0, d.z * cos(angle) - d.x * sin(angle) - d.z)
        let phase = 0.078 * root.x + 0.19 * root.z + 0.57 * sin(root.z * 0.12)
        let crest = sin(phase + 1.9 * t + random.z * 0.26)
        let side = ramp(-56, -29, root.x)
        let cross = (side * 2 - 1) * (7.5 + 2.1 * crest) * sin(t * 2.1)
        // A broad sloping arc keeps the tips from spiking above the part.
        // Nearby roots share a crest while individual tips vary.
        let crown = ramp(100, 131, p.y)
        let wave = sin(0.10 * p.z + 0.05 * p.x)
        let arch = 131 - 0.0025 * pow(p.x - 7, 2) - 0.0014 * pow(p.z + 77, 2)
        let height = (4 + 2.4 * crest + random.y * 1.2) * sin(t * 3.0) - 3.6 * t + 1.5 * wave
        let limit = max(0, p.y + height - arch)
        let tilt = 0.65 * crown * limit
        let depth = 2.3 * crest + 1.7 * random.x - 7 * t - 8 * crown
        let swept = p + twist + V(cross - 5 * crown, height - tilt, depth) * weight
        // Fan upper strands across the existing part. Stagger the crests
        // in depth to interrupt the specular band from the rim light.
        let ridge = sin(0.19 * root.z + 0.067 * root.x + 0.34 * random.z)
        let lock = ramp(0.04, 0.96, 0.5 + 0.5 * ridge)
        let drape = sin(Double.pi * pow(t, 0.85))
        let spread = ramp(81, 111, root.y) * ramp(-49, -23, root.x)
        let lift = part ? 4 + 8 * lock + random.x * 2 : 4.6 * ridge
        let roll = V(6 + 9 * lock, lift, 10 * ridge - 9)
        let sweep = sin(0.155 * p.x + 0.064 * p.z + 0.7 * sin(p.z * 0.084))
        let ripple = V(-5 + 1.6 * wave, 5.7 * sweep - 0.9 + 2 * wave, 3.2 * sweep)
        return swept + roll * (drape * spread * weight) + ripple * (crown * weight)
    }

    static func ends(_ p: V, tip: V, t: Double, random: V) -> V {
        let weight = ramp(40, 106, -p.y) * ramp(0, 0.75, t)
        if weight == 0 { return p }
        let center = V(0, 0, -101)
        let a = atan2(tip.x, tip.z - center.z)
        // Blend neighbouring locks continuously around the head. Hard
        // sectors leave visible spaces between bunches in profile.
        let lock = a + random.x * 0.082
        let radial = V(sin(lock), 0, cos(lock))
        let across = V(radial.z, 0, -radial.x)
        let phase = lock * 9 + 1.25 * sin(lock * 5) + 0.27 * random.y
        let side = abs(radial.x)
        let target =
            -119 + 3 * sin(phase) + 3 * cos(6 * lock) + 5 * random.x - 10 * side - 12 * radial.z + 3.2
            * sin(4 * lock)
        let last = ramp(0.48, 1, t)
        // Keep part of the original spread. The longest paths shorten
        // progressively so the tips still point down.
        let drop = (target - tip.y) * 0.73 * last
        let roll = sin(phase + 4 * t)
        let gather = sin(29 * lock + 0.6 * sin(lock * 7) + 0.5 * random.x)
        let bend = 8 * sin(4.7 * last + 0.56 * roll) - 6 * last + 3 * sin(14 * lock + 0.8 * roll)
        let depth = simd_dot(p - center, radial)
        let pull = 0.33 * (96 - depth) + bend + 5 * roll + random.z * 2.7
        return p + weight * (radial * pull + across * (2.3 * roll - 0.72 * gather + 2.4 * random.y) + V(0, drop, 0))
    }
}
@main enum FinishPortraits {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3 else {
            throw PolyCoreError.invalidOperation("Expected the refined portraits and a new directory")
        }
        let source = URL(fileURLWithPath: args[1])
        let output = URL(fileURLWithPath: args[2])
        let files = FileManager.default
        try files.createDirectory(at: output, withIntermediateDirectories: false)
        for file in ["CREDIT.md", "Infinite-Scan_License.txt"] {
            try files.copyItem(at: source.appending(path: file), to: output.appending(path: file))
        }
        let credit = output.appending(path: "CREDIT.md")
        let original = try String(contentsOf: credit, encoding: .utf8)
        try (original + "Reshaped the crown on Lee and the lower lengths on Mira.\n").write(
            to: credit, atomically: true, encoding: .utf8)
        for name in ["Lee", "Mira"] {
            let lee = name == "Lee"
            let layers = lee ? ["Scalp", "Hairline", "Part", "Layered part"] : ["Scalp", "Swept fringe"]
            var edits = [String: GroomResource]()
            var inputs = [String: GroomResource]()
            for view in ["front", "threeQuarter", "profile"] {
                let file = name + "-" + view + "-Rim.macpoly"
                var doc = try PackageReader().read(at: source.appending(path: file)).snapshot
                guard !doc.isReadOnly, doc.objects.values.contains(where: { $0.name == "Soft hairline" }) else {
                    throw PolyCoreError.invalidOperation("Expected editable refined portraits")
                }
                for layer in layers {
                    guard let host = doc.objects.values.first(where: { $0.name == layer }),
                        let data = host.kind.meshData, let mesh = doc.meshes[data.meshID],
                        let groom = doc.grooms[host.id], groom.shape == .plain
                    else {
                        throw PolyCoreError.invalidOperation("Missing plain groom on " + layer)
                    }
                    guard !groom.guides.isEmpty else {
                        throw PolyCoreError.invalidOperation("Expected populated guides on " + layer)
                    }
                    let lines = try groom.deformed(on: mesh, includeChildren: false)
                    var solved = [V]()
                    var rng = Noise(state: layer.utf8.reduce(747) { ($0 &* 31) &+ UInt64($1) })
                    for line in lines {
                        let root = line.points[0] / mm
                        let tip = line.points.last! / mm
                        let noise = V(rng.signed(), rng.signed(), rng.signed())
                        for (j, point) in line.points.enumerated() {
                            let t = Double(j) / Double(line.points.count - 1)
                            let p = point / mm
                            let q =
                                lee
                                ? Finish.crown(
                                    p, root: root, t: t, random: noise,
                                    part: layer == "Layered part" || layer == "Part")
                                : Finish.ends(p, tip: tip, t: t, random: noise)
                            solved.append(q * mm)
                        }
                    }
                    let styled = try groom.applyingSolvedGuides(solved, on: mesh)
                    guard styled != groom, styled.segmentCount == groom.segmentCount else {
                        throw PolyCoreError.invalidOperation("Unexpected guide layout on " + layer)
                    }
                    precondition(styled.guides.map(\.root) == groom.guides.map(\.root))
                    if let prior = edits[layer], prior != styled || inputs[layer] != groom {
                        throw PolyCoreError.invalidOperation("Different guide geometry on " + layer)
                    }
                    edits[layer] = styled
                    inputs[layer] = groom
                    doc.grooms[host.id] = styled
                }
                doc.documentID = DocumentID()
                let url = output.appending(path: file)
                _ = try PackageWriter().write(snapshot: doc, to: url)
                let back = try PackageReader().read(at: url).snapshot
                precondition(
                    !back.isReadOnly && back.grooms == doc.grooms && back.objects == doc.objects
                        && back.materials == doc.materials)
                print("Reopened", file)
            }
        }
    }
}
