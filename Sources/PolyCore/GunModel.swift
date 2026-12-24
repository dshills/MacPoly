import Foundation
import simd

/// A simple gun made for one body, in pieces that move on their own.
/// Each piece is measured from its own origin: X to the left, Y up, and Z along the barrel. The body's origin is the middle of the grip.
public extension HumanGun {
    enum Piece: String, Sendable, CaseIterable, Codable {
        case body, bolt, magazine
        /// What the piece is called on this gun.
        public func title(_ gun: HumanGun) -> String { self == .bolt && gun == .pistol ? "Slide" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    /// Where a piece sits in the gun, from the middle of the grip.
    func home(_ piece: Piece, _ size: BodyMeasure) -> SIMD3<Double> {
        let m = measure(size)
        return switch piece { case .body: .zero; case .bolt: m.bolt; case .magazine: m.magazine }
    }

    func model(_ piece: Piece, _ size: BodyMeasure, meshID: MeshID = MeshID()) throws -> MeshHandle {
        let a = size.arm, b = barrelHeight, home = home(piece, size) / a
        var points = [SIMD3<Double>](), faces = [[Int]]()
        /// A flat outline in up and forward, as thick as `width`, with edges that are cut off. All in arm lengths from the grip.
        func plate(_ outline: [SIMD2<Double>], width: Double, edge: Double = 0.006) {
            let n = outline.count, middle = outline.reduce(SIMD2.zero, +) / Double(n), first = points.count
            for (x, inset) in [(-width / 2, edge), (-width / 2 + edge, 0), (width / 2 - edge, 0), (width / 2, edge)] {
                for p in outline {
                    let q = p + ((middle - p).normalized2 * inset)
                    points.append((SIMD3(x, q.x, q.y) - home) * a)
                }
            }
            for ring in 0..<3 { for i in 0..<n {
                let j = (i + 1) % n, r = first + ring * n
                faces.append([r + i, r + j, r + n + j, r + n + i])
            } }
            faces.append((0..<n).map { first + $0 })
            faces.append((0..<n).reversed().map { first + 3 * n + $0 })
        }
        func box(_ low: SIMD2<Double>, _ high: SIMD2<Double>, width: Double, edge: Double = 0.006) {
            plate([[low.x, low.y], [low.x, high.y], [high.x, high.y], [high.x, low.y]], width: width, edge: edge)
        }
        func barrel(from: Double, to: Double, at height: Double, radius: Double) {
            let first = points.count, n = 8
            for z in [from, to] { for k in 0..<n {
                let t = (Double(k) + 0.5) * 2 * .pi / Double(n)
                points.append((SIMD3(radius * cos(t), height + radius * sin(t), z) - home) * a)
            } }
            for i in 0..<n { let j = (i + 1) % n; faces.append([first + i, first + j, first + n + j, first + n + i]) }
            faces.append((0..<n).map { first + $0 })
            faces.append((0..<n).reversed().map { first + n + $0 })
        }

        switch (self, piece) {
        case (.rifle, .body):
            plate([[-0.115, -0.055], [-0.10, 0.005], [b - 0.03, 0.045], [b - 0.03, -0.03]], width: 0.05)                    // grip
            plate([[b - 0.045, -0.12], [b - 0.045, 0.27], [b + 0.045, 0.27], [b + 0.045, -0.12]], width: 0.075, edge: 0.010)   // receiver
            plate([[b - 0.13, -back], [b - 0.03, -0.11], [b + 0.035, -0.11], [b + 0.035, -back]], width: 0.055, edge: 0.010)   // stock
            box([b - 0.035, 0.26], [b + 0.035, 0.60], width: 0.07, edge: 0.014)                                               // front, where the left hand holds
            barrel(from: 0.58, to: front - 0.09, at: b, radius: 0.014)
            barrel(from: front - 0.10, to: front, at: b, radius: 0.022)
            box([b + 0.04, -0.06], [b + 0.075, -0.02], width: 0.03)                                                           // sights
            box([b + 0.03, 0.53], [b + 0.075, 0.555], width: 0.02, edge: 0.004)
            box([-0.012, 0.05], [0.0, 0.13], width: 0.02, edge: 0.003)                                                        // trigger guard
        case (.rifle, .bolt):
            box([bolt.y - 0.012, bolt.z - 0.016], [bolt.y + 0.012, bolt.z + 0.016], width: 0.035, edge: 0.004)
            for i in points.indices { points[i].x += (0.052 - bolt.x) * a + home.x * a }
        case (.rifle, .magazine):
            plate([[-0.145, 0.215], [-0.13, 0.285], [b - 0.05, 0.245], [b - 0.05, 0.175]], width: 0.042)
        case (.pistol, .body):
            plate([[-0.125, -0.065], [-0.115, 0.01], [b - 0.02, 0.045], [b - 0.02, -0.055]], width: 0.052)
            box([b - 0.032, -0.06], [b - 0.004, front - 0.015], width: 0.046)
            barrel(from: 0.02, to: front + 0.004, at: b + 0.014, radius: 0.012)
            box([0.035, 0.045], [0.045, 0.115], width: 0.018, edge: 0.003)
            box([0.04, 0.105], [b - 0.028, 0.115], width: 0.018, edge: 0.003)
        case (.pistol, .bolt):
            box([b - 0.006, -back], [b + 0.042, front], width: 0.052, edge: 0.009)
            box([b + 0.038, -back + 0.012], [b + 0.054, -back + 0.028], width: 0.024, edge: 0.003)
            box([b + 0.038, front - 0.025], [b + 0.054, front - 0.012], width: 0.010, edge: 0.002)
        case (.pistol, .magazine):
            plate([[-0.140, -0.070], [-0.130, 0.012], [0.09, 0.040], [0.09, -0.035]], width: 0.036)
        }
        faces = CharacterBody.facingOut(faces, points)
        return try MeshHandle.buildFromRaw(id: meshID, positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0.map { UInt32($0) } }).get().mesh
    }
}

private extension SIMD2<Double> {
    var normalized2: SIMD2<Double> { let l = simd_length(self); return l > 1e-12 ? self / l : .zero }
}

/// The pieces of a gun in a scene. The bolt and the magazine are children of the gun, so they stay with it wherever it goes.
public struct GunObjects: Sendable, Hashable {
    public var gun: HumanGun, bolt: ObjectID?, magazine: ObjectID?
    public init(_ gun: HumanGun, bolt: ObjectID?, magazine: ObjectID?) { self.gun = gun; self.bolt = bolt; self.magazine = magazine }

    /// Keys for the pieces in a clip whose hands were worked out by `motion`. `places` says where they sit in the gun when nothing moves.
    func keys(_ motion: HumanMotion, clip: AnimationClip, size: BodyMeasure, places: [ObjectID: Transform]) -> [DocumentCommand] {
        guard motion.move.gun == gun, motion.gun.count == motion.poses.count else { return [] }
        let travel = gun.measure(size).travel
        var commands = [DocumentCommand]()
        func write(_ target: TrackTarget, _ values: [(tick: Int64, value: KeyframeValue)], isSame: (Int, Int) -> Bool) {
            for i in values.indices {
                // A piece that rests needs no key in every frame.
                if i > 0, i < values.count - 1, isSame(i - 1, i), isSame(i, i + 1) { continue }
                commands.append(.insertKeyframe(clipID: clip.id, target: target, keyframe: Keyframe(tick: values[i].tick, value: values[i].value, interpolation: .linear), replaceExisting: true))
            }
        }
        func places(_ id: ObjectID?, _ way: (HumanGun.Parts) -> SIMD3<Double>) {
            guard let id, let home = places[id] else { return }
            let all = motion.gun.map { home.translation + way($0) }
            write(.objectTranslation(id), all.indices.map { (clip.tick(atFrame: motion.poses[$0].frame), .vec3(all[$0])) }) { simd_distance(all[$0], all[$1]) < 1e-9 }
        }
        places(bolt) { [0, 0, -$0.bolt * travel] }
        places(magazine) { $0.magazine }
        if let magazine, let home = places[magazine], motion.gun.contains(where: { $0.magazineTurn.angularDistanceRadians(to: .identity) > 1e-6 }) {
            var turns = [Quatd]()
            for parts in motion.gun { let turn = parts.magazineTurn * home.rotation; turns.append(turns.last.map { turn.ensuredSignContinuity(relativeTo: $0) } ?? turn) }
            write(.objectRotation(magazine), turns.indices.map { (clip.tick(atFrame: motion.poses[$0].frame), .quat(turns[$0])) }) { turns[$0].angularDistanceRadians(to: turns[$1]) < 1e-9 }
        }
        return commands
    }
}
