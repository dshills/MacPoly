import Foundation
import PolyCore
import PolyEvaluation

/// Math node operations as Blender 5.3 reports them through
/// `ShaderNodeMath.bl_rna.properties["operation"].enum_items`.
/// They are not in menu order: SIGN is 25.
enum BlendMathNode: Int {
    case subtract = 1, multiply = 2, lessThan = 15, greaterThan = 16
}

/// The material translation rules between MacPoly and Blender's Principled
/// surface. `MaterialResource` stays authoritative. Everything here is either
/// a named node pattern that both directions know, or a named loss.
///
/// | MacPoly                       | Blender                                             |
/// | base color × tint             | Image → Mix (Multiply) → Base Color                  |
/// | occlusion (R) with strength   | Mix (Multiply, Factor = strength) on Base Color      |
/// | metallic-roughness (G, B)     | Separate Color → Math (Multiply) → inputs            |
/// | normal with scale             | Normal Map (tangent, DirectX, Strength) → Normal     |
/// | emission × factor             | Image → Mix (Multiply) → Emission Color and Strength |
/// | opacity (base color alpha)    | Image Alpha → Math → Alpha                           |
///
/// Color maps use sRGB. Every other map uses Non-Color.
enum BlendSurface {
    /// MacPoly's bitangent follows +V from a top-left origin. Its bakes and
    /// both renderers therefore read green as pointing down the image.
    static let directX = 1
    static let occlusionLabel = "Occlusion"

    enum ColorSpace: String {
        case color = "sRGB", data = "Non-Color"
    }

    /// One Blender Image block per (pixels, color space) pair.
    struct ImageKey: Hashable {
        let sha256: String
        let space: ColorSpace
    }

    enum Slot: CaseIterable {
        case baseColor, metallicRoughness, normal, occlusion, emissive

        var path: WritableKeyPath<MaterialResource,TextureBinding?> {
            switch self {
            case .baseColor: \.baseColorTexture
            case .metallicRoughness: \.metallicRoughnessTexture
            case .normal: \.normalTexture
            case .occlusion: \.occlusionTexture
            case .emissive: \.emissiveTexture
            }
        }
        var space: ColorSpace { self == .baseColor || self == .emissive ? .color : .data }
        var label: String {
            switch self {
            case .baseColor: "base color"
            case .metallicRoughness: "metallic-roughness"
            case .normal: "normal"
            case .occlusion: "occlusion"
            case .emissive: "emission"
            }
        }
    }

    /// Blender's Sampler has one extension and one interpolation per node.
    static func sampler(_ binding: TextureBinding) -> (extend: Int, closest: Bool, exact: Bool) {
        let extend = switch binding.wrapS {
        case .repeat: 0
        case .clampToEdge: 1
        case .mirroredRepeat: 3
        }
        return (extend, binding.magFilter == .nearest,
                binding.wrapS == binding.wrapT && binding.minFilter == binding.magFilter)
    }

    /// Settings without a Principled counterpart, named one by one.
    static func losses(_ mat: MaterialResource) -> [String] {
        var result = [String]()
        func lose(_ text: String) { result.append("Material \(mat.name): \(text)") }
        if mat.normalTexture != nil && mat.normalScale != 1 {
            lose("normal strength \(mat.normalScale) transfers as a number. Blender blends the normal instead of scaling its slope.")
        }
        if mat.surfacePattern != .none { lose("the \(mat.surfacePattern.rawValue) surface pattern stays in MacPoly.") }
        if mat.anime != nil { lose("the anime look stays in MacPoly. The file has the plain material.") }
        if mat.copyVariety?.isVisible == true { lose("the small differences between copies stay in MacPoly. In the file they all look alike.") }
        if mat.volumeDensity > 0 { lose("volume density stays in MacPoly.") }
        if mat.tintDepth > 0 && mat.transmissionFactor > 0 { lose("the depth of the color stays in MacPoly. Blender tints the surface instead.") }
        if mat.softEdges > 0 { lose("soft edges stay in MacPoly. Turn the material into images first to keep them in a normal map.") }
        if mat.hairRoughness > 0 { lose("hair roughness stays in MacPoly.") }
        if mat.dispersion > 0 { lose("dispersion strength transfers as a number. Its spread differs in Blender.") }
        if mat.iridescenceFactor > 0 && mat.iridescenceFactor < 1 {
            lose("partial iridescence becomes a full thin film. Blender has no film strength.")
        }
        if mat.skinProfile != nil { lose("skin profile distances, mask and detail stay in MacPoly.") }
        if mat.subsurfaceFactor > 0 { lose("the scatter color becomes Subsurface Radius. Scattering looks different in Blender.") }
        if mat.sheenColor.max() > 1 { lose("sheen brighter than 1 is limited to 1.") }
        for slot in Slot.allCases {
            if let binding = mat[keyPath:slot.path], !sampler(binding).exact {
                lose("the \(slot.label) image uses one wrap mode and one filter in Blender. The horizontal wrap and magnification filter are kept.")
            }
        }
        return result
    }

    /// A node program is authored in MacPoly. Its baked maps or center sample
    /// are what other renderers see, so those are written too.
    static func resolve(_ mat: MaterialResource) -> (material: MaterialResource, loss: String?) {
        if let size = mat.realSize, mat.shaderGraph == nil {
            return (mat.withoutCover,"Material \(mat.name): its real size stays in MacPoly, so Blender lays the images out by the UV map." +
                (size.covered ? " Its wear, dust and wetness stay in MacPoly." : ""))
        }
        guard mat.shaderGraph != nil else { return (mat,nil) }
        guard let program = try? MaterialIR.compile(material:mat) else {
            let carried = mat.shaderGraph?.maps == nil ? "Factors and image maps transfer." : "The images made from them transfer."
            return (mat.withoutVisualNodes,"Material \(mat.name): its nodes stay in MacPoly. \(carried)")
        }
        let result = program.resolvedMaterial(from:mat)
        let detail = program.baked ? "Its baked maps transfer." : "The sampled preview values transfer."
        return (result,"Material \(mat.name): the editable node graph stays in MacPoly. \(detail)" +
                (program.rayPortal == nil ? "" : " Ray portals show their tint."))
    }
}

/// A small, ordered node tree. The writer turns it into DATA blocks.
struct BlendNodeTree {
    struct Output { let node: Int; let socket: String }

    enum Storage {
        case none
        case image(address: Int, extend: Int, closest: Bool)
        case normalMap(uv: String)
        case uvMap(String)
        case separateColor
        case multiplyColor
    }

    enum Default {
        case float(Double,factor: Bool = false), color(SIMD4<Double>), vector(SIMD3<Double>), shader

        var type: Int {
            switch self {
            case .float: 0
            case .vector: 1
            case .color: 2
            case .shader: 3
            }
        }
    }

    struct Socket {
        let identifier: String
        let name: String
        let value: Default
        var source: Output?
        init(_ identifier: String, _ value: Default, name: String? = nil, source: Output? = nil) {
            self.identifier = identifier
            self.name = name ?? identifier
            self.value = value
            self.source = source
        }
    }

    struct Node {
        let title: String
        let idname: String
        let type: Int
        var label = ""
        var custom = (0,0)
        var storage = Storage.none
        let column: Int
        var inputs = [Socket]()
        var outputs = [Socket]()
    }

    private(set) var nodes = [Node]()

    mutating func add(_ node: Node) -> Int {
        nodes.append(node)
        return nodes.count - 1
    }
}

extension BlendNodeTree {
    /// `image` returns the address of the packed Image for a slot, or nil if
    /// the map was reported as lost. `uvName` returns an explicit UV map.
    init(_ mat: MaterialResource, image: (BlendSurface.Slot) -> Int?, uvName: (BlendSurface.Slot) -> String?) {
        let one = SIMD4<Double>(repeating:1)
        var textures = [(address:Int,uv:String?,binding:TextureBinding,node:Int)]()
        var maps = [String:Int](), separated = [Int:Int]()

        // Slots that share pixels, color space, map and sampler share a node.
        // An ORM image therefore stays one texture with one Separate Color.
        func texture(_ slot: BlendSurface.Slot, _ tree: inout Self) -> Int? {
            guard let address = image(slot), let binding = mat[keyPath:slot.path] else { return nil }
            let uv = uvName(slot), sampler = BlendSurface.sampler(binding)
            if let shared = textures.first(where: {
                $0.address == address && $0.uv == uv && BlendSurface.sampler($0.binding) == sampler
            }) { return shared.node }
            var source: Output?
            if let uv {
                let map = maps[uv] ?? tree.add(.init(title:"UV Map",idname:"ShaderNodeUVMap",type:187,
                    storage:.uvMap(uv),column:0,outputs:[.init("UV",.vector(.zero))]))
                maps[uv] = map
                source = .init(node:map,socket:"UV")
            }
            let node = tree.add(.init(title:"Image Texture",idname:"ShaderNodeTexImage",type:143,
                storage:.image(address:address,extend:sampler.extend,closest:sampler.closest),column:1,
                inputs:[.init("Vector",.vector(.zero),source:source)],
                outputs:[.init("Color",.color(one)),.init("Alpha",.float(1))]))
            textures.append((address,uv,binding,node))
            return node
        }
        func separate(_ node: Int, _ tree: inout Self) -> Int {
            if let existing = separated[node] { return existing }
            let result = tree.add(.init(title:"Separate Color",idname:"ShaderNodeSeparateColor",type:712,
                storage:.separateColor,column:2,
                inputs:[.init("Color",.color(one),source:.init(node:node,socket:"Color"))],
                outputs:[.init("Red",.float(0)),.init("Green",.float(0)),.init("Blue",.float(0))]))
            separated[node] = result
            return result
        }
        func math(_ operation: BlendMathNode, _ a: Output?, _ first: Double, _ second: Double, _ b: Output? = nil,
                  column: Int, _ tree: inout Self) -> Output {
            .init(node:tree.add(.init(title:"Math",idname:"ShaderNodeMath",type:115,custom:(operation.rawValue,0),column:column,
                inputs:[.init("Value",.float(first),source:a),.init("Value_001",.float(second),name:"Value",source:b)],
                outputs:[.init("Value",.float(0))])),socket:"Value")
        }
        func multiply(_ a: Output?, _ first: SIMD4<Double>, _ b: Output?, _ second: SIMD4<Double>, factor: Double,
                      label: String, column: Int, _ tree: inout Self) -> Output {
            .init(node:tree.add(.init(title:"Mix",idname:"ShaderNodeMix",type:713,label:label,
                storage:.multiplyColor,column:column,
                inputs:[.init("Factor_Float",.float(factor,factor:true),name:"Factor"),
                        .init("A_Color",.color(first),name:"A",source:a),
                        .init("B_Color",.color(second),name:"B",source:b)],
                outputs:[.init("Result_Color",.color(one),name:"Result")])),socket:"Result_Color")
        }

        self.init()
        let c = mat.baseColorFactor
        let tint = SIMD4(c.x,c.y,c.z,1)
        let colorNode = texture(.baseColor,&self)
        var color = colorNode.map { Output(node:$0,socket:"Color") }
        if color != nil && tint != one {
            color = multiply(color,one,nil,tint,factor:1,label:"Tint",column:3,&self)
        }
        if let node = texture(.occlusion,&self) {
            let red = Output(node:separate(node,&self),socket:"Red")
            color = multiply(color,tint,red,one,factor:mat.occlusionStrength,
                             label:BlendSurface.occlusionLabel,column:4,&self)
        }

        var metallic: Output?, roughness: Output?
        if let node = texture(.metallicRoughness,&self) {
            let split = separate(node,&self)
            func scaled(_ channel: String, _ factor: Double, _ tree: inout Self) -> Output {
                let value = Output(node:split,socket:channel)
                return factor == 1 ? value : math(.multiply,value,0.5,factor,column:4,&tree)
            }
            metallic = scaled("Blue",mat.metallicFactor,&self)
            roughness = scaled("Green",mat.roughnessFactor,&self)
        }

        // Opaque materials ignore coverage in MacPoly, so Alpha stays 1.
        // The viewport color retains the authored factor.
        var alpha: Output?, coverage = 1.0
        if mat.alphaMode != .opaque {
            coverage = c.w
            alpha = colorNode.map { Output(node:$0,socket:"Alpha") }
            if let source = alpha, c.w != 1 { alpha = math(.multiply,source,0.5,c.w,column:3,&self) }
            if case .mask(let cutoff) = mat.alphaMode {
                // Coverage is kept at exactly the cutoff: 1 − (alpha < cutoff).
                let below = math(.lessThan,alpha,c.w,cutoff,column:4,&self)
                alpha = math(.subtract,nil,1,0.5,below,column:5,&self)
            }
        }

        var normal: Output?
        if let node = texture(.normal,&self) {
            normal = .init(node:add(.init(title:"Normal Map",idname:"ShaderNodeNormalMap",type:175,
                storage:.normalMap(uv:uvName(.normal) ?? ""),column:4,
                inputs:[.init("Strength",.float(mat.normalScale)),
                        .init("Color",.color([0.5,0.5,1,1]),source:.init(node:node,socket:"Color"))],
                outputs:[.init("Normal",.vector(.zero))])),socket:"Normal")
        }

        // Emission above 1 moves into Strength so the color stays editable.
        let e = mat.emissiveFactor
        let peak = max(e.x,max(e.y,e.z)), strength = peak > 1 ? peak : (peak > 0 ? 1 : 0)
        let glow = peak > 0 ? SIMD4(e.x/max(1,peak),e.y/max(1,peak),e.z/max(1,peak),1) : one
        var emission = texture(.emissive,&self).map { Output(node:$0,socket:"Color") }
        if emission != nil && glow != one {
            emission = multiply(emission,one,nil,glow,factor:1,label:"Emission tint",column:4,&self)
        }

        let sheen = max(mat.sheenColor.x,max(mat.sheenColor.y,mat.sheenColor.z))
        var inputs: [Socket] = [
            .init("Base Color",.color(tint),source:color),
            .init("Metallic",.float(mat.metallicFactor,factor:true),source:metallic),
            .init("Roughness",.float(mat.roughnessFactor,factor:true),source:roughness),
            .init("IOR",.float(mat.ior)),
            .init("Alpha",.float(coverage,factor:true),source:alpha),
            .init("Normal",.vector(.zero),source:normal),
            .init("Emission Color",.color(glow),source:emission),
            .init("Emission Strength",.float(strength))
        ]
        inputs += [
            .init("Subsurface Weight",.float(mat.subsurfaceFactor,factor:true)),
            .init("Subsurface Radius",.vector(mat.subsurfaceColor)),
            .init("Anisotropic",.float(mat.anisotropy,factor:true)),
            .init("Transmission Weight",.float(mat.transmissionFactor,factor:true)),
            .init("Transmission Dispersion Scale",.float(mat.dispersion,factor:true)),
            .init("Coat Weight",.float(mat.clearcoatFactor,factor:true)),
            .init("Coat Roughness",.float(mat.clearcoatRoughness,factor:true)),
            .init("Sheen Weight",.float(min(1,sheen),factor:true)),
            .init("Sheen Roughness",.float(mat.sheenRoughness,factor:true)),
            .init("Sheen Tint",.color(sheen > 0 ? SIMD4(mat.sheenColor/sheen,1) : one))
        ]
        if mat.iridescenceFactor > 0 {
            inputs += [.init("Thin Film Thickness",.float(mat.iridescenceThicknessNM)),.init("Thin Film IOR",.float(1.42))]
        }
        let shader = add(.init(title:"Principled BSDF",idname:"ShaderNodeBsdfPrincipled",type:193,custom:(4,6),column:6,
                               inputs:inputs,outputs:[.init("BSDF",.shader)]))
        _ = add(.init(title:"Material Output",idname:"ShaderNodeOutputMaterial",type:124,column:7,
                      inputs:[.init("Surface",.shader,source:.init(node:shader,socket:"BSDF"))]))
    }
}
