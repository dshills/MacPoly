import Foundation
import PolyCore
import simd

/// How large the images of a game asset are, compared with how large the asset gets on screen.
/// An image that has more points than the screen can show costs memory and looks no better.
public struct TextureBudget: Sendable, Equatable {
    /// An image with more points than anything that shows it needs.
    public struct Oversized: Sendable, Hashable {
        public let id: ImageID
        public let name: String
        public let width: Int
        public let height: Int
        /// How often its sides can be halved.
        public let halvings: Int

        public var enoughWidth: Int { width >> halvings }
        public var enoughHeight: Int { height >> halvings }
        public var saving: Int { TextureBudget.memory(width, height) - TextureBudget.memory(enoughWidth, enoughHeight) }
    }

    /// Images of the asset's materials.
    public var images = [ImageID]()
    /// What they take in a game's graphics memory, in bytes.
    public var memory = 0
    public var oversized = [Oversized]()

    public init() {}

    public var saving: Int { oversized.reduce(0) { $0 + $1.saving } }

    /// Games keep images compressed, usually at one byte for each point, with smaller copies that add a third.
    public static func memory(_ width: Int, _ height: Int) -> Int { width * height * 4 / 3 }

    static let smallest = 16

    /// The budget of each of `ids`. Evaluates meshes, so call it away from the main thread.
    public static func find(_ ids: [ObjectID], in snapshot: DocumentSnapshot,
                            evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) -> [ObjectID: TextureBudget] {
        var result = [ObjectID: TextureBudget](), wanted = Set<ImageID>()
        for id in ids {
            let used = images(of: id, in: snapshot)
            var budget = TextureBudget()
            budget.images = used.sorted()
            budget.memory = used.reduce(0) { sum, id in sum + (snapshot.images[id].map { memory($0.width, $0.height) } ?? 0) }
            result[id] = budget
            wanted.formUnion(used)
        }
        guard !wanted.isEmpty else { return result }
        let found = oversized(wanted, in: snapshot, evaluator: evaluator)
        for id in ids {
            let images = result[id]?.images ?? []
            result[id]?.oversized = images.compactMap { found[$0] }
        }
        return result
    }

    /// Brings the images of `ids` down to what the screen can show. Nil when they fit already. One undo step.
    public static func fitting(_ ids: [ObjectID], in snapshot: DocumentSnapshot,
                               evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) throws -> DocumentCommand? {
        let found = oversized(ids.reduce(into: []) { $0.formUnion(images(of: $1, in: snapshot)) }, in: snapshot, evaluator: evaluator)
        guard !found.isEmpty else { return nil }
        let library = SurfaceImages(snapshot.images)
        let commands = try found.values.sorted { $0.id < $1.id }.map { item -> DocumentCommand in
            try Task.checkCancellation()
            let kinds = Set(snapshot.materials.values.flatMap { roles($0).filter { $0.binding.imageID == item.id }.map(\.kind) })
            let srgb = kinds.contains(.color), small = try library.map(item.id, srgb: srgb, level: item.halvings, material: item.name)
            guard small.width == item.enoughWidth, small.height == item.enoughHeight else { throw PolyCoreError.invalidOperation("‘\(item.name)’ could not be made smaller.") }
            var pixels = small.pixels
            if kinds.contains(.direction) { straighten(&pixels) }
            let opaque = stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 255 }
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: small.width, height: small.height, isSRGB: srgb, preserveAlpha: !opaque).get()
            return .relinkImage(imageID: item.id, newImage: ImageResource(name: item.name, format: .png, width: small.width, height: small.height, encodedBytes: png))
        }
        return .batch(commands: commands, label: "Fit Textures to Size")
    }

    // MARK: - Measuring

    private enum Kind { case color, value, direction }

    /// The images of a plain material. Baked light has a size of its own and is left alone.
    private static func roles(_ material: MaterialResource) -> [(binding: TextureBinding, kind: Kind)] {
        [(material.baseColorTexture, Kind.color), (material.emissiveTexture, .color), (material.metallicRoughnessTexture, .value),
         (material.occlusionTexture, .value), (material.normalTexture, .direction)].compactMap { binding, kind in binding.map { ($0, kind) } }
    }

    private static func images(of id: ObjectID, in snapshot: DocumentSnapshot) -> Set<ImageID> {
        (snapshot.objects[id]?.kind.meshData?.materialSlots ?? []).reduce(into: []) { found, slot in
            if let material = slot.flatMap({ snapshot.materials[$0] }) { found.formUnion(material.referencedImageIDs) }
        }
    }

    /// Looks at everything in the project that shows these images. One place that cannot be measured keeps an image as it is.
    private static func oversized(_ wanted: Set<ImageID>, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator) -> [ImageID: Oversized] {
        var plain = snapshot
        plain.materials = [:]
        // Paint layers, reference pictures, the sky, displacement and the like. A linked library would bring its own size back.
        let linked = Set(snapshot.libraryLinks.flatMap(\.records).filter { $0.kind == .image }.map { ImageID($0.localID) })
        var open = wanted.subtracting(plain.usedImageIDs).subtracting(linked).filter { id in
            snapshot.images[id].map { !$0.isMissingOrCorrupt && $0.format != .hdr && max($0.width, $0.height) <= 8192 } == true
        }
        var materials = Set<MaterialID>()
        for (id, material) in snapshot.materials {
            let used = material.referencedImageIDs.intersection(open)
            guard !used.isEmpty else { continue }
            let own = roles(material)
            // Shader nodes, images that keep a size in meters, and images in several tiles place their points in ways of their own.
            guard material.shaderGraph == nil, material.realSize == nil, material.bakedLight.map({ !used.contains($0.texture.imageID) }) ?? true,
                  own.allSatisfy({ $0.binding.udimTiles?.isEmpty ?? true }) else {
                open.subtract(used)
                continue
            }
            materials.insert(id)
        }
        for id in open {
            let kinds = Set(materials.flatMap { snapshot.materials[$0].map(roles) ?? [] }.filter { $0.binding.imageID == id }.map(\.kind))
            if kinds.count != 1 { open.remove(id) }
        }
        var spare = [ImageID: Double]()
        for (id, object) in snapshot.objects.sorted(by: { $0.key < $1.key }) {
            let shown = object.referencedMaterialIDs.intersection(materials)
            guard shown.contains(where: { snapshot.materials[$0].map { !$0.referencedImageIDs.isDisjoint(with: open) } == true }) else { continue }
            func stop() { for material in shown { open.subtract(snapshot.materials[material]?.referencedImageIDs ?? []) } }
            guard let data = object.kind.meshData, !Task.isCancelled, let mesh = try? SurfaceWearBaker.surface(of: id, in: snapshot, evaluator: evaluator),
                  let shape = try? SurfaceShape(mesh) else { stop(); continue }
            let world = snapshot.worldMatrix(objectID: id), size = shape.extent(world)
            // A point of nothing shows no image.
            guard size > 1e-9, size.isFinite else { continue }
            let needed = Double(object.gameAsset?.screenPixels ?? GameAssetSpec.usualScreenPixels) / size
            for slot in shape.usedSlots {
                guard let material = (data.materialSlots.indices.contains(slot) ? data.materialSlots[slot] : nil).flatMap({ snapshot.materials[$0] }) else { continue }
                for (binding, _) in roles(material) where open.contains(binding.imageID) {
                    guard let image = snapshot.images[binding.imageID],
                          let share = try? shape.mapShare(slot: slot, layer: binding.uvLayerID ?? mesh.renderUVLayerID, world: world) else { stop(); break }
                    let density = (share * Double(image.width) * Double(image.height)).squareRoot()
                    spare[image.id] = min(spare[image.id] ?? .infinity, density / needed)
                }
            }
        }
        var result = [ImageID: Oversized]()
        for id in open {
            guard let image = snapshot.images[id], let spare = spare[id] else { continue }
            var halvings = 0, left = spare * 1.001
            while left >= 2, (image.width >> halvings) % 2 == 0, (image.height >> halvings) % 2 == 0,
                  min(image.width, image.height) >> (halvings + 1) >= smallest { (halvings, left) = (halvings + 1, left / 2) }
            if halvings > 0 { result[id] = Oversized(id: id, name: image.name, width: image.width, height: image.height, halvings: halvings) }
        }
        return result
    }

    /// Averaged directions are too short.
    private static func straighten(_ pixels: inout [UInt8]) {
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let n = SIMD3(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2])) / 127.5 - 1, length = simd_length(n)
            guard length > 0.01 else { continue }
            for c in 0..<3 { pixels[i + c] = UInt8(max(0, min(255, ((n[c] / length + 1) * 127.5).rounded()))) }
        }
    }
}

extension SurfaceShape {
    /// The longest side of the box around it, in meters.
    func extent(_ world: simd_double4x4) -> Double {
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for p in positions {
            let q = world * SIMD4(SIMD3<Double>(p), 1), v = SIMD3(q.x, q.y, q.z)
            (low, high) = (simd_min(low, v), simd_max(high, v))
        }
        return (high - low).max()
    }
}
