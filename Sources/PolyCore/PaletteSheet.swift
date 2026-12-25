import CoreGraphics
import Foundation
import ImageIO

/// Plain colors with roughness and metal in two small pictures, so that a whole set of objects can share one material.
public struct PaletteSheet: Sendable, Equatable {
    public struct Swatch: Hashable, Sendable {
        /// sRGB, as in the picture.
        public var red, green, blue, roughness, metallic: UInt8
        public var hex: String { String(format: "#%02x%02x%02x", red, green, blue) }

        public init(red: UInt8, green: UInt8, blue: UInt8, roughness: UInt8, metallic: UInt8) {
            (self.red, self.green, self.blue, self.roughness, self.metallic) = (red, green, blue, roughness, metallic)
        }

        /// From linear color.
        public init(color: SIMD3<Double>, roughness: Double, metallic: Double) {
            func encoded(_ value: Double) -> UInt8 { Self.byte(value <= 0.0031308 ? max(0, value) * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055) }
            self.init(red: encoded(color.x), green: encoded(color.y), blue: encoded(color.z), roughness: Self.byte(roughness), metallic: Self.byte(metallic))
        }

        public init(_ material: MaterialResource) {
            let c = material.baseColorFactor
            self.init(color: [c.x, c.y, c.z], roughness: material.roughnessFactor, metallic: material.metallicFactor)
        }

        public static func byte(_ share: Double) -> UInt8 { UInt8((min(1, max(0, share)) * 255).rounded()) }
    }

    /// 16 by 16 swatches of 16 pixels. The place of a swatch never depends on how many there are.
    public static let side = 16, cell = 16, capacity = side * side
    public static let pixels = side * cell

    public var swatches: [Swatch]
    public init(_ swatches: [Swatch] = []) { self.swatches = swatches }

    public static func uv(_ index: Int) -> SIMD2<Float> {
        SIMD2((Float(index % side) + 0.5) / Float(side), (Float(index / side) + 0.5) / Float(side))
    }

    /// The fewest swatches in a row that hold `count`. Fewer and larger ones stay pure in smaller copies of the picture.
    public static func side(for count: Int) -> Int {
        var side = 1
        while side * side < count, side < Self.side { side *= 2 }
        return side
    }

    public static func uv(_ index: Int, side: Int) -> SIMD2<Float> {
        SIMD2((Float(index % side) + 0.5) / Float(side), (Float(index / side) + 0.5) / Float(side))
    }

    /// The same pictures with `side` larger swatches in a row, for a file that nobody adds colors to. Free places repeat the others, so nothing dark can bleed in.
    public func images(side: Int) -> (colors: Data, surface: Data)? {
        guard !swatches.isEmpty, side * side >= swatches.count, Self.pixels.isMultiple(of: side) else { return nil }
        let cell = Self.pixels / side
        func picture(_ color: (Swatch) -> [UInt8]) -> Data? {
            let values = swatches.map(color)
            var bytes = [UInt8]()
            bytes.reserveCapacity(Self.pixels * Self.pixels * 4)
            for y in 0..<Self.pixels { for x in 0..<Self.pixels { bytes += values[(y / cell * side + x / cell) % values.count] } }
            return Self.png(bytes, width: Self.pixels, height: Self.pixels)
        }
        guard let colors = picture({ [$0.red, $0.green, $0.blue, 255] }), let surface = picture({ [255, $0.roughness, $0.metallic, 255] }) else { return nil }
        return (colors, surface)
    }

    /// Unused places are transparent, so the picture itself tells how many swatches there are.
    public func images() -> (colors: Data, surface: Data)? {
        func picture(_ color: (Swatch) -> [UInt8]) -> Data? {
            var bytes = [UInt8](repeating: 0, count: Self.pixels * Self.pixels * 4)
            for (index, swatch) in swatches.enumerated() {
                let value = color(swatch), left = index % Self.side * Self.cell, top = index / Self.side * Self.cell
                for y in top..<top + Self.cell { for x in left..<left + Self.cell { for k in 0..<4 { bytes[(y * Self.pixels + x) * 4 + k] = value[k] } } }
            }
            return Self.png(bytes, width: Self.pixels, height: Self.pixels)
        }
        // glTF reads roughness from green and metal from blue.
        guard let colors = picture({ [$0.red, $0.green, $0.blue, 255] }), let surface = picture({ [255, $0.roughness, $0.metallic, 255] }) else { return nil }
        return (colors, surface)
    }

    /// Nil when the material does not show such a picture.
    public init?(reading material: MaterialResource, in scene: DocumentSnapshot) {
        let pixels = Self.pixels
        func read(_ binding: TextureBinding?) -> [UInt8]? {
            guard let binding, let image = scene.images[binding.imageID], image.width == pixels, image.height == pixels,
                  let source = CGImageSourceCreateWithData(image.encodedBytes as CFData, nil), let picture = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            var bytes = [UInt8](repeating: 0, count: pixels * pixels * 4)
            let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
                guard let context = CGContext(data: raw.baseAddress, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4, space: space,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(picture, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
                return true
            }
            return drawn ? bytes : nil
        }
        guard let colors = read(material.baseColorTexture), let surface = read(material.metallicRoughnessTexture) else { return nil }
        var result = [Swatch]()
        for index in 0..<Self.capacity {
            let at = ((index / Self.side * Self.cell + Self.cell / 2) * pixels + index % Self.side * Self.cell + Self.cell / 2) * 4
            guard colors[at + 3] == 255 else { break }
            result.append(Swatch(red: colors[at], green: colors[at + 1], blue: colors[at + 2], roughness: surface[at + 1], metallic: surface[at + 2]))
        }
        swatches = result
    }

    public static func png(_ pixels: [UInt8], width: Int, height: Int) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let source = CGDataProvider(data: Data(pixels) as CFData),
              let picture = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: source, decode: nil,
                                    shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, picture, nil)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}

public extension MaterialResource {
    /// Why a material cannot become one flat color, or nil when it can.
    var reasonNotPlain: String? {
        if shaderGraph != nil { return "uses material nodes" }
        if !referencedImageIDs.isEmpty { return "has textures" }
        if surfacePattern != .none { return "has a pattern" }
        if emissiveFactor != .zero { return "glows" }
        if alphaMode != .opaque || transmissionFactor > 0 { return "is transparent" }
        let extras = [clearcoatFactor, iridescenceFactor, subsurfaceFactor, anisotropy, volumeDensity, sheenColor.max()]
        return extras.contains { $0 != 0 } ? "has a special surface, such as clear coat or sheen" : nil
    }
}
