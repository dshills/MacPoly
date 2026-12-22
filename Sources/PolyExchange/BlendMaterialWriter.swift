import Foundation
import PolyCore

/// DATA addresses repeat between datablocks on purpose. Blender maps the old
/// pointers of one ID (an Image or a Material) and clears that map before it
/// reads the next ID, exactly as BlendArchive does with its `scope`. Only ID
/// addresses, such as `item.address`, are unique in the file.
extension BlendWriter {
    func packedImage(_ item: BlendSavePlan.PackedImage) throws {
        // Never store a source file path. Even the prospective unpack path is
        // relative, single-component and derived from verified image bytes.
        guard let first = item.tiles.first else { throw ExchangeError.invalidInput("Missing packed image.") }
        let tiled = item.isTiled
        let stem = item.key.sha256 + (item.key.space == .color ? "" : ".data")
        func filename(_ tile: String?) -> String { stem + (tile.map { "." + $0 } ?? "") + "." + first.image.format.fileExtension }
        let shared = "//" + filename(tiled ? "<UDIM>" : nil)
        let color = try schema.record("ColorManagedColorspaceSettings",["name":.str(item.key.space.rawValue)])
        let count = item.tiles.count
        func file(_ i: Int) -> Int { 4096+i*64 }  // Scoped to this Image.
        try block("IM","Image",item.address,["id":try id("IM"+filename(nil)),"name":.str(shared),"source":.i(tiled ? 6 : 1),
            "seam_margin":.i(8),"packedfile":.i(tiled ? 0 : file(0)+16),"packedfiles":try list(file(0),file(count-1)),
            // Channel Packed. MacPoly never multiplies RGB by alpha, and Blender
            // would darken an opaque material whose image has alpha.
            "alpha_mode":.i(2),
            "gen_x":.i(first.image.width),"gen_y":.i(first.image.height),"aspx":.f(1),"aspy":.f(1),
            "colorspace_settings":.raw(color),"tiles":try list(file(0)+48,file(count-1)+48),"stereo3d_format":.i(80)])
        for (i,tile) in item.tiles.enumerated() {
            try Task.checkCancellation()
            let next = i+1 < count, a = file(i)
            let path = tiled ? "//" + filename(String(tile.number)) : shared
            try block("DATA","ImagePackedFile",a,["next":.i(next ? a+64 : 0),"prev":.i(i > 0 ? a-64 : 0),
                "packedfile":.i(a+16),"tile_number":.i(tile.number),"filepath":.str(path)])
            try block("DATA","PackedFile",a+16,["size":.i(tile.image.encodedBytes.count),"data":.i(a+32)])
            try raw(tile.image.encodedBytes,a+32)
            try block("DATA","ImageTile",a+48,["next":.i(next ? a+112 : 0),"prev":.i(i > 0 ? a-16 : 0),
                "tile_number":.i(tile.number),"gen_x":.i(tile.image.width),"gen_y":.i(tile.image.height),
                "gen_depth":.i(32),"gen_color":.floats([0,0,0,1])])
        }
        try block("DATA","Stereo3dFormat",80,[:])
    }

    /// Embedded shader trees use DATA handles scoped to their Material.
    /// Images are separate IM blocks shared by every referencing tree.
    func nodeTree(_ tree: BlendNodeTree, owner: Int) throws {
        let nodes = tree.nodes
        // Scoped to the owning Material.
        func nodeAt(_ i: Int) -> Int { nodes.indices.contains(i) ? 1024+i*16 : 0 }
        var next = 1024+nodes.count*16
        func reserve() -> Int { defer { next += 16 }; return next }
        // Each socket owns two handles: itself and its default value.
        let inputs = nodes.map { $0.inputs.map { _ in reserve() } }
        let outputs = nodes.map { $0.outputs.map { _ in reserve() } }
        struct Link { let address: Int, from: Int, to: Int, output: Int, input: Int }
        var links = [Link](), linkAt = [Int:Int]()
        for (i,node) in nodes.enumerated() {
            for (j,socket) in node.inputs.enumerated() {
                guard let source = socket.source else { continue }
                guard nodes.indices.contains(source.node), let k = nodes[source.node].outputs.firstIndex(where: { $0.identifier == source.socket }) else {
                    throw ExchangeError.invalidInput("Missing shader socket \(source.socket).")
                }
                let address = reserve()
                links.append(.init(address:address,from:source.node,to:i,output:outputs[source.node][k],input:inputs[i][j]))
                linkAt[inputs[i][j]] = address
                linkAt[outputs[source.node][k]] = address
            }
        }
        let storage = nodes.map { _ in reserve() }
        try block("DATA","bNodeTree",16,["id":try id("NTShader Nodetree",flag:1024),"owner_id":.i(owner),
            "idname":.str("ShaderNodeTree"),"nodes":try list(nodeAt(0),nodeAt(nodes.count-1)),
            "links":try list(links.first?.address ?? 0,links.last?.address ?? 0),
            "next_node_identifier_seed":.i(nodes.count),"default_group_node_width":.i(140)])
        var used = [String:Int](), rows = [Int:Int]()
        for (i,node) in nodes.enumerated() {
            let copy = used[node.title,default:0]
            used[node.title] = copy+1
            let row = rows[node.column,default:0]
            rows[node.column] = row+1
            let x = Double(node.column)*260-1580, y = 300-Double(row)*300
            let isOutput = node.idname == "ShaderNodeOutputMaterial"
            var fields: [String:Value] = ["next":.i(nodeAt(i+1)),"prev":.i(nodeAt(i-1)),
                "inputs":try list(inputs[i].first ?? 0,inputs[i].last ?? 0),
                "outputs":try list(outputs[i].first ?? 0,outputs[i].last ?? 0),
                "identifier":.i(i+1),"ui_order":.i(i+1),"idname":.str(node.idname),"type":.i(node.type),
                "name":.str(copy == 0 ? node.title : node.title + String(format:".%03d",copy)),"label":.str(node.label),
                "flag":.i(isOutput ? 65619 : 65539),"custom1":.i(node.custom.0),"custom2":.i(node.custom.1),
                "location":.floats([x,y]),"locx":.f(x),"locy":.f(y),"width":.f(node.type == 193 || node.type == 143 ? 240 : 140),
                "height":.f(100),"color":.floats([0.608,0.608,0.608])]
            var data: (String,[String:Value])?
            switch node.storage {
            case .none: break
            case .image(let address,let extend,let closest):
                fields["id"] = .i(address)
                data = try ("NodeTexImage",imageStorage(extend:extend,closest:closest))
            case .normalMap(let uv):
                data = ("NodeShaderNormalMap",["uv_map":.str(uv),"convention":.i(BlendSurface.directX),"base":.i(1)])
            case .uvMap(let name): data = ("NodeShaderUVMap",["uv_map":.str(name)])
            case .separateColor: data = ("NodeCombSepColor",[:])
            case .multiplyColor: data = ("NodeShaderMix",["data_type":.i(2),"clamp_factor":.i(1),"blend_type":.i(2)])
            }
            if data != nil { fields["storage"] = .i(storage[i]) }
            try block("DATA","bNode",nodeAt(i),fields)
            if let (type,values) = data { try block("DATA",type,storage[i],values) }
            try sockets(node.inputs,inputs[i],output:false,links:linkAt)
            try sockets(node.outputs,outputs[i],output:true,links:linkAt)
        }
        for (i,link) in links.enumerated() {
            try block("DATA","bNodeLink",link.address,["next":.i(i+1 < links.count ? links[i+1].address : 0),
                "prev":.i(i > 0 ? links[i-1].address : 0),"fromnode":.i(nodeAt(link.from)),"tonode":.i(nodeAt(link.to)),
                "fromsock":.i(link.output),"tosock":.i(link.input),"flag":.i(2)])
        }
    }

    // Blender reconstructs unlisted sockets from its type declarations.
    private func sockets(_ sockets: [BlendNodeTree.Socket], _ addresses: [Int], output: Bool, links: [Int:Int]) throws {
        for (i,socket) in sockets.enumerated() {
            let address = addresses[i], link = links[address] ?? 0
            let kind: String, value: (String,[String:Value])?
            switch socket.value {
            case .float(let x,let factor):
                kind = factor ? "FloatFactor" : "Float"
                value = ("bNodeSocketValueFloat",["subtype":.i(factor ? 15 : 0),"value":.f(x),
                                                  "min":.f(factor ? 0 : -10_000),"max":.f(factor ? 1 : 10_000)])
            case .color(let c):
                kind = "Color"
                value = ("bNodeSocketValueRGBA",["value":.floats([c.x,c.y,c.z,c.w])])
            case .vector(let v):
                kind = "Vector"
                value = ("bNodeSocketValueVector",["value":.floats([v.x,v.y,v.z,0]),"min":.f(-10_000),"max":.f(10_000),"dimensions":.i(3)])
            case .shader:
                kind = "Shader"
                value = nil
            }
            try block("DATA","bNodeSocket",address,["prev":.i(i > 0 ? addresses[i-1] : 0),
                "next":.i(i+1 < sockets.count ? addresses[i+1] : 0),"name":.str(socket.name),"identifier":.str(socket.identifier),
                "idname":.str("NodeSocket"+kind),"type":.i(socket.value.type),"flag":.i(link != 0 ? 68 : 64),
                "limit":.i(output ? 4095 : 1),"in_out":.i(output ? 2 : 1),"link":.i(link),
                "default_value":.i(value == nil ? 0 : address+1)])
            if let (type,fields) = value { try block("DATA",type,address+1,fields) }
        }
    }

    private func imageStorage(extend: Int, closest: Bool) throws -> [String:Value] {
        let identity: [Double] = (0..<16).map { $0 % 5 == 0 ? 1 : 0 }
        let mapping = try schema.record("TexMapping",["size":.floats([1,1,1]),"projx":.i(1),"projy":.i(2),
            "projz":.i(3),"mat":.floats(identity),"max":.floats([1,1,1])])
        let adjust = try schema.record("ColorMapping",["bright":.f(1),"contrast":.f(1),
            "saturation":.f(1),"blend_color":.floats([0.8,0.8,0.8])])
        return ["base":.raw(try schema.record("NodeTexBase",["tex_mapping":.raw(mapping),"color_mapping":.raw(adjust)])),
                "iuser":.raw(try schema.record("ImageUser",["frames":.i(100),"sfra":.i(1)])),
                "extension":.i(extend),"interpolation":.i(closest ? 1 : 0)]
    }
}
