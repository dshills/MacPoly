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

extension BlendRecord {
    /// The source inventory cannot review losses in unopened libraries. Only
    /// accept static constants from a direct material, never another dependency.
    func linkedMaterial() throws -> MaterialResource {
        let name = try nested("id").string("name").dropFirst(2)
        let unsupported = ExchangeError.unsupportedFeature(
            "Linked material \(name) requires static factors or a single constant Principled surface.")
        // Compact libraries written by MacPoly omit animation fields.
        guard layout.name == "Material", try hasStaticInputs() else { throw unsupported }
        if try pointer("nodetree") != 0 {
            let tree = try archive.record(target("nodetree"))
            guard tree.layout.name == "bNodeTree", try tree.hasStaticInputs(),
                  try tree.list("links",expected:"bNodeLink").count == 1 else { throw unsupported }
        }
        let surface = try BlendSurfaceRecord(self)
        guard surface.losses.isEmpty, surface.material.shaderGraph == nil else { throw unsupported }
        return surface.material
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
        if graph.competingTargets {
            lose("Material Output nodes target different render engines. Viewport factors transfer.")
            return
        }
        guard let root = try graph.principled() else {
            losses.append("Material \(material.name): its output is not a single Principled BSDF. Viewport factors transfer.")
            return
        }
        let grouped = try root.usesGroups() ? record.surface(root:root.record,address:root.address) : nil
        graph.scalarGroups = grouped?.scalars ?? [:]
        try read(root,graph,blended:blended)
        if let grouped { retainGroupIfEquivalent(grouped.graph) }
        planPacking(record.archive)
    }

    // MaterialIR resolves the four-input Principled program over the stored
    // factors, resetting these other terms to its closure defaults.
    mutating func retainGroupIfEquivalent(_ program: ShaderNodeGraph) {
        guard material.transmissionFactor == 0, material.ior == 1.5, material.emissiveFactor == .zero,
              emission == nil, material.anisotropy == 0, material.subsurfaceFactor == 0 else {
            lose("Scalar groups become constant values to preserve the other Principled inputs.")
            return
        }
        material.shaderGraph = program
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
        private var surfaceLinks = [BlendRecord]()
        let competingTargets: Bool
        var notes = [String:String]()
        var scalarGroups = [UInt64:Double]()

        init(_ tree: BlendRecord) throws {
            archive = tree.archive
            // A disconnected output can be active. Different engine targets
            // can also resolve to different outputs even with one active bit.
            let outputs = try tree.list("nodes",expected:"bNode",limit:100_000).filter {
                try $0.1.string("idname") == "ShaderNodeOutputMaterial"
            }
            competingTargets = try Set(outputs.map { try $0.1.short("custom1") }).count > 1
            let active = try outputs.filter { try $0.1.int("flag") & 64 != 0 }
            let selected = try active.count == 1 && active[0].1.int("flag") & 512 == 0 ? active[0].0 : nil
            for (_,link) in try tree.list("links",expected:"bNodeLink",limit:100_000) {
                // A muted link behaves like an unconnected socket.
                guard try link.int("flag") & 16 == 0 else { continue }
                links[try link.pointer("tosock")] = link
                if try link.pointer("tonode") == selected,
                   try archive.record(link.target("tosock")).string("name") == "Surface" { surfaceLinks.append(link) }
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
            guard surfaceLinks.count == 1, let from = try source(of:surfaceLinks[0].pointer("tosock"))?.node,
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
            case "ShaderNodeGroup":
                guard let value = scalarGroups[socket.address] else { throw node.unsupported() }
                return (nil,value)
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

extension BlendArchive {
    /// Blender clears ID.us on disk. Follow the actual mesh slots and object
    /// overrides once, independently of how many procedural materials exist.
    func sharedMaterialPairs() throws -> Set<UInt64> {
        var objects = [UInt64:[BlendRecord]](), counts = [UInt64:Int](), excluded = Set<UInt64>()
        func slots(_ owner: BlendRecord, _ key: String, _ count: Int) throws -> [UInt64] {
            guard count != 0 else { return [] }
            let data = try owner.target(key)
            try BlendLimits.check((1...32767).contains(count) && data.schema == 0 && data.length == count*8,
                                  "Invalid Blender material slot array.")
            return try (0..<count).map { try value(data.start+8*$0,UInt64.self) }
        }
        // A curve, another data type or an object override can also reference
        // the same material. None is an eligible third slot in this profile.
        for block in blocks where block.code != "DATA" && block.schema > 0 && block.code != "ME" {
            let layout = layouts[block.schema]
            if layout.name == "GreasePencil" {
                let item = try record(block)
                excluded.formUnion(try slots(item,"material_array",item.short("material_array_size")))
            } else if layout.fields["mat"]?.type == "Material" {
                let item = try record(block)
                if layout.name == "Object", try item.short("type") == 1 {
                    objects[try item.pointer("data"),default:[]].append(item)
                }
                if try item.pointer("mat") != 0 {
                    let n = try layout.name == "Object" ? item.int("totcol") : item.short("totcol")
                    excluded.formUnion(try slots(item,"mat",n))
                }
            }
        }
        for block in blocks where block.code == "ME" {
            let mesh = try record(block)
            let materials = try slots(mesh,"mat",mesh.short("totcol"))
            guard materials.count == 1, let material = materials.first, material != 0,
                  let users = objects[block.address], users.count == 1, let object = users.first,
                  try mesh.isLocalData(), try object.isLocalData(), try object.int("totcol") == 1,
                  try object.usesMeshSlot(), try mesh.uvMapNames().contains("UVMap") else {
                excluded.formUnion(materials)
                continue
            }
            counts[material,default:0] += 1
        }
        return Set(counts.filter { $0.value == 2 }.keys).subtracting(excluded)
    }
}

private extension BlendRecord {
    func isLocalData() throws -> Bool {
        let id = try nested("id")
        return try id.pointer("lib") == 0 && id.pointer("override_library") == 0
    }

    func usesMeshSlot() throws -> Bool {
        guard try pointer("matbits") != 0 else { return true }
        let flags = try target("matbits")
        return try flags.schema == 0 && flags.length == 1 && archive.value(flags.start,UInt8.self) == 0
    }
}

/// Stop indices belong to the inspected archive. Validate the entire edit at
/// Blender precision without sorting, merging or changing the active count.
struct BlendRampPositions {
    let stops: [(path:String,value:Double)]

    func validate(_ edits: [String:Double]) throws {
        var previous: Float = -.infinity
        for (path,original) in stops {
            let position = edits[path] ?? original
            try BlendLimits.check((0...1).contains(position) && Float(position) > previous,
                                  "Color Ramp stops must stay strictly ordered in [0, 1] at Float precision.")
            previous = Float(position)
        }
    }
}

/// Values from the checked UVMap → normalized 3D fBM → linear RGB ramp → RGBA Mix
/// branch. Fac also drives Principled Roughness. Names are labels, identifiers
/// are local to one material, and stops retain their Blender indices.
struct BlendSharedNoiseGraph: Equatable {
    struct Node: Equatable {
        let id: Int
        let name: String
    }
    struct Noise: Equatable {
        let scale, roughness, detail, lacunarity, distortion: Double
    }
    struct Stop: Equatable {
        let position: Double
        let color: SIMD4<Double>
    }
    struct Defaults: Equatable {
        let rampFactor: Double
        let colorA, baseColor: SIMD4<Double>
        let roughness, metallic: Double
        let emission: SIMD4<Double>
    }
    let owner: String
    let address: UInt64
    let uvMap: String
    let coordinates, grain, palette, mix, principled, output: Node
    let noise: Noise
    let stops: [Stop]
    let factor: Double
    let colorB: SIMD4<Double>

    /// These limits apply only to the measured CPU branch. A Blender copy
    /// retains the original Noise settings and can use narrower Float spans.
    enum Unsupported: Error, Equatable {
        case detail(Double), lacunarity(Double), distortion(Double)
        case stopSpacing(upperIndex: Int)
        case mapping, socket(String)
    }

    func validateMeasuredInputs() throws {
        guard noise.detail == 2 else { throw Unsupported.detail(noise.detail) }
        guard noise.lacunarity == 2 else { throw Unsupported.lacunarity(noise.lacunarity) }
        guard noise.distortion == 0 else { throw Unsupported.distortion(noise.distortion) }
        for i in stops.indices.dropFirst() {
            guard Float(stops[i].position) - Float(stops[i-1].position) >= 1e-9 else {
                throw Unsupported.stopSpacing(upperIndex:i)
            }
        }
    }
}

/// The inventory qualifies a unique local material and two mesh users first.
/// Source-copy eligibility never depends on the narrower CPU sampling profile.
struct BlendSharedSurface {
    let fields: [(path:String,offset:Int,maximum:Double)]
    let positions: BlendRampPositions
    /// Raw source values include finite settings outside the measured profile.
    let graph: BlendSharedNoiseGraph

    private let inputs: [String:BlendRecord]
    private let settings: BlendRecord

    private static func target(_ item: BlendRecord, _ key: String, _ type: String) throws -> BlendRecord {
        let block = try item.target(key)
        try BlendLimits.check(block.count == 1 && item.archive.layouts[block.schema].name == type,
                              "Expected one \(type) storage block.")
        return try item.archive.record(block)
    }

    private static func input(_ inputs: [String:BlendRecord], _ type: String, _ key: String,
                              _ kind: String, linked: Bool = false) throws -> Int {
        let rgba = kind == "NodeSocketColor"
        guard let socket = inputs[type+"/"+key], try (socket.pointer("link") != 0) == linked,
              try socket.short("flag") & 12 == (linked ? 4 : 0), try socket.string("idname") == kind,
              try socket.short("type") == (rgba ? 2 : 0) else {
            throw ExchangeError.invalidInput("Expected an enabled, \(linked ? "linked" : "unlinked") \(key) socket.")
        }
        let item = try target(socket,"default_value",rgba ? "bNodeSocketValueRGBA" : "bNodeSocketValueFloat")
        return try item.field("value",size:rgba ? 16 : 4)
    }

    init(_ material: BlendRecord, owner: String, address: UInt64) throws {
        let archive = material.archive
        let tree = try Self.target(material,"nodetree","bNodeTree")
        // DATA addresses are local to this owner. Reject extra unlisted records
        // that could carry another tree or alias an editable default.
        var counts = [String:Int]()
        for block in archive.blocks[material.scope...].prefix(while:{ $0.scope == material.scope }) {
            counts[archive.layouts[block.schema].name,default:0] += block.count
        }
        try BlendLimits.check(counts["bNodeTree"] == 1,"Ambiguous embedded material tree.")
        try BlendLimits.check(try material.byte("use_nodes") == 1 && tree.pointer("owner_id") == address &&
                              tree.string("idname") == "ShaderNodeTree" && tree.isLocalData(),
                              "Expected a local, embedded material shader tree.")
        try BlendLimits.check(try material.pointer("adt") == 0 && tree.pointer("adt") == 0,
                              "Material or shader animation and drivers are unsupported.")
        let uv = "ShaderNodeUVMap", noise = "ShaderNodeTexNoise", ramp = "ShaderNodeValToRGB"
        let mix = "ShaderNodeMix", surface = "ShaderNodeBsdfPrincipled", output = "ShaderNodeOutputMaterial"
        // Legacy type code and socket counts in the qualified Blender 5.3 layout.
        let types = [uv:(187,0,1),noise:(150,9,2),ramp:(104,1,2),mix:(713,10,4),
                     surface:(193,34,1),output:(124,4,0)]
        var nodes = [String:BlendRecord](), ids = Set<Int>(), names = Set<String>()
        var sockets = [UInt64:(node:UInt64,key:String)](), defaults = Set<UInt64>()
        var inputs = [String:BlendRecord](), outputs = [String:BlendRecord]()
        func list(_ item: BlendRecord, _ key: String, _ type: String) throws -> [(UInt64,BlendRecord)] {
            let items = try item.list(key,expected:type,limit:64)
            var prior: UInt64 = 0
            for (address,element) in items {
                try BlendLimits.check(try element.pointer("prev") == prior && archive.target(address,scope:item.scope).count == 1,
                                      "Malformed \(key) list.")
                prior = address
            }
            try BlendLimits.check(try item.nested(key).pointer("last") == prior,"Malformed \(key) tail.")
            return items
        }
        let items = try list(tree,"nodes","bNode")
        try BlendLimits.check(items.count == types.count && counts["bNode"] == items.count,
                              "Expected exactly six shader nodes.")
        for (nodeAddress,node) in items {
            let type = try node.string("idname"), id = try node.int("identifier")
            guard let schema = types[type], try schema.0 == node.short("type"), nodes[type] == nil,
                  try node.pointer("id") == 0, try node.pointer("parent") == 0 else {
                throw ExchangeError.invalidInput("Unexpected shader node.")
            }
            try BlendLimits.check(try id > 0 && ids.insert(id).inserted && names.insert(node.string("name")).inserted,
                                  "Missing or ambiguous shader node identifier or name.")
            try BlendLimits.check(try node.int("flag") & 512 == 0,"Muted shader node.")
            nodes[type] = node
            for direction in ["inputs","outputs"] {
                let input = direction == "inputs"
                let ports = try list(node,direction,"bNodeSocket")
                try BlendLimits.check(ports.count == (input ? schema.1 : schema.2),"Incomplete shader socket list.")
                for (socketAddress,socket) in ports {
                    let key = try type + "/" + socket.string("identifier")
                    let value = try socket.pointer("default_value")
                    try BlendLimits.check(try socket.short("in_out") == (input ? 1 : 2) && sockets[socketAddress] == nil &&
                                          (value == 0 || defaults.insert(value).inserted) &&
                                          (input ? inputs[key] : outputs[key]) == nil,
                                          "Ambiguous socket, direction or default value.")
                    sockets[socketAddress] = (nodeAddress,key)
                    if input { inputs[key] = socket } else { outputs[key] = socket }
                }
            }
        }
        try BlendLimits.check(counts["bNodeSocket"] == sockets.count,"Ambiguous material socket records.")
        // Only these six active edges are permitted, including both uses of Fac.
        var edges = [uv+"/UV": [noise+"/Vector"], noise+"/Fac": [ramp+"/Fac",surface+"/Roughness"],
                     ramp+"/Color": [mix+"/A_Color"], mix+"/Result_Color": [surface+"/Base Color"],
                     surface+"/BSDF": [output+"/Surface"]]
        let links = try list(tree,"links","bNodeLink")
        try BlendLimits.check(links.count == 6 && counts["bNodeLink"] == links.count,"Expected exactly six shader links.")
        let kinds = ["NodeSocketFloat":0,"NodeSocketFloatFactor":0,"NodeSocketVector":1,
                     "NodeSocketColor":2,"NodeSocketShader":3]
        for (address,link) in links {
            // NODE_LINK_VALID without NODE_LINK_MUTED.
            guard try link.int("flag") & 18 == 2,
                  let from = try sockets[link.pointer("fromsock")], let to = try sockets[link.pointer("tosock")],
                  try link.pointer("fromnode") == from.node, try link.pointer("tonode") == to.node,
                  let source = outputs[from.key], let input = inputs[to.key],
                  try input.pointer("link") == address, try input.short("flag") & 12 == 4,
                  try source.short("flag") & 12 == 4, try source.short("type") == input.short("type"),
                  try kinds[source.string("idname")] == source.short("type"),
                  try kinds[input.string("idname")] == input.short("type"),
                  let i = edges[from.key]?.firstIndex(of:to.key) else {
                throw ExchangeError.invalidInput("Invalid, muted or unexpected shader link.")
            }
            edges[from.key]?.remove(at:i)
        }
        guard let coordinates = nodes[uv], let grain = nodes[noise], let palette = nodes[ramp],
              let color = nodes[mix], let shader = nodes[surface], let root = nodes[output] else {
            throw ExchangeError.invalidInput("Missing shader nodes.")
        }
        try BlendLimits.check(try root.int("flag") & 64 != 0 && root.short("custom1") == 0,
                              "Expected the active all-target material output.")
        let uvMap = try Self.target(coordinates,"storage","NodeShaderUVMap").string("uv_map")
        try BlendLimits.check(try uvMap == "UVMap" && coordinates.short("custom1") == 0,"Expected the mesh UVMap.")
        let settings = try Self.target(grain,"storage","NodeTexNoise")
        try BlendLimits.check(try settings.int("dimensions") == 3 && settings.byte("type") == 1 &&
                              settings.byte("normalize") == 1,"Expected normalized 3D fBM Noise.")
        let mode = try Self.target(color,"storage","NodeShaderMix")
        try BlendLimits.check(try mode.short("data_type") == 2 && mode.byte("blend_type") == 0 &&
                              mode.byte("factor_mode") == 0 && mode.byte("clamp_factor") == 1 &&
                              mode.byte("clamp_result") == 0,"Expected RGBA Mix with only its factor clamped.")
        let band = try Self.target(palette,"storage","ColorBand")
        let count = try band.short("tot")
        guard (2...3).contains(count), try band.byte("ipotype") == 0, try band.byte("color_mode") == 0,
              let index = archive.typeIndex["CBData"] else {
            throw ExchangeError.invalidInput("Expected a linear RGB Color Ramp with two or three stops.")
        }

        self.inputs = inputs
        self.settings = settings

        var fields = [(path:String,offset:Int,maximum:Double)]()
        func field(_ node: BlendRecord, _ key: String, _ offset: Int, max: Double = 1) throws -> (path:String,value:Double) {
            let path = try "\(owner)/node/\(node.int("identifier"))/\(key)"
            let value = try archive.float(offset)
            try BlendLimits.check((0...max).contains(value),"Out-of-range \(key) value.")
            fields.append((path,offset,max))
            return (path,value)
        }
        // These three read-only inputs must be finite even for an archive copy.
        // Keep their exact values for the separate measured-input check.
        let detail = try archive.float(Self.input(inputs,noise,"Detail","NodeSocketFloat"))
        let lacunarity = try archive.float(Self.input(inputs,noise,"Lacunarity","NodeSocketFloat"))
        let distortion = try archive.float(Self.input(inputs,noise,"Distortion","NodeSocketFloat"))
        let scale = try field(grain,"Scale",Self.input(inputs,noise,"Scale","NodeSocketFloat"),max:1000).value
        let roughness = try field(grain,"Roughness",Self.input(inputs,noise,"Roughness","NodeSocketFloatFactor")).value
        let factor = try field(color,"Factor_Float",Self.input(inputs,mix,"Factor_Float","NodeSocketFloatFactor")).value
        let b = try Self.input(inputs,mix,"B_Color","NodeSocketColor")
        try BlendLimits.check(try archive.float(b+12) == 1,"Expected opaque Mix input B.")
        var colorB = SIMD4<Double>(repeating:1)
        for (i,c) in ["r","g","b"].enumerated() {
            colorB[i] = try field(color,"B_Color."+c,b+i*4).value
        }
        let layout = archive.layouts[index], start = try band.field("data",size:32*layout.size)
        var stops = [BlendSharedNoiseGraph.Stop](), locations = [(path:String,value:Double)]()
        for i in 0..<count {
            let s = BlendRecord(archive:archive,layout:layout,scope:band.scope,offset:start+i*layout.size)
            try BlendLimits.check(try s.float("a") == 1,"Expected opaque Color Ramp stops.")
            var rgba = SIMD4<Double>(repeating:1)
            for (j,c) in ["r","g","b"].enumerated() {
                rgba[j] = try field(palette,"stop/\(i)/"+c,s.field(c,size:4)).value
            }
            let position = try field(palette,"stop/\(i)/position",s.field("pos",size:4))
            locations.append(position)
            stops.append(.init(position:position.value,color:rgba))
        }
        positions = BlendRampPositions(stops:locations)
        try positions.validate([:])
        self.fields = fields

        func identity(_ node: BlendRecord) throws -> BlendSharedNoiseGraph.Node {
            try .init(id:node.int("identifier"),name:node.string("name"))
        }
        graph = try BlendSharedNoiseGraph(owner:owner,address:address,uvMap:uvMap,
            coordinates:identity(coordinates),grain:identity(grain),palette:identity(palette),
            mix:identity(color),principled:identity(shader),output:identity(root),
            noise:.init(scale:scale,roughness:roughness,detail:detail,lacunarity:lacunarity,distortion:distortion),
            stops:stops,factor:factor,colorB:colorB)
    }

    private func checkMapping() throws {
        let base = try settings.nested("base")
        let mapping = try base.nested("tex_mapping"), adjust = try base.nested("color_mapping")
        let matrix = try mapping.field("mat",size:64)
        guard try mapping.vector("loc") == .zero, try mapping.vector("rot") == .zero,
              try mapping.vector("size") == SIMD3(repeating:1), try mapping.int("flag") == 0,
              try mapping.byte("projx") == 1, try mapping.byte("projy") == 2, try mapping.byte("projz") == 3,
              try mapping.byte("mapping") == 0, try mapping.int("type") == 0, try mapping.pointer("ob") == 0,
              try (0..<16).allSatisfy({ try mapping.archive.float(matrix+4*$0) == ($0%5 == 0 ? 1 : 0) }),
              try adjust.int("flag") == 0, try adjust.float("bright") == 1, try adjust.float("contrast") == 1,
              try adjust.float("saturation") == 1, try adjust.float("blend_factor") == 0 else {
            throw BlendSharedNoiseGraph.Unsupported.mapping
        }
    }

    /// Read the remaining flat-graph inputs only on request. This checks
    /// source sockets, leaving mesh UV precision and other material terms
    /// for conversion. A linked default is distinct from the viewport value.
    func measuredDefaults() throws -> BlendSharedNoiseGraph.Defaults {
        try graph.validateMeasuredInputs()
        try checkMapping()
        let surface = "ShaderNodeBsdfPrincipled"
        func scalar(_ type: String, _ key: String, linked: Bool = false, kind: String = "NodeSocketFloatFactor") throws -> Double {
            let x = try settings.archive.float(Self.input(inputs,type,key,kind,linked:linked))
            guard (0...1).contains(x) else { throw BlendSharedNoiseGraph.Unsupported.socket(key) }
            return x
        }
        func color(_ type: String, _ key: String, linked: Bool = true) throws -> SIMD4<Double> {
            let start = try Self.input(inputs,type,key,"NodeSocketColor",linked:linked)
            var result = SIMD4<Double>()
            for i in 0..<4 {
                let x = try settings.archive.float(start+4*i)
                guard (0...1).contains(x), i != 3 || x == 1 else { throw BlendSharedNoiseGraph.Unsupported.socket(key) }
                result[i] = x
            }
            return result
        }
        guard try scalar(surface,"Alpha") == 1 else { throw BlendSharedNoiseGraph.Unsupported.socket("Alpha") }
        guard try scalar(surface,"Emission Strength",kind:"NodeSocketFloat") == 0 else {
            throw BlendSharedNoiseGraph.Unsupported.socket("Emission Strength")
        }
        return try .init(rampFactor:scalar("ShaderNodeValToRGB","Fac",linked:true),colorA:color("ShaderNodeMix","A_Color"),
                         baseColor:color(surface,"Base Color"),roughness:scalar(surface,"Roughness",linked:true),
                         metallic:scalar(surface,"Metallic"),emission:color(surface,"Emission Color",linked:false))
    }
}
