import Foundation
import simd

public extension CharacterBody {
    /// How finely the figure is made. Every choice has the same skeleton and takes the same moves.
    enum Detail: String, Sendable, CaseIterable, Codable, Identifiable {
        case lowPoly, medium, high, highest
        public var id: String { rawValue }
        public var title: String { self == .lowPoly ? "Low Poly" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        /// Roughly how many triangles one figure has.
        public var triangles: Int { [820, 17_000, 65_000, 250_000][levels] }
        var levels: Int { Self.allCases.firstIndex(of: self)! }
    }
}

extension CharacterBody {
    /// The clothed person with a face and separate fingers. Its bones are those of the low-poly body, with two more for each thumb.
    func makeDetailed(name: String, meshID: MeshID) throws -> Made {
        var plain = self
        plain.detail = .lowPoly; plain.face = .init(); plain.bareLegs = false; plain.muscleTone = 0
        var rig = try plain.make(name: name).skeleton
        let full = hasFullHands ? hand.map { look in
            var shaped = look
            // Keep explicitly smooth hands smooth. The same fingers and nails still fit the rig.
            shaped.knuckles = min(2, look.knuckles * (1 + 0.48 * muscleTone))
            return HandModel(shaped)
        } : nil
        let shape = DetailedBody.Shape(.init(h: height, head: head, legs: legs, w: width, slim: face.style == .anime, bareLegs: bareLegs), face: .init(face), hand: full), levels = detail.levels
        for side in ["L", "R"] {
            if let full {
                try rig.addForearmTwist(side: side)
                try rig.addHand(side: side, full, wrist: [shape.s.wx, shape.s.sy, 0], unit: shape.s.palm)
            } else { try rig.addThumb(side: side, shape.thumb.0, shape.thumb.1, shape.thumb.2) }
        }
        rig.recomputeInverseBindMatrices()

        var figure = try DetailedBody.Figure(DetailedBody.cage(shape), bones: Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($1.name, $0) }))
        for level in 0..<levels {
            try Task.checkCancellation()
            figure.divide()
            figure.roundHairline(level == 0 ? (shape.face.isAnime ? 60 : 20) : shape.face.isAnime ? 30 : 12)
        }
        try figure.settle(on: shape)
        if bareLegs { figure.exposeLegs(shape.s) }
        figure.closeLips(shape)
        try figure.shapeLids(shape)
        if muscleTone > 0 { figure.defineLimbs(shape.s, tone: muscleTone) }
        if let full { figure.formHands(full, shape.s) }
        guard let skull = rig.joints.firstIndex(where: { $0.name == "Head" }) else { throw PolyCoreError.invalidOperation("The skeleton has no head.") }
        let skin = figure.points.count
        var brows = [Range<Int>](), drawn = [(Range<Int>, FaceExpressions.Region)]()
        for sign in [1.0, -1.0] {
            if shape.face.isAnime {
                let eye = DetailedBody.animeEye(shape, sign, levels)
                for (piece, region) in [(eye.white, FaceExpressions.Region.eye), (eye.iris, .iris), (eye.glint, .eye), (eye.upperLash, .upperLash), (eye.lowerLash, .lowerLash)] where !piece.points.isEmpty {
                    drawn.append((figure.points.count..<(figure.points.count + piece.points.count), region))
                    figure.add(piece, bone: skull)
                }
            } else { figure.add(DetailedBody.eye(shape, sign, levels), bone: skull) }
            let first = figure.points.count
            figure.add(DetailedBody.brow(shape, sign, levels), bone: skull)
            brows.append(first..<figure.points.count)
        }
        if shape.face.isAnime {
            // Nose and lips move with the skin that they are drawn on.
            let marks = DetailedBody.faceMarks(shape, levels)
            drawn.append((figure.points.count..<(figure.points.count + marks.points.count), .skin))
            figure.add(marks, bone: skull)
        }
        var nails = 0..<0
        if let full, full.look.nails > 0 {
            let first = figure.points.count
            for side in ["L", "R"] { for finger in HandModel.Finger.allCases {
                let last = finger == .thumb ? "Thumb 3" : "\(finger.bone) 3"
                guard let bone = rig.joints.firstIndex(where: { $0.name == last + "." + side }) else { continue }
                let sign = side == "L" ? 1.0 : -1, tip = full[finger], near = figure.triangles(around: (tip.points[2] + tip.points[3]) / 2, within: tip.length(2) * 1.6, before: skin) { ($0 * [sign, 1, 1] - [shape.s.wx, shape.s.sy, 0]) / shape.s.palm }
                let nail = full.nail(finger, levels, on: { from, way in DetailedBody.outermost(near, from, way) })
                figure.add(.init(points: nail.points.map { [sign * (shape.s.wx + shape.s.palm * $0.x), shape.s.sy + shape.s.palm * $0.y, shape.s.palm * $0.z] }, faces: nail.faces, parts: nail.faces.map { _ in .nails }), bone: bone)
            } }
            nails = first..<figure.points.count
        }
        let u = shape.s.hh, form = FaceExpressions(u: u, chin: shape.s.chin, front: { x, y in
            DetailedBody.hit(shape.head, [x * u, shape.s.chin + y * u, 0], [0, 0, 1], u * 0.6).z / u
        }, isLowPoly: false, face: shape.face)
        let lowest = shape.s.chin - u * 0.12
        func region(_ i: Int) -> FaceExpressions.Region? {
            i < skin ? (figure.points[i].y > lowest && figure.points[i].z > -u * 0.05 ? .skin : nil) : nails.contains(i) ? nil : brows.contains { $0.contains(i) } ? .brow : drawn.first { $0.0.contains(i) }?.1 ?? .eye
        }

        // The changes go by the places that the cage gave the points, so the friendly look comes last.
        var expressions = (shape.face.isAnime ? FaceExpression.allCases : FaceExpression.basic).map { ($0, form.shifts($0, figure.points, region)) }
        figure.points = form.resting(figure.points, region)
        if face.style == .natural, face != FaceShape() {
            let offset = SIMD3(0, shape.s.chin, 0)
            func shaped(_ point: SIMD3<Double>) -> SIMD3<Double> {
                let q = (point - offset) / u
                return point + (face.shapedPoint(q) - q) * u
            }
            for i in figure.points.indices where region(i) != nil {
                let old = figure.points[i], new = shaped(old)
                for k in expressions.indices {
                    guard let delta = expressions[k].1[i] else { continue }
                    expressions[k].1[i] = shaped(old + delta) - new
                }
                figure.points[i] = new
            }
        }
        // Paint goes by the places before the face gets its length.
        let measured = figure.points
        if shape.face.isAnime {
            for i in figure.points.indices where figure.points[i].y > lowest - u * 0.16 && abs(figure.points[i].x) < u * 0.45 {
                let p = figure.points[i], q = shape.face.lengthened(SIMD3(p.x, p.y - shape.s.chin, p.z) / u) * u
                figure.points[i] = [q.x, q.y + shape.s.chin, q.z]
            }
        }

        // The friendly look moves the corners of the mouth, which can fold a very small face over. Drawn faces are laid out exactly and stay as they are.
        if !shape.face.isAnime { try figure.openFolds(above: lowest, skin: skin) }

        let slots = (shape.face.isAnime ? Part.allCases : Part.natural + [.nails]).filter { $0 != .nails || !nails.isEmpty }, place = Dictionary(uniqueKeysWithValues: slots.enumerated().map { ($1, UInt32($0)) })
        func built() throws -> MeshHandle {
            try MeshHandle.buildFromRaw(id: meshID, positions: figure.points, faceCornerCounts: figure.faces.map { UInt32($0.count) },
                                        faceVertexIndices: figure.faces.flatMap { $0.map { UInt32($0) } }, cornerUVs: nil, faceMaterialSlots: figure.parts.map { place[$0]! }).get().mesh.smoothlyShaded()
        }
        // On a very short and thick finger a face can stay folded. As two triangles it is clean. Every other body keeps its four-sided faces.
        var mesh: MeshHandle
        do { mesh = try built() } catch {
            guard figure.splitFolded() else { throw error }
            mesh = try built()
        }
        if shape.face.isAnime || bareLegs {
            // Blush, soft shadows and the tones of the drawn parts. All of it is painted on the points, so anybody can paint over it.
            let f = shape.face, lipSlot = place[.lips]!, line = shape.s.chin + f.mouth.y * u, middle = SIMD2(f.eye.x + 0.020, f.eye.y - f.eye.low - 0.048)
            let tones = measured.enumerated().map { i, p -> SIMD4<Float> in
                if let tone = figure.tones[i] { return SIMD4(Float(tone.x), Float(tone.y), Float(tone.z), 1) }
                guard shape.face.isAnime, i < skin, p.z > u * 0.1, p.y > shape.s.chin else { return .one }
                let q = SIMD2(abs(p.x) / u, (p.y - shape.s.chin) / u)
                func spot(_ x: Double, _ y: Double, _ wide: Double, _ high: Double) -> Double { exp(-pow((q.x - x) / wide, 2) - pow((q.y - y) / high, 2)) }
                let blush = spot(middle.x, middle.y, 0.100, 0.052)
                // Beside the bridge of the nose, between lid and brow, and under the lower lip.
                let shade = min(1, 0.40 * spot(0.040, f.eye.y + 0.020, 0.024, 0.050) + 0.45 * spot(f.eye.x + 0.012, f.eye.y + f.eye.high + 0.034, 0.090, 0.020) + 0.55 * f.lipColor * spot(0, f.mouth.y - f.lipLow - 0.022, 0.034, 0.009))
                // Stronger lashes cast a soft painted shadow along the tilted
                // upper lid. The nose setting carries the bridge tone into
                // the inner socket and just below the tip.
                let lid = f.eye.y + f.eye.high + (q.x - f.eye.x) * f.eye.tilt / f.eye.wide
                let socket = DetailedBody.ease(1, 2.1, f.lash) * spot(f.eye.x, lid + 0.013, 0.110, 0.046)
                let bridge = DetailedBody.ease(0.5, 1, f.noseShade) * (
                    spot(0.036, f.noseY + 0.034, 0.025, 0.064) + spot(0, f.noseY - 0.020, 0.040, 0.015))
                // Carry stronger blush across the cheekbones and into the
                // outer socket. Keep the bridge and lower lid distinct even
                // when the front of the face is lit evenly.
                let contour = DetailedBody.ease(0.68, 1, f.blush) * (
                    0.86 * spot(f.eye.x + 0.038, f.eye.y - 0.026, 0.118, 0.048) +
                    0.61 * spot(0.213, f.eye.y + 0.066, 0.082, 0.096) +
                    0.64 * spot(0.036, f.noseY + 0.029, 0.036, 0.081) +
                    0.68 * spot(0, f.noseY - 0.021, 0.045, 0.023))
                // Follow the eye when its height, opening or tilt changes.
                let relief = max(0, f.definition)
                var modeling = 0.0
                if relief > 0 {
                    let under = lid - f.eye.high - f.eye.low
                    let cheekbone = spot(0.19, f.noseY - 0.030, 0.079, 0.054)
                    let nostril = spot(0.028, f.noseY - 0.018, 0.014, 0.013)
                    let fold = spot(f.eye.x, lid + 0.034, 0.102, 0.025)
                    let lower = spot(f.eye.x, under - 0.015, 0.105, 0.023)
                    let temple = spot(0.26, f.eye.y + 0.018, 0.08, 0.18)
                    modeling = relief * (0.30 * cheekbone + 0.55 * nostril + 0.43 * fold + 0.36 * lower + 0.53 * temple)
                }
                guard blush + shade + socket + bridge + contour + modeling > 0.02 else { return .one }
                let depth = min(1.45, min(1.0 + 0.3 * min(1, contour), 0.76 * socket + 0.52 * bridge + contour) + modeling) * (1 + 0.55 * min(0, f.definition))
                return SIMD4(Float((1 - 0.08 * shade) * (1 - 0.36 * depth)),
                             Float((1 - 0.36 * f.blush * blush) * (1 - 0.30 * shade) * (1 - 0.60 * depth)),
                             Float((1 - 0.35 * f.blush * blush) * (1 - 0.36 * shade) * (1 - 0.51 * depth)), 1)
            }
            let tone = Dictionary(uniqueKeysWithValues: zip(mesh.vertices.map(\.id), tones))
            var corners = [SIMD4<Float>](repeating: .one, count: mesh.corners.count)
            let paint = Float(f.lipColor)
            let heights = Dictionary(uniqueKeysWithValues: zip(mesh.vertices.map(\.id), measured.map(\.y)))
            for face in mesh.faces {
                let own = Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)
                if face.materialSlot == lipSlot {
                    // The upper lip turns away from the light.
                    for c in own {
                        let up = Float(DetailedBody.ease(-0.003, 0.001, ((heights[mesh.corners[c].vertexID] ?? line) - line) / u))
                        corners[c] = SIMD4((1 - 0.22 * paint) * (1 - 0.34 * paint * up), (1 - 0.60 * paint) * (1 - 0.55 * paint * up), (1 - 0.50 * paint) * (1 - 0.48 * paint * up), 1)
                    }
                } else { for c in own { corners[c] = tone[mesh.corners[c].vertexID] ?? .one } }
            }
            mesh = try mesh.addingColorLayer(name: shape.face.isAnime ? "Face Paint" : "Skin", colors: corners)
            if let layer = mesh.colorLayers.first, !layer.render { mesh = try mesh.settingRenderColorLayer(layer.id) }
        }
        var weights = [UInt64: VertexSkinInfluence](minimumCapacity: figure.points.count)
        for (vertex, pull) in zip(mesh.vertices, figure.pulls) { weights[vertex.id] = pull.influence }
        return Made(mesh: mesh, skeleton: rig, binding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights), slots: slots,
                    expressions: expressions.map { ($0, Self.byVertex($1, mesh)) })
    }
}

extension DetailedBody {
    /// Shares of a few bones.
    struct Pull {
        var bones = [Int](), shares = [Double]()

        mutating func add(_ other: Pull, _ amount: Double) {
            for (bone, share) in zip(other.bones, other.shares) {
                if let i = bones.firstIndex(of: bone) { shares[i] += share * amount } else { bones.append(bone); shares.append(share * amount) }
            }
        }

        /// The strongest, four unless more are allowed.
        func influence(limit: Int) -> VertexSkinInfluence {
            limit > 4 && bones.count > 4 ? VertexSkinInfluence(shares: zip(bones, shares).map { (UInt16($0), Float($1)) }, limit: limit) ?? influence : influence
        }

        mutating func add(_ point: VertexSkinInfluence, _ amount: Double) {
            for k in point.slots where point.share(k) > 0 { add(.init(bones: [Int(point.joint(k))], shares: [Double(point.share(k))]), amount) }
        }

        /// The four strongest.
        var influence: VertexSkinInfluence {
            let best = bones.indices.sorted { (shares[$0], bones[$1]) > (shares[$1], bones[$0]) }.prefix(4), sum = best.reduce(0) { $0 + shares[$1] }
            var index = SIMD4<UInt16>.zero, share = SIMD4<Float>.zero
            for (k, i) in best.enumerated() { index[k] = UInt16(bones[i]); share[k] = Float(shares[i] / max(sum, 1e-12)) }
            return VertexSkinInfluence(jointIndices: index, weights: share)
        }
    }

    /// `tones` are painted on points of a drawn piece and multiply its color.
    struct Piece { var points = [V](), faces = [[Int]](), parts = [Part](), tones = [Int: V]() }

    /// How far it is from a place inside to the outermost surface in a direction.
    static func outermost(_ triangles: [(V, V, V)], _ from: V, _ way: V) -> Double? {
        var far: Double?
        for (a, b, c) in triangles {
            let e = b - a, f = c - a, p = simd_cross(way, f), d = simd_dot(e, p)
            guard abs(d) > 1e-14 else { continue }
            let q = from - a, u = simd_dot(q, p) / d, r = simd_cross(q, e), v = simd_dot(way, r) / d, t = simd_dot(f, r) / d
            if u >= -1e-9, v >= -1e-9, u + v <= 1 + 1e-9, t > 0 { far = max(far ?? 0, t) }
        }
        return far
    }

    /// The surface while it becomes finer. Each point carries its bones, how firmly it keeps its place, and how much hair covers it.
    struct Figure {
        var points: [V], pulls: [Pull], hold: [Double], cover: [Double], faces: [[Int]], parts: [Part]
        /// The share of the lids in a point, the direction from the middle of the eye, and the ring.
        var lids: [SIMD4<Double>]
        var tones = [Int: V]()

        init(_ cage: Cage, bones: [String: Int]) throws {
            points = cage.p
            hold = cage.hold
            lids = cage.p.indices.map { cage.lids[$0].map { SIMD4(1, $0.x, $0.y, $0.z) } ?? .zero }
            parts = cage.parts
            faces = CharacterBody.facingOut(cage.faces, cage.p)
            pulls = try cage.pulls.map { pull in
                var result = Pull()
                for (name, share) in pull {
                    guard let bone = bones[name] else { throw PolyCoreError.invalidOperation("The skeleton has no \(name).") }
                    result.bones.append(bone)
                    result.shares.append(share)
                }
                return result
            }
            var bare = [Bool](repeating: false, count: points.count), hairy = bare
            for (face, part) in zip(faces, parts) { for i in face { if part == .hair { hairy[i] = true } else { bare[i] = true } } }
            cover = points.indices.map { hairy[$0] && !bare[$0] ? 1 : 0 }
        }

        private struct Edge: Hashable {
            let a, b: Int
            init(_ a: Int, _ b: Int) { self.a = min(a, b); self.b = max(a, b) }
        }

        /// One step of Catmull and Clark's rule on a closed surface of quads: four quads for each, and every value of a point mixed the same way.
        mutating func divide() {
            let old = points.count
            var edges = [Edge: Int](), sides = [(edge: Edge, faces: [Int])]()
            edges.reserveCapacity(faces.count * 2)
            for (f, face) in faces.enumerated() {
                for k in 0..<4 {
                    let edge = Edge(face[k], face[(k + 1) % 4])
                    if let i = edges[edge] { sides[i].faces.append(f) } else { edges[edge] = sides.count; sides.append((edge, [f])) }
                }
            }
            // First the old points, then one for each face, then one for each edge.
            var mix = [[(Int, Double)]](repeating: [], count: old)
            var around = [Int](repeating: 0, count: old)
            for face in faces { for i in face { around[i] += 1 } }
            for i in 0..<old { let n = Double(around[i]); mix[i].append((i, (n - 2) / n)) }
            // (F + 2R + (n - 3) P) / n, with F and R written as shares of the old points.
            for face in faces { for i in face { let n = Double(around[i]); for j in face { mix[i].append((j, 0.25 / (n * n))) } } }
            for side in sides { let (a, b) = (side.edge.a, side.edge.b); for (i, j) in [(a, b), (b, a)] { let n = Double(around[i]); mix[i].append((j, 1 / (n * n))) } }
            for face in faces { mix.append(face.map { ($0, 0.25) }) }
            for side in sides {
                var sum = [(side.edge.a, 0.25), (side.edge.b, 0.25)]
                for f in side.faces { for i in faces[f] { sum.append((i, 0.125 / 2)) } }
                mix.append(sum)
            }
            points = mix.map { $0.reduce(V.zero) { $0 + points[$1.0] * $1.1 } }
            hold = mix.map { $0.reduce(0) { $0 + hold[$1.0] * $1.1 } }
            cover = mix.map { $0.reduce(0) { $0 + cover[$1.0] * $1.1 } }
            lids = mix.map { $0.reduce(.zero) { $0 + lids[$1.0] * $1.1 } }
            pulls = mix.map { $0.reduce(into: Pull()) { $0.add(pulls[$1.0], $1.1) } }
            let first = old + faces.count
            faces = faces.enumerated().flatMap { f, face in
                (0..<4).map { k in [face[k], first + edges[Edge(face[k], face[(k + 1) % 4])]!, old + f, first + edges[Edge(face[(k + 3) % 4], face[k])]!] }
            }
            parts = parts.flatMap { [$0, $0, $0, $0] }
        }

        private var beside: [[Int]] {
            var result = [[Int]](repeating: [], count: points.count)
            for face in faces { let n = face.count; for k in 0..<n { result[face[k]].append(face[(k + 1) % n]); result[face[k]].append(face[(k + n - 1) % n]) } }
            return result
        }

        private func mean(_ list: [Int], _ from: [V]) -> V { list.reduce(V.zero) { $0 + from[$1] } / Double(list.count) }

        /// The points where hair meets skin, each with its neighbors along that line.
        private var hairline: [Int: [Int]] {
            var owners = [Edge: Int](), line = [Int: [Int]]()
            for (face, part) in zip(faces, parts) { for k in 0..<4 { owners[Edge(face[k], face[(k + 1) % 4]), default: 0] += part == .hair ? 1 : 0 } }
            for (edge, count) in owners where count == 1 { line[edge.a, default: []].append(edge.b); line[edge.b, default: []].append(edge.a) }
            return line.mapValues { $0.sorted() }
        }

        /// The edge of the hair follows the cage in steps. This turns the steps into a flowing line.
        mutating func roundHairline(_ rounds: Int) {
            let line = hairline, beside = beside
            var near = Set(line.keys)
            for _ in 0..<3 { for i in near { near.formUnion(beside[i]) } }
            for _ in 0..<rounds {
                let from = points
                for i in near where hold[i] < 0.05 { points[i] += (mean(line[i] ?? beside[i], from) - from[i]) * 0.5 }
            }
        }

        /// Leave the same loops and weights in place so that a bent leg and
        /// a straight leg keep the same surface and the same painted landmarks.
        mutating func exposeLegs(_ size: Size) {
            let length = size.ky - size.ay
            for i in faces.indices where parts[i] == .bottom || parts[i] == .shoes {
                let y = faces[i].reduce(0.0) { $0 + points[$1].y } / Double(faces[i].count)
                if y > size.ay + length * 0.14, y < size.ky + length * 0.68 { parts[i] = .skin }
            }
            for (i, p) in points.enumerated() {
                let t = (p.y - size.ky) / length
                guard t > -0.8, t < 0.55 else { continue }
                let x = (abs(p.x) - size.kx) / size.legR
                let front = ease(0, 0.54, p.z / size.legR)
                // A warm blush over the patella and a small crescent of shade below it.
                let rose = front * exp(-pow(t / 0.105, 2) - pow(x / 0.56, 2))
                let bevel = exp(-pow((t + 0.071 - 0.085 * x * x) / 0.034, 2))
                let shade = front * bevel * exp(-pow(x / 0.46, 4))
                let side = ease(0.34, 0.73, abs(x)) * exp(-pow(t / 0.32, 2))
                tones[i] = V(1 - 0.12 * shade - 0.06 * side,
                             1 - 0.21 * rose - 0.24 * shade - 0.14 * side,
                             1 - 0.19 * rose - 0.22 * shade - 0.12 * side)
            }
        }

        /// Moves every point onto the smooth shape, evenly spaced and without folds, and lets the hair stand off the head.
        mutating func settle(on shape: Shape) throws {
            let line = hairline, all = beside, hold = hold, cover = cover,
                beside = all.indices.map { line[$0] ?? all[$0] }, far = shape.s.h * 0.02
            func each(_ work: @escaping (Int) -> V) -> [V] {
                var result = points
                let count = points.count, chunk = count / 64 + 1
                result.withUnsafeMutableBufferPointer { buffer in
                    nonisolated(unsafe) let out = buffer
                    nonisolated(unsafe) let work = work
                    DispatchQueue.concurrentPerform(iterations: 64) { c in for i in min(count, c * chunk)..<min(count, (c + 1) * chunk) { out[i] = work(i) } }
                }
                return result
            }
            for round in 0..<4 {
                try Task.checkCancellation()
                let from = points
                points = each { i in
                    // The full hand, ear rims and inner lips have their own
                    // surface. Both relaxation and projection have zero weight
                    // here. Keep fractional weights at the seams untouched.
                    if hold[i] == 1 { return from[i] }
                    var p = from[i]
                    if round > 0 { p += (beside[i].reduce(V.zero) { $0 + from[$1] } / Double(beside[i].count) - p) * 0.55 * (1 - hold[i]) }
                    return p + (shape.pull(p, far: far) - p) * (1 - hold[i])
                }
            }
            let smooth = points
            points = each { i in cover[i] > 0.001 ? smooth[i] + shape.out(smooth[i]) * shape.hair(smooth[i]) * pow(min(1, cover[i] / 0.8), 0.6) : smooth[i] }
            try unfold(all)
        }

        /// Changes nothing when no face crosses itself.
        mutating func openFolds(above chin: Double, skin: Int) throws {
            // Restrict the final pass to the head. Other regions include
            // separate eye geometry and fingers with their own repair rules.
            let candidates = faces.filter { face in
                face.count == 4 && face[0] < skin && points[face[0]].y > chin
            }
            guard candidates.contains(where: { isFolded($0.map { points[$0] }) }) else { return }
            try unfold(beside, checking: candidates)
        }

        /// Opens faces that cross themselves. Points that are kept stay where they are for as long as that works.
        private mutating func unfold(_ all: [[Int]], keeping: Set<Int> = [], checking subset: [[Int]]? = nil) throws {
            for round in 0..<120 {
                try Task.checkCancellation()
                let bad = (subset ?? faces).filter { $0.count == 4 && isFolded($0.map { points[$0] }) }
                if bad.isEmpty { break }
                var near = Set(bad.joined())
                // What does not open up at once gets more room.
                for _ in 0...(round / 10) { for i in near { near.formUnion(all[i]) } }
                if round < 40 { near.subtract(keeping) }
                let from = points
                for i in near { points[i] += (mean(all[i], from) - from[i]) * 0.6 }
            }
        }

        /// Smoothing leaves a gap between the lips. This presses them together, most at the line where they meet.
        mutating func closeLips(_ shape: Shape) {
            let u = shape.s.hh, line = shape.s.chin + u * shape.face.mouth.y, corner = shape.face.mouth.x
            for i in points.indices where abs(points[i].x) < u * (corner + 0.014) && points[i].z > u * 0.2 && abs(points[i].y - line) < u * 0.016 {
                let off = points[i].y - line
                points[i].y = line + off * mixd(1, 0.08 + 0.92 * ease(0.003, 0.016, abs(off) / u), ease(corner + 0.014, corner - 0.001, abs(points[i].x) / u))
            }
        }

        /// Subdivision only comes close to the shape of an eye. This lays the lids exactly on their curves, at every level of detail.
        mutating func shapeLids(_ shape: Shape) throws {
            let u = shape.s.hh
            for i in points.indices where lids[i].x > 0.999 && lids[i].w > 0 {
                let q = shape.face.eye.lid([lids[i].y, lids[i].z], lids[i].w), place = V(points[i].x < 0 ? -q.x * u : q.x * u, shape.s.chin + q.y * u, q.z * u)
                points[i] += (place - points[i]) * ease(0, 1, lids[i].w)
            }
            if shape.face.isAnime { try unfold(beside, keeping: Set(points.indices.filter { lids[$0].x > 0.999 && lids[$0].w >= 1 })) }
        }

        /// The knuckles, sinews and pads of a full hand.
        mutating func formHands(_ hand: HandModel, _ s: Size) {
            var normals = [V](repeating: .zero, count: points.count)
            for face in faces where abs(points[face[0]].x) > s.wx {
                let n = simd_cross(points[face[2]] - points[face[0]], points[face[3]] - points[face[1]])
                for i in face { normals[i] += n }
            }
            let smooth = points
            var push = [Int: V]()
            for i in points.indices where abs(points[i].x) > s.wx && points[i].y > s.sy - s.palm * 3 && normals[i] != .zero {
                let sign = points[i].x < 0 ? -1.0 : 1, mirror = V(sign, 1, 1), own = (points[i] * mirror - V(s.wx, s.sy, 0)) / s.palm
                // Nothing moves at the wrist itself.
                let share = ease(0.05, 0.35, own.x / hand.look.size)
                push[i] = (hand.formed(own, normal: simd_normalize(normals[i]) * mirror) - own) * share * s.palm * mirror
            }
            for (i, way) in push { points[i] += way }
            // In a tight corner a form can fold a face over. It gets flatter there until the face is clean.
            let own = faces.filter { $0.contains { push[$0] != nil } }
            for _ in 0..<12 {
                let bad = Set(own.filter { isFolded($0.map { points[$0] }) }.joined())
                if bad.isEmpty { break }
                for i in bad { if let way = push[i] { push[i] = way * 0.5; points[i] = smooth[i] + way * 0.5 } }
            }
        }

        /// Cuts each folded face in two along the way that keeps both halves looking the same way. False if there is none.
        mutating func splitFolded() -> Bool {
            var cut = [[Int]](), kinds = [Part]()
            for (face, part) in zip(faces, parts) {
                guard face.count == 4, isFolded(face.map { points[$0] }) else { cut.append(face); kinds.append(part); continue }
                func normal(_ t: [Int]) -> V { simd_cross(points[t[1]] - points[t[0]], points[t[2]] - points[t[0]]) }
                let ways = [[[face[0], face[1], face[2]], [face[0], face[2], face[3]]], [[face[1], face[2], face[3]], [face[1], face[3], face[0]]]]
                func fit(_ pair: [[Int]]) -> Double { let a = normal(pair[0]), b = normal(pair[1]), l = simd_length(a) * simd_length(b); return l > 1e-24 ? simd_dot(a, b) / l : -2 }
                cut += fit(ways[0]) >= fit(ways[1]) ? ways[0] : ways[1]
                kinds += [part, part]
            }
            defer { (faces, parts) = (cut, kinds) }
            return cut.count > faces.count
        }

        private func isFolded(_ p: [V]) -> Bool {
            let n = simd_cross(p[2] - p[0], p[3] - p[1]), l = simd_length_squared(n)
            if (0..<4).contains(where: { k in simd_dot(simd_cross(p[(k + 1) % 4] - p[k], p[(k + 3) % 4] - p[k]), n) < 0.03 * l }) { return true }
            // Opposite edges must not cross, seen along the axis that the face looks along most. A mesh is checked the same way.
            let m = simd_abs(n), axis = m.x >= m.y && m.x >= m.z ? 0 : m.y >= m.z ? 1 : 2, u = (axis + 1) % 3, v = (axis + 2) % 3, least = 0.01 * m[axis]
            func side(_ a: Int, _ b: Int, _ c: Int) -> Double { (p[b][u] - p[a][u]) * (p[c][v] - p[a][v]) - (p[b][v] - p[a][v]) * (p[c][u] - p[a][u]) }
            func isClear(_ a: Int, _ b: Int, _ c: Int, _ d: Int) -> Bool { let one = side(a, b, c), two = side(a, b, d); return min(abs(one), abs(two)) > least && one * two > 0 }
            return !(isClear(0, 1, 2, 3) || isClear(2, 3, 0, 1)) || !(isClear(1, 2, 3, 0) || isClear(3, 0, 1, 2))
        }

        /// The skin around a place as triangles, in a space of its own.
        func triangles(around middle: V, within reach: Double, before end: Int, _ into: (V) -> V) -> [(V, V, V)] {
            var result = [(V, V, V)]()
            for face in faces where face[0] < end {
                // Each fingertip reaches only a few faces. Reject the rest
                // before transforming every corner into finger space.
                let first = into(points[face[0]])
                guard simd_distance(first, middle) < reach else { continue }
                var prior = into(points[face[1]])
                for k in 2..<face.count {
                    let next = into(points[face[k]])
                    result.append((first, prior, next))
                    prior = next
                }
            }
            return result
        }

        /// A closed part of its own that follows one bone.
        mutating func add(_ piece: Piece, bone: Int) {
            let first = points.count
            for (i, tone) in piece.tones { tones[first + i] = tone }
            points += piece.points
            pulls += piece.points.map { _ in Pull(bones: [bone], shares: [1]) }
            hold += piece.points.map { _ in 1 }
            cover += piece.points.map { _ in 0 }
            lids += piece.points.map { _ in .zero }
            faces += CharacterBody.facingOut(piece.faces, piece.points).map { $0.map { $0 + first } }
            parts += piece.parts
        }
    }

    /// A ball with a pupil and an iris that look straight ahead.
    static func eye(_ shape: Shape, _ sign: Double, _ levels: Int) -> Piece {
        let u = shape.s.hh, center = V(sign * 0.142 * u, shape.s.chin + 0.5 * u, 0.262 * u), radius = 0.070 * u, around = [8, 12, 24, 36][levels]
        let rings: [(Double, Part)] = [(0.225, .pupils), (0.520, .eyes), (0.72, .eyeWhites), (1.0, .eyeWhites), (1.4, .eyeWhites), (2.0, .eyeWhites), (2.6, .eyeWhites)]
        var piece = Piece(points: [center + V(0, 0, radius), center - V(0, 0, radius)])
        for (angle, _) in rings { for i in 0..<around { let t = Double(i) / Double(around) * 2 * .pi; piece.points.append(center + V(sin(angle) * cos(t), sin(angle) * sin(t), cos(angle)) * radius) } }
        for (j, ring) in rings.enumerated() {
            for i in 0..<around {
                let a = 2 + j * around + i, b = 2 + j * around + (i + 1) % around
                piece.faces.append(j == 0 ? [0, a, b] : [a - around, a, b, b - around])
                piece.parts.append(ring.1)
            }
        }
        let last = 2 + (rings.count - 1) * around
        for i in 0..<around { piece.faces.append([1, last + (i + 1) % around, last + i]); piece.parts.append(.eyeWhites) }
        return piece
    }

    /// A slim band that lies on the face. It begins no lower than it ends, because brows that dip toward the nose look angry.
    static func brow(_ shape: Shape, _ sign: Double, _ levels: Int) -> Piece {
        let u = shape.s.hh, steps = shape.face.isAnime ? [4, 8, 16, 24][levels] : [3, 5, 9, 14][levels]
        let profile = [(-1.0, -0.006), (-0.5, 0.008), (0.5, 0.008), (1.0, -0.006), (0.5, -0.016), (-0.5, -0.016)]
        var piece = Piece()
        let form = shape.face.brow, isAnime = shape.face.isAnime
        for i in 0...steps {
            let t = Double(i) / Double(steps), x = form.inner.x + (form.outer.x - form.inner.x) * t
            let y = isAnime ? mixd(form.inner.y, form.outer.y, t) + form.peak * sin(.pi * pow(t, 1.35)) : 0.604 + 0.017 * sin(t * 2.7) - 0.010 * t * t, half = form.thick * (isAnime ? max(0.05, pow(1 - t, 0.55)) * max(0.10, ease(-0.02, 0.34, t)) : (1 - 0.75 * t * t) * ease(-0.07, 0.18, t))
            let c = hit(shape.head, [sign * u * x * 0.6, shape.s.chin + u * y, 0], simd_normalize([sign * x * 0.55, 0, 0.33]), u), out = shape.out(c)
            for (up, off) in profile { piece.points.append(c + V(0, up * half * u, 0) + out * (off * u)) }
        }
        for i in 0..<steps { for k in 0..<6 { let a = i * 6 + k, b = i * 6 + (k + 1) % 6; piece.faces.append([a, a + 6, b + 6, b]) } }
        for end in [0, steps * 6] { piece.faces.append([end, end + 1, end + 2, end + 3]); piece.faces.append([end, end + 3, end + 4, end + 5]) }
        piece.parts = piece.faces.map { _ in .brows }
        // Drawn brows are a deeper, warmer brown than hair of the same kind.
        if isAnime { for i in piece.points.indices { piece.tones[i] = [1, 0.64, 0.40] } }
        return piece
    }
}

extension MeshHandle {
    func smoothlyShaded() throws -> MeshHandle { try setFaceAttributes(faceIDs: faces.map(\.id), smooth: true).get().mesh }
}

extension SkeletonResource {
    /// Two bones for a thumb, from its root over its middle joint to its tip. The places are those of the left side in the figure's space.
    mutating func addThumb(side: String, _ root: SIMD3<Double>, _ middle: SIMD3<Double>, _ tip: SIMD3<Double>) throws {
        guard let hand = joints.first(where: { $0.name == "Hand." + side }), let world = restWorldMatrices()[hand.id] else { throw PolyCoreError.invalidOperation("The skeleton has no Hand.\(side).") }
        let toHand = world.inverse, mirror = SIMD3<Double>(side == "L" ? 1 : -1, 1, 1)
        let a = toHand.transformPoint(root * mirror), b = toHand.transformPoint(middle * mirror), c = toHand.transformPoint(tip * mirror)
        /// The turn that lays +Y, the direction of a bone, along `way`.
        func aim(_ way: SIMD3<Double>) -> Quatd {
            let n = simd_normalize(way), axis = simd_cross([0, 1, 0], n), l = simd_length(axis)
            return l < 1e-9 ? .identity : Quatd(axis: axis / l, angleRadians: atan2(l, n.y))
        }
        let turn = aim(b - a), first = JointNode(name: "Thumb." + side, parentJointID: hand.id, restLocalTransform: Transform(translation: a, rotation: turn), boneLength: simd_distance(a, b))
        joints.append(first)
        joints.append(JointNode(name: "Thumb Tip." + side, parentJointID: first.id,
                                restLocalTransform: Transform(translation: [0, simd_distance(a, b), 0], rotation: aim(Transform(rotation: turn).matrix.inverse.transformPoint(c - b))), boneLength: simd_distance(b, c)))
    }
}
