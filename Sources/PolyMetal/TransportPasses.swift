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
    let buffer: MTLBuffer
    let info: SIMD4<UInt32>

    init(device: MTLDevice, width: Int, height: Int, enabled: Bool, calibrated: Bool) throws {
        let (count, overflow) = width.multipliedReportingOverflow(by: height)
        guard width > 0, height > 0, !overflow, count <= Int(UInt32.max) / Self.names.count,
              !enabled || count <= device.maxBufferLength / Self.bytesPerPixel else {
            throw PolyCoreError.invalidOperation("Transport tile exceeds the Metal buffer limit. Choose a smaller tile.")
        }
        let bytes = enabled ? count * Self.bytesPerPixel : 16
        guard let target = device.makeBuffer(length: bytes, options: .storageModeShared) else {
            throw PolyCoreError.invalidOperation("Unable to allocate transport passes. Choose a smaller tile.")
        }
        buffer = target
        buffer.label = "Transport passes"
        info = [enabled ? UInt32(Self.names.count) : 0, UInt32(count), 0, calibrated ? 1 : 0]
    }

    func readback() -> [String:[SIMD4<Float>]] {
        guard info.x > 0 else { return [:] }
        let n = Int(info.y)
        let base = buffer.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        var output = [String:[SIMD4<Float>]]()
        for (i,name) in Self.names.enumerated() {
            output[name] = Array(UnsafeBufferPointer(start: base.advanced(by: i * n), count: n))
        }
        return output
    }
}
