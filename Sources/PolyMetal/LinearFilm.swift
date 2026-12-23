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
            channels[name + "." + String(component)] = .float(values.map { $0[i] })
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
