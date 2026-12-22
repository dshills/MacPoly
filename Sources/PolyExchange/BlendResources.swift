import Foundation
import PolyCore

extension BlendRecord {
    func list(_ name:String, expected:String, limit:Int = 4096) throws -> [(UInt64,BlendRecord)] {
        var next = try nested(name).pointer("first"), seen = Set<UInt64>()
        var result = [(UInt64,BlendRecord)]()
        while next != 0 {
            try BlendLimits.check(result.count < limit && seen.insert(next).inserted,"Invalid or excessive \(name) list.")
            let item = try archive.record(archive.target(next,scope:scope))
            try BlendLimits.check(item.layout.name == expected)
            result.append((next,item))
            next = try item.pointer("next")
        }
        return result
    }

    /// Only the linked material output is considered. Retain direct numeric
    /// inputs and one-level reusable scalar groups on the Principled surface.
    func surface() throws -> ShaderNodeGraph? {
        guard try pointer("nodetree") != 0 else { return nil }
        let tree = try archive.record(target("nodetree"))
        guard tree.layout.name == "bNodeTree" else { return nil }
        let links = try tree.list("links",expected:"bNodeLink")
        var root: BlendRecord?, destination: UInt64?
        for (_,link) in links {
            let to = try archive.record(link.target("tonode"))
            guard try to.string("idname") == "ShaderNodeOutputMaterial",
                  try archive.record(link.target("tosock")).string("name") == "Surface" else { continue }
            let from = try archive.record(link.target("fromnode"))
            guard root == nil, try from.string("idname") == "ShaderNodeBsdfPrincipled" else { return nil }
            root = from
            destination = try link.pointer("fromnode")
        }
        guard let root, let destination else { return nil }
        var bindings = [UInt64:BlendRecord]()
        for (_,link) in links where try link.pointer("tonode") == destination {
            bindings[try link.pointer("tosock")] = link
        }
        let known = ["Base Color":"color","Roughness":"roughness","Metallic":"metallic","Alpha":"opacity"]
        var nodes = [MaterialNode](), groups = [MaterialGroup]()
        for (address,socket) in try root.list("inputs",expected:"bNodeSocket") {
            guard let key = known[try socket.string("name")] else { continue }
            if let link = bindings[address] {
                let group = try archive.record(link.target("fromnode"))
                guard key != "color", try group.string("idname") == "ShaderNodeGroup" else { return nil }
                let ref = try group.pointer("id")
                guard let idx = archive.addresses[.init(scope:-1,address:ref)] else { return nil }
                let definition = try archive.record(archive.blocks[idx])
                guard definition.layout.name == "bNodeTree" else { return nil }
                let groupLinks = try definition.list("links",expected:"bNodeLink")
                guard groupLinks.count == 1, let edge = groupLinks.first?.1 else { return nil }
                let valueNode = try archive.record(edge.target("fromnode"))
                let outputNode = try archive.record(edge.target("tonode"))
                guard try outputNode.string("idname") == "NodeGroupOutput",
                      try valueNode.string("idname") == "ShaderNodeValue" else { return nil }
                let source = try archive.record(edge.target("fromsock"))
                let value = try archive.record(source.target("default_value")).float("value")
                let label = String(try definition.nested("id").string("name").dropFirst(2))
                let id = "group-\(idx)"
                if !groups.contains(where: { $0.id == id }) {
                    let node = try MaterialNode(valueNode.string("name"),.constant,value:.float(value))
                    groups.append(.init(id:id,name:label,sockets:[],nodes:[node],output:node.id))
                }
                nodes.append(.init(key,.group,key:id))
            } else {
                let value = try archive.record(socket.target("default_value"))
                if key == "color" {
                    let start = try value.field("value",size:16)
                    let c = try SIMD4(archive.float(start),archive.float(start+4),archive.float(start+8),archive.float(start+12))
                    nodes.append(.init(key,.constant,value:.color(c)))
                } else { nodes.append(try .init(key,.constant,value:.float(value.float("value")))) }
            }
        }
        guard nodes.count == known.count else { return nil }
        nodes.append(.init("surface",.principled,inputs:["color":"color","metallic":"metallic",
                                                        "roughness":"roughness","opacity":"opacity"]))
        let program = MaterialProgram(nodes:nodes,groups:groups,output:"surface")
        _ = try program.lower()
        return try .init(name:String(nested("id").string("name").dropFirst(2)),program:program)
    }
}

extension BlendArchive {
    struct Scenes {
        let blocks: [BlendBlock]
        let activeIndex: Int
        let active: BlendRecord
    }

    func sceneList() throws -> Scenes? {
        let scenes = blocks.filter { $0.code == "SC" }
        guard !scenes.isEmpty else { return nil }
        try BlendLimits.check(scenes.count <= 1024)
        let global = try blocks.first(where: { $0.code == "GLOB" }).map { try record($0) }
        let selected = try global?.pointer("curscene")
        let activeIndex = scenes.firstIndex { $0.address == selected } ?? 0
        return try Scenes(blocks:scenes,activeIndex:activeIndex,active:record(scenes[activeIndex]))
    }

    /// One native placement per distinct scene-membership set prevents a
    /// shared object from being duplicated or evaluated twice in any scene.
    func configureScenes(_ list: Scenes,objects:[UInt64:ObjectID],document:inout DocumentSnapshot) throws {
        let scenes = list.blocks, activeIndex = list.activeIndex
        if scenes.count == 1 { return }
        var definitions = [SceneDefinition](), memberships = [ObjectID:[Int]](), visits = 0
        for (i,scene) in scenes.enumerated() {
            let r = try record(scene)
            let title = String(try r.nested("id").string("name").dropFirst(2))
            definitions.append(.init(name:title,placements:[:]))
            let master = try record(r.target("master_collection"))
            var todo = [master], visited = Set<Int>(), members = Set<ObjectID>()
            while let current = todo.popLast() {
                guard visited.insert(current.offset).inserted else { continue }
                try BlendLimits.check(current.layout.name == "Collection")
                for (_,item) in try current.list("gobject",expected:"CollectionObject",limit:100_000) {
                    if let id = objects[try item.pointer("ob")] { members.insert(id) }
                    visits += 1
                }
                for (_,item) in try current.list("children",expected:"CollectionChild",limit:100_000) {
                    let ref = try item.pointer("collection")
                    if let other = addresses[.init(scope:-1,address:ref)], blocks[other].code == "GR" {
                        todo.append(try record(blocks[other]))
                    }
                    visits += 1
                }
                try BlendLimits.check(visits <= 1_000_000, "Excessive Blender scene membership graph.")
            }
            for id in members { memberships[id,default:[]].append(i) }
        }
        let root = document.rootCollectionID
        document.collections[root]?.objectIDs = []
        var groups = [[Int]:CollectionID]()
        func createCollection(_ members:[Int]) -> CollectionID {
            let id = CollectionID(), title = "Blender collection \(groups.count+1)"
            document.collections[id] = CollectionNode(id:id,name:title,parentID:root)
            document.collections[root]?.childCollectionIDs.append(id)
            for i in members { definitions[i].placements[id] = .identity }
            groups[members] = id
            return id
        }
        for id in document.objectOrder {
            let paths = memberships[id] ?? []
            let group = groups[paths] ?? createCollection(paths)
            document.collections[group]?.objectIDs.append(id)
            document.objects[id]?.collectionID = group
        }
        for index in definitions.indices where definitions[index].placements.isEmpty { _ = createCollection([index]) }
        var layout = SceneLayout(scene:definitions[activeIndex])
        layout.scenes = definitions
        try layout.validate(collections:document.collections,objects:document.objects)
        document.sceneLayout = layout
    }
}

/// Narrow image route for an unmodified Image Color → Principled Base Color
/// connection. Only project-local packed bytes are read. No path resolution.
struct BlendPackedColors {
    private var images: [UInt64: ImageID] = [:]
    private var decodedBytes: UInt64 = 0

    mutating func apply(_ material: BlendRecord, to result: inout MaterialResource,
                        document: inout DocumentSnapshot) throws {
        let a = material.archive
        guard try material.pointer("nodetree") != 0 else { return }
        let tree = try a.record(material.target("nodetree"))
        guard tree.layout.name == "bNodeTree" else { return }
        let links = try tree.list("links", expected: "bNodeLink")
        let outputs = try links.filter { _, link in
            try a.record(link.target("tonode")).string("idname") == "ShaderNodeOutputMaterial" &&
                a.record(link.target("tosock")).string("name") == "Surface"
        }
        guard outputs.count == 1, let output = outputs.first?.1 else { return }
        let bsdf = try a.record(output.target("fromnode"))
        guard try bsdf.string("idname") == "ShaderNodeBsdfPrincipled" else { return }
        let nodeID = try output.pointer("fromnode")
        let inputs = try links.filter { try $0.1.pointer("tonode") == nodeID }
        guard inputs.count == 1, let link = inputs.first?.1,
              try a.record(link.target("tosock")).string("name") == "Base Color",
              try a.record(link.target("fromsock")).string("name") == "Color" else { return }
        let textureID = try link.pointer("fromnode")
        let tex = try a.record(link.target("fromnode"))
        guard try tex.string("idname") == "ShaderNodeTexImage", try tex.pointer("id") != 0,
              try !links.contains(where: { try $0.1.pointer("tonode") == textureID }) else { return }
        let mapping = try a.record(tex.target("storage"))
        guard mapping.layout.name == "NodeTexImage", try mapping.int("projection") == 0,
              try mapping.int("extension") == 0, try mapping.int("interpolation") == 0 else { return }
        let ref = try tex.pointer("id")
        let block = try a.target(ref, scope: -1)
        guard block.code == "IM" else { return }
        let source = try a.record(block)
        guard source.layout.name == "Image", try source.short("source") == 1,
              try source.nested("id").pointer("lib") == 0, try source.nested("id").pointer("override_library") == 0,
              try source.nested("colorspace_settings").string("name") == "sRGB" else { return }
        let files = try source.list("packedfiles", expected: "ImagePackedFile")
        guard files.count == 1, let entry = files.first?.1 else { return }
        let id: ImageID
        if let existing = images[ref] {
            id = existing
        } else {
            let packed = try a.record(entry.target("packedfile"))
            try BlendLimits.check(packed.layout.name == "PackedFile")
            let size = try packed.int("size"), data = try packed.target("data")
            try BlendLimits.check(size > 0 && size <= data.length && data.length - size <= 7 && data.schema == 0,
                                  "Invalid packed image data range.")
            let bytes = a.data.subdata(in: data.start..<(data.start + size))
            guard bytes.starts(with: [137,80,78,71]) || bytes.starts(with: [255,216]) else { return }
            let info = try ExchangeImageValidator.validateImageHeader(data: bytes)
            decodedBytes += info.decodedRGBABytes
            try BlendLimits.check(decodedBytes <= ExchangeLimits.maxDecodedTextureBytes,
                                  "Packed images exceed the document texture budget.")
            let name = String(try source.nested("id").string("name").dropFirst(2))
            let image = ImageResource(name: name, format: info.format, width: info.width,
                                      height: info.height, encodedBytes: bytes)
            document.images[image.id] = image
            images[ref] = image.id
            id = image.id
        }
        result.baseColorTexture = .init(imageID: id)
        result.baseColorFactor = .init(repeating: 1)
        for (_, socket) in try bsdf.list("inputs", expected: "bNodeSocket") {
            let name = try socket.string("name")
            guard ["Roughness", "Metallic", "Alpha"].contains(name) else { continue }
            let scalar = try a.record(socket.target("default_value")).float("value")
            let factor = max(0, min(1, scalar))
            if name == "Roughness" { result.roughnessFactor = factor }
            if name == "Metallic" { result.metallicFactor = factor }
            if name == "Alpha" {
                result.baseColorFactor.w = factor
                if factor < 1 { result.alphaMode = .blend }
            }
        }
    }
}
