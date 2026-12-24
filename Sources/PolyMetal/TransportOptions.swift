import Foundation
import PolyCore
import PolyEvaluation
import simd

public enum StereoEye: String, Codable, Sendable, CaseIterable {
    case mono, left, right
}

/// A link replaces the light's default all-object receiver set. Empty means no
/// receivers. Source and receiver IDs refer to scene objects, including hosts
/// of generated placements, so renaming or reordering objects preserves links.
public struct LightLink: Codable, Sendable, Hashable {
    public let light: ObjectID
    public let receivers: [ObjectID]
    public init(light: ObjectID, receivers: [ObjectID]) {
        self.light = light
        self.receivers = receivers.sorted()
    }
}

public struct TransportOptions: Codable, Sendable, Hashable {
    public let panoramic: Bool
    public let eye: StereoEye
    public let interocularDistance: Double
    public let convergenceDistance: Double
    public let links: [LightLink]

    public init(panoramic: Bool = false, eye: StereoEye = .mono, interocularDistance: Double = 0.064,
                convergenceDistance: Double = 10, links: [LightLink] = []) {
        self.panoramic = panoramic
        self.eye = eye
        self.interocularDistance = interocularDistance
        self.convergenceDistance = convergenceDistance
        self.links = links.sorted { $0.light < $1.light }
    }

    public var eyeOffset: Double {
        switch eye {
        case .mono: 0
        case .left: -0.5 * interocularDistance
        case .right: 0.5 * interocularDistance
        }
    }

    public func allows(light: ObjectID, receiver: ObjectID) -> Bool {
        guard let link = links.first(where: { $0.light == light }) else { return true }
        return link.receivers.contains(receiver)
    }

    public func validate(packet: RenderPacket) throws {
        guard (0...10).contains(interocularDistance), (0.001...1_000_000).contains(convergenceDistance),
              links.count <= ShaderConstants.maxLights, Set(links.map(\.light)).count == links.count else {
            throw PolyCoreError.invalidOperation("Invalid stereo distances or duplicate light links.")
        }
        guard !links.isEmpty else { return }
        let visible = Set(packet.lights.filter { $0.renderVisible && $0.intensity > 0 }
            .prefix(ShaderConstants.maxLights).map(\.objectID))
        let objects = Set(packet.instances.map(\.objectID) + packet.instanceBatches.map { $0.prototype.objectID } + packet.volumes.map(\.objectID))
        guard !packet.environment.studioPreviewOverride, links.allSatisfy({ link in
            visible.contains(link.light) && link.receivers.allSatisfy(objects.contains)
        }) else {
            throw PolyCoreError.invalidOperation("A light link refers to an unavailable source or receiver.")
        }
    }

    func receiverMasks(_ packet: RenderPacket) -> [ObjectID:UInt32] {
        guard !links.isEmpty else { return [:] }
        let lights = packet.lights.filter { $0.renderVisible && $0.intensity > 0 }.prefix(ShaderConstants.maxLights)
        let links = Dictionary(uniqueKeysWithValues: self.links.map { ($0.light,Set($0.receivers)) })
        var table = [ObjectID: UInt32]()
        for obj in packet.instances + packet.instanceBatches.map(\.prototype) {
            var mask = UInt32.max
            for (i,light) in lights.enumerated() {
                if let enabled = links[light.objectID], !enabled.contains(obj.objectID) { mask &= ~(1 << i) }
            }
            table[obj.objectID] = mask
        }
        return table
    }

    /// The lights that reach a volume, one bit each in the order that the tracer packs them. Links name it like any receiver.
    func volumeMask(_ volume: ObjectID, packet: RenderPacket) -> UInt32 {
        guard !links.isEmpty else { return .max }
        let lights = packet.lights.filter { $0.renderVisible && $0.intensity > 0 }.prefix(ShaderConstants.maxLights)
        return lights.enumerated().reduce(UInt32.max) { allows(light: $1.element.objectID, receiver: volume) ? $0 : $0 & ~(1 << UInt32($1.offset)) }
    }

    /// UV is normalized to the full frame, with the origin in its upper-left.
    /// For panoramas pass the optical center as origin, including for an
    /// orthographic camera. Other projections retain their unshifted ray origin.
    public func ray(uv: SIMD2<Double>, camera: EvaluatedCamera, origin: SIMD3<Double>,
                    direction: SIMD3<Double>) -> (origin: SIMD3<Double>, direction: SIMD3<Double>) {
        guard panoramic || eye != .mono else { return (origin, direction) }
        let forward = simd_normalize(camera.forward)
        var right = simd_normalize(simd_cross(forward,camera.up))
        let up = simd_cross(right,forward)
        var dir = direction
        var focus = convergenceDistance / max(1e-6,simd_dot(dir,forward))
        if panoramic {
            let longitude = (uv.x - 0.5) * 2 * Double.pi
            let latitude = (0.5 - uv.y) * Double.pi
            let horizontal = forward * cos(longitude) + right * sin(longitude)
            right = right * cos(longitude) - forward * sin(longitude)
            dir = horizontal * cos(latitude) + up * sin(latitude)
            focus = convergenceDistance
        }
        let shift = right * eyeOffset
        return (origin + shift,simd_normalize(dir * focus - shift))
    }
}
