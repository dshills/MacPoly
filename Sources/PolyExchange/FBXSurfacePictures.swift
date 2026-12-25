import Foundation
import PolyCore

/// How a game engine wants roughness, metal and occlusion packed into one picture. FBX materials have no place for any of them.
enum SurfacePacking: CaseIterable {
    /// Red holds occlusion, green roughness and blue metal, as in glTF.
    case occlusionRoughnessMetal
    /// Red holds metal, green occlusion and alpha smoothness. Unity reads metal and occlusion from the same picture this way.
    case metalOcclusionSmoothness

    static func used(by engine: GameAssetConvention) -> Self { engine == .unity ? .metalOcclusionSmoothness : .occlusionRoughnessMetal }

    /// The end of the picture's name.
    var ending: String { self == .occlusionRoughnessMetal ? "_ORM" : "_MetalOcclusionSmoothness" }
    /// The property that links the picture to its material. No engine knows it, so none takes the packed channels for something else.
    var property: String { self == .occlusionRoughnessMetal ? "MacPoly|OcclusionRoughnessMetal" : "MacPoly|MetalOcclusionSmoothness" }

    static let occlusionEnding = "_Occlusion", occlusionProperty = "MacPoly|Occlusion"

    /// What a person still does in the engine, in one sentence.
    static func step(in engine: GameAssetConvention, ownOcclusion: Bool) -> String {
        let task = switch engine {
        case .unity: "Metal, occlusion and smoothness lie beside the file in pictures ending in _MetalOcclusionSmoothness: in Unity, turn off sRGB for each one and choose it as both Metallic Map and Occlusion Map of its material."
        case .godot: "Occlusion, roughness and metal lie beside the file in pictures ending in _ORM: in Godot, use an ORM Material 3D and choose the picture as its ORM texture."
        case .unreal, .gltf: "Occlusion, roughness and metal lie beside the file in pictures ending in _ORM: in Unreal, set each one to Masks compression and connect red to Ambient Occlusion, green to Roughness and blue to Metallic."
        }
        return ownOcclusion ? task + " Where occlusion uses another UV map, it has its own picture ending in _Occlusion." : task
    }

    /// `pixels` in glTF's order become the engine's order. Alpha is full where it means nothing.
    func packed(_ pixels: [UInt8]) -> [UInt8] {
        guard self == .metalOcclusionSmoothness else { return pixels }
        var result = pixels
        for i in stride(from: 0, to: pixels.count - 3, by: 4) { (result[i], result[i + 1], result[i + 2], result[i + 3]) = (pixels[i + 2], pixels[i], 0, 255 - pixels[i + 1]) }
        return result
    }

    /// The way back to glTF's order.
    func unpacked(_ pixels: [UInt8]) -> [UInt8] {
        guard self == .metalOcclusionSmoothness else { return pixels }
        var result = pixels
        for i in stride(from: 0, to: pixels.count - 3, by: 4) { (result[i], result[i + 1], result[i + 2], result[i + 3]) = (pixels[i + 1], 255 - pixels[i + 3], pixels[i], 255) }
        return result
    }
}

/// The pictures of one material that go beside an FBX file. Planned while a scene is checked, and made only when it is written.
struct SurfacePicturePlan {
    var material: Int
    var name: String
    var surface: TextureBinding?
    var occlusion: TextureBinding?
    var roughness: Double
    var metallic: Double
    var occlusionStrength: Double

    /// Nil when plain values say it all.
    init?(_ source: MaterialResource, material: Int) {
        guard source.metallicRoughnessTexture != nil || source.occlusionTexture != nil && source.occlusionStrength > 0 else { return nil }
        self.material = material
        let name = source.name.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)).joined(separator: "-")
        self.name = name.hasPrefix(".") ? "Material" + name : name
        surface = source.metallicRoughnessTexture
        occlusion = source.occlusionStrength > 0 ? source.occlusionTexture : nil
        (roughness, metallic, occlusionStrength) = (source.roughnessFactor, source.metallicFactor, source.occlusionStrength)
    }

    /// Channels can only share a picture when they lie the same way on the mesh.
    var splits: Bool {
        guard let surface, let occlusion else { return false }
        return surface.uvLayerID != occlusion.uvLayerID || surface.wrapS != occlusion.wrapS || surface.wrapT != occlusion.wrapT
    }

    /// Materials with equal pictures and values share the files.
    var key: [String] {
        func name(_ binding: TextureBinding?) -> String { binding?.imageID.uuidString ?? "" }
        return [name(surface), name(occlusion), "\(roughness)", "\(metallic)", "\(occlusionStrength)", "\(splits)"]
    }

    struct Made {
        var packed: Data
        var occlusion: Data?
        /// For readers that only know one value for a material.
        var roughness: Double
        var metallic: Double
    }

    func made(_ packing: SurfacePacking, images: [ImageID: ImageResource]) throws -> Made {
        func size(_ binding: TextureBinding?) throws -> (width: Int, height: Int) {
            guard let binding else { return (1, 1) }
            guard let image = images[binding.imageID], !image.isMissingOrCorrupt else { throw Self.unreadable(name) }
            return (image.width, image.height)
        }
        func pixels(_ binding: TextureBinding, _ width: Int, _ height: Int) throws -> [UInt8] {
            try Task.checkCancellation()
            guard let image = images[binding.imageID],
                  let found = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: false, width: width, height: height), found.bytes.count == width * height * 4 else { throw Self.unreadable(name) }
            return found.bytes
        }
        func scaled(_ change: (Double) -> Double) -> [UInt8] { (0...255).map { UInt8((min(1, max(0, change(Double($0) / 255))) * 255).rounded()) } }
        func png(_ bytes: [UInt8], _ width: Int, _ height: Int, alpha: Bool) throws -> Data {
            try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: width, height: height, isSRGB: false, preserveAlpha: alpha).get()
        }
        let first = try size(surface), second = splits ? (1, 1) : try size(occlusion), width = max(first.width, second.0), height = max(first.height, second.1)
        var bytes = try surface.map { try pixels($0, width, height) } ?? [UInt8](repeating: 255, count: width * height * 4)
        let rough = scaled { $0 * roughness }, metal = scaled { $0 * metallic }, shade = scaled { 1 + occlusionStrength * ($0 - 1) }
        // Occlusion often lives in the same picture already.
        let shared = !splits && occlusion?.imageID == surface?.imageID
        let shadows = try splits || shared ? nil : occlusion.map { try pixels($0, width, height) }
        var sums = SIMD2<Int>.zero
        for i in stride(from: 0, to: bytes.count, by: 4) {
            bytes[i] = shadows.map { shade[Int($0[i])] } ?? (shared && occlusion != nil ? shade[Int(bytes[i])] : 255)
            (bytes[i + 1], bytes[i + 2], bytes[i + 3]) = (rough[Int(bytes[i + 1])], metal[Int(bytes[i + 2])], 255)
            sums &+= SIMD2(Int(bytes[i + 1]), Int(bytes[i + 2]))
        }
        let all = Double(width * height) * 255
        var own: Data?
        if splits, let occlusion {
            let size = try size(occlusion)
            var gray = try pixels(occlusion, size.width, size.height)
            for i in stride(from: 0, to: gray.count, by: 4) { let v = shade[Int(gray[i])]; (gray[i], gray[i + 1], gray[i + 2], gray[i + 3]) = (v, v, v, 255) }
            own = try png(gray, size.width, size.height, alpha: false)
        }
        return Made(packed: try png(packing.packed(bytes), width, height, alpha: packing == .metalOcclusionSmoothness), occlusion: own,
                    roughness: Double(sums.x) / all, metallic: Double(sums.y) / all)
    }

    private static func unreadable(_ name: String) -> ExchangeError { .invalidInput("Relink or replace the roughness, metal or occlusion picture of ‘\(name)’ before exporting.") }
}

extension FBXExporter {
    /// Makes the planned pictures and links them to their materials. `folder` is where they go, as seen from the file.
    mutating func addSurfacePictures(folder: String) throws {
        let packing = SurfacePacking.used(by: engine)
        var known = [[String]: (packed: Int, occlusion: Int?, roughness: Double, metallic: Double)]()
        for plan in surfacePlans {
            if known[plan.key] == nil {
                let made = try plan.made(packing, images: pictures)
                let own = made.occlusion.map { linkedPicture($0, name: plan.name + SurfacePacking.occlusionEnding, folder: folder) }
                known[plan.key] = (linkedPicture(made.packed, name: plan.name + packing.ending, folder: folder), own, made.roughness, made.metallic)
            }
            guard let found = known[plan.key], let main = plan.surface ?? plan.occlusion else { continue }
            link(found.packed, to: plan.material, as: packing.property, main)
            if let own = found.occlusion, let binding = plan.occlusion { link(own, to: plan.material, as: SurfacePacking.occlusionProperty, binding) }
            setSurface(of: plan.material, roughness: found.roughness, metallic: found.metallic)
        }
    }
}

extension FBXImporter {
    /// A packed picture of ours in glTF's order, and whether its red channel says anything.
    static func surfacePicture(_ image: ImageResource, _ packing: SurfacePacking) throws -> (image: ImageResource, hasOcclusion: Bool)? {
        guard let found = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: false) else { return nil }
        let pixels = packing.unpacked(found.bytes), shaded = stride(from: 0, to: pixels.count, by: 4).contains { pixels[$0] < 255 }
        guard packing != .occlusionRoughnessMetal else { return (image, shaded) }
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: found.width, height: found.height, isSRGB: false, preserveAlpha: false).get()
        let stem = image.name.hasSuffix(packing.ending) ? String(image.name.dropLast(packing.ending.count)) + SurfacePacking.occlusionRoughnessMetal.ending : image.name
        return (ImageResource(name: stem, format: .png, width: found.width, height: found.height, encodedBytes: png), shaded)
    }
}
