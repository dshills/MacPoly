// Whole- and half-frame agreement across independently built Studio graphs.
import Foundation
import PolyCore
@testable import PolyEvaluation
import PolyExchange
import PolyStorage
import simd
import ImageIO

typealias V = SIMD3<Double>
typealias Rest = SIMD3<Float>
func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw PolyCoreError.invalidOperation(message) }
}

struct Playback {
    let scene: DocumentSnapshot
    let clip: AnimationClip
    let rig: SkeletonResource
    let body: ObjectID
    let objects: [ObjectID]
    let keys: [ShapeKey]
    let probes: [Int]
    let helpers: [Int]

    init(_ scene: DocumentSnapshot, _ id: ClipID, like original: Playback? = nil) throws {
        self.scene = scene
        clip = scene.clips[id]!
        let body = scene.objects.values.first { obj in
            obj.kind.meshData?.shapeKeys.contains { $0.name == "eyeBlinkLeft" } == true
        }!
        self.body = body.id
        let data = body.kind.meshData!
        keys = data.shapeKeys.filter { $0.name.hasPrefix("eye") }
        let rig = scene.skeletons[data.skinBinding!.skeletonID]!
        self.rig = rig
        if let original {
            let map = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($1.name, $0) })
            probes = original.probes.map { map[original.rig.joints[$0].name]! }
            helpers = original.helpers.map { map[original.rig.joints[$0].name]! }
            objects = [body.id] + original.objects.dropFirst().map { source in
                let name = original.scene.objects[source]!.name
                return scene.objects.values.first { $0.name == name && $0.kind.meshData != nil }!.id
            }
        } else {
            let human = try HumanBones(rig)
            probes = [human.head, human.chest, human.hips, human.left.upperArm, human.left.hand,
                      human.right.hand, human.left.thigh, human.right.thigh].map { id in
                rig.joints.firstIndex { $0.id == id }!
            }
            helpers = rig.bodyDynamics!.map { link in rig.joints.firstIndex { $0.id == link.joint }! }
            objects = [body.id, scene.objects.values.first { $0.garment?.kind == .shirt }!.id] + scene.hair(on: body.id)
        }
    }

    var steps: [Int] { Array(0...((clip.endFrame - clip.startFrame) * 2)) }

    func sample(_ half: Int, surfaces: Bool) throws -> Sample {
        let frame = clip.startFrame + half / 2
        let t = clip.tick(atFrame: frame)
        let tick = half.isMultiple(of: 2) ? t : t + (clip.tick(atFrame: frame + 1) - t) / 2
        let evaluation = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: tick)
        try require(evaluation.diagnostics.isEmpty, "\(clip.name) evaluation failed at \(half)/2")
        let pose = evaluation.pose
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
        let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds, curves: scene.rigCurves)
        let matrices = solved.jointWorldMatrices
        var result = Sample()
        for key in keys { result.weights[key.name] = pose.shapeKeyWeights[key.id] ?? key.weight }
        for (j, i) in probes.enumerated() {
            let world = matrices[rig.joints[i].id]!
            for p in [V.zero, V(0.08,0,0), V(0,0.12,0.1)] {
                result.points[j == 0 ? "head" : "pose", default: []].append(world.transformPoint(p))
            }
        }
        for i in helpers {
            let joint = rig.joints[i]
            let anchor = matrices[joint.parentJointID!]!.transformPoint(joint.restLocalTransform.translation)
            let shift = matrices[joint.id]!.transformPoint(.zero) - anchor
            result.points["helpers", default: []].append(shift)
        }
        if surfaces {
            for id in objects {
                let mesh = SceneEvaluator.posedMesh(id, snapshot: scene, pose: pose, quality: .full,
                    matrices: worlds, skeletons: [rig.id: solved])!
                defer { withExtendedLifetime(mesh) {} }
                let world = worlds[id]!
                result.surfaces.append(mesh.vertices.map { world.transformPoint(V(pgVec3d: $0.position)) })
            }
        }
        return result
    }
}

struct Sample {
    var weights = [String: Double]()
    var points = [String: [V]]()
    var surfaces = [[V]]()
}

// Match by shared rest position, excluding ambiguous coincident vertices. The
// GLB can omit covered geometry and duplicate UV seams. Check every matched copy.
struct SurfaceMap {
    var pairs = [(Int, Int, Int, String)]()
    init(_ lhs: Playback, _ rhs: Playback) throws {
        for (part, source) in lhs.objects.enumerated() {
            let data = lhs.scene.objects[source]!.kind.meshData!
            let mesh = lhs.scene.meshes[data.meshID]!
            let target = rhs.scene.objects[rhs.objects[part]]!.kind.meshData!
            let other = rhs.scene.meshes[target.meshID]!
            defer { withExtendedLifetime((mesh, other)) {} }
            let labels = ["body", "shirt", "hair"]
            var tags = [UInt64: String]()
            if part == 0 {
                let slots = data.materialSlots.map { $0.flatMap { lhs.scene.materials[$0]?.name } ?? "" }
                for face in mesh.faces {
                    let name = slots[Int(face.materialSlot)]
                    guard [CharacterBody.Part.eyeWhites, .pupils, .eyes].contains(where: { name.hasSuffix(" " + $0.title) }) else { continue }
                    for i in face.cornerStart..<(face.cornerStart + face.cornerCount) {
                        tags[mesh.corners[Int(i)].vertexID] = "socket"
                    }
                }
                for key in lhs.keys where key.name.hasPrefix("eyeBlink") {
                    for (id, delta) in key.vertexDeltas where simd_length(delta) > 1e-6 && tags[id] == nil {
                        tags[id] = "lids"
                    }
                }
            }
            let vertices = mesh.vertices
            var lookup = [Rest: Int]()
            for (i, v) in vertices.enumerated() {
                let p = Rest(V(pgVec3d: v.position))
                lookup[p] = lookup[p] == nil ? i : -1
            }
            let base = pairs.count
            for (i, v) in other.vertices.enumerated() {
                guard let j = lookup[Rest(V(pgVec3d: v.position))], j >= 0 else { continue }
                pairs.append((part, j, i, tags[vertices[j].id] ?? labels[min(part, 2)]))
            }
            try require(pairs.count > base, "No matching \(labels[min(part, 2)]) surface")
        }
        for tag in ["socket", "lids", "body", "shirt"] {
            try require(pairs.contains { $0.3 == tag }, "Missing \(tag) probes")
        }
    }
}

struct Errors {
    var peak = [String: Double]()
    mutating func compare(_ a: Sample, _ b: Sample, _ map: SurfaceMap? = nil) throws {
        for name in Set(a.weights.keys).union(b.weights.keys) {
            let d = abs((a.weights[name] ?? 0) - (b.weights[name] ?? 0))
            try require(d.isFinite, "Invalid weight")
            let key = name.hasPrefix("eyeBlink") ? "blink" : "gaze"
            peak[key] = max(d, peak[key] ?? 0)
        }
        for (key, points) in a.points {
            try require(points.count == b.points[key]?.count, "Joint count changed")
            for (p,q) in zip(points,b.points[key]!) { try add(key, p, q) }
        }
        if let map {
            for (part,i,j,tag) in map.pairs { try add(tag, a.surfaces[part][i], b.surfaces[part][j]) }
        }
    }
    mutating func add(_ key: String, _ p: V, _ q: V) throws {
        let d = simd_distance(p,q) * 1000
        if !d.isFinite { throw PolyCoreError.invalidOperation("Invalid \(key) position") }
        peak[key] = max(d, peak[key] ?? 0)
    }
}

func save(_ image: CGImage, _ url: URL) throws {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    try require(CGImageDestinationFinalize(dest), "Image write failed")
}

func render(_ player: Playback, _ recipe: StudioCharacter, _ frame: Int, _ url: URL) throws {
    let pose = AnimationEvaluator.evaluate(snapshot: player.scene, clipID: player.clip.id, frame: frame)
    let head = player.rig.joints[player.probes[0]].id
    let solved = SkinningEvaluator.evaluateSkeleton(player.rig, pose: pose, inOwnSpace: true)
    let placed = solved.jointWorldMatrices[head]! * player.rig.restWorldMatrices()[head]!.inverse
    let eye = placed.transformPoint([0,recipe.height * (1 - recipe.head * 0.54),0])
    var scene = player.scene
    scene.renderSettings.activeClipID = player.clip.id
    for portrait in [false,true] {
        let center = portrait ? eye : eye - V(0,0.51,0)
        let radius = portrait ? V(0.168,0.21,0.17) : V(0.69,0.8625,0.7)
        let image = try StudioSoftwarePreview.draw(scene, frame: frame, azimuth: -6,
            region: BoundingBox3d(min: center - radius, max: center + radius), width: 384, height: 480)
        let file = String(format: "%@-%03d.png", portrait ? "detail" : "body", frame)
        try save(image, url.appending(path: file))
    }
}

func produce(_ name: String, _ recipe: StudioCharacter, _ root: URL, _ movie: Bool, control: StudioCharacter? = nil) throws {
    let out = root.appending(path: name)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let file = out.appending(path: name + ".mpcharacter")
    try recipe.encoded().write(to: file)
    let read = try StudioCharacter.read(Data(contentsOf: file))
    try require(recipe == read, "Recipe changed")
    var preview = StudioCharacter.Preview()
    let source = try preview.prepare(recipe, animated: true)
    let a = try Playback(source.scene, source.clipID!)
    print(name, a.clip.name, a.steps.count, a.rig.joints.count, a.helpers.map { a.rig.joints[$0].name })
    fflush(nil)
    let images = out.appending(path: "preview")
    try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
    if movie {
        for frame in a.clip.startFrame...a.clip.endFrame { try render(a, recipe, frame, images) }
    }
    let base = DocumentSnapshot.makeEmpty()
    let made = try read.make(in: base)
    let scene = try DocumentReducer.apply(command: made.command, to: base, selection: .init()).get().snapshot
    let inserted = try Playback(scene, made.clipID!)
    let package = out.appending(path: name + ".macpoly")
    _ = try PackageWriter().write(snapshot: scene, to: package)
    let reopened = try PackageReader().read(at: package).snapshot
    try require(scene.semanticHash() == reopened.semanticHash(), "Native document changed")
    let saved = try Playback(reopened, made.clipID!)
    let delivered = try StudioDelivery.export(reopened, bodyID: made.bodyID)
    let glb = out.appending(path: name + ".glb")
    try delivered.data.write(to: glb)
    try delivered.report.write(to: out.appending(path: "delivery.txt"), atomically: true, encoding: .utf8)
    let imported = try GLBImporter.importGLB(data: Data(contentsOf: glb)).snapshot
    let clip = imported.clips.values.first { $0.name == inserted.clip.name }!
    let b = try Playback(imported, clip.id, like: saved)
    if movie {
        let folder = out.appending(path: "reimport")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for frame in a.clip.startFrame...a.clip.endFrame { try render(b, recipe, frame, folder) }
    }
    if let control {
        try verifyPortrait(recipe, control, a, inserted, saved, b, out: out)
    }
    var fresh = StudioCharacter.Preview()
    let reread = try fresh.prepare(read, animated: true)
    let draft = try Playback(reread.scene, reread.clipID!)
    try audit(name, recipe, &preview, a, [draft, inserted, saved, b], out)
}

func audit(_ name: String, _ recipe: StudioCharacter, _ preview: inout StudioCharacter.Preview,
           _ a: Playback, _ players: [Playback], _ out: URL) throws {
    let labels = ["recipe", "insert", "package", "glb"]
    let steps = a.steps
    let projected = recipe.faceKeys(last: a.clip.endFrame)
    let wink = projected.first { $0.pose.lidL == 1 }?.frame
    let expected = recipe.upperBodyDynamics != nil ? (recipe.breastDynamics == nil ? 10 : 12) : 2
    try require(a.helpers.count == expected && (!recipe.wearsHair || a.objects.count == 3), "Unexpected rig")
    let helperNames = a.helpers.map { a.rig.joints[$0].name }
    var reference = [Sample]()
    var lines = ["frame,lidL,lidR,gaze,headX,headY,headZ," + helperNames.joined(separator: ",")]
    var leftPeak = 0.0, peakIndex = 0, maxGaze = 0.0
    for i in steps {
        let sample = try a.sample(i, surfaces: true)
        let left = sample.weights["eyeBlinkLeft"]!, right = sample.weights["eyeBlinkRight"]!
        let gaze = sample.weights.filter { $0.key.hasPrefix("eyeLook") }.values.max() ?? 0
        maxGaze = max(gaze, maxGaze)
        if left > leftPeak { leftPeak = left; peakIndex = i }
        if wink != nil {
            let lo = recipe.facePose(frame: i / 2, last: a.clip.endFrame).lidL
            let hi = recipe.facePose(frame: (i + 1) / 2, last: a.clip.endFrame).lidL
            try require(abs(left - (lo + hi) / 2) < 1e-8 && right == 0, "Authored lids changed at \(i)/2")
        } else {
            try require(left == right, "Unkeyed lids disagree")
        }
        let head = sample.points["head"]![0]
        let measurements = [Double(i)/2, left, right, gaze, head.x, head.y, head.z]
            + sample.points["helpers"]!.map { simd_length($0) * 1000 }
        lines.append(measurements.map { String($0) }.joined(separator: ","))
        reference.append(sample)
    }
    if let wink {
        try require(peakIndex == 2 * wink && leftPeak == 1, "Lost wink")
        // Natural eye yaw uses both the positive and opposing blend shape.
        // Recover the signed angle independently from the two channels.
        for left in [true, false] {
            let forward = left ? "eyeLookOutLeft" : "eyeLookInRight"
            let back = left ? "eyeLookInLeft" : "eyeLookOutRight"
            let keys = recipe.eyeKeys(left: left, last: a.clip.endFrame)
            try require(keys.count == 3, "Missing gaze cues")
            for key in keys {
                let weights = reference[2 * key.frame].weights
                let sine = (weights[forward]! - weights[back]!) * sin(0.34)
                try require(abs(asin(sine) / 0.34 - key.cue.gaze.x) < 1e-8, "Gaze changed at \(key.frame)")
            }
        }
    } else if recipe.motion == .idle {
        try require(leftPeak == 1, "Missing automatic blink")
    }
    try lines.joined(separator: "\n").write(to: out.appending(path: "motion.csv"), atomically: true, encoding: .utf8)
    print(name, "peak lid frame", Double(peakIndex)/2, leftPeak, "gaze", maxGaze)
    var results = [String: [String: Double]]()
    var counts = [String: [String: Int]]()
    // Fixed seed, Fisher-Yates. All frames appear exactly once per pass.
    var order = steps
    var seed: UInt64 = 20261227
    for i in order.indices.reversed() where i > 0 {
        seed = seed &* 6364136223846793005 &+ 1
        order.swapAt(i, Int((seed >> 32) % UInt64(i + 1)))
    }
    for (j,p) in ([a] + players).enumerated() {
        let stage = j == 0 ? "preview" : labels[j-1]
        try require(p.steps == steps && p.clip.preciseFPS == a.clip.preciseFPS, "Timing changed for \(stage)")
        let map = try SurfaceMap(a,p)
        counts[stage] = Dictionary(grouping: map.pairs, by: { $0.3 }).mapValues { $0.count }
        var differences = Errors(), seeks = Errors()
        var samples = [Sample]()
        for i in steps {
            var value = j == 0 ? reference[i] : try p.sample(i, surfaces: true)
            if j != 0 { try differences.compare(reference[i], value, map) }
            value.surfaces = []
            samples.append(value)
        }
        for i in Array(steps.reversed()) + order {
            try seeks.compare(samples[i], p.sample(i, surfaces: false))
        }
        results[stage] = differences.peak
        results[stage + "Seek"] = seeks.peak
        print(name, stage, differences.peak, "seek", seeks.peak.values.max() ?? 0)
        fflush(nil)
    }
    // An actual editable draft, one changed control, then restore through the same preview cache.
    var edited = recipe
    if wink != nil {
        var pose = edited.baseFacePose
        pose.lidL = 0.35
        try edited.editFace(.replace(pose), frame: 30, last: 60)
    } else if recipe.upperBodyDynamics != nil {
        edited.upperBodyDynamics?.breathing = .off
    } else if recipe.motion == .idle {
        edited.autoBlink = false
    } else {
        edited.speed = 1.25
    }
    let changed = try preview.prepare(edited, animated: true)
    let change = try Playback(changed.scene, changed.clipID!)
    let again = try preview.prepare(recipe, animated: true)
    let restored = try Playback(again.scene, again.clipID!)
    let map = try SurfaceMap(a, restored)
    var reset = Errors(), effect = Errors()
    for i in order {
        try reset.compare(reference[i], restored.sample(i, surfaces: true), map)
        if change.steps == steps {
            try effect.compare(reference[i], change.sample(i, surfaces: false))
        }
    }
    if change.steps == steps {
        let field = wink != nil || recipe.upperBodyDynamics == nil ? "blink" : "helpers"
        try require((effect.peak[field] ?? 0) > 1e-5, "Edit was ineffective")
        try require(effect.peak["head"] == 0 && effect.peak["pose"] == 0, "Edit changed skeleton")
        if field == "blink" { try require(effect.peak["helpers"] == 0, "Face altered helpers") }
    }
    results["restore"] = reset.peak
    results["editDelta"] = effect.peak
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    try encoder.encode(counts).write(to: out.appending(path: "matches.json"))
    try encoder.encode(results).write(to: out.appending(path: "errors.json"))
    for (stage, fields) in results where stage != "editDelta" {
        for (key, error) in fields {
            let limit = stage == "glb" ? (["gaze","blink"].contains(key) ? 1e-5 : 0.01) : 1e-9
            try require(error <= limit, "\(name) \(stage) \(key) drift \(error)")
        }
    }
    print("PASS", name, steps.count, "times per stage")
    fflush(nil)
}

@main struct Performance {
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("Performance review failed · \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        let arguments = CommandLine.arguments
        let root = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let recipes = try performanceRecipes()
        let movie = arguments.contains("--movie")
        let requested = arguments.dropFirst(2).filter { $0 != "--movie" }
        if requested.first == "--styled" {
            guard requested.count == 2 else { throw PolyCoreError.invalidOperation("Supply the shared styled Theo or Robin recipe.") }
            let data = try Data(contentsOf: URL(fileURLWithPath: requested[1]))
            let recipe = try StudioCharacter.read(data)
            let canonical = try recipe.encoded()
            try require(data == canonical && recipe.version == 7, "Expected the canonical shared v7 portrait")
            let name = recipe.name == "Theo" ? "Styled" : "RobinStyled"
            let raw = recipes[name == "Styled" ? "Combined" : "Reach"]!
            guard var fields = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw PolyCoreError.invalidOperation("Expected a portrait recipe")
            }
            try require(fields.removeValue(forKey: "portraitMaterials") as? Bool == true, "Missing portrait setting")
            fields["version"] = raw.version
            let original = try StudioCharacter.read(JSONSerialization.data(withJSONObject: fields))
            try require(original == raw, "Choose the original combined Theo or Robin Reach with portrait enabled")
            try produce(name, recipe, root, movie, control: raw)
        } else {
            let names = requested.isEmpty ? ["Jump","Idle","Walk","Reach","Combined","Breathing","Retimed"] : requested
            for name in names {
                guard let recipe = recipes[name] else { throw PolyCoreError.invalidOperation("Unknown fixture \(name)") }
                try produce(name,recipe,root,movie)
            }
        }
    }
}
