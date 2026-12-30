import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

/// Offline check for two additive portrait controls on a saved Head II performance.
/// Checks the shape-key stage only. Skinning, modifiers, self-intersection and
/// times between samples are outside this test. Compile with -O, never -Ounchecked.
@main enum SurfaceCheck {
    typealias V = SIMD3<Double>
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    // Project twice the signed area onto the unedited triangle normal. As a
    // function of the two weights this is quadratic. Bilinear interpolation
    // of its corners reproduces the mixed term exactly. Each pure quadratic
    // can drop below its secant by at most one fourth its positive coefficient.
    // A positive lower bound certifies orientation on the whole unit square.
    // A nonpositive one is inconclusive and must be reviewed.
    static func bound(_ u: V, _ v: V, _ a: V, _ b: V, _ c: V, _ d: V) -> Double {
        let n = simd_cross(u, v)
        let scale = simd_dot(n, n)
        guard scale > 0, scale.isFinite else { return -.infinity }
        func projected(_ r: V, _ s: V) -> Double { simd_dot(n, simd_cross(r, s)) }
        let first = projected(u + a, v + b)
        let second = projected(u + c, v + d)
        let both = projected(u + a + c, v + b + d)
        let aa = projected(a, b), bb = projected(c, d)
        guard first.isFinite, second.isFinite, both.isFinite,
              aa.isFinite, bb.isFinite else { return -.infinity }
        return (min(scale, first, second, both) - 0.25 * (max(aa, 0) + max(bb, 0))) / scale
    }

    static func check(_ file: URL, _ first: String, _ second: String) throws {
        let read = try PackageReader().read(at: file)
        let scene = read.snapshot
        guard !read.requiresRepair, !scene.isReadOnly, let clip = scene.shownClip,
              clip.startFrame == 0, clip.endFrame == 72, clip.fps == 24 else {
            throw Failure("Expected a writable portrait with the 0–72 frame take at 24 fps.")
        }
        let heads = scene.objects.values.filter { $0.name == "Head II" }
        guard heads.count == 1, let data = heads[0].kind.meshData,
              let mesh = scene.meshes[data.meshID] else { throw Failure("Expected one Head II mesh.") }
        let keys = data.shownShapeKeys()
        let vertices = mesh.vertices
        let base = vertices.map { V($0.position.x, $0.position.y, $0.position.z) }
        let index = Dictionary(uniqueKeysWithValues: vertices.enumerated().map { ($1.id, $0) })
        func key(_ name: String) throws -> ShapeKey {
            let matches = keys.filter { $0.name == name }
            guard matches.count == 1, !matches[0].vertexDeltas.isEmpty else {
                throw Failure("Expected one nonempty control named \(name).")
            }
            return matches[0]
        }
        let one = try key(first), two = try key(second)
        guard one.id != two.id else { throw Failure("Select two distinct controls.") }
        let a = vertices.map { one.vertexDeltas[$0.id] ?? .zero }
        let b = vertices.map { two.vertexDeltas[$0.id] ?? .zero }
        let rest = keys.filter { $0.id != one.id && $0.id != two.id }
        let deltas = try rest.map { k in
            try k.vertexDeltas.map { id, delta -> (Int, V) in
                guard let i = index[id] else { throw Failure("Unknown vertex on \(k.name).") }
                return (i, delta)
            }.sorted { $0.0 < $1.0 }
        }
        let corners = mesh.corners
        var triangles = [(Int, Int, Int)]()
        for face in mesh.faces {
            let start = Int(face.cornerStart)
            let count = Int(face.cornerCount)
            guard count == 3 || count == 4 else {
                throw Failure("Unsupported \(count)-sided portrait face.")
            }
            let rows = try (start..<start + count).map { corner -> Int in
                guard let i = index[corners[corner].vertexID] else { throw Failure("Missing corner vertex.") }
                return i
            }
            triangles.append((rows[0], rows[1], rows[2]))
            // A deformed quad can change diagonal as the expression moves.
            // Test both choices against the same diagonal in the unedited pose.
            if count == 4 {
                triangles.append((rows[0], rows[2], rows[3]))
                triangles.append((rows[1], rows[2], rows[3]))
                triangles.append((rows[1], rows[3], rows[0]))
            }
        }
        guard !triangles.isEmpty else { throw Failure("No triangles to check.") }
        var minimum = Double.infinity, frame = 0, triangle = 0
        for sample in 0...144 {
            let tick = TimeClock.frameToTicks(frame: sample, fps: 48)
            let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip.id, tick: tick)
            var p = base
            for (key, offsets) in zip(rest, deltas) {
                let weight = pose.shapeKeyWeights[key.id] ?? key.weight
                if weight != 0 {
                    for (i, delta) in offsets { p[i] += weight * delta }
                }
            }
            for (row, (i, j, k)) in triangles.enumerated() {
                let lo = bound(p[j]-p[i], p[k]-p[i], a[j]-a[i], a[k]-a[i], b[j]-b[i], b[k]-b[i])
                guard lo.isFinite, lo > 0 else {
                    throw Failure("Uncertified triangle \(row) at frame \(Double(sample)/2). Bound \(lo)")
                }
                if lo < minimum { minimum = lo; frame = sample; triangle = row }
            }
        }
        print(file.lastPathComponent, triangles.count, "triangles × 145 samples, minimum bound",
              minimum, "at frame", Double(frame)/2, "triangle", triangle)
    }

    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    static func run() throws {
        let x = V(1,0,0), y = V(0,1,0)
        precondition(bound(x, y, .zero, .zero, .zero, .zero) == 1)
        // Both endpoints have positive area. Halfway through, one edge has flipped.
        precondition(bound(x, y, -3*x, -1.5*y, .zero, .zero) < 0)
        precondition(bound(x, y, -0.6*x, .zero, -0.6*x, .zero) < 0)
        precondition(bound(x, y, -0.5*x, .zero, .zero, -0.5*y) == 0.25)
        let args = CommandLine.arguments
        guard args.count > 3 else { throw Failure("Usage: SurfaceCheck key1 key2 project.macpoly …") }
        for path in args.dropFirst(3) {
            try autoreleasepool { try check(URL(fileURLWithPath: path), args[1], args[2]) }
        }
    }
}
