import PolyCore
import PolyEvaluation
import simd

extension BoneGroupColor {
    /// sRGB. The same six on light and dark canvases: with normal vision and with each kind of color blindness, any two differ by at least 12
    /// (OKLab times 100), and so does each from the orange of selected bones. `BoneGroupColorTests` checks it.
    public var shade: SIMD3<Float> {
        let rgb: UInt32 = switch self {
        case .blue: 0x676EFB
        case .teal: 0x8BFAFC
        case .violet: 0x592DA1
        case .yellow: 0xF4EB51
        case .red: 0xDB3232
        case .gray: 0xABACAE
        }
        return SIMD3(Float((rgb >> 16) & 255), Float((rgb >> 8) & 255), Float(rgb & 255)) / 255
    }

}

/// A bone as a solid with an outline, for groups with a color.
enum SolidBone {
    /// The orange of selected bones.
    static let selected = SIMD3<Float>(1, 0.55, 0.12)

    static func append(_ bone: EvaluatedBoneSegment, triangles: inout [OverlayVertex], lines: inout [OverlayVertex], points: inout [OverlayVertex],
                       shade: SIMD3<Float>, _ place: (SIMD3<Double>) -> SIMD3<Float>) {
        // Dark around bright shades and light around dark ones, so that a bone stands out from any background.
        let outline: SIMD4<Float> = simd_dot(shade, [0.2126, 0.7152, 0.0722]) > 0.5 ? [0.05, 0.06, 0.09, 1] : [0.96, 0.97, 1, 1]
        let head = bone.headWorld, axis = bone.tailWorld - head, length = simd_length(axis), a = place(head), b = place(bone.tailWorld)
        if length > 1e-6 {
            let way = axis / length, side = (simd_cross(way, abs(way.y) < 0.9 ? [0, 1, 0] : [1, 0, 0])).normalized() ?? [1, 0, 0], up = simd_cross(way, side)
            let wide = min(max(length * 0.10, 0.015), 0.18), base = head + axis * 0.2
            let ring = [side, up, -side, -up].map { place(base + $0 * wide) }
            for i in 0..<4 {
                let next = ring[(i + 1) % 4]
                // Two tones let the solid read as a solid.
                let tone = SIMD4(shade * (i % 2 == 0 ? 1 : 0.88), 0.92)
                for corner in [a, ring[i], next, b, next, ring[i]] { triangles.append(OverlayVertex(position: corner, color: tone)) }
                for corner in [a, ring[i], ring[i], next, ring[i], b] { lines.append(OverlayVertex(position: corner, color: outline)) }
            }
        }
        for (end, size) in [(a, Float(7.5)), (b, 6.4)] {
            points.append(OverlayVertex(position: end, color: outline, pointSize: size + 3))
            points.append(OverlayVertex(position: end, color: SIMD4(shade, 1), pointSize: size))
        }
    }
}
