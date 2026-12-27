import Foundation
import PolyCore
import simd

extension StudioCharacter {
    /// Kept optional in the file so that the first Studio documents remain readable.
    public struct Fittings: Sendable, Codable, Equatable {
        public enum Outerwear: String, CaseIterable, Codable, Sendable {
            case none, shirt, blouse, jacket
        }
        public var shoulders = 0.0, chest = 0.0, waist = 0.0, hips = 0.0
        public var outerwear = Outerwear.none
        public var ease = 0.36, sleeves = 0.8, boots = false, gloves = false
        public var trim = SIMD3(0.37, 0.17, 0.072)
        public var tones = HairStyle.usualTones
        public var leftHand: HandPose.Ready?, rightHand: HandPose.Ready?
        public var wink = 0.0, asymmetricSmile = 0.0, lookUp = 0.0, squint = 0.0
        public init() {}

        var valid: Bool {
            [shoulders, chest, waist, hips, wink, asymmetricSmile, lookUp].allSatisfy { (-1...1).contains($0) }
                && [ease, sleeves, squint, tones.shineHeight, tones.shineStrength, tones.darkness,
                    trim.x, trim.y, trim.z].allSatisfy { (0...1).contains($0) }
                && leftHand != .hip && rightHand != .hip
        }
    }

    /// Shape only the trunk of the neutral mesh. Compact, smooth falloffs leave
    /// the neck, face, hands and lower legs unchanged. Joint centers stay fixed.
    func torso(_ mesh: MeshHandle) throws -> MeshHandle {
        let f = fittings
        guard f.shoulders != 0 || f.chest != 0 || f.waist != 0 || f.hips != 0 else { return mesh }
        let pelvis = height * legs
        let trunk = height * (1 - head - 0.022) - pelvis
        let half = min(height * 0.112 * width, trunk * 0.62)
        func falloff(_ value: Double) -> Double {
            let t = min(1, abs(value))
            return 1 - t * t * (3 - 2 * t)
        }
        let points: [SIMD3<Double>] = mesh.vertices.map { vertex in
            var p = SIMD3<Double>(pgVec3d: vertex.position)
            let t = (p.y - pelvis) / trunk
            guard t > -0.29, t < 1 else { return p }
            let shoulder = f.shoulders * falloff((t - 0.84) / 0.16)
            let chest = f.chest * falloff((t - 0.63) / 0.30)
            let waist = f.waist * falloff((t - 0.31) / 0.31)
            let hip = f.hips * falloff((t - 0.01) / 0.30)
            let side = falloff(max(0, abs(p.x) / half - 0.9) / 0.85)
            p.x *= 1 + (0.11 * shoulder + 0.12 * chest + 0.18 * waist + 0.14 * hip) * side
            p.z *= 1 + (0.04 * shoulder + 0.18 * chest + 0.16 * waist + 0.13 * hip) * side
            return p
        }
        return try mesh.rebuildingWithPositions(points).get()
    }

    var garments: [Garment] {
        let f = fittings
        var pieces = [Garment]()
        if f.outerwear != .none {
            pieces.append(Garment(f.outerwear == .jacket ? .jacket : .shirt,
                                  looseness: f.ease, sleeves: f.sleeves, color: top, trim: f.trim,
                                  shirt: f.outerwear == .blouse ? .blouse : nil))
        }
        if f.boots { pieces.append(Garment(.boots, looseness: 0.22, length: 0.72, color: shoes, trim: f.trim)) }
        if f.gloves { pieces.append(Garment(.gloves, looseness: 0.15, sleeves: 1, color: shoes, trim: f.trim)) }
        return pieces
    }

    /// Preserve automatic gesture keys unless a specific hand was overridden.
    func posingHands(_ start: DocumentSnapshot, rig: SkeletonID) throws -> DocumentSnapshot {
        var scene = start
        for (side, pose) in [(HandRequest.Side.left, fittings.leftHand), (.right, fittings.rightHand)] {
            guard let pose else { continue }
            try Task.checkCancellation()
            let request = HandRequest(skeletonID: rig, side: side, pose: pose, movesWrist: false)
            let change = try HandPosing.command(for: request, in: scene).command
            scene = try DocumentReducer.apply(command: change, to: scene, selection: .init(),
                                              nextRevision: start.revision).get().snapshot
        }
        return scene
    }
}
