import Foundation
import PolyCore

/// One recognized image lookup in a Blender node tree.
struct BlendTexture: Equatable {
    enum Channel { case color, red, green, blue, alpha }
    let image: UInt64
    let uv: String?
    let wrap: SamplerWrap
    let filter: SamplerFilter
    var channel: Channel
    let space: String

    func sharesLookup(with other: Self) -> Bool {
        image == other.image && uv == other.uv && wrap == other.wrap && filter == other.filter
    }
    func sharesMapping(with other: Self) -> Bool {
        uv == other.uv && wrap == other.wrap && filter == other.filter
    }
}

/// A Principled surface reduced to MacPoly's material terms. Reading never
/// touches pixels, so an inventory can report the same losses as a conversion.
struct BlendSurfaceRecord {
    var material: MaterialResource
    var color: BlendTexture?, alpha: BlendTexture?, metallic: BlendTexture?, roughness: BlendTexture?
    var occlusion: BlendTexture?, normal: BlendTexture?, emission: BlendTexture?
    var flipsGreen = false
    var losses = [String]()

    /// A node feature with no MacPoly counterpart. The reason is user-facing.
    private struct Skip: Error { let reason: String }

    init(_ record: BlendRecord) throws {
        let c = try SIMD4(record.float("r"),record.float("g"),record.float("b"),record.float("a"))
        func unit(_ x: Double) -> Double { min(1,max(0,x)) }
        material = try MaterialResource(name:String(record.nested("id").string("name").dropFirst(2)),
            baseColorFactor:SIMD4(unit(c.x),unit(c.y),unit(c.z),unit(c.w)),
            metallicFactor:unit(record.float("metallic")),roughnessFactor:unit(record.float("roughness")))
        guard try record.pointer("nodetree") != 0 else { return }
        let tree = try record.archive.record(record.target("nodetree"))
        guard tree.layout.name == "bNodeTree" else { return }
        // Bit 2 is backface culling. Older compact profiles did not store it.
        if record.layout.fields["blend_flag"] != nil {
            material.doubleSided = try record.archive.value(record.field("blend_flag",size:1),UInt8.self) & 4 == 0
        }
        let blended = try record.layout.fields["surface_render_method"] != nil &&
            record.archive.value(record.field("surface_render_method",size:1),UInt8.self) == 1
        let graph = try Graph(tree)
        guard let root = try graph.principled() else {
            losses.append("Material \(material.name): its output is not a single Principled BSDF. Viewport factors transfer.")
            return
        }
        if try root.usesGroups(), let program = try record.surface() {
            material.shaderGraph = program
            return
        }
        try read(root,graph,blended:blended)
        planPacking(record.archive)
    }

    private mutating func lose(_ text: String) { losses.append("Material \(material.name): \(text)") }

    private mutating func attempt(_ label: String, _ body: (inout Self) throws -> Void) throws {
        do { try body(&self) } catch let skip as Skip { lose("\(label) \(skip.reason)") }
    }

    private mutating func read(_ root: Node, _ graph: Graph, blended: Bool) throws {
        func unit(_ x: Double) -> Double { min(1,max(0,x)) }
        // Weight is an internal socket that Blender hides on this node.
        var handled = Set(["Weight"])
        func input(_ name: String) throws -> Socket? {
            handled.insert(name)
            return try root.inputs().first { $0.name == name }
        }
        if let socket = try input("Base Color") {
            try attempt("base color") { me in
                let c = try graph.color(socket)
                me.material.baseColorFactor = SIMD4(unit(c.tint.x),unit(c.tint.y),unit(c.tint.z),me.material.baseColorFactor.w)
                me.color = c.texture
                me.occlusion = c.occlusion?.0
                if let strength = c.occlusion?.1 { me.material.occlusionStrength = unit(strength) }
            }
        }
        if let socket = try input("Metallic") {
            try attempt("metallic") { me in
                let (texture,factor) = try graph.scalar(socket)
                (me.metallic,me.material.metallicFactor) = (texture,unit(factor))
            }
        }
        if let socket = try input("Roughness") {
            try attempt("roughness") { me in
                let (texture,factor) = try graph.scalar(socket)
                (me.roughness,me.material.roughnessFactor) = (texture,unit(factor))
            }
        }
        if let socket = try input("Alpha") {
            try attempt("opacity") { me in
                let result = try graph.coverage(socket)
                me.alpha = result.texture
                if let cutoff = result.cutoff { me.material.alphaMode = .mask(cutoff:unit(cutoff)) }
                else if result.texture != nil || result.factor < 1 || blended { me.material.alphaMode = .blend }
                if me.material.alphaMode != .opaque { me.material.baseColorFactor.w = unit(result.factor) }
            }
        }
        if let socket = try input("Normal"), socket.source != nil {
            try attempt("normal") { me in
                let result = try graph.normal(socket)
                (me.normal,me.material.normalScale,me.flipsGreen) = (result.texture,max(0,result.strength),!result.directX)
            }
        }
        if let strength = try input("Emission Strength"), let socket = try input("Emission Color") {
            try attempt("emission") { me in
                guard strength.source == nil else { throw Skip(reason:"strength is driven by nodes and stays in Blender.") }
                let c = try graph.color(socket)
                guard c.occlusion == nil else { throw Skip(reason:"uses nodes that stay in Blender.") }
                let amount = max(0,try strength.float())
                me.material.emissiveFactor = SIMD3(c.tint.x,c.tint.y,c.tint.z)*amount
                me.emission = c.texture
            }
        }
        // Constant inputs. A linked one keeps its default and is reported.
        func constant(_ name: String, _ body: (Socket) throws -> Void) throws {
            guard let socket = try input(name) else { return }
            if socket.source != nil { lose("\(name) is driven by nodes and stays in Blender."); return }
            try body(socket)
        }
        try constant("IOR") { material.ior = min(3,max(1,try $0.float())) }
        try constant("Subsurface Weight") { material.subsurfaceFactor = unit(try $0.float()) }
        try constant("Subsurface Radius") { if material.subsurfaceFactor > 0 { material.subsurfaceColor = try $0.vector() } }
        try constant("Anisotropic") { material.anisotropy = unit(try $0.float()) }
        try constant("Transmission Weight") { material.transmissionFactor = unit(try $0.float()) }
        try constant("Transmission Dispersion Scale") { material.dispersion = unit(try $0.float()) }
        try constant("Coat Weight") { material.clearcoatFactor = unit(try $0.float()) }
        try constant("Coat Roughness") { material.clearcoatRoughness = unit(try $0.float()) }
        try constant("Sheen Roughness") { material.sheenRoughness = unit(try $0.float()) }
        var sheen = 0.0
        try constant("Sheen Weight") { sheen = unit(try $0.float()) }
        try constant("Sheen Tint") { material.sheenColor = try $0.vector()*sheen }
        try constant("Thin Film Thickness") {
            let thickness = try $0.float()
            if thickness > 0 {
                material.iridescenceFactor = 1
                material.iridescenceThicknessNM = min(1200,max(100,thickness))
            }
        }
        if material.iridescenceFactor == 0 { handled.insert("Thin Film IOR") }
        let defaults = ["Diffuse Roughness":0,"Subsurface Scale":0.005,"Subsurface IOR":1.4,"Subsurface Anisotropy":0,
                        "Specular IOR Level":0.5,"Anisotropic Rotation":0,"Transmission Dispersion Abbe Number":20,
                        "Coat IOR":1.5,"Thin Film IOR":1.42]
        for socket in try root.inputs() where !handled.contains(socket.name) {
            if socket.source != nil {
                lose("\(socket.name) is driven by nodes and stays in Blender.")
            } else if let expected = defaults[socket.name], abs(try socket.float()-expected) > 1e-5 {
                lose("\(socket.name) stays in Blender.")
            } else if socket.name == "Specular Tint" || socket.name == "Coat Tint",
                      try socket.vector() != SIMD3(repeating:1) {
                lose("\(socket.name) stays in Blender.")
            }
        }
        losses += graph.notes.values.map { "Material \(material.name): \($0)" }
    }

    /// Metallic and roughness share one native image, as do color and opacity.
    /// Decide here, before pixels are read, which maps must be combined.
    var packsBase: Bool {
        if let alpha { return !(color?.sharesLookup(with:alpha) ?? false) || alpha.channel != .alpha }
        return color != nil && material.alphaMode != .opaque
    }
    var packsCombined: Bool {
        guard metallic != nil || roughness != nil else { return false }
        if let metallic, let roughness {
            return !(metallic.sharesLookup(with:roughness) && metallic.channel == .blue && roughness.channel == .green &&
                     metallic.space != "sRGB")
        }
        if let roughness { return material.metallicFactor != 0 || roughness.channel != .green || roughness.space == "sRGB" }
        return true
    }
    var packsOcclusion: Bool { occlusion.map { $0.channel != .red || $0.space == "sRGB" } ?? false }
    var packsNormal: Bool { normal != nil && flipsGreen }

    /// The factor only scaled the image, so alone it would read as solid metal.
    private mutating func dropMetallic(_ reason: String) {
        metallic = nil
        material.metallicFactor = 0
        lose("its metallic image \(reason) and stays in Blender. The surface becomes non-metallic.")
    }

    private mutating func planPacking(_ archive: BlendArchive) {
        if let a = metallic, let b = roughness, !a.sharesMapping(with:b) {
            dropMetallic("uses another UV map or sampler than roughness")
        }
        if let a = alpha, let b = color, !a.sharesMapping(with:b) {
            alpha = nil
            lose("its opacity image uses another UV map or sampler than base color. The opacity image stays in Blender.")
        }
        func same(_ textures: [BlendTexture?]) -> Bool {
            Set(textures.compactMap { $0 }.map { (try? archive.packedImages($0.image).map(\.tile)) ?? [] }).count <= 1
        }
        if packsBase && !same([color,alpha]) { alpha = nil; lose("its opacity image has other UDIM tiles and stays in Blender.") }
        if packsCombined && !same([metallic,roughness]) { dropMetallic("has other UDIM tiles") }
        if packsBase { lose("base color and opacity images combine into one 8-bit PNG.") }
        if packsCombined { lose("metallic and roughness images combine into one 8-bit PNG.") }
        if packsOcclusion { lose("the occlusion image is rewritten as an 8-bit data PNG.") }
        if packsNormal { lose("the OpenGL normal image is rewritten with MacPoly's green direction as an 8-bit PNG.") }
        for (label,texture,expected) in [("base color",color,"sRGB"),("emission",emission,"sRGB"),("normal",normal,"Non-Color")] {
            if let texture, texture.space != expected {
                lose("its \(label) image is tagged \(texture.space). MacPoly reads it as \(expected).")
            }
        }
    }
}

extension BlendSurfaceRecord {
    private struct Socket {
        let address: UInt64
        let record: BlendRecord
        let name: String
        let identifier: String
        let source: (node: Node, socket: String)?

        private func value(_ size: Int) throws -> Int {
            let value = try record.archive.record(record.target("default_value"))
            guard let field = value.layout.fields["value"], field.size >= size else {
                throw ExchangeError.invalidInput("Unexpected Blender socket value.")
            }
            return value.offset + field.offset
        }
        func float() throws -> Double { try record.archive.float(value(4)) }
        func vector() throws -> SIMD3<Double> {
            let start = try value(12)
            return try SIMD3(record.archive.float(start),record.archive.float(start+4),record.archive.float(start+8))
        }
    }

    private struct Node {
        let graph: Graph
        let address: UInt64
        let record: BlendRecord
        let idname: String

        func inputs() throws -> [Socket] {
            try record.list("inputs",expected:"bNodeSocket").map { address,item in
                try Socket(address:address,record:item,name:item.string("name"),identifier:item.string("identifier"),
                           source:graph.source(of:address))
            }
        }
        func input(_ identifier: String) throws -> Socket {
            guard let result = try inputs().first(where: { $0.identifier == identifier }) else {
                throw Skip(reason:"uses an incomplete \(title) node and stays in Blender.")
            }
            return result
        }
        func output() throws -> BlendRecord {
            guard let first = try record.list("outputs",expected:"bNodeSocket").first?.1 else {
                throw ExchangeError.invalidInput("Missing Blender node output.")
            }
            return first
        }
        var title: String { (try? record.string("name")) ?? idname }
        func storage() throws -> BlendRecord { try record.archive.record(record.target("storage")) }
        func byte(_ item: BlendRecord, _ key: String) throws -> UInt8 {
            try record.archive.value(item.field(key,size:1),UInt8.self)
        }
        func usesGroups() throws -> Bool { try inputs().contains { $0.source?.node.idname == "ShaderNodeGroup" } }
        func unsupported() -> Skip { Skip(reason:"uses the \(title) node, which stays in Blender.") }
    }

    private final class Graph {
        private let archive: BlendArchive
        private var links = [UInt64:BlendRecord]()
        private var outputs = [BlendRecord]()
        var notes = [String:String]()

        init(_ tree: BlendRecord) throws {
            archive = tree.archive
            for (_,link) in try tree.list("links",expected:"bNodeLink",limit:100_000) {
                // A muted link behaves like an unconnected socket.
                guard try link.int("flag") & 16 == 0 else { continue }
                links[try link.pointer("tosock")] = link
                let to = try archive.record(link.target("tonode"))
                if try to.string("idname") == "ShaderNodeOutputMaterial",
                   try archive.record(link.target("tosock")).string("name") == "Surface" { outputs.append(link) }
            }
        }

        private func node(_ link: BlendRecord) throws -> Node {
            let item = try archive.record(link.target("fromnode"))
            return try Node(graph:self,address:link.pointer("fromnode"),record:item,idname:item.string("idname"))
        }

        func source(of socket: UInt64) throws -> (node: Node, socket: String)? {
            var link = links[socket], steps = 0
            while let current = link {
                let from = try node(current)
                guard from.idname == "NodeReroute" else {
                    return try (from,archive.record(current.target("fromsock")).string("identifier"))
                }
                steps += 1
                try BlendLimits.check(steps < 256,"Cyclic Blender node links.")
                guard let input = try from.record.list("inputs",expected:"bNodeSocket").first?.0 else { return nil }
                link = links[input]
            }
            return nil
        }

        func principled() throws -> Node? {
            // Several outputs can exist. Blender renders the one marked active.
            let active = try outputs.count == 1 ? outputs : outputs.filter {
                try archive.record($0.target("tonode")).int("flag") & 64 != 0
            }
            guard active.count == 1, let from = try source(of:active[0].pointer("tosock"))?.node,
                  from.idname == "ShaderNodeBsdfPrincipled", try from.record.int("flag") & 512 == 0 else { return nil }
            return from
        }

        private func usable(_ node: Node) throws {
            if try node.record.int("flag") & 512 != 0 { throw Skip(reason:"uses a muted node and stays in Blender.") }
        }

        private func texture(_ node: Node, _ socket: String) throws -> BlendTexture {
            try usable(node)
            if node.idname == "ShaderNodeSeparateColor" {
                let channels: [String:BlendTexture.Channel] = ["Red":.red,"Green":.green,"Blue":.blue]
                guard try node.byte(node.storage(),"mode") == 0, let channel = channels[socket],
                      let source = try node.input("Color").source, source.node.idname == "ShaderNodeTexImage",
                      source.socket == "Color" else { throw node.unsupported() }
                var result = try texture(source.node,source.socket)
                result.channel = channel
                return result
            }
            guard node.idname == "ShaderNodeTexImage" else { throw node.unsupported() }
            let image = try node.record.pointer("id")
            guard image != 0 else { throw Skip(reason:"has an empty Image Texture node.") }
            let info = try archive.packedImages(image), storage = try node.storage()
            if let problem = info.compactMap(\.problem).first { throw Skip(reason:problem) }
            guard try storage.int("projection") == 0 else { throw Skip(reason:"uses a projected image, which stays in Blender.") }
            let wrap: SamplerWrap
            switch try storage.int("extension") {
            case 0: wrap = .repeat
            case 3: wrap = .mirroredRepeat
            case 1: wrap = .clampToEdge
            default:
                wrap = .clampToEdge
                notes["clip"] = "image clipping becomes clamping to the edge."
            }
            let interpolation = try storage.int("interpolation")
            if interpolation > 1 { notes["cubic"] = "cubic image filtering becomes linear." }
            return try BlendTexture(image:image,uv:mapping(node.input("Vector")),wrap:wrap,
                filter:interpolation == 1 ? .nearest : .linear,channel:socket == "Alpha" ? .alpha : .color,
                space:archive.record(archive.target(image,scope:-1)).nested("colorspace_settings").string("name"))
        }

        private func mapping(_ socket: Socket) throws -> String? {
            guard let (node,output) = socket.source else { return nil }
            try usable(node)
            switch node.idname {
            case "ShaderNodeUVMap":
                let name = try node.storage().string("uv_map")
                return name.isEmpty ? nil : name
            case "ShaderNodeTexCoord" where output == "UV": return nil
            case "ShaderNodeMapping":
                let parts = try ["Location","Rotation","Scale"].map { try node.input($0) }
                let moved = try parts.contains { $0.source != nil } || parts[0].vector() != .zero ||
                    parts[1].vector() != .zero || parts[2].vector() != SIMD3(repeating:1)
                if moved { notes["mapping"] = "images transfer without their Mapping offset, rotation and scale." }
                return try mapping(node.input("Vector"))
            default: throw Skip(reason:"uses \(node.title) coordinates, which stay in Blender.")
            }
        }

        private func constantMath(_ node: Node) throws -> (Socket,Double)? {
            let a = try node.input("Value"), b = try node.input("Value_001")
            if b.source == nil { return (a,try b.float()) }
            if a.source == nil { return (b,try a.float()) }
            return nil
        }

        func scalar(_ socket: Socket, depth: Int = 0) throws -> (BlendTexture?,Double) {
            guard depth < 16 else { throw Skip(reason:"uses a deep node chain, which stays in Blender.") }
            guard let (node,output) = socket.source else { return (nil,try socket.float()) }
            try usable(node)
            switch node.idname {
            case "ShaderNodeMath":
                guard try node.record.short("custom1") == BlendMathNode.multiply.rawValue, try node.record.short("custom2") & 1 == 0,
                      let (rest,factor) = try constantMath(node) else { throw node.unsupported() }
                let inner = try scalar(rest,depth:depth+1)
                return (inner.0,inner.1*factor)
            case "ShaderNodeValue":
                return (nil,try archive.record(node.output().target("default_value")).float("value"))
            default: return (try texture(node,output),1)
            }
        }

        func coverage(_ socket: Socket) throws -> (texture: BlendTexture?, factor: Double, cutoff: Double?) {
            func cutoff(_ node: Node) throws -> (texture: BlendTexture?, factor: Double, cutoff: Double?) {
                let limit = try node.input("Value_001")
                guard limit.source == nil else { throw node.unsupported() }
                let inner = try scalar(node.input("Value"))
                return try (inner.0,inner.1,limit.float())
            }
            if let node = socket.source?.node, node.idname == "ShaderNodeMath" {
                try usable(node)
                switch BlendMathNode(rawValue:try node.record.short("custom1")) {
                case .greaterThan: return try cutoff(node)
                case .subtract:
                    let one = try node.input("Value")
                    guard one.source == nil, try one.float() == 1,
                          let below = try node.input("Value_001").source?.node, below.idname == "ShaderNodeMath",
                          try below.record.short("custom1") == BlendMathNode.lessThan.rawValue else { throw node.unsupported() }
                    return try cutoff(below)
                default: break
                }
            }
            let plain = try scalar(socket)
            return (plain.0,plain.1,nil)
        }

        typealias Color = (tint: SIMD3<Double>, texture: BlendTexture?, occlusion: (BlendTexture,Double)?)

        func color(_ socket: Socket, depth: Int = 0) throws -> Color {
            guard depth < 16 else { throw Skip(reason:"uses a deep node chain, which stays in Blender.") }
            guard let (node,output) = socket.source else { return (try socket.vector(),nil,nil) }
            try usable(node)
            switch node.idname {
            case "ShaderNodeRGB":
                let value = try archive.record(node.output().target("default_value"))
                let p = try value.field("value",size:16)
                return (try SIMD3(archive.float(p),archive.float(p+4),archive.float(p+8)),nil,nil)
            case "ShaderNodeMix":
                let mode = try node.storage(), fac = try node.input("Factor_Float")
                guard try mode.short("data_type") == 2, try node.byte(mode,"blend_type") == 2,
                      fac.source == nil else { throw node.unsupported() }
                let factor = min(1,max(0,try fac.float()))
                let a = try node.input("A_Color"), b = try node.input("B_Color")
                let isData: (Socket) throws -> BlendTexture? = { socket in
                    guard let source = socket.source,
                          ["ShaderNodeSeparateColor","ShaderNodeTexImage"].contains(source.node.idname) else { return nil }
                    let texture = try self.texture(source.node,source.socket)
                    return texture.channel == .color && texture.space == "sRGB" ? nil : texture
                }
                if let shade = try isData(b) {
                    var result = try color(a,depth:depth+1)
                    guard result.occlusion == nil else { throw node.unsupported() }
                    result.occlusion = (shade,factor)
                    return result
                }
                if b.source == nil {
                    var result = try color(a,depth:depth+1)
                    result.tint *= SIMD3(repeating:1-factor) + factor*(try b.vector())
                    return result
                }
                guard a.source == nil, factor == 1 else { throw node.unsupported() }
                var result = try color(b,depth:depth+1)
                result.tint *= try a.vector()
                return result
            default:
                let texture = try texture(node,output)
                guard texture.channel == .color else { throw node.unsupported() }
                return (SIMD3(repeating:1),texture,nil)
            }
        }

        func normal(_ socket: Socket) throws -> (texture: BlendTexture, strength: Double, directX: Bool) {
            guard let (node,_) = socket.source else { throw Skip(reason:"is not connected.") }
            try usable(node)
            guard node.idname == "ShaderNodeNormalMap" else { throw node.unsupported() }
            let storage = try node.storage(), strength = try node.input("Strength"), color = try node.input("Color")
            guard try storage.int("space") == 0 else { throw Skip(reason:"is not a tangent-space map and stays in Blender.") }
            guard strength.source == nil, let source = color.source else { throw node.unsupported() }
            let texture = try texture(source.node,source.socket)
            guard texture.channel == .color else { throw node.unsupported() }
            let uv = try storage.string("uv_map")
            if !uv.isEmpty && uv != texture.uv { notes["tangent"] = "normal tangents follow the normal image's UV map." }
            return try (texture,strength.float(),node.byte(storage,"convention") == 1)
        }
    }
}

struct BlendPackedImage {
    let tile: Int
    let bytes: Data
    let problem: String?
}

extension BlendArchive {
    /// Packed local PNG and JPEG bytes only. A path is never resolved.
    func packedImages(_ address: UInt64) throws -> [BlendPackedImage] {
        func problem(_ text: String) -> [BlendPackedImage] { [.init(tile:1001,bytes:Data(),problem:text)] }
        let block = try target(address,scope:-1)
        guard block.code == "IM" else { return problem("uses a linked image, which stays in Blender.") }
        let source = try record(block), id = try source.nested("id")
        guard source.layout.name == "Image", try id.pointer("lib") == 0, try id.pointer("override_library") == 0 else {
            return problem("uses a linked image, which stays in Blender.")
        }
        let kind = try source.short("source"), name = try String(id.string("name").dropFirst(2))
        guard kind == 1 || kind == 6 else { return problem("uses the generated or animated image \(name), which stays in Blender.") }
        let files = try source.list("packedfiles",expected:"ImagePackedFile")
        guard !files.isEmpty, kind == 6 || files.count == 1 else {
            return problem("uses the external image \(name). Pack it in Blender first. External paths are never opened.")
        }
        let tiles = try files.map { _,entry -> BlendPackedImage in
            let packed = try record(entry.target("packedfile"))
            try BlendLimits.check(packed.layout.name == "PackedFile")
            let size = try packed.int("size"), data = try packed.target("data")
            try BlendLimits.check(size > 0 && size <= data.length && data.length - size <= 7 && data.schema == 0,
                                  "Invalid packed image data range.")
            let bytes = self.data.subdata(in:data.start..<(data.start+size))
            let known = bytes.starts(with:[137,80,78,71]) || bytes.starts(with:[255,216])
            return .init(tile:kind == 6 ? try entry.int("tile_number") : 1001,bytes:bytes,
                         problem:known ? nil : "uses the image \(name), which is not PNG or JPEG and stays in Blender.")
        }.sorted { $0.tile < $1.tile }
        try BlendLimits.check(Set(tiles.map(\.tile)).count == tiles.count && tiles.allSatisfy { (1001...2000).contains($0.tile) },
                              "Invalid or repeated UDIM tile number.")
        return tiles
    }
}

/// Turns recognized lookups into native image resources and bindings.
struct BlendImages {
    private var images = [String:ImageID]()
    private var decodedBytes: UInt64 = 0
    /// Named UV maps resolve once the meshes that use a material are known.
    private(set) var namedMaps = [(material: MaterialID, slot: BlendSurface.Slot, name: String)]()

    private mutating func store(_ bytes: Data, name: String, _ doc: inout DocumentSnapshot) throws -> ImageID {
        let hash = ImageResource.computeSHA256Hex(bytes)
        if let id = images[hash] { return id }
        let info = try ExchangeImageValidator.validateImageHeader(data:bytes)
        decodedBytes += info.decodedRGBABytes
        try BlendLimits.check(decodedBytes <= ExchangeLimits.maxDecodedTextureBytes,"Packed images exceed the document texture budget.")
        let image = ImageResource(name:name,format:info.format,width:info.width,height:info.height,encodedBytes:bytes)
        doc.images[image.id] = image
        images[hash] = image.id
        return image.id
    }

    private func binding(_ tiles: [(Int,ImageID)], _ texture: BlendTexture) -> TextureBinding? {
        guard let first = tiles.first else { return nil }
        let tiled = tiles.count > 1 || first.0 != 1001
        return .init(imageID:first.1,wrapS:texture.wrap,wrapT:texture.wrap,minFilter:texture.filter,magFilter:texture.filter,
                     udimTiles:tiled ? Dictionary(uniqueKeysWithValues:tiles) : nil)
    }

    private mutating func direct(_ texture: BlendTexture, _ a: BlendArchive, _ doc: inout DocumentSnapshot) throws -> TextureBinding? {
        let name = try String(a.record(a.target(texture.image,scope:-1)).nested("id").string("name").dropFirst(2))
        return try binding(a.packedImages(texture.image).map { ($0.tile,try store($0.bytes,name:name,&doc)) },texture)
    }

    /// Four output channels, each from one image channel or a constant.
    private mutating func pack(_ channels: [(BlendTexture?,BlendTexture.Channel,UInt8)], invertGreen: Bool = false,
                               color: Bool, name: String, _ a: BlendArchive,
                               _ doc: inout DocumentSnapshot) throws -> TextureBinding? {
        let sources = channels.compactMap { $0.0 }
        guard let first = sources.first else { return nil }
        var results = [(Int,ImageID)]()
        for (index,tile) in try a.packedImages(first.image).enumerated() {
            try Task.checkCancellation()
            var decoded = [UInt64:(bytes:[UInt8],width:Int,height:Int)]()
            for source in sources where decoded[source.image] == nil {
                let files = try a.packedImages(source.image)
                try BlendLimits.check(index < files.count,"Mismatched UDIM tiles.")
                _ = try ExchangeImageValidator.validateImageHeader(data:files[index].bytes)
                guard let pixels = ColorService.decodeRGBA8(data:files[index].bytes,isSRGB:false) else {
                    throw ExchangeError.invalidInput("Cannot decode a packed Blender image.")
                }
                decoded[source.image] = pixels
            }
            let width = decoded.values.map(\.width).max() ?? 1, height = decoded.values.map(\.height).max() ?? 1
            // A wide image with a tall one could need far more than either.
            try BlendLimits.check(UInt64(width)*UInt64(height)*4 <= ExchangeLimits.maxDecodedTextureBytes - decodedBytes,
                                  "Packed images exceed the document texture budget.")
            var output = Data(count:width*height*4)
            for (slot,(texture,channel,constant)) in channels.enumerated() {
                guard let texture, let image = decoded[texture.image] else {
                    for i in 0..<(width*height) { output[i*4+slot] = constant }
                    continue
                }
                // Color channels stay encoded. Data read from an sRGB image is linear.
                let linearize = texture.space == "sRGB" && channel != .alpha && (!color || slot == 3)
                let level = (0..<256).map { linearize ? Double(ColorService.sRGBToLinear(Float($0)/255))*255 : Double($0) }
                let offset: Int? = switch channel {
                case .red: 0
                case .green: 1
                case .blue: 2
                case .alpha: 3
                case .color: nil
                }
                for y in 0..<height {
                    let row = y*image.height/height
                    for x in 0..<width {
                        let p = (row*image.width + x*image.width/width)*4
                        let value: Double
                        if let offset { value = level[Int(image.bytes[p+offset])] } else {
                            // Blender turns a linear color into a number with Rec. 709 luminance.
                            value = 0.2126*level[Int(image.bytes[p])]+0.7152*level[Int(image.bytes[p+1])]+0.0722*level[Int(image.bytes[p+2])]
                        }
                        let byte = UInt8(max(0,min(255,value.rounded())))
                        output[(y*width+x)*4+slot] = invertGreen && slot == 1 ? 255-byte : byte
                    }
                }
            }
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8:output,width:width,height:height,isSRGB:color).get()
            results.append((tile.tile,try store(png,name:name,&doc)))
        }
        return binding(results,first)
    }

    mutating func apply(_ surface: BlendSurfaceRecord, archive a: BlendArchive, to doc: inout DocumentSnapshot) throws -> MaterialResource {
        var mat = surface.material
        func scalar(_ texture: BlendTexture?) -> (BlendTexture?,BlendTexture.Channel,UInt8) {
            (texture,texture?.channel ?? .color,255)
        }
        if surface.packsBase {
            mat.baseColorTexture = try pack([(surface.color,.red,255),(surface.color,.green,255),(surface.color,.blue,255),
                                             scalar(surface.alpha)],color:true,name:mat.name+" color",a,&doc)
        } else if let color = surface.color { mat.baseColorTexture = try direct(color,a,&doc) }
        if surface.packsCombined {
            mat.metallicRoughnessTexture = try pack([(nil,.red,255),scalar(surface.roughness),scalar(surface.metallic),(nil,.alpha,255)],
                                                    color:false,name:mat.name+" metallic-roughness",a,&doc)
        } else if let texture = surface.roughness { mat.metallicRoughnessTexture = try direct(texture,a,&doc) }
        if let texture = surface.occlusion {
            let gray = scalar(texture)
            mat.occlusionTexture = try surface.packsOcclusion
                ? pack([gray,gray,gray,(nil,.alpha,255)],color:false,name:mat.name+" occlusion",a,&doc) : direct(texture,a,&doc)
        }
        if let texture = surface.normal {
            mat.normalTexture = try surface.packsNormal
                ? pack([(texture,.red,0),(texture,.green,0),(texture,.blue,0),(nil,.alpha,255)],invertGreen:true,
                       color:false,name:mat.name+" normal",a,&doc) : direct(texture,a,&doc)
        }
        if let texture = surface.emission { mat.emissiveTexture = try direct(texture,a,&doc) }
        for (slot,texture) in [(BlendSurface.Slot.baseColor,surface.color ?? surface.alpha),
                               (.metallicRoughness,surface.roughness ?? surface.metallic),(.occlusion,surface.occlusion),
                               (.normal,surface.normal),(.emissive,surface.emission)] {
            if let name = texture?.uv { namedMaps.append((mat.id,slot,name)) }
        }
        return mat
    }

    /// A native binding stores one layer number for every mesh that uses it.
    /// Nil follows each mesh's own render map when the numbers disagree.
    func resolveMaps(in doc: inout DocumentSnapshot) {
        var users = [MaterialID:Set<MeshID>]()
        for object in doc.objects.values {
            guard let data = object.kind.meshData else { continue }
            for case let id? in data.materialSlots { users[id,default:[]].insert(data.meshID) }
        }
        for (material,slot,name) in namedMaps {
            let layers = Set((users[material] ?? []).map { id in
                doc.meshes[id]?.uvLayers.first { $0.name == name }?.id
            })
            if layers.count == 1, let id = layers.first ?? nil { doc.materials[material]?[keyPath:slot.path]?.uvLayerID = id }
        }
    }
}

extension BlendArchive {
    /// Native bindings use layer numbers. Report a named map that has another
    /// number, or is missing, on some mesh that uses the material.
    func uvMapLosses(_ surfaces: [UInt64:BlendSurfaceRecord]) throws -> [String] {
        let named = surfaces.compactMapValues { surface -> Set<String>? in
            let names = Set([surface.color,surface.alpha,surface.metallic,surface.roughness,surface.occlusion,
                             surface.normal,surface.emission].compactMap { $0?.uv })
            return names.isEmpty ? nil : names
        }
        guard !named.isEmpty else { return [] }
        var positions = [UInt64:[String:Set<Int>]](), maps = [UInt64:[String]]()
        for block in blocks where block.code == "OB" {
            let object = try record(block), data = try object.pointer("data")
            guard try object.short("type") == 1, let index = addresses[.init(scope:-1,address:data)],
                  blocks[index].code == "ME" else { continue }
            let mesh = try record(blocks[index])
            if maps[data] == nil { maps[data] = try mesh.uvMapNames() }
            var used = [UInt64]()
            for owner in [mesh,object] {
                let count = owner.layout.name == "Mesh" ? try owner.short("totcol") : try owner.int("totcol")
                guard count > 0, try owner.pointer("mat") != 0 else { continue }
                let slots = try owner.target("mat")
                try BlendLimits.check(slots.length >= count*8)
                used += try (0..<count).map { try value(slots.start+$0*8,UInt64.self) }
            }
            for id in Set(used) {
                for name in named[id] ?? [] {
                    positions[id,default:[:]][name,default:[]].insert(maps[data]?.firstIndex(of:name) ?? -1)
                }
            }
        }
        return positions.flatMap { id,names in
            names.filter { $0.value.count > 1 || $0.value.contains(-1) }.map { name,_ in
                "Material \(surfaces[id]?.material.name ?? ""): the UV map \(name) is missing or ordered differently on some meshes. The material uses each mesh's render map."
            }
        }
    }
}

extension BlendRecord {
    func uvMapNames() throws -> [String] {
        let storage = try nested("attribute_storage")
        guard try storage.pointer("dna_attributes") != 0 else { return [] }
        let attributes = try storage.target("dna_attributes")
        return try (0..<attributes.count).compactMap { index in
            let item = try archive.record(attributes,index)
            guard try item.short("data_type") == 6, try archive.value(item.field("domain",size:1),UInt8.self) == 3 else { return nil }
            let name = try item.target("name")
            return try archive.string(name.start,name.length)
        }
    }
}
