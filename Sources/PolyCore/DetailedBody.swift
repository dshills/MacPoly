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
        plain.detail = .lowPoly
        var rig = try plain.make(name: name).skeleton
        let full = hasFullHands ? hand.map { HandModel($0) } : nil
        let shape = DetailedBody.Shape(.init(h: height, head: head, legs: legs, w: width), hand: full), levels = detail.levels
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
            figure.roundHairline(level == 0 ? 20 : 12)
        }
        try figure.settle(on: shape)
        figure.closeLips(shape)
        if let full { figure.formHands(full, shape.s) }
        guard let skull = rig.joints.firstIndex(where: { $0.name == "Head" }) else { throw PolyCoreError.invalidOperation("The skeleton has no head.") }
        let skin = figure.points.count
        var brows = [Range<Int>]()
        for sign in [1.0, -1.0] {
            figure.add(DetailedBody.eye(shape, sign, levels), bone: skull)
            let first = figure.points.count
            figure.add(DetailedBody.brow(shape, sign, levels), bone: skull)
            brows.append(first..<figure.points.count)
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
        }, isLowPoly: false)
        let lowest = shape.s.chin - u * 0.12
        func region(_ i: Int) -> FaceExpressions.Region? {
            i < skin ? (figure.points[i].y > lowest && figure.points[i].z > -u * 0.05 ? .skin : nil) : nails.contains(i) ? nil : brows.contains { $0.contains(i) } ? .brow : .eye
        }

        let slots = Part.allCases.filter { $0 != .nails || !nails.isEmpty }, place = Dictionary(uniqueKeysWithValues: slots.enumerated().map { ($1, UInt32($0)) })
        func built() throws -> MeshHandle {
            try MeshHandle.buildFromRaw(id: meshID, positions: figure.points, faceCornerCounts: figure.faces.map { UInt32($0.count) },
                                        faceVertexIndices: figure.faces.flatMap { $0.map { UInt32($0) } }, cornerUVs: nil, faceMaterialSlots: figure.parts.map { place[$0]! }).get().mesh.smoothlyShaded()
        }
        // On a very short and thick finger a face can stay folded. As two triangles it is clean. Every other body keeps its four-sided faces.
        let mesh: MeshHandle
        do { mesh = try built() } catch {
            guard figure.splitFolded() else { throw error }
            mesh = try built()
        }
        var weights = [UInt64: VertexSkinInfluence](minimumCapacity: figure.points.count)
        for (vertex, pull) in zip(mesh.vertices, figure.pulls) { weights[vertex.id] = pull.influence }
        return Made(mesh: mesh, skeleton: rig, binding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights), slots: slots,
                    expressions: FaceExpression.allCases.map { ($0, Self.byVertex(form.shifts($0, figure.points, region), mesh)) })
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

        /// The four strongest.
        var influence: VertexSkinInfluence {
            let best = bones.indices.sorted { (shares[$0], bones[$1]) > (shares[$1], bones[$0]) }.prefix(4), sum = best.reduce(0) { $0 + shares[$1] }
            var index = SIMD4<UInt16>.zero, share = SIMD4<Float>.zero
            for (k, i) in best.enumerated() { index[k] = UInt16(bones[i]); share[k] = Float(shares[i] / max(sum, 1e-12)) }
            return VertexSkinInfluence(jointIndices: index, weights: share)
        }
    }

    struct Piece { var points = [V](), faces = [[Int]](), parts = [Part]() }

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

        init(_ cage: Cage, bones: [String: Int]) throws {
            points = cage.p
            hold = cage.hold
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
            pulls = mix.map { $0.reduce(into: Pull()) { $0.add(pulls[$1.0], $1.1) } }
            let first = old + faces.count
            faces = faces.enumerated().flatMap { f, face in
                (0..<4).map { k in [face[k], first + edges[Edge(face[k], face[(k + 1) % 4])]!, old + f, first + edges[Edge(face[(k + 3) % 4], face[k])]!] }
            }
            parts = parts.flatMap { [$0, $0, $0, $0] }
        }

        private var beside: [[Int]] {
            var result = [[Int]](repeating: [], count: points.count)
            for face in faces { for k in 0..<4 { result[face[k]].append(face[(k + 1) % 4]); result[face[k]].append(face[(k + 3) % 4]) } }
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
                    var p = from[i]
                    if round > 0 { p += (beside[i].reduce(V.zero) { $0 + from[$1] } / Double(beside[i].count) - p) * 0.55 * (1 - hold[i]) }
                    return p + (shape.pull(p, far: far) - p) * (1 - hold[i])
                }
            }
            let smooth = points
            points = each { i in cover[i] > 0.001 ? smooth[i] + shape.out(smooth[i]) * shape.hair(smooth[i]) * pow(min(1, cover[i] / 0.8), 0.6) : smooth[i] }
            for round in 0..<120 {
                try Task.checkCancellation()
                let bad = faces.filter { isFolded($0.map { points[$0] }) }
                if bad.isEmpty { break }
                var near = Set(bad.joined())
                // What does not open up at once gets more room.
                for _ in 0...(round / 10) { for i in near { near.formUnion(all[i]) } }
                let from = points
                for i in near { points[i] += (mean(all[i], from) - from[i]) * 0.6 }
            }
        }

        /// Smoothing leaves a gap between the lips. This presses them together, most at the line where they meet.
        mutating func closeLips(_ shape: Shape) {
            let u = shape.s.hh, line = shape.s.chin + u * FaceExpressions.lipLine
            for i in points.indices where abs(points[i].x) < u * 0.1 && points[i].z > u * 0.2 && abs(points[i].y - line) < u * 0.016 {
                let off = points[i].y - line
                points[i].y = line + off * mixd(1, 0.08 + 0.92 * ease(0.003, 0.016, abs(off) / u), ease(0.1, 0.085, abs(points[i].x) / u))
            }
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
                let ring = face.map { into(points[$0]) }
                guard simd_distance(ring[0], middle) < reach else { continue }
                for k in 1..<(ring.count - 1) { result.append((ring[0], ring[k], ring[k + 1])) }
            }
            return result
        }

        /// A closed part of its own that follows one bone.
        mutating func add(_ piece: Piece, bone: Int) {
            let first = points.count
            points += piece.points
            pulls += piece.points.map { _ in Pull(bones: [bone], shares: [1]) }
            hold += piece.points.map { _ in 1 }
            cover += piece.points.map { _ in 0 }
            faces += CharacterBody.facingOut(piece.faces, piece.points).map { $0.map { $0 + first } }
            parts += piece.parts
        }
    }

    /// A ball with a pupil and an iris that look straight ahead.
    static func eye(_ shape: Shape, _ sign: Double, _ levels: Int) -> Piece {
        let u = shape.s.hh, center = V(sign * 0.142 * u, shape.s.chin + 0.5 * u, 0.262 * u), radius = 0.070 * u, around = [8, 12, 24, 36][levels]
        let rings: [(Double, Part)] = [(0.196, .pupils), (0.458, .eyes), (0.72, .eyeWhites), (1.0, .eyeWhites), (1.4, .eyeWhites), (2.0, .eyeWhites), (2.6, .eyeWhites)]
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

    /// A slim band that lies on the face.
    static func brow(_ shape: Shape, _ sign: Double, _ levels: Int) -> Piece {
        let u = shape.s.hh, steps = [3, 5, 9, 14][levels]
        let profile = [(-1.0, -0.006), (-0.5, 0.008), (0.5, 0.008), (1.0, -0.006), (0.5, -0.016), (-0.5, -0.016)]
        var piece = Piece()
        for i in 0...steps {
            let t = Double(i) / Double(steps), x = 0.055 + 0.170 * t, y = 0.578 + 0.040 * sin(min(t * 1.25, 1) * 1.9) - 0.012 * t, half = 0.0165 * (1 - 0.75 * t * t) * ease(-0.12, 0.12, t)
            let c = hit(shape.head, [sign * u * x * 0.6, shape.s.chin + u * y, 0], simd_normalize([sign * x * 0.55, 0, 0.33]), u), out = shape.out(c)
            for (up, off) in profile { piece.points.append(c + V(0, up * half * u, 0) + out * (off * u)) }
        }
        for i in 0..<steps { for k in 0..<6 { let a = i * 6 + k, b = i * 6 + (k + 1) % 6; piece.faces.append([a, a + 6, b + 6, b]) } }
        for end in [0, steps * 6] { piece.faces.append([end, end + 1, end + 2, end + 3]); piece.faces.append([end, end + 3, end + 4, end + 5]) }
        piece.parts = piece.faces.map { _ in .brows }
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
