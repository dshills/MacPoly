import Foundation
import Metal
import PolyCore
import simd

/// One planar buffer per resident tile. Its layout matches ptRecordPasses in MSL.
/// IDs occupy the first Float bit pattern without a numerical conversion.
final class PTTransportPasses: @unchecked Sendable {
    static let names = ["Direct", "Indirect", "Glossy", "Transmission", "Emission", "Volume",
                        "Shadow", "Diffuse", "Position", "Vector", "ObjectID", "MaterialID"]
    static let bytesPerPixel = names.count * MemoryLayout<SIMD4<Float>>.stride
    let outputs: [ShaderAOV]
    let groups: LightGroupPasses?
    let program: MTLBuffer?
    let buffer: MTLBuffer
    let info: SIMD4<UInt32>

    init(device: MTLDevice, width: Int, height: Int, enabled: Bool, calibrated: Bool, surfaces: Bool = false,
         shader: ShaderPassProgram? = nil, groups: LightGroupPasses? = nil) throws {
        self.groups = enabled ? groups : nil
        outputs = enabled ? (shader?.outputs ?? []) : []
        let planeCount = Self.names.count + outputs.count + (self.groups?.passes.count ?? 0)
        let bytesPerPixel = planeCount * MemoryLayout<SIMD4<Float>>.stride
        if let shader, !shader.words.isEmpty, enabled {
            guard let code = shader.words.withUnsafeBytes({ raw in
                device.makeBuffer(bytes: raw.baseAddress!, length: raw.count, options: .storageModeShared)
            }) else {
                throw PolyCoreError.invalidOperation("Unable to allocate shader pass instructions.")
            }
            program = code
        } else { program = nil }
        let (count, overflow) = width.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !overflow, count <= Int(UInt32.max) / planeCount,
              !enabled || count <= device.maxBufferLength / bytesPerPixel else {
            throw PolyCoreError.invalidOperation("Transport tile exceeds the Metal buffer limit. Choose a smaller tile.")
        }
        let bytes = enabled ? count * bytesPerPixel : 32
        guard let target = device.makeBuffer(length: bytes, options: .storageModeShared) else {
            throw PolyCoreError.invalidOperation("Unable to allocate transport passes. Choose a smaller tile.")
        }
        buffer = target
        buffer.label = "Transport passes"
        info = [enabled ? UInt32(planeCount) : 0, UInt32(count), 0, Self.light(units: calibrated, surfaces: surfaces)]
    }

    /// The last number of `passInfo` in the shader.
    static func light(units: Bool, surfaces: Bool) -> UInt32 { units ? 3 : (surfaces ? 2 : 0) }

    func readback() -> [String:[SIMD4<Float>]] {
        guard info.x > 0 else { return [:] }
        let n = Int(info.y)
        let base = buffer.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        var output = [String:[SIMD4<Float>]]()
        for (i,name) in (Self.names + outputs.map(\.name) + (groups?.passes ?? [])).enumerated() {
            output[name] = Array(UnsafeBufferPointer(start: base.advanced(by: i * n), count: n))
        }
        return output
    }
}
