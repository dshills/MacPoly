import Foundation
import PolyCore

/// The parts of a material graph that need `material-nodes.v1`: the picture of an Image node and the images
/// made from the nodes. Graphs without them are written exactly as before.
enum MaterialNodeSchema {
    static func encode(_ binding: TextureBinding) -> CanonicalJSONValue {
        .object(["imageID": .string(binding.imageID.uuidString), "sampler": .object([
            "wrapS": .string(binding.wrapS.rawValue), "wrapT": .string(binding.wrapT.rawValue),
            "minFilter": .string(binding.minFilter.rawValue), "magFilter": .string(binding.magFilter.rawValue)
        ])])
    }

    static func encode(_ maps: ShaderNodeMaps) -> CanonicalJSONValue {
        var fields: [String: CanonicalJSONValue] = [
            "resolution": .int64(Int64(maps.resolution)), "images": .array(maps.images.map { .string($0.uuidString) })
        ]
        if let surface = maps.surface {
            var item: [String: CanonicalJSONValue] = ["objectID": .string(surface.objectID.uuidString), "source": .string(surface.source)]
            if let layer = surface.uvLayerID { item["uvLayerID"] = .int64(Int64(layer)) }
            fields["surface"] = .object(item)
        }
        return .object(fields)
    }

    static func texture(_ value: CanonicalJSONValue, member: String) throws -> TextureBinding {
        guard let item = value.objectValue, let id = item["imageID"]?.stringValue.flatMap(ImageID.init(uuidString:)),
              let sampler = item["sampler"]?.objectValue,
              let wrapS = sampler["wrapS"]?.stringValue.flatMap(SamplerWrap.init), let wrapT = sampler["wrapT"]?.stringValue.flatMap(SamplerWrap.init),
              let small = sampler["minFilter"]?.stringValue.flatMap(SamplerFilter.init),
              let large = sampler["magFilter"]?.stringValue.flatMap(SamplerFilter.init) else {
            throw failure("An Image node has an invalid picture.", member)
        }
        return TextureBinding(imageID: id, wrapS: wrapS, wrapT: wrapT, minFilter: small, magFilter: large)
    }

    static func maps(_ value: CanonicalJSONValue, member: String) throws -> ShaderNodeMaps {
        guard let item = value.objectValue, let resolution = item["resolution"]?.intValue, let list = item["images"]?.arrayValue else {
            throw failure("The images of the material nodes are described incorrectly.", member)
        }
        guard ShaderNodeMaps.resolutions.contains(resolution) else {
            throw failure("Material nodes cannot use an image size of \(resolution).", member)
        }
        let images = list.compactMap { $0.stringValue.flatMap(ImageID.init(uuidString:)) }
        guard images.count == list.count, images.count <= 4, Set(images).count == images.count else {
            throw failure("The images of the material nodes are listed incorrectly.", member)
        }
        var surface: ShaderNodeMaps.Surface?
        if let raw = item["surface"] {
            guard let fields = raw.objectValue, let id = fields["objectID"]?.stringValue.flatMap(ObjectID.init(uuidString:)),
                  let source = fields["source"]?.stringValue, source.utf8.count <= 1024 else {
                throw failure("The shape that the material nodes follow is described incorrectly.", member)
            }
            var layer: UInt32?
            if let raw = fields["uvLayerID"] {
                guard let id = raw.uint64Value.flatMap(UInt32.init(exactly:)) else {
                    throw failure("The material nodes name an invalid UV map.", member)
                }
                layer = id
            }
            surface = .init(objectID: id, uvLayerID: layer, source: source)
        }
        return ShaderNodeMaps(resolution: resolution, images: images, surface: surface)
    }

    /// Refuses damaged graphs. Returns false when a newer version stored something that saving would drop.
    static func check(_ graph: ShaderNodeGraph, raw: CanonicalJSONValue, knownImages: (ImageID) -> Bool, member: String) throws -> Bool {
        do { try graph.validateNodes() } catch { throw failure(error.localizedDescription, member) }
        let ids = Set(graph.nodes.map(\.id))
        guard graph.links.allSatisfy({ ids.contains($0.fromNodeID) && ids.contains($0.toNodeID) }) else {
            throw failure("A connection leads to a material node that does not exist.", member)
        }
        for id in graph.nodes.compactMap({ $0.texture?.imageID }) + (graph.maps?.images ?? []) where !knownImages(id) {
            throw failure("The material nodes use the missing image \(id.uuidString).", member)
        }
        func only(_ value: CanonicalJSONValue?, _ keys: Set<String>) -> Bool {
            value?.objectValue.map { Set($0.keys).isSubset(of: keys) } ?? true
        }
        let fields = raw.objectValue ?? [:], maps = fields["maps"]?.objectValue
        return only(raw, ["id", "name", "nodes", "links", "maps", "colorGroup"]) && only(fields["maps"], ["resolution", "images", "surface"])
            && only(maps?["surface"], ["objectID", "source", "uvLayerID"])
            && (fields["links"]?.arrayValue ?? []).allSatisfy { only($0, ["id", "fromNodeID", "fromSocket", "toNodeID", "toSocket"]) }
            && (fields["nodes"]?.arrayValue ?? []).allSatisfy { node in
                let texture = node.objectValue?["texture"]
                return only(node, ["id", "name", "kind", "canvasPosition", "parameters", "texture"]) && only(texture, ["imageID", "sampler"])
                    && only(texture?.objectValue?["sampler"], ["wrapS", "wrapT", "minFilter", "magFilter"])
            }
    }

    static func failure(_ detail: String, _ member: String) -> StorageError {
        .schemaValidationFailed(member: member, detail: detail)
    }
}
