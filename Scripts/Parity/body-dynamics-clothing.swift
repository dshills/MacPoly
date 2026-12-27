// M10. Compare the existing one-way M9 result with body and cloth reacting to each other.
import Foundation
import PolyCore
@testable import PolyEvaluation
import simd

struct PressureStudy {
    typealias Kind = LayerPressure.Kind
    typealias Tri = VolumeCage.Face
    let bodyFaces, topFaces: [Tri]
    let active: [Int]
    let weights, clothWeights: [Double]
    let output: URL
    let support: Double
    let layers: [Kind]
    let cut: [Tri]
    let trim: Set<Int>
    let left: Set<Int>
    let args = CommandLine.arguments
    var csv = "frame,support,oneMM,twoMM,bodyMM,clothMM,before,after,newNear,worstNewMM,remote,trimBefore,trimAfter,pressing,passes,residualMM,panelGapMM,flips,fixedMM,fallback,m9WorstMM,baselineWorstMM,ms,runControlBeforeMM,runControlAfterMM,onePanelGapMM,panelShiftMM\n"

    init(cloth: MeshHandle, weights: [Double], clothWeights: [Double],
         bodyFaces: [Tri], topFaces: [Tri], output: URL, support: Double) throws {
        self.weights = weights
        self.clothWeights = clothWeights
        self.bodyFaces = bodyFaces
        self.topFaces = topFaces
        self.output = output
        self.support = support
        active = clothWeights.indices.filter { clothWeights[$0] > 0 }
        let index = Dictionary(uniqueKeysWithValues: cloth.vertices.enumerated().map { ($1.id,$0) })
        var border = Set<Int>()
        for face in cloth.faces where face.materialSlot != 0 {
            for j in 0..<Int(face.cornerCount) {
                border.insert(index[cloth.corners[Int(face.cornerStart)+j].vertexID]!)
            }
        }
        trim = border
        left = Set(cloth.vertices.indices.filter { cloth.vertices[$0].position.x > 0 })
        // Keep the trial lining on the trunk. A sleeve needs a separate pattern
        // around its armhole and must not be joined to the waist across the armpit.
        let blouse = args.contains("--blouse")
        let front = args.contains("--run") || blouse
        let trunk = Set(cloth.vertices.indices.filter {
            let p = cloth.vertices[$0].position
            // Keep panels clear of the button band, pleats and their turned edges.
            if blouse && abs(p.x) < 0.034 { return false }
            return front ? abs(p.x) < 0.13 && p.z > 0.02 : abs(p.x) < 0.17
        })
        cut = topFaces.filter { f in
            [f.x,f.y,f.z].allSatisfy { clothWeights[$0] > 0 && !border.contains($0) && trunk.contains($0) }
        }
        let choices = [args.contains("--loose"),args.contains("--stack"),args.contains("--swap")]
        guard choices.filter({ $0 }).count <= 1 else { throw LayerPressure.Failure.invalidStack }
        if choices[0] { layers = [.loose] }
        else if choices[1] { layers = [.lining,.loose,.overlap] }
        else if choices[2] { layers = [.lining,.overlap,.loose] }
        else { layers = [] }
        guard layers.isEmpty || !cut.isEmpty else { throw LayerPressure.Failure.invalidStack }
    }

    mutating func sample(frame: Int, scene: DocumentSnapshot, bodyID: ObjectID, shirt: ObjectID,
                         anchor: Point, study: Study, original: Surface, restTop: Surface,
                         body: Surface, top: Surface, gaps: [Double], uncorrected: [Double]) throws {
        try Task.checkCancellation()
        let started = DispatchTime.now().uptimeNanoseconds
        let rest = try original.gaps(to: restTop, in: scene)
        let index = try body.mesh.makeSurfaceIndex(targetToSource: body.matrix, documentID: scene.documentID).get()
        // Skinning can split folded faces. Use the indexed posed mesh's own corner IDs.
        let ids = Dictionary(uniqueKeysWithValues: body.mesh.vertices.enumerated().map { ($1.id,$0) })
        let corners = Dictionary(uniqueKeysWithValues: body.mesh.corners.map { ($0.id,ids[$0.vertexID]!) })
        var pull = [Point](repeating: .zero, count: weights.count)
        var shares = [Double](repeating: 0, count: weights.count)
        var next = top.points
        let panels = try PanelStack(cut: cut, layers: layers, cloth: top, left: left)
        var beforePanels = panels.positions, afterPanels = panels.positions
        var passes = 0, pressing = 0, residual = 0.0, fallback = false
        let strength = args.contains("--off") ? 0.0 : 1.0
        for j in active {
            let point = top.points[j]
            let hit = index.nearest(to: point)!
            let direction = hit.normal
            let height = gaps[j] / 1000
            let kind: Kind = args.contains("--blouse") ? .blouse : .shirt
            // Only resist lost ease. Never inflate a stationary shirt to an
            // arbitrary global thickness or pull cloth across from the far side.
            let goal = min(kind == .shirt ? 0.012 : 0.016, max(0,rest[j] / 1000))
            let coverage = min(1,clothWeights[j] * 8)
            let mobility = min(1,simd_distance(point,restTop.points[j]) / 0.0005)
            var samples = [LayerPressure.Layer(kind: kind, height: height, clearance: goal,
                                              coverage: gaps[j] < -1 ? 0 : coverage * mobility)]
            var stack = [Int]()
            var distance = 0.0
            for k in layers.indices where panels.coverage[k].contains(j) {
                let layer = layers[k]
                let rel = simd_dot(point - restTop.points[j],panels.normal[j]) * (1 - layer.follow)
                // Loose pieces follow less of the inward/outward travel.
                // Keep their free order at a minimum half-millimetre gap.
                distance += max(0.0005,layer.spacing - max(-0.002,rel))
                beforePanels[k][j] = point + panels.normal[j] * distance
                samples.append(.init(kind: layer,height: height + distance,clearance: layer.spacing,coverage: coverage))
                stack.append(k)
            }
            let response = try LayerPressure.solve(samples, mobility: 0.45, strength: strength)
            passes = max(passes,response.passes)
            residual = max(residual,response.residual)
            fallback = fallback || response.fallback
            if response.moves.contains(where: { abs($0) > 1e-8 }) { pressing += 1 }
            next[j] += direction * response.moves[0]
            for (n,k) in stack.enumerated() { afterPanels[k][j] = beforePanels[k][j] + panels.normal[j] * response.moves[n+1] }
            for k in 0..<3 {
                guard let i = corners[hit.cornerIDs[k]] else {
                    throw PolyCoreError.invalidOperation("Missing posed corner in pressure contact.")
                }
                let w = max(0,hit.barycentric[k])
                pull[i] += direction * (w * response.body)
                shares[i] += w
            }
        }
        var points = body.points
        for i in points.indices where shares[i] > 0 && weights[i] > 0 {
            let shift = pull[i] / max(1,shares[i])
            let bound = min(0.0015,0.006 * weights[i],0.3 * simd_distance(points[i],original.points[i]))
            points[i] += shift * min(1,bound / max(1e-12,simd_length(shift)))
        }
        // An immobile edge can constrain a mobile skin triangle. Project a
        // newly lost contact back onto the available barycentric degrees of
        // freedom, without translating a cuff or pushing unrelated body points.
        for j in gaps.indices where strength > 0 && clothWeights[j] == 0 && gaps[j] < -0.01
            && gaps[j] >= -1 && uncorrected[j] >= -0.01 {
            let hit = index.nearest(to: top.points[j])!
            var mobile = [(Int,Double)]()
            var remaining = (0.02 - gaps[j]) / 1000
            for k in 0..<3 {
                guard let i = corners[hit.cornerIDs[k]] else { throw LayerPressure.Failure.invalidStack }
                let w = hit.barycentric[k]
                remaining += simd_dot(points[i] - body.points[i],hit.normal) * w
                if weights[i] > 0 { mobile.append((i,w)) }
            }
            let total = mobile.reduce(0.0) { $0 + $1.1 * $1.1 }
            guard remaining > 0 && total > 1e-8 else { continue }
            for (i,w) in mobile {
                let bound = min(0.0015,0.006 * weights[i],0.3 * simd_distance(body.points[i],original.points[i]))
                let shift = (points[i] - body.points[i]) - hit.normal * (remaining * w / total)
                points[i] = body.points[i] + shift * min(1,bound / max(1e-12,simd_length(shift)))
            }
        }
        func flips(_ a: [Point], _ b: [Point], _ faces: [Tri]) -> Int {
            faces.filter { f in simd_dot(VolumeCage.normal(a,f),VolumeCage.normal(b,f)) <= 0 }.count
        }
        let inverted = flips(body.points,points,bodyFaces) + flips(top.points,next,topFaces)
        if inverted > 0 || fallback {
            fallback = true
            points = body.points
            next = top.points
            afterPanels = beforePanels
        }
        let pressed = try body.replacing(points)
        let fitted = try top.replacing(next)
        let final = try pressed.gaps(to: fitted, in: scene)
        let oneGap = try panels.check(one: beforePanels, two: beforePanels, base: top, scene: scene)
        let panelGap = try panels.check(one: beforePanels, two: afterPanels, base: fitted, scene: scene)
        func peak(_ a: [Point], _ b: [Point]) -> Double {
            a.indices.reduce(0.0) { max($0,simd_distance(a[$1],b[$1])) } * 1000
        }
        let moved = peak(pressed.points,body.points), outward = peak(fitted.points,top.points)
        let added = final.indices.filter { gaps[$0] >= -0.01 && final[$0] < -0.01 }
        let near = added.filter { gaps[$0]-final[$0] <= moved + outward + 0.01 }
        let worst = near.map { -final[$0] }.max() ?? 0
        let prior = gaps.indices.filter { uncorrected[$0] >= -0.01 && gaps[$0] < -0.01 }
        var fixed = 0.0
        for i in weights.indices where weights[i] == 0 { fixed = max(fixed,simd_distance(pressed.points[i],body.points[i])) }
        for i in clothWeights.indices where clothWeights[i] == 0 { fixed = max(fixed,simd_distance(fitted.points[i],top.points[i])) }
        let probe = prior.filter { gaps[$0] >= -1 }.min { gaps[$0] < gaps[$1] }
        if let j = probe { print("M9 near sample",j,"weight",clothWeights[j],"off",rest[j],"before",gaps[j],"after",final[j]) }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6
        let values: [Double] = [Double(frame),support,peak(body.points,original.points),peak(pressed.points,original.points),
            moved,outward,Double(gaps.filter { $0 < -0.01 }.count),Double(final.filter { $0 < -0.01 }.count),
            Double(near.count),worst,Double(added.count - near.count),
            Double(trim.filter { gaps[$0] < -0.01 }.count),Double(trim.filter { final[$0] < -0.01 }.count),
            Double(pressing),Double(passes),residual * 1000,panelGap,Double(inverted),fixed*1000,fallback ? 1:0,
            prior.map { -gaps[$0] }.max() ?? 0,max(0,-gaps.min()!),ms,probe.map { gaps[$0] } ?? 0,probe.map { final[$0] } ?? 0,oneGap,
            layers.indices.map { peak(beforePanels[$0],afterPanels[$0]) }.max() ?? 0]
        guard values.allSatisfy(\.isFinite), fixed == 0 else { throw LayerPressure.Failure.invalidStack }
        if strength == 0 { precondition(moved == 0 && outward == 0 && beforePanels == afterPanels && gaps == final) }
        try Task.checkCancellation()
        csv += values.map { String($0) }.joined(separator: ",") + "\n"
        try csv.write(to: output.appendingPathComponent("contact.csv"),atomically: true,encoding: .utf8)
        guard !args.contains("--measure-only") else { return }
        let center = anchor + Point(0,study == .lean ? 0.06 : 0.34,0)
        for (k,pair) in [(body,top),(pressed,fitted)].enumerated() {
            let layered = try panels.add(to: scene,wearer: bodyID,positions: k == 0 ? beforePanels : afterPanels)
            try capture(layered,[(bodyID,pair.0),(shirt,pair.1)],frame: frame,
                        url: output.appendingPathComponent("\(k)-\(frame).png"),center: center,study: study)
        }
    }
}
private struct PanelStack {
    typealias Tri = VolumeCage.Face
    let normal: [Point]
    let layers: [LayerPressure.Kind]
    let coverage: [Set<Int>]
    let faces: [[Tri]]
    let positions: [[Point]]

    init(cut: [Tri], layers: [LayerPressure.Kind], cloth: Surface, left: Set<Int>) throws {
        self.layers = layers
        positions = layers.map { _ in cloth.points }
        var normals = [Point](repeating: .zero,count: cloth.points.count)
        for f in cut {
            let n = VolumeCage.normal(cloth.points,f)
            for i in [f.x,f.y,f.z] { normals[i] += n }
        }
        normal = normals.map { simd_length_squared($0) > 1e-22 ? simd_normalize($0) : .zero }
        let sections = layers.map { kind in
            cut.filter { f in
                kind != .overlap || [f.x,f.y,f.z].allSatisfy { left.contains($0) }
            }
        }
        guard !sections.contains(where: { $0.isEmpty }) else { throw LayerPressure.Failure.invalidStack }
        faces = sections
        coverage = sections.map { Set($0.flatMap { [$0.x,$0.y,$0.z] }) }
    }

    func mesh(_ k: Int, _ p: [Point]) throws -> MeshHandle {
        let ids = coverage[k].sorted()
        let map = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1,UInt32($0)) })
        let indices = faces[k].flatMap { [map[$0.x]!,map[$0.y]!,map[$0.z]!] }
        return try MeshHandle.buildFromRaw(positions: ids.map { p[$0] },
            faceCornerCounts: Array(repeating: 3,count: faces[k].count),faceVertexIndices: indices).get().mesh
    }

    func check(one: [[Point]], two: [[Point]], base: Surface, scene: DocumentSnapshot) throws -> Double {
        var minimum = Double.infinity
        for k in layers.indices {
            for f in faces[k] {
                guard simd_dot(VolumeCage.normal(one[k],f),VolumeCage.normal(two[k],f)) > 0 else {
                    throw LayerPressure.Failure.invalidStack
                }
            }
            let lower = k == 0 ? base : try Surface(mesh(k-1,two[k-1]),matrix_identity_double4x4)
            let index = try lower.mesh.makeSurfaceIndex(targetToSource:lower.matrix,documentID:scene.documentID).get()
            for j in coverage[k] {
                let target = k == 0 || !coverage[k-1].contains(j) ? base.points[j] : two[k-1][j]
                let n = simd_normalize(one[k][j] - positions[k][j])
                let local = simd_dot(two[k][j] - target,n)
                minimum = min(minimum,local * 1000)
                if k == 0 || coverage[k-1].contains(j) {
                    let p = two[k][j], hit = index.nearest(to:p)!
                    let gap = hit.distance * (simd_dot(p-hit.point,hit.normal) < 0 ? -1000:1000)
                    if gap < -0.1 && gap < minimum { print("panel gap", k,j,gap,"local",local,"normal",simd_dot(n,hit.normal)) }
                    minimum = min(minimum,gap)
                }
            }
        }
        return layers.isEmpty ? 0 : minimum
    }

    func add(to scene: DocumentSnapshot, wearer: ObjectID, positions: [[Point]]) throws -> DocumentSnapshot {
        var copy = scene
        for k in layers.indices {
            let patch = try mesh(k,positions[k])
            let color: SIMD4<Double> = layers[k] == .lining ? [0.86,0.61,0.23,1] :
                layers[k] == .loose ? [0.10,0.38,0.64,1] : [0.82,0.28,0.11,1]
            let mat = MaterialResource(name: layers[k].rawValue,baseColorFactor: color)
            let group = scene.objects[wearer]!.collectionID
            let object = SceneObject(name: layers[k].rawValue,collectionID: group,
                kind: .mesh(.init(meshID: patch.meshID,materialSlots: [mat.id])))
            copy.meshes[patch.meshID] = patch
            copy.materials[mat.id] = mat
            copy.objects[object.id] = object
            copy.collections[group]?.objectIDs.append(object.id)
            copy.objectOrder.append(object.id)
        }
        return copy
    }
}
