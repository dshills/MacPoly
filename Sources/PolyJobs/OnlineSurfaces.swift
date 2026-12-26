import Foundation
import PolyCore
import PolyExchange
import PolyMetal
import PolyStorage

/// A provider's local map set. Normal maps use OpenGL directions. An ORM map
/// holds occlusion, roughness and metallic in red, green and blue respectively.
public struct OnlineMaterialMaps: Codable, Sendable {
    public let color: String
    public let normal: String?
    public let roughness: String?
    public let metallic: String?
    public let occlusion: String?
    public let packed: String?
    /// Width and height of one tile in meters, or empty if unspecified.
    public let tileSize: [Double]

    public init(color: String, normal: String? = nil, roughness: String? = nil, metallic: String? = nil,
                occlusion: String? = nil, packed: String? = nil, tileSize: [Double] = []) {
        self.color = color
        self.normal = normal
        self.roughness = roughness
        self.metallic = metallic
        self.occlusion = occlusion
        self.packed = packed
        self.tileSize = tileSize
    }

    public func write(to folder: URL) throws -> URL {
        try validate()
        let url = folder.appendingPathComponent("material.json")
        try JSONEncoder().encode(self).write(to: url, options: .withoutOverwriting)
        return url
    }

    fileprivate func validate() throws {
        for file in [color, normal, roughness, metallic, occlusion, packed].compactMap({ $0 }) {
            guard !file.isEmpty, file != ".", file != "..",
                  file.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:%?#").union(.controlCharacters)) == nil else {
                throw LibraryError("A texture must name a single file in the download folder.")
            }
        }
        guard packed == nil || (roughness == nil && metallic == nil && occlusion == nil) else {
            throw LibraryError("Supply either a packed texture or individual surface maps.")
        }
        guard tileSize.isEmpty || (tileSize.count == 2 && tileSize.allSatisfy(RealSize.meterRange.contains)) else {
            throw LibraryError("The material’s tile dimensions are invalid.")
        }
    }
}

/// Converts a downloaded surface into a self-contained native library entry.
/// No source paths are retained, even for the environment's full HDR data.
public enum OnlineSurfaces {
    public static func environment(at url: URL, in folder: URL, name: String) throws -> (DocumentSnapshot, AssetTarget) {
        let root = try ExchangeRoot(folder)
        let data = try root.read(url.lastPathComponent, relativeTo: url, maximumBytes: 128 << 20)
        let info = try ImageHeaderInspector.inspect(data: data, expectedFormat: .hdr, memberName: url.lastPathComponent)
        // Check every scanline before publishing. A valid header alone can hide a truncated transfer.
        _ = try HDRILoader.decodeRadianceHDR(data: data)
        let sky = ImageResource(name: name, format: .hdr, width: info.width, height: info.height, encodedBytes: data)
        var scene = DocumentSnapshot.makeEmpty(name: name)
        scene.images[sky.id] = sky
        scene.environment.hdriImageID = sky.id
        scene.environment.hdriVisibleInBackground = true
        scene.environment.hdriBackgroundBlur = 0
        scene.environment.ambientIntensity = 1
        return (scene, .world)
    }

    public static func material(at url: URL, in folder: URL, name: String) throws -> (DocumentSnapshot, AssetTarget) {
        let root = try ExchangeRoot(folder)
        let data = try root.read(url.lastPathComponent, relativeTo: url, maximumBytes: 64 << 10)
        let maps = try JSONDecoder().decode(OnlineMaterialMaps.self, from: data)
        try maps.validate()
        var scene = DocumentSnapshot.makeEmpty(name: name)
        var material = MaterialResource(name: name, baseColorFactor: .one)

        func image(_ file: String) throws -> ImageResource {
            try Task.checkCancellation()
            let bytes = try root.read(file, relativeTo: url, maximumBytes: 128 << 20)
            let info = try ImageHeaderInspector.inspect(data: bytes, memberName: file)
            guard info.format != .hdr else { throw LibraryError("Choose a PNG or JPEG texture.") }
            return ImageResource(name: file, format: info.format, width: info.width, height: info.height, encodedBytes: bytes)
        }
        func bind(_ image: ImageResource) -> TextureBinding {
            scene.images[image.id] = image
            return TextureBinding(imageID: image.id)
        }
        func direct(_ file: String, color: Bool) throws -> TextureBinding {
            let source = try image(file)
            guard ColorService.decodeRGBA8(data: source.encodedBytes, isSRGB: color) != nil else {
                throw LibraryError("The texture “\(file)” cannot be read.")
            }
            return bind(source)
        }

        material.baseColorTexture = try direct(maps.color, color: true)
        if let file = maps.normal {
            material.normalTexture = try bind(image(file).turningRelief())
        }
        if let file = maps.packed {
            let texture = try direct(file, color: false)
            material.metallicRoughnessTexture = texture
            material.occlusionTexture = texture
        } else if let packed = try pack(maps, read: image) {
            let texture = bind(packed)
            material.metallicRoughnessTexture = texture
            if maps.occlusion != nil { material.occlusionTexture = texture }
        }
        if maps.packed != nil || maps.metallic != nil { material.metallicFactor = 1 }
        if maps.packed != nil || maps.roughness != nil { material.roughnessFactor = 1 }
        if maps.tileSize.count == 2 {
            let width = maps.tileSize[0], height = maps.tileSize[1]
            material.realSize = RealSize(meters: width, heightToWidth: height == width ? nil : height / width)
        }
        scene.materials[material.id] = material
        return (scene, .material(material.id))
    }

    /// Each absent channel multiplies its corresponding native scalar by one.
    private static func pack(_ maps: OnlineMaterialMaps, read: (String) throws -> ImageResource) throws -> ImageResource? {
        var pixels = Data()
        var width = 0, height = 0
        for (channel, file) in [maps.occlusion, maps.roughness, maps.metallic].enumerated() {
            guard let file else { continue }
            let source = try read(file)
            if pixels.isEmpty {
                width = source.width
                height = source.height
                pixels = Data(repeating: 255, count: width * height * 4)
            }
            guard let decoded = ColorService.decodeRGBA8(data: source.encodedBytes, isSRGB: false, width: width, height: height) else {
                throw LibraryError("The texture “\(file)” cannot be read.")
            }
            pixels.withUnsafeMutableBytes { raw in
                let destination = raw.bindMemory(to: UInt8.self)
                for i in stride(from: 0, to: destination.count, by: 4) {
                    destination[i + channel] = decoded.bytes[i]
                }
            }
        }
        guard !pixels.isEmpty else { return nil }
        try Task.checkCancellation()
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: pixels, width: width, height: height, isSRGB: false).get()
        return ImageResource(name: "Occlusion, Roughness and Metallic", format: .png, width: width, height: height, encodedBytes: png)
    }
}
