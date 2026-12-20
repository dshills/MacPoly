import Foundation
import simd
import PolyCore
import PolyEvaluation

/// The first N records are pass descriptors (source, material filter, start,
/// count). Each descriptor references at most 16 straight-line instructions.
/// The Metal kernel consumes this same buffer, never document-provided code.
struct ShaderPassProgram: Sendable {
    struct Word: Sendable {
        var op: SIMD4<UInt32> = .zero
        var literal: SIMD4<Float> = .zero
    }
    private static let operations: [MaterialOp] = [
        .constant, .uv, .position, .normal, .mapping, .x, .y, .checker,
        .add, .subtract, .multiply, .divide, .alpha, .ramp
    ]
    let outputs: [ShaderAOV]
    let words: [Word]

    init(packet: RenderPacket, enabled: Bool) throws {
        outputs = enabled ? packet.shaderAOVs : []
        guard !outputs.isEmpty else { words = []; return }
        try ShaderAOV.validate(outputs, materials: packet.materials)
        let ids = packet.materials.keys.sorted()
        var result = [Word](repeating: Word(), count: outputs.count)
        for (i,pass) in outputs.enumerated() {
            let code: UInt32 = switch pass.source {
            case .baseColor: 1
            case .emission: 2
            case .metallic: 3
            case .roughness: 4
            case .shaderNode: 5
            }
            let match = pass.materialID.flatMap { ids.firstIndex(of: $0) }.map { UInt32($0+1) } ?? 0
            let instructions = try pass.instructions(in: packet.materials)
            result[i].op = [code,match,UInt32(result.count),UInt32(instructions.count)]
            for entry in instructions {
                guard let opcode = Self.operations.firstIndex(of: entry.op) else {
                    throw PolyCoreError.invalidOperation("Unsupported shader pass operation.")
                }
                var word = Word()
                word.op.x = UInt32(opcode)
                for (j,input) in entry.operands.enumerated() { word.op[j+1] = UInt32(input) }
                switch entry.value {
                case .float(let x): word.literal.x = Float(x)
                case .vec3(let xyz): word.literal = SIMD4(SIMD3<Float>(xyz),0)
                case .color(let rgba): word.literal = SIMD4<Float>(rgba)
                default: break
                }
                result.append(word)
            }
        }
        words = result
    }

    /// Sum straight scene-linear radiance over accepted primary samples.
    /// Alpha counts coverage, independent of a color node's alpha component.
    func accumulate(into pixel: UnsafeMutablePointer<SIMD4<Float>>, material: UInt32,
                    base: SIMD3<Float>, emission: SIMD3<Float>, metallic: Float, roughness: Float,
                    uv: SIMD2<Float>, position: SIMD3<Float>, normal: SIMD3<Float>) {
        for i in outputs.indices {
            let header = words[i].op
            guard header.y == 0 || header.y == material else { continue }
            let sample: SIMD4<Float>
            switch header.x {
            case 1: sample = SIMD4(base,1)
            case 2: sample = SIMD4(emission,1)
            case 3: sample = [metallic,0,0,1]
            case 4: sample = [roughness,0,0,1]
            default:
                sample = withUnsafeTemporaryAllocation(of: SIMD4<Float>.self, capacity: ShaderAOV.instructionLimit) { r in
                    r.initialize(repeating: .zero)
                    for j in 0..<Int(header.w) {
                        let word = words[Int(header.z)+j]
                        let op = word.op
                        let a = r[Int(op.y)], b = r[Int(op.z)], c = r[Int(op.w)]
                        var v = SIMD4<Float>.zero
                        switch op.x {
                        case 0: v = word.literal
                        case 1: v = [uv.x,uv.y,0,0]
                        case 2: v = SIMD4(position,0)
                        case 3: v = SIMD4(normal,0)
                        case 4: v = a*b+c
                        case 5: v.x = a.x
                        case 6: v.x = a.y
                        case 7:
                            let p = a*b.x
                            v.x = abs(fmodf(floorf(p.x)+floorf(p.y)+floorf(p.z),2))
                        case 8: v.x = a.x+b.x
                        case 9: v.x = a.x-b.x
                        case 10: v.x = a.x*b.x
                        case 11: v.x = abs(b.x) < 1e-12 ? 0 : a.x/b.x
                        case 12: v.x = a.w
                        case 13: v = a+(b-a)*min(1,max(0,c.x))
                        default: break
                        }
                        r[j] = v
                    }
                    var output = r[Int(header.w)-1]
                    output.w = 1
                    return output
                }
            }
            if sample.x.isFinite && sample.y.isFinite && sample.z.isFinite {
                pixel[i] += sample
            }
        }
    }
}
