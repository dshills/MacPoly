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

    func hasStaticInputs() throws -> Bool {
        try layout.fields["adt"] == nil || pointer("adt") == 0
    }

    /// Only the linked material output is considered. Retain direct numeric
    /// inputs and one-level reusable scalar groups on the Principled surface.
    func surface() throws -> (graph: ShaderNodeGraph, scalars: [UInt64:Double])? {
        guard try pointer("nodetree") != 0 else { return nil }
        let tree = try archive.record(target("nodetree"))
        guard tree.layout.name == "bNodeTree", try hasStaticInputs(), try tree.hasStaticInputs() else { return nil }
        let links = try tree.list("links",expected:"bNodeLink")
        var root: BlendRecord?, destination: UInt64?
        for (_,link) in links where try link.int("flag") & 16 == 0 {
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
        for (_,link) in links where try link.int("flag") & 16 == 0 && link.pointer("tonode") == destination {
            bindings[try link.pointer("tosock")] = link
        }
        let known = ["Base Color":"color","Roughness":"roughness","Metallic":"metallic","Alpha":"opacity"]
        var nodes = [MaterialNode](), groups = [MaterialGroup](), scalars = [UInt64:Double]()
        for (address,socket) in try root.list("inputs",expected:"bNodeSocket") {
            guard let key = known[try socket.string("name")] else { continue }
            if let link = bindings[address] {
                let group = try archive.record(link.target("fromnode"))
                guard key != "color", try group.string("idname") == "ShaderNodeGroup",
                      try group.int("flag") & 512 == 0 else { return nil }
                let ref = try group.pointer("id")
                guard let idx = archive.addresses[.init(scope:-1,address:ref)] else { return nil }
                let definition = try archive.record(archive.blocks[idx])
                guard definition.layout.name == "bNodeTree", try definition.hasStaticInputs(),
                      try definition.nested("id").pointer("lib") == 0,
                      try definition.nested("id").pointer("override_library") == 0 else { return nil }
                let groupLinks = try definition.list("links",expected:"bNodeLink")
                guard groupLinks.count == 1, let edge = groupLinks.first?.1 else { return nil }
                let valueNode = try archive.record(edge.target("fromnode"))
                let outputNode = try archive.record(edge.target("tonode"))
                guard try edge.int("flag") & 16 == 0, try valueNode.int("flag") & 512 == 0,
                      try outputNode.string("idname") == "NodeGroupOutput", try outputNode.int("flag") & 64 != 0,
                      try archive.record(edge.target("tosock")).string("identifier") ==
                          archive.record(link.target("fromsock")).string("identifier"),
                      try valueNode.string("idname") == "ShaderNodeValue" else { return nil }
                let source = try archive.record(edge.target("fromsock"))
                let value = try archive.record(source.target("default_value")).float("value")
                scalars[address] = value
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
                    // The separate Alpha socket alone controls Principled coverage.
                    let c = try SIMD4(archive.float(start),archive.float(start+4),archive.float(start+8),1)
                    nodes.append(.init(key,.constant,value:.color(c)))
                } else { nodes.append(try .init(key,.constant,value:.float(value.float("value")))) }
            }
        }
        guard nodes.count == known.count, !groups.isEmpty else { return nil }
        nodes.append(.init("surface",.principled,inputs:["color":"color","metallic":"metallic",
                                                        "roughness":"roughness","opacity":"opacity"]))
        let program = MaterialProgram(nodes:nodes,groups:groups,output:"surface")
        _ = try program.lower()
        return try (.init(name:String(nested("id").string("name").dropFirst(2)),program:program),scalars)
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
    func configureScenes(_ list: Scenes,objects:[UInt64:ObjectID],offsetOwners:[ObjectID:ObjectID] = [:],document:inout DocumentSnapshot) throws {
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
            let paths = memberships[offsetOwners[id] ?? id] ?? []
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
