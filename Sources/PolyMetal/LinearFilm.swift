import Accelerate
import Foundation

/// A single planar, top-to-bottom OpenEXR channel. IDs are integers and never
/// pass through an intermediate numeric floating-point conversion.
public enum FilmPlane: Sendable, Equatable {
    case uint([UInt32]), half([Float16]), float([Float])

    var code: UInt32 {
        switch self { case .uint: 0; case .half: 1; case .float: 2 }
    }
    var count: Int {
        switch self {
        case .uint(let data): data.count
        case .half(let data): data.count
        case .float(let data): data.count
        }
    }
    func bytes(_ body: (UnsafeRawBufferPointer) throws -> Void) rethrows {
        switch self {
        case .uint(let values): try values.withUnsafeBytes(body)
        case .half(let values): try values.withUnsafeBytes(body)
        case .float(let values): try values.withUnsafeBytes(body)
        }
    }
}

/// Moves whole planes at once. Pixel by pixel this takes seconds for each picture.
enum PixelCopy {
    static func component(_ index: Int, of pixels: [SIMD4<Float>]) -> [Float] {
        guard !pixels.isEmpty else { return [] }
        return Array(unsafeUninitializedCapacity: pixels.count) { target, count in
            pixels.withUnsafeBytes {
                vDSP_mmov($0.baseAddress!.assumingMemoryBound(to: Float.self) + index, target.baseAddress!, 1, vDSP_Length(pixels.count), 4, 1)
            }
            count = pixels.count
        }
    }

    /// Fills one component of `pixels` with a part of a plane that is `width` wide. The values are 32 bits each.
    static func fill<T>(_ index: Int, of pixels: inout [SIMD4<Float>], from plane: [T], width: Int, region: FilmRegion) {
        precondition(MemoryLayout<T>.stride == 4 && index < 4 && pixels.count == region.width * region.height && region.fits(width, plane.count / width))
        pixels.withUnsafeMutableBytes { target in
            plane.withUnsafeBytes { source in
                let to = target.baseAddress!.assumingMemoryBound(to: Float.self) + index, from = source.baseAddress!.assumingMemoryBound(to: Float.self)
                for y in 0..<region.height {
                    vDSP_mmov(from + (region.y + y) * width + region.x, to + y * region.width * 4, 1, vDSP_Length(region.width), 1, 4)
                }
            }
        }
    }

    static func halves(_ pixels: [SIMD4<Float>]) -> [SIMD4<Float16>] {
        var result = [SIMD4<Float16>](repeating: .zero, count: pixels.count)
        pixels.withUnsafeBytes { source in
            result.withUnsafeMutableBytes { target in
                guard let from = source.baseAddress, let to = target.baseAddress else { return }
                convert(from, stride: 4, to, stride: 2, count: pixels.count * 4, vImageConvert_PlanarFtoPlanar16F)
            }
        }
        return result
    }

    static func floats(_ halves: UnsafeRawPointer, to target: UnsafeMutableRawPointer, count: Int) {
        convert(halves, stride: 2, target, stride: 4, count: count, vImageConvert_Planar16FtoPlanarF)
    }

    private static func convert(_ from: UnsafeRawPointer, stride a: Int, _ to: UnsafeMutableRawPointer, stride b: Int, count: Int,
                                _ body: (UnsafePointer<vImage_Buffer>, UnsafePointer<vImage_Buffer>, vImage_Flags) -> vImage_Error) {
        var source = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: from), height: 1, width: vImagePixelCount(count), rowBytes: count * a)
        var target = vImage_Buffer(data: to, height: 1, width: vImagePixelCount(count), rowBytes: count * b)
        let error = body(&source, &target, vImage_Flags(kvImageNoFlags))
        precondition(error == kvImageNoError)
    }
}

public struct FilmTile: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public var channels: [String: FilmPlane]
    public var metadata: [String: String]

    public init(width: Int, height: Int, channels: [String: FilmPlane] = [:], metadata: [String: String] = [:]) {
        self.width = width
        self.height = height
        self.channels = channels
        self.metadata = metadata
    }

    private mutating func set(_ name: String, _ values: [SIMD4<Float>], _ components: String) {
        for (i, component) in components.enumerated() {
            channels[name + "." + String(component)] = .float(PixelCopy.component(i, of: values))
        }
    }

    public mutating func setRGBA(_ name: String, _ values: [SIMD4<Float>]) { set(name, values, "RGBA") }
    public mutating func setRGB(_ name: String, _ values: [SIMD4<Float>]) { set(name, values, "RGB") }
    public mutating func setXYZ(_ name: String, _ values: [SIMD4<Float>]) { set(name, values, "XYZ") }
    public mutating func setXYZW(_ name: String, _ values: [SIMD4<Float>]) { set(name, values, "XYZW") }
}

public typealias LinearFilm = FilmTile

public struct FilmRegion: Sendable, Equatable {
    public let x, y, width, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
    public func fits(_ w: Int, _ h: Int) -> Bool {
        width > 0 && height > 0 && width <= w && height <= h && x >= 0 && y >= 0 && x <= w-width && y <= h-height
    }
    /// The region with a border, cut off at the edges of the picture.
    public func grown(by border: Int, width w: Int, height h: Int) -> Self {
        let l = max(0, x-border), t = max(0, y-border)
        return Self(x: l, y: t, width: min(w, x+width+border) - l, height: min(h, y+height+border) - t)
    }
}
