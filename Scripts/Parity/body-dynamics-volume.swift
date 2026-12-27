// A disposable post-skin experiment. Reuse the exact source poses from M5, M7 and M8.
import Foundation
import CoreGraphics
import ImageIO
import PolyCore
@testable import PolyEvaluation
import simd

typealias Point = SIMD3<Double>
private typealias Face = VolumeCage.Face

enum Study: String { case lean, seat, run }

struct Surface {
    let mesh: MeshHandle
    let matrix: simd_double4x4
    let points: [Point]

    init(_ handle: MeshHandle, _ world: simd_double4x4) {
        mesh = handle
        matrix = world
        points = handle.vertices.map { world.transformPoint(Point(pgVec3d: $0.position)) }
    }

    func replacing(_ p: [Point]) throws -> Surface {
        guard p != points else { return self }
        let inverse = matrix.inverse
        let local = p.indices.map { i in p[i] == points[i] ? Point(pgVec3d: mesh.vertices[i].position) : inverse.transformPoint(p[i]) }
        guard let updated = mesh.deformedKeepingFolds(to: local) else { throw VolumeCage.Failure.mismatchedPose }
        return Surface(updated, matrix)
    }

    func gaps(to top: Surface, in scene: DocumentSnapshot) throws -> [Double] {
        let index = try mesh.makeSurfaceIndex(targetToSource: matrix, documentID: scene.documentID).get()
        return top.points.map { p in
            let hit = index.nearest(to: p)!
            return hit.distance * (simd_dot(p - hit.point, hit.normal) < 0 ? -1000 : 1000)
        }
    }
}

private func triangles(_ mesh: MeshHandle) -> [Face] {
    let index = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
    var result = [Face]()
    for face in mesh.faces {
        let start = Int(face.cornerStart)
        let ids = (start..<start+Int(face.cornerCount)).map { index[mesh.corners[$0].vertexID]! }
        for i in 2..<ids.count { result.append([ids[0],ids[i-1],ids[i]]) }
    }
    return result
}

// Transfer a bounded displacement only to fitted vertices that already follow a helper.
// Compile a fixed stencil in bind space, including zero-displacement rim samples.
private struct Link {
    let point: Int
    let weights: [(Int, Double)]
    let limit: Double
}

private func stencil(_ body: Surface, _ top: Surface, _ garment: [Double], _ cage: VolumeCage) -> [Link] {
    let nearby = Set(cage.triangles.flatMap { [$0.x,$0.y,$0.z] }).sorted()
    return garment.indices.compactMap { j in
        guard garment[j] > 0 else { return nil }
        let closest = nearby.map { ($0, simd_distance_squared(top.points[j],body.points[$0])) }
            .sorted { $0.1 < $1.1 }.prefix(4)
        guard let first = closest.first, first.1 < 0.08 * 0.08 else { return nil }
        let relative = closest.map { ($0.0, 1/($0.1 + 1e-7)) }
        let total = relative.reduce(0.0) { $0 + $1.1 }
        return Link(point: j, weights: relative.map { ($0.0, $0.1 / total) }, limit: garment[j] * 0.006)
    }
}

func capture(_ source: DocumentSnapshot, _ meshes: [(ObjectID,Surface)], frame: Int,
                     url: URL, center: Point, study: Study) throws {
    // Display the actual post-skin result exactly once. Keep unrelated scene objects animated.
    var copy = source
    for (id, surface) in meshes {
        var data = copy.objects[id]!.kind.meshData!
        data.skinBinding = nil
        data.shapeKeys = []
        data.faceControls = []
        data.blinking = nil
        copy.meshes[data.meshID] = surface.mesh
        copy.objects[id]!.kind = .mesh(data)
    }
    let half = study == .seat ? Point(0.70,0.85,0.6) : Point(0.56,0.68,0.54)
    let image = try StudioSoftwarePreview.draw(copy, frame: frame, azimuth: study == .seat ? 97 : 61,
        region: BoundingBox3d(min: center-half,max: center+half), width: 420, height: 512)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    precondition(CGImageDestinationFinalize(dest))
}

func volumeStudy(reference: DocumentSnapshot, moving: DocumentSnapshot, bodyID: ObjectID, rigID: SkeletonID,
                 output: URL, study: Study, support: Double = 0) throws {
    let args = CommandLine.arguments
    let clip = moving.renderSettings.activeClipID!
    let shirt = moving.objectOrder.first { moving.objects[$0]?.garment?.kind == .shirt }!
    let rig = moving.skeletons[rigID]!
    let human = try HumanBones(rig)
    let first = reference.skeletons[rigID]!.joints.count
    func binding(_ id: ObjectID) -> (MeshHandle,[Double]) {
        let data = moving.objects[id]!.kind.meshData!
        let mesh = moving.meshes[data.meshID]!
        let weights = data.skinBinding!.vertexWeights
        let shares = mesh.vertices.map { v in
            weights[v.id]!.shares.reduce(0.0) { $0 + (Int($1.bone) >= first ? Double($1.share) : 0) }
        }
        return (mesh,shares)
    }
    let (skin, weights) = binding(bodyID)
    let (cloth, clothWeights) = binding(shirt)
    let cage = try VolumeCage(influence: weights, triangles: triangles(skin))
    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: moving, pose: EvaluatedPose())
    let links = stencil(Surface(skin,worlds[bodyID]!), Surface(cloth,worlds[shirt]!), clothWeights, cage)
    let topFaces = triangles(cloth).filter { clothWeights[$0.x] + clothWeights[$0.y] + clothWeights[$0.z] > 0 }
    let rim = Set(cage.triangles.flatMap { [$0.x,$0.y,$0.z] }.filter { weights[$0] == 0 })
    let seat = study == .seat ? 0.45 : nil
    let sample: [Int]
    switch study {
    case .lean: sample = [0,15,26,38,48,62,73,80,105]
    case .seat: sample = [0,8,24,30,33,34,38,43,48,54,60]
    case .run: sample = [0,5,10,17]
    }
#if PRESSURE_STUDY
    let frames = study == .run ? Array(0...17) : Array(0...22)
    let selected = args.contains("--sample") ? frames.filter { [0,5,10,14,16,17,20,22].contains($0) } : frames
    var trial = try PressureStudy(cloth: cloth, weights: weights, clothWeights: clothWeights,
                                  bodyFaces: cage.triangles, topFaces: topFaces, output: output, support: support)
#else
    let selected = args.contains("--sample") ? sample : Array(0...moving.clips[clip]!.endFrame)
#endif
    print(study.rawValue, "patch sizes", cage.patches.map { $0.points.count }, "rim", rim.count, "top links", links.count)
    var csv = "frame,boneML,cageML,boneMM,cageMM,correctionMM,tangentMM,rimMM,fixedMM,flips,topMM,insideBefore,insideAfter,newNear,worstMM,remote,seatAddedMM,fallback,solveMS,compressionMM\n"
    for frame in selected {
        func evaluate(_ doc: DocumentSnapshot) throws -> (Surface, Surface, Point) {
            let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip, frame: frame)
            let m = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: pose)
            let solved = SkinningEvaluator.evaluateSkeleton(doc.skeletons[rigID]!, pose: pose,
                                                            objectWorldMatrices: m, curves: doc.rigCurves)
            func bent(_ id: ObjectID) -> Surface {
                let mesh = SceneEvaluator.posedMesh(id, snapshot: doc, pose: pose, quality: .full,
                    matrices: m, skeletons: [rigID: solved])!
                return Surface(mesh, m[id]!)
            }
            let joint = study == .lean ? human.chest : human.hips
            let center = solved.jointWorldMatrices[joint]!.transformPoint(.zero)
            return (bent(bodyID),bent(shirt),center)
        }
#if PRESSURE_STUDY
        let (original,restTop,_) = try evaluate(reference)
#else
        let (original,_,_) = try evaluate(reference)
#endif
        let (body,top,anchor) = try evaluate(moving)
        let baseline = original.points, p = body.points
        let start = DispatchTime.now().uptimeNanoseconds
        let result = try cage.solve(reference: baseline, bones: p, seat: seat)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        let corrected = try body.replacing(result.positions)
        let q = corrected.points
        var fitted = top.points
        for link in links {
            var shift = Point.zero
            for (i,f) in link.weights { shift += (q[i]-p[i]) * f }
            fitted[link.point] += shift * min(1, link.limit / max(1e-12, simd_length(shift)))
        }
        let garment = try top.replacing(fitted)
        let before = try body.gaps(to: top, in: moving)
        let after = try corrected.gaps(to: garment, in: moving)
        let origin = baseline[cage.mobile[0]]
        let raw = VolumeCage.volume(baseline,cage.triangles,origin: origin)
        func delta(_ vertices: [Point]) -> Double {
            (VolumeCage.volume(vertices,cage.triangles,origin: origin) - raw) * 1e6
        }
        var tangent = 0.0, fixed = 0.0, compression = 0.0, intrusion = 0.0
        for i in p.indices {
            let d = q[i]-p[i]
            if weights[i] == 0 { fixed = max(fixed,simd_length(d)); continue }
            let n = result.normals[i]
            tangent = max(tangent,simd_length(d - n * simd_dot(n,d)))
            compression = max(compression,simd_dot(baseline[i]-q[i],n))
            if let seat { intrusion = max(intrusion,min(p[i].y,seat)-q[i].y) }
        }
        for i in fitted.indices where clothWeights[i] == 0 {
            fixed = max(fixed,simd_distance(garment.points[i],top.points[i]))
        }
        func peak(_ a: [Point], _ b: [Point]) -> Double {
            a.indices.reduce(0.0) { max($0,simd_distance(a[$1],b[$1])) } * 1000
        }
        func flips(_ a: [Point], _ b: [Point], _ faces: [Face]) -> Int {
            faces.filter { f in simd_dot(VolumeCage.normal(a,f),VolumeCage.normal(b,f)) < 0 }.count
        }
        let inverted = flips(p,q,cage.triangles) + flips(top.points,garment.points,topFaces)
        let border = rim.map { simd_distance(q[$0],baseline[$0]) * 1000 }.max() ?? 0
        let change = peak(p,q), clothChange = peak(top.points,garment.points)
        let added = after.indices.filter { before[$0] >= -0.01 && after[$0] < -0.01 }
        let near = added.filter { before[$0]-after[$0] <= change + clothChange + 0.01 }
        let worst = near.map { -after[$0] }.max() ?? 0
        let values: [Double] = [Double(frame),delta(p),delta(q),peak(p,baseline),peak(q,baseline),
            change,tangent*1000,border,fixed*1000,Double(inverted),clothChange,
            Double(before.filter { $0 < -0.01 }.count),Double(after.filter { $0 < -0.01 }.count),
            Double(near.count),worst,Double(added.count-near.count),intrusion*1000,result.fallback ? 1:0,
            elapsed,compression*1000]
        precondition(values.allSatisfy(\.isFinite) && fixed == 0 && border < 0.1 && inverted == 0 && intrusion < 1e-9)
        csv += values.map { String($0) }.joined(separator: ",") + "\n"
        try csv.write(to: output.appendingPathComponent("volume.csv"), atomically: true, encoding: .utf8)
#if PRESSURE_STUDY
        try trial.sample(frame: frame, scene: moving, bodyID: bodyID, shirt: shirt, anchor: anchor, study: study,
                         original: original, restTop: restTop, body: corrected, top: garment, gaps: after,
                         uncorrected: before)
#else
        if args.contains("--measure-only") { continue }
        let center = study == .seat ? Point(0,0.85,-0.12) : anchor + Point(0,study == .lean ? 0.06 : 0.34,0)
        for (k,pair) in [(body,top),(corrected,garment)].enumerated() {
            try capture(moving,[(bodyID,pair.0),(shirt,pair.1)], frame: frame,
                        url: output.appendingPathComponent("\(k)-\(frame).png"), center: center, study: study)
        }
#endif
    }
    print(selected.count, "post-skin frames, no scene or GLB export")
}
