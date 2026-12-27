import Foundation
import PolyCore
import PolyGeometry
import simd

/// Values of a run of points, one row of memory for each register.
/// Numbers fill x, y and z and leave 1 in w, so a number or a position is a color as it stands.
struct NodeFrame {
    typealias Lane = SIMD4<Float>
    static let width = 256

    let base: UnsafeMutablePointer<Lane>
    let stride: Int
    var count: Int

    subscript(_ register: Int) -> UnsafeMutablePointer<Lane> { base + register * stride }
}

/// Where the points lie, filled in by whoever runs a program.
enum NodeInput {
    static let uv = 0, uvAcross = 1, uvDown = 2
    /// On a flat map this is the old Object coordinate, from -1 to 1.
    static let position = 3, positionAcross = 4, positionDown = 5
    static let normal = 6
    static let count = 7
}

struct NodeSpace: Sendable {
    /// Box around the followed shape. Nil works on the flat UV map.
    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>)?
    static let flat = NodeSpace(bounds: nil)
}

/// A visual graph as a list of steps over registers. Only what reaches the requested roots is kept,
/// and everything that is the same at every point is worked out once.
struct MaterialNodeProgram: Sendable {
    typealias Lane = SIMD4<Float>
    typealias Kernel = @Sendable (NodeFrame) -> Void

    enum Root: Hashable {
        case input(NodeID, String)
        case output(NodeID)
    }

    struct Value: Sendable {
        let register: Int
        let constant: Lane?
        /// The numbers of a connected color are its brightness; this is what the root itself holds.
        let type: NodeSocketType
    }

    fileprivate(set) var kernels = [Kernel]()
    fileprivate(set) var constants = [(register: Int, value: Lane)]()
    fileprivate(set) var registerCount = NodeInput.count
    fileprivate(set) var roots = [Root: Value]()
    fileprivate(set) var notes = [String]()
    fileprivate(set) var usesShape = false
    fileprivate(set) var usesMap = false

    init(_ graph: ShaderNodeGraph, roots: [Root], images: [ImageID: ImageResource] = [:], space: NodeSpace = .flat) throws {
        guard !graph.nodes.contains(where: \.hasNonNativeNoiseSampling) else {
            throw PolyCoreError.invalidOperation("Non-native Noise requires the isolated CPU evaluator.")
        }
        let order: [NodeID]
        switch graph.topologicalOrder() {
        case .success(let sorted): order = sorted
        case .failure(let cycle): throw PolyCoreError.invalidOperation(cycle.message)
        }
        let builder = try NodeProgramBuilder(graph, order: order, images: images, space: space)
        defer { builder.free() }
        try builder.build(roots)
        self = try builder.finished(roots)
    }

    fileprivate init(kernels: [Kernel], constants: [(register: Int, value: Lane)], registerCount: Int, roots: [Root: Value],
                     notes: [String], usesShape: Bool, usesMap: Bool) {
        self.kernels = kernels
        self.constants = constants
        self.registerCount = registerCount
        self.roots = roots
        self.notes = notes
        self.usesShape = usesShape
        self.usesMap = usesMap
    }

    func withFrame<T>(_ body: (inout NodeFrame) throws -> T) rethrows -> T {
        let base = UnsafeMutablePointer<Lane>.allocate(capacity: registerCount * NodeFrame.width)
        base.initialize(repeating: Lane(0, 0, 0, 1), count: registerCount * NodeFrame.width)
        defer { base.deallocate() }
        var frame = NodeFrame(base: base, stride: NodeFrame.width, count: 0)
        for (register, value) in constants { frame[register].update(repeating: value, count: NodeFrame.width) }
        return try body(&frame)
    }

    @inline(__always) func run(_ frame: NodeFrame) { for kernel in kernels { kernel(frame) } }
}

/// An internal, flat-UV evaluation of one measured Blender 5.3 material.
/// Keep both stages private so every run evaluates the checked Noise input
/// before the ordinary nonthrowing ramp and Mix kernels read it.
struct BlenderNoiseProgram: Sendable {
    struct Sample: Equatable, Sendable {
        let roughness: Float
        let palette, baseColor: SIMD4<Float>
    }

    private let program: MaterialNodeProgram
    private let sampleNoise: @Sendable (NodeFrame) throws -> Void
    private let roughness, palette, color: Int

    init(_ graph: ShaderNodeGraph) throws {
        func fail(_ message: String) -> PolyCoreError { .invalidOperation("Blender Noise Fac. \(message)") }
        guard graph.program == nil, graph.maps == nil, graph.colorGroup == nil,
              graph.nodes.count == 5, graph.links.count == 5, graph.nodes.allSatisfy({ $0.texture == nil }),
              Set(graph.links.map(\.id)).count == 5,
              let uv = graph.nodes.first(where: { $0.kind == .texCoord }),
              let grain = graph.nodes.first(where: { $0.kind == .noiseTexture }),
              let ramp = graph.nodes.first(where: { $0.kind == .colorRamp }),
              let mix = graph.nodes.first(where: { $0.kind == .mixColor }),
              let surface = graph.nodes.first(where: { $0.kind == .principledOutput }) else {
            throw fail("Expected one UV, Noise, Color Ramp, Mix and Surface without images or groups.")
        }
        let order = try graph.topologicalOrder().mapError { fail($0.message) }.get()
        // Check raw socket names before the legacy builder can resolve aliases
        // or substitute the first output for an unknown socket.
        func wired(_ from: ShaderNode, _ output: String, _ to: ShaderNode, _ input: String) -> Bool {
            graph.links.contains { $0.fromNodeID == from.id && $0.fromSocket == output && $0.toNodeID == to.id && $0.toSocket == input }
        }
        guard wired(uv, "UV", grain, "Vector"), wired(grain, "Fac", ramp, "Fac"),
              wired(grain, "Fac", surface, "Roughness"), wired(ramp, "Color", mix, "ColorA"),
              wired(mix, "Color", surface, "BaseColor") else {
            throw fail("Expected UV into Noise, Fac into both Roughness and the ramp, then Mix into Base Color.")
        }

        // Read raw settings. Catalog fallback, rounding Detail or sorting stops
        // could otherwise turn a different graph into the supported profile.
        func number(_ node: ShaderNode, _ key: String, maximum: Double = 1) throws -> Float {
            guard case .float(let x) = node.parameters[key], (0...maximum).contains(x) else {
                throw fail("Expected \(key) in 0...\(maximum) on \(node.name).")
            }
            return Float(x)
        }
        func opaque(_ node: ShaderNode, _ key: String) -> Bool {
            guard case .color(let c) = node.parameters[key] else { return false }
            return c.w == 1 && (0...1).contains(c.x) && (0...1).contains(c.y) && (0...1).contains(c.z)
        }
        let noise = grain.parameters
        guard uv.parameters.isEmpty, noise.count == 7, noise["sampling"] == .string("blender"),
              noise["type"] == .string("fbm"), noise["detail"] == .int(2),
              noise["lacunarity"] == .float(2), noise["distortion"] == .float(0) else {
            throw fail("Use normalized 3D fBM Fac, Detail 2, Lacunarity 2 and Distortion 0 with direct UVs.")
        }
        let field = try NodePattern.BlenderNoiseFac(scale: number(grain, "scale", maximum: 1000),
                                                    roughness: number(grain, "roughness"))
        guard case .int(let stopCount) = ramp.parameters["stopCount"], (2...3).contains(stopCount),
              ramp.parameters["interpolation"] == .string("linear") else {
            throw fail("Use a linear RGB ramp with two or three stops.")
        }
        // Validate before ShaderColorRamp can sort or drop stops. The kernel floors each Float span at 1e-9.
        var rampKeys: Set<String> = ["interpolation", "fac", "stopCount"]
        var previous: Float = -.infinity
        for i in 0..<stopCount {
            let at = "at\(i)", color = "stop\(i)"
            let position = try number(ramp, at)
            guard position - previous >= 1e-9 else {
                throw fail("Keep ramp stops ordered and at least 1e-9 apart at Float precision.")
            }
            guard opaque(ramp, color) else { throw fail("Use opaque ramp colors in 0...1.") }
            rampKeys.insert(at)
            rampKeys.insert(color)
            previous = position
        }
        guard rampKeys.isSuperset(of: ramp.parameters.keys) else { throw fail("Unexpected Color Ramp setting.") }
        guard mix.parameters.keys.allSatisfy(["mode", "fac", "colorA", "colorB", "clamp"].contains),
              mix.parameters["mode"] == .string("mix"), mix.parameters["clamp"] == .bool(false), opaque(mix, "colorB") else {
            throw fail("Use plain Mix with opaque B and result clamping off.")
        }
        _ = try number(mix, "fac")
        guard surface.parameters.keys.allSatisfy(["baseColor", "metallic", "roughness", "alpha", "emission", "emissionStrength"].contains),
              surface.parameters["alpha"] == .float(1), surface.parameters["emissionStrength"] == .float(0) else {
            throw fail("Use an opaque Surface without emission.")
        }
        _ = try number(surface, "metallic")
        // Don't let invalid dormant socket values survive under a link.
        if ramp.parameters["fac"] != nil { _ = try number(ramp, "fac") }
        if surface.parameters["roughness"] != nil { _ = try number(surface, "roughness") }
        for (node, key) in [(mix, "colorA"), (surface, "baseColor"), (surface, "emission")] where node.parameters[key] != nil {
            guard opaque(node, key) else { throw fail("Expected opaque linear colors on Mix and Surface.") }
        }

        let roots: [MaterialNodeProgram.Root] = [.input(surface.id, "Roughness"), .output(ramp.id), .input(surface.id, "BaseColor")]
        let builder = try NodeProgramBuilder(graph, order: order, images: [:], space: .flat)
        defer { builder.free() }
        try builder.build(roots, blenderNoise: field)
        guard let kernel = builder.sampleNoise else { throw fail("Missing Noise input.") }
        sampleNoise = kernel
        program = try builder.finished(roots)
        guard let f = program.roots[.input(surface.id, "Roughness")], let r = program.roots[.output(ramp.id)],
              let c = program.roots[.input(surface.id, "BaseColor")] else { throw fail("Missing surface inputs.") }
        roughness = f.register
        palette = r.register
        color = c.register
    }

    /// Source UVs are required to detect information loss in the native V conversion.
    func samples(at sourceUVs: [SIMD2<Float>]) throws -> [Sample] {
        var result = [Sample]()
        result.reserveCapacity(sourceUVs.count)
        try program.withFrame { frame in
            for start in stride(from: 0, to: sourceUVs.count, by: NodeFrame.width) {
                frame.count = min(NodeFrame.width, sourceUVs.count - start)
                for i in 0..<frame.count {
                    let uv = sourceUVs[start + i]
                    guard (0...1).contains(uv.x), (0...1).contains(uv.y) else {
                        throw PolyCoreError.invalidOperation("Blender Noise Fac requires finite UVs in a single unit tile.")
                    }
                    let nativeV = 1 - uv.y
                    guard 1 - nativeV == uv.y else {
                        throw PolyCoreError.invalidOperation("Blender Noise Fac would lose precision converting V to Float32.")
                    }
                    frame[NodeInput.uv][i] = SIMD4(uv.x, nativeV, 0, 1)
                }
                try sampleNoise(frame)
                program.run(frame)
                for i in 0..<frame.count {
                    result.append(Sample(roughness: frame[roughness][i].x, palette: frame[palette][i], baseColor: frame[color][i]))
                }
            }
        }
        return result
    }
}

/// A CPU-only plan for one shared material on its authored meshes. The candidate
/// stays separate from the document. Recheck the inputs after asynchronous work.
struct BlenderNoisePreflight: Sendable {
    let program: BlenderNoiseProgram
    /// An explicit layer is stable across changes of render map. Nil is safe only
    /// when the named layer is the render map on every mesh.
    let uvLayerID: UInt32?
    let layers: [MeshID: UInt32]

    private let graph: ShaderNodeGraph
    private let uvMap: String
    private let document: DocumentID
    private let material: MaterialResource
    private let users: [ObjectID: MeshObjectData]
    private let meshes: [MeshID: MeshHandle]
    private let images: [ImageID: ImageResource]

    private static func users(of id: MaterialID, in scene: DocumentSnapshot) throws -> [ObjectID: MeshObjectData] {
        var users = [ObjectID: MeshObjectData]()
        for (key, object) in scene.objects where object.referencedMaterialIDs.contains(id) {
            guard key == object.id, let data = object.kind.meshData, data.materialSlots.contains(id) else {
                throw PolyCoreError.invalidOperation("Blender Noise requires direct mesh material slots.")
            }
            users[key] = data
        }
        return users
    }

    init(_ graph: ShaderNodeGraph, uvMap: String, for id: MaterialID, in scene: DocumentSnapshot) throws {
        func fail(_ message: String) -> PolyCoreError { .invalidOperation("Blender Noise UV. \(message)") }
        program = try BlenderNoiseProgram(graph)
        guard !uvMap.isEmpty else { throw fail("Choose a named UV map.") }
        guard let material = scene.materials[id], material.id == id else { throw fail("Missing material.") }
        let users = try Self.users(of: id, in: scene)
        guard !users.isEmpty else { throw fail("The material has no mesh users.") }
        let bindings = [material.baseColorTexture, material.metallicRoughnessTexture].compactMap { $0 }
        guard bindings.allSatisfy({ $0.udimTiles == nil }) else { throw fail("UDIM bindings are unsupported.") }
        var images = [ImageID: ImageResource]()
        for key in material.referencedImageIDs.sorted() {
            guard let image = scene.images[key], image.id == key, !image.isMissingOrCorrupt,
                  image.width > 0, image.height > 0, !image.encodedBytes.isEmpty else {
                throw fail("Missing or damaged material image \(key).")
            }
            images[key] = image
        }

        var meshes = [MeshID: MeshHandle](), layers = [MeshID: UInt32]()
        var allRender = true
        for key in Set(users.values.map(\.meshID)).sorted() {
            try Task.checkCancellation()
            guard let mesh = scene.meshes[key], mesh.meshID == key else { throw fail("Missing mesh \(key).") }
            let named = mesh.uvLayers.filter { $0.name == uvMap }
            guard named.count == 1, let layer = named.first else {
                throw fail("Missing or ambiguous map ‘\(uvMap)’ on mesh \(key).")
            }
            for binding in bindings {
                let matches = binding.uvLayerID.map { $0 == layer.id } ?? layer.render
                guard matches else { throw fail("Color or finish uses a different UV map on mesh \(key).") }
            }
            // An absent UV can have finite (0, 0) coordinates. Only the active
            // layer exposes corner flags, so inspect an immutable copy if needed.
            let selected = try mesh.activatingUVLayer(layer.id)
            try withExtendedLifetime(selected) {
                let corners = selected.corners
                guard !corners.isEmpty, corners.count == mesh.cornerCount else {
                    throw fail("Incomplete corner data for ‘\(uvMap)’ on mesh \(key).")
                }
                for i in corners.indices {
                    if i.isMultiple(of: 4096) { try Task.checkCancellation() }
                    let corner = corners[i]
                    guard corner.flags & PG_CORNER_UNMAPPED_UV.rawValue == 0 else {
                        throw fail("Unmapped corner in ‘\(uvMap)’ on mesh \(key).")
                    }
                    guard (0...1).contains(corner.uv.x), (0...1).contains(corner.uv.y) else {
                        throw fail("‘\(uvMap)’ needs finite coordinates in one unit tile on mesh \(key).")
                    }
                }
            }
            allRender = allRender && layer.render
            layers[key] = layer.id
            meshes[key] = mesh
        }
        let channels = Set(layers.values)
        guard channels.count == 1 || allRender else {
            throw fail("‘\(uvMap)’ has different layer numbers and is not every mesh’s render map.")
        }
        uvLayerID = channels.count == 1 ? channels.first : nil
        self.layers = layers
        self.graph = graph
        self.uvMap = uvMap
        document = scene.documentID
        self.material = material
        self.users = users
        self.meshes = meshes
        self.images = images
    }

    /// Compare actual dependencies, including same-ID mesh edits and image relinks.
    /// Unrelated edits can advance the revision without changing the result.
    func validate(_ graph: ShaderNodeGraph, uvMap: String, for id: MaterialID, in scene: DocumentSnapshot) throws {
        guard document == scene.documentID, self.graph == graph, self.uvMap == uvMap,
              material.id == id, scene.materials[id] == material, try Self.users(of: id, in: scene) == users,
              meshes.allSatisfy({ scene.meshes[$0.key] == $0.value }),
              images.allSatisfy({ scene.images[$0.key] == $0.value }) else {
            throw PolyCoreError.invalidOperation("Blender Noise inputs changed. Check the material and its UV maps again.")
        }
    }
}

// MARK: - Building

/// Bumps need the height next to a point too. Such a neighbor is the same node one image point across or down.
private struct Spot: Hashable {
    let node: NodeID
    var across = 0
    var down = 0
}

private final class NodeProgramBuilder {
    typealias Lane = SIMD4<Float>
    typealias Point = SIMD3<Float>
    typealias Pattern = NodePattern
    private struct Source { let node: NodeID; let output: Int }
    /// Which coordinates a node uses while nothing is connected.
    private enum Placement { case map, shape, sheet, object, box, normal }

    private static let limit = 30_000
    /// Bumps on bumps on bumps stop here.
    private static let reach = 3

    private let nodes: [NodeID: ShaderNode]
    private let order: [NodeID]
    private var sources = [NodeID: [String: Source]]()
    private var used = [NodeID: Set<Int>]()
    /// Mapping nodes that place a flat picture work on the UV map.
    private var mapped = Set<NodeID>()
    private let images: [ImageID: ImageResource]
    private let space: NodeSpace

    private var kernels = [MaterialNodeProgram.Kernel]()
    private var registers = NodeInput.count
    private var values = [Spot: [Int]]()
    private var folded = [Int: Lane]()
    private var constants = [Lane: Int]()
    private var numbers = [Int: Int]()
    private var places = [String: Int]()
    private var notes = [String]()
    private var usesShape = false, usesMap = false
    private let scratch: NodeFrame

    init(_ graph: ShaderNodeGraph, order: [NodeID], images: [ImageID: ImageResource], space: NodeSpace) throws {
        guard Set(graph.nodes.map(\.id)).count == graph.nodes.count else { throw PolyCoreError.invalidOperation("Two nodes share an identifier.") }
        nodes = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        self.order = order
        self.images = images
        self.space = space
        let memory = UnsafeMutablePointer<Lane>.allocate(capacity: Self.limit + 64)
        memory.initialize(repeating: Lane(0, 0, 0, 1), count: Self.limit + 64)
        scratch = NodeFrame(base: memory, stride: 1, count: 1)
        let incoming = Dictionary(grouping: graph.links, by: \.toNodeID)
        for node in graph.nodes {
            guard let links = incoming[node.id] else { continue }
            for names in Self.sockets(of: node.kind) {
                let link = names.lazy.compactMap { name in links.first { $0.toSocket == name } }.first
                    ?? names.lazy.compactMap { name in links.first { $0.toSocket.lowercased() == name.lowercased() } }.first
                guard let link, let from = nodes[link.fromNodeID], !from.kind.outputs.isEmpty else { continue }
                sources[node.id, default: [:]][names[0]] = Source(node: from.id, output: Self.output(link.fromSocket, of: from.kind))
            }
        }
        for id in order.reversed() where nodes[id]?.kind == .mapping {
            let placesPicture = nodes.values.contains { other in
                guard sources[other.id]?["Vector"]?.node == id else { return false }
                return mapped.contains(other.id) || (other.kind == .imageTexture && other.setting("projection").stringValue != "box")
            }
            if placesPicture { mapped.insert(id) }
        }
    }

    func free() { scratch.base.deallocate() }

    /// Every input with its older names. Two of them only exist on wires from older projects.
    private static func sockets(of kind: ShaderNodeKind) -> [[String]] {
        var names = kind.inputs.map { [$0.name] }
        if kind == .colorRamp { names += [["ColorA"], ["ColorB"]] }
        if kind == .fresnel { names.append(["Normal"]) }
        let older: [String: [String]] = switch kind {
        case .checkerTexture: ["ColorA": ["Color1"], "ColorB": ["Color2"]]
        case .mixColor: ["ColorA": ["Color1", "A"], "ColorB": ["Color2", "B"]]
        case .math: ["ValueA": ["A", "Value"], "ValueB": ["B"], "ValueC": ["C"]]
        case .principledOutput: ["BaseColor": ["Base Color", "Color"], "Emission": ["Emissive"]]
        default: [:]
        }
        return names.map { $0 + (older[$0[0]] ?? []) }
    }

    private static func output(_ name: String, of kind: ShaderNodeKind) -> Int {
        let outputs = kind.outputs, lower = name.lowercased()
        return outputs.firstIndex { $0.name == name } ?? outputs.firstIndex { $0.name.lowercased() == lower } ?? 0
    }

    // MARK: Order

    private(set) var sampleNoise: (@Sendable (NodeFrame) throws -> Void)?

    func build(_ roots: [MaterialNodeProgram.Root], blenderNoise: NodePattern.BlenderNoiseFac? = nil) throws {
        var waiting = [Spot]()
        func need(_ source: Source, _ across: Int, _ down: Int) {
            used[source.node, default: []].insert(source.output)
            waiting.append(Spot(node: source.node, across: across, down: down))
        }
        for root in roots {
            switch root {
            case .output(let id): if nodes[id] != nil { need(Source(node: id, output: 0), 0, 0) }
            case .input(let id, let socket): if let source = sources[id]?[socket] { need(source, 0, 0) }
            }
        }
        var wanted = Set<Spot>()
        while let spot = waiting.popLast() {
            guard wanted.insert(spot).inserted, let node = nodes[spot.node] else { continue }
            guard wanted.count <= 8192 else { throw PolyCoreError.invalidOperation("These nodes are too complex. Use fewer bumps that build on each other.") }
            for (socket, source) in sources[node.id] ?? [:] {
                need(source, spot.across, spot.down)
                if node.kind == .bump, socket == "Height", spot.across + spot.down < Self.reach {
                    need(source, spot.across + 1, spot.down)
                    need(source, spot.across, spot.down + 1)
                }
            }
        }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        for spot in wanted.sorted(by: { (rank[$0.node] ?? 0, $0.across, $0.down) < (rank[$1.node] ?? 0, $1.across, $1.down) }) {
            guard let node = nodes[spot.node], !node.kind.outputs.isEmpty else { continue }
            if let field = blenderNoise, node.kind == .noiseTexture {
                // With only a direct UV input, this is the first (and only throwing)
                // kernel. Share its one dynamic register between both Fac links.
                guard let source = linked(node, spot, "Vector"), source.register == NodeInput.uv, used[node.id] == [0] else {
                    throw PolyCoreError.invalidOperation("Blender Noise Fac requires direct UVs and only the Fac output.")
                }
                let input = source.register, output = register()
                sampleNoise = { frame in
                    for i in 0..<frame.count {
                        let uv = frame[input][i]
                        let f = try field.sample(at: [uv.x, 1 - uv.y, 0])
                        frame[output][i] = Lane(f, f, f, 1)
                    }
                }
                values[spot] = [output]
            } else {
                values[spot] = emit(node, spot)
            }
            guard registers < Self.limit else { throw PolyCoreError.invalidOperation("These nodes are too complex. Use fewer of them.") }
        }
    }

    func finished(_ roots: [MaterialNodeProgram.Root]) throws -> MaterialNodeProgram {
        var found = [MaterialNodeProgram.Root: MaterialNodeProgram.Value]()
        for root in roots {
            switch root {
            case .output(let id):
                guard let node = nodes[id], let register = values[Spot(node: id)]?.first, let socket = node.kind.outputs.first else { continue }
                found[root] = .init(register: register, constant: folded[register], type: socket.type)
            case .input(let id, let name):
                guard let node = nodes[id], let socket = node.kind.inputs.first(where: { $0.name == name }) else { continue }
                let register = socket.type == .float ? number(node, Spot(node: id), name) : lane(node, Spot(node: id), name)
                found[root] = .init(register: register, constant: folded[register], type: socket.type)
            }
        }
        return MaterialNodeProgram(kernels: kernels, constants: folded.map { (register: $0.key, value: $0.value) }, registerCount: registers,
                                   roots: found, notes: notes, usesShape: usesShape, usesMap: usesMap)
    }

    // MARK: Registers

    private func register() -> Int { defer { registers += 1 }; return min(registers, Self.limit) }

    private func constant(_ value: Lane) -> Int {
        if let known = constants[value] { return known }
        let made = register()
        constants[value] = made
        folded[made] = value
        scratch[made].pointee = value
        return made
    }

    private func constant(_ value: NodeValue) -> Int {
        switch value {
        case .color(let c): constant(Lane(Float(c.x), Float(c.y), Float(c.z), Float(c.w)))
        case .vec3(let v): constant(Lane(Float(v.x), Float(v.y), Float(v.z), 1))
        default: constant(Lane(Point(repeating: Float(value.floatValue ?? 0)), 1))
        }
    }

    /// Adds a step. One whose inputs never change is worked out now.
    private func add(_ inputs: [Int], outputs: Int = 1, _ make: (Int) -> MaterialNodeProgram.Kernel) -> [Int] {
        let made = (0..<outputs).map { _ in register() }
        let kernel = make(made[0])
        if inputs.allSatisfy({ folded[$0] != nil }) {
            kernel(scratch)
            for r in made { folded[r] = scratch[r].pointee }
        } else {
            kernels.append(kernel)
        }
        return made
    }

    private func map(_ a: Int, _ f: @escaping @Sendable (Lane) -> Lane) -> Int {
        add([a]) { out in { frame in
            let o = frame[out], x = frame[a]
            for i in 0..<frame.count { o[i] = f(x[i]) }
        } }[0]
    }

    /// `f` gets the inputs of one point in order.
    private func combine(_ inputs: [Int], outputs: Int = 1, _ f: @escaping @Sendable (UnsafePointer<Lane>, UnsafeMutablePointer<Lane>) -> Void) -> [Int] {
        add(inputs, outputs: outputs) { out in { frame in
            withUnsafeTemporaryAllocation(of: Lane.self, capacity: inputs.count + outputs) { memory in
                guard let x = memory.baseAddress else { return }
                let made = x + inputs.count
                memory.initialize(repeating: Lane(0, 0, 0, 1))
                for i in 0..<frame.count {
                    for (k, r) in inputs.enumerated() { x[k] = frame[r][i] }
                    f(x, made)
                    for k in 0..<outputs { frame[out + k][i] = made[k] }
                }
            }
        } }
    }

    // MARK: Inputs

    private func isLinked(_ node: ShaderNode, _ socket: String) -> Bool { sources[node.id]?[socket] != nil }

    private func linked(_ node: ShaderNode, _ spot: Spot, _ socket: String) -> (register: Int, type: NodeSocketType)? {
        guard let source = sources[node.id]?[socket], let from = nodes[source.node],
              let made = values[Spot(node: source.node, across: spot.across, down: spot.down)], made.indices.contains(source.output) else { return nil }
        return (made[source.output], from.kind.outputs[source.output].type)
    }

    private func standard(_ node: ShaderNode, _ socket: String) -> NodeValue {
        node.kind.settings.first { $0.socket == socket }.map { node.value(of: $0) } ?? .float(0)
    }

    /// A color or position.
    private func lane(_ node: ShaderNode, _ spot: Spot, _ socket: String) -> Int {
        linked(node, spot, socket)?.register ?? constant(socket == "Normal" ? .vec3([0, 0, 1]) : standard(node, socket))
    }

    /// One number. Colors give their brightness, positions their average.
    private func number(_ node: ShaderNode, _ spot: Spot, _ socket: String) -> Int {
        guard let (register, type) = linked(node, spot, socket) else { return constant(.float(standard(node, socket).floatValue ?? 0)) }
        if type == .float { return register }
        if let known = numbers[register] { return known }
        let made = type == .color
            ? map(register) { c in Lane(Point(repeating: c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722), 1) }
            : map(register) { v in Lane(Point(repeating: (v.x + v.y + v.z) * 0.33333334), 1) }
        numbers[register] = made
        return made
    }

    private func vector(_ node: ShaderNode, _ spot: Spot, _ placement: Placement) -> Int {
        linked(node, spot, "Vector")?.register ?? place(placement, spot)
    }

    private func place(_ placement: Placement, _ spot: Spot) -> Int {
        let key = "\(placement) \(spot.across) \(spot.down)"
        if let known = places[key] { return known }
        let onMap = placement == .map || (space.bounds == nil && placement != .object && placement != .normal)
        if onMap { usesMap = true } else if placement != .normal { usesShape = true }
        let made: Int
        if placement == .normal {
            made = NodeInput.normal
        } else {
            let base = onMap ? NodeInput.uv : NodeInput.position
            var moved = base
            if spot.across + spot.down > 0 {
                let i = Float(spot.across), j = Float(spot.down)
                moved = add([base]) { out in { frame in
                    let o = frame[out], p = frame[base], u = frame[base + 1], v = frame[base + 2]
                    for k in 0..<frame.count { o[k] = p[k] + u[k] * i + v[k] * j }
                } }[0]
            }
            if let bounds = space.bounds, !onMap, placement != .object {
                let size = bounds.max - bounds.min, longest = max(size.x, size.y, size.z, 1e-9), low = bounds.min
                if placement == .box {
                    let scale = simd_max(size, Point(repeating: 1e-9))
                    moved = map(moved) { p in Lane((Point(p.x, p.y, p.z) - low) / scale, 1) }
                } else {
                    let middle = (bounds.min + bounds.max) * 0.5
                    moved = map(moved) { p in Lane((Point(p.x, p.y, p.z) - middle) / longest + 0.5, 1) }
                }
                if placement == .sheet {
                    let whole = moved
                    moved = add([whole]) { out in { frame in
                        let o = frame[out], p = frame[whole], n = frame[NodeInput.normal]
                        for k in 0..<frame.count {
                            let a = simd_abs(n[k]), q = p[k]
                            o[k] = a.x > a.y && a.x > a.z ? Lane(q.z, q.y, 0, 1) : a.y > a.z ? Lane(q.x, q.z, 0, 1) : Lane(q.x, q.y, 0, 1)
                        }
                    } }[0]
                }
            }
            made = moved
        }
        places[key] = made
        return made
    }

    private func choice<T: RawRepresentable>(_ node: ShaderNode, _ key: String, _ fallback: T) -> T where T.RawValue == String {
        node.setting(key).stringValue.flatMap { T(rawValue: $0) } ?? fallback
    }

    private func value(_ node: ShaderNode, _ key: String) -> Float { Float(node.setting(key).floatValue ?? 0) }

    private func note(_ text: String) { if !notes.contains(text) { notes.append(text) } }

    /// The middle of patterns that turn around a point, for coordinates that run from 0 to 1.
    private func middle(_ node: ShaderNode) -> Point {
        isLinked(node, "Vector") ? .zero : space.bounds == nil ? Point(0.5, 0.5, 0) : Point(repeating: 0.5)
    }

    // MARK: Nodes

    /// One register for each output, in the order of the catalogue.
    private func emit(_ node: ShaderNode, _ spot: Spot) -> [Int] {
        let used = used[node.id] ?? []
        @Sendable @inline(__always) func xyz(_ c: Lane) -> Point { Point(c.x, c.y, c.z) }
        switch node.kind {
        case .principledOutput: return []
        case .value: return [constant(.float(node.setting("value").floatValue ?? 0))]
        case .rgb: return [constant(node.setting("color"))]
        case .texCoord:
            let kinds: [Placement] = [.map, .box, .object, .normal]
            return kinds.enumerated().map { used.contains($0) ? place($1, spot) : NodeInput.uv }

        case .noiseTexture:
            let detail = max(1, min(8, node.setting("detail").intValue ?? 3)), fineness = value(node, "lacunarity")
            let type = choice(node, "type", Pattern.Clouds.fbm), colored = used.contains(1)
            return combine([vector(node, spot, .shape), number(node, spot, "Scale"), number(node, spot, "Roughness"), number(node, spot, "Distortion")],
                           outputs: 2) { x, out in
                let p = Pattern.warp(xyz(x[0]) * x[1].x, x[3].x), rough = Pattern.unit(x[2].x)
                let f = Pattern.clouds(p, detail: detail, roughness: rough, lacunarity: fineness, type: type)
                out[0] = Lane(f, f, f, 1)
                if colored {
                    out[1] = Lane(f, Pattern.clouds(p + Point(31.7, 17.3, 9.1), detail: detail, roughness: rough, lacunarity: fineness, type: type),
                                  Pattern.clouds(p + Point(53.2, 41.9, 23.7), detail: detail, roughness: rough, lacunarity: fineness, type: type), 1)
                }
            }

        case .voronoiTexture:
            let feature = choice(node, "feature", Pattern.Feature.f1), metric = choice(node, "metric", Pattern.Metric.euclidean)
            let softness = value(node, "smoothness"), blender = node.setting("sampling").stringValue == "blender"
            return combine([vector(node, spot, .shape), number(node, spot, "Scale"), number(node, spot, "Randomness")], outputs: 3) { x, out in
                let scale = x[1].x, p = xyz(x[0]) * scale, randomness = Pattern.unit(x[2].x)
                let cell = blender
                    ? Pattern.blenderCells(p, feature: feature, metric: metric, randomness: randomness, softness: softness)
                    : Pattern.cells(p, feature: feature, metric: metric, randomness: randomness, softness: softness)
                out[0] = Lane(Point(repeating: cell.distance), 1)
                out[1] = Lane(cell.color, 1)
                out[2] = Lane(scale != 0 ? cell.position / scale : .zero, 1)
            }

        case .waveTexture:
            enum Direction: String { case x, y, z, diagonal }
            enum Profile: String { case sine, saw, triangle }
            let rings = node.setting("type").stringValue == "rings", direction = choice(node, "direction", Direction.diagonal)
            let blender = node.setting("spacing").stringValue == "blender"
            let profile = choice(node, "profile", Profile.sine), detail = max(1, min(8, node.setting("detail").intValue ?? 3)), middle = middle(node)
            let out = combine([vector(node, spot, .shape), number(node, spot, "Scale"), number(node, spot, "Distortion"), number(node, spot, "Phase")]) { x, out in
                let p = xyz(x[0]), scale = x[1].x
                // Blender biases the scaled coordinate slightly off exact cell boundaries.
                // Keep the earlier multiply order and origin for saved MacPoly materials.
                let point = blender ? (p * scale + 0.000001) * 0.999999 : p
                var phase: Float
                if rings {
                    let q = blender ? point : point - middle
                    let radius = switch direction {
                    case .x: simd_length(SIMD2(q.y, q.z))
                    case .y: simd_length(SIMD2(q.x, q.z))
                    case .z: simd_length(SIMD2(q.x, q.y))
                    case .diagonal: simd_length(q)
                    }
                    phase = blender ? radius * 20 : radius * scale * 2 * Float.pi
                } else {
                    let coordinate = switch direction {
                    case .x: point.x
                    case .y: point.y
                    case .z: point.z
                    case .diagonal: point.x + point.y + point.z
                    }
                    if blender { phase = coordinate * (direction == .diagonal ? 10 : 20) }
                    else { phase = direction == .diagonal ? coordinate * scale * Float.pi : coordinate * scale * 2 * Float.pi }
                }
                if x[2].x != 0 {
                    let turbulence = Pattern.clouds(p * (scale * 0.5), detail: detail)
                    phase += x[2].x * turbulence * (2 * Float.pi)
                }
                if x[3].x != 0 { phase += x[3].x }
                let pi = blender ? Float(Double.pi) : Float.pi
                let f: Float
                switch profile {
                case .sine: f = 0.5 + 0.5 * sinf(blender ? phase - pi / 2 : phase)
                case .saw: f = Pattern.fract(phase / (2 * pi))
                case .triangle: f = 1 - abs(2 * Pattern.fract(phase / (2 * pi)) - 1)
                }
                out[0] = Lane(f, f, f, 1)
            }
            return [out[0], out[0]]

        case .checkerTexture:
            return combine([vector(node, spot, .shape), lane(node, spot, "ColorA"), lane(node, spot, "ColorB"), number(node, spot, "Scale")], outputs: 2) { x, out in
                let f = Pattern.checker(xyz(x[0]), scale: x[3].x)
                out[0] = x[1] + (x[2] - x[1]) * f
                out[1] = Lane(f, f, f, 1)
            }

        case .gradientTexture:
            enum Shape: String { case linear, quadratic, easing, diagonal, radial, sphere, quadraticSphere }
            let shape = choice(node, "type", Shape.linear), middle = middle(node), grow: Float = isLinked(node, "Vector") ? 1 : 2
            let out = map(vector(node, spot, .shape)) { lane in
                let p = Point(lane.x, lane.y, lane.z), q = (p - middle) * grow
                let f: Float
                switch shape {
                case .linear: f = p.x
                case .quadratic: f = max(p.x, 0) * max(p.x, 0)
                case .easing:
                    let t = Pattern.unit(p.x)
                    f = t * t * (3 - 2 * t)
                case .diagonal: f = (p.x + p.y) * 0.5
                case .radial: f = atan2f(q.y, q.x) / (2 * Float.pi) + 0.5
                case .sphere: f = max(0.999999 - simd_length(q), 0)
                case .quadraticSphere:
                    let r = max(0.999999 - simd_length(q), 0)
                    f = r * r
                }
                return Lane(Point(repeating: Pattern.unit(f)), 1)
            }
            return [out, out]

        case .brickTexture:
            let bricks = Pattern.Bricks(mortar: value(node, "mortarSize"), softness: value(node, "mortarSmooth"), bias: value(node, "bias"),
                                        width: max(0.01, value(node, "brickWidth")), height: max(0.01, value(node, "rowHeight")),
                                        shift: value(node, "offset"), every: max(1, value(node, "offsetFrequency")))
            return combine([vector(node, spot, .sheet), lane(node, spot, "ColorA"), lane(node, spot, "ColorB"), lane(node, spot, "Mortar"),
                            number(node, spot, "Scale")], outputs: 2) { x, out in
                let (tint, mortar) = bricks.at(xyz(x[0]) * x[4].x), brick = x[1] + (x[2] - x[1]) * tint
                out[0] = brick + (x[3] - brick) * mortar
                out[1] = Lane(mortar, mortar, mortar, 1)
            }

        case .magicTexture:
            let depth = max(0, min(10, node.setting("depth").intValue ?? 2))
            return combine([vector(node, spot, .shape), number(node, spot, "Scale"), number(node, spot, "Distortion")], outputs: 2) { x, out in
                let c = Pattern.magic(xyz(x[0]) * x[1].x, depth: depth, distortion: x[2].x), f = (c.x + c.y + c.z) / 3
                out[0] = Lane(c, 1)
                out[1] = Lane(f, f, f, 1)
            }

        case .whiteNoiseTexture:
            return combine([vector(node, spot, .shape), number(node, spot, "Scale")], outputs: 2) { x, out in
                let q = xyz(x[0]) * (x[1].x > 0 ? x[1].x : 7919), p = x[1].x > 0 ? floor(q + 1e-4) : q
                let f = Pattern.hash(p + 0.5)
                out[0] = Lane(f, f, f, 1)
                out[1] = Lane(Pattern.hash3(p + Point(7.1, 13.7, 19.3)), 1)
            }

        case .imageTexture: return picture(node, spot)

        case .colorRamp:
            enum Blend: String { case linear, ease, constant }
            let blend = choice(node, "interpolation", Blend.linear), amount = number(node, spot, "Fac")
            @Sendable func shaped(_ t: Float) -> Float {
                switch blend {
                case .linear: t
                case .ease: t * t * (3 - 2 * t)
                case .constant: t < 1 ? 0 : 1
                }
            }
            let color: Int
            if node.parameters["stopCount"] == nil {
                // Two colors, which may come from other nodes in older projects.
                func end(_ socket: String, _ key: String, _ fallback: SIMD4<Double>) -> Int {
                    if let register = linked(node, spot, socket)?.register { return register }
                    if let c = node.parameters[key]?.colorValue, c.isFinite { return constant(.color(c)) }
                    if let v = node.parameters[key]?.vec3Value, v.isFinite { return constant(.color(SIMD4(v, 1))) }
                    return constant(.color(fallback))
                }
                func at(_ key: String, _ fallback: Double) -> Float { Float(node.parameters[key]?.floatValue.flatMap { $0.isFinite ? $0 : nil } ?? fallback) }
                let from = at("posA", 0), span = 1 / max(1e-5, at("posB", 1) - from)
                color = combine([amount, end("ColorA", "colorA", [0, 0, 0, 1]), end("ColorB", "colorB", [1, 1, 1, 1])]) { x, out in
                    out[0] = x[1] + (x[2] - x[1]) * shaped(max(0, min(1, (x[0].x - from) * span)))
                }[0]
            } else {
                let stops = node.ramp.stops.map { (at: Float($0.position), color: Lane(Float($0.color.x), Float($0.color.y), Float($0.color.z), Float($0.color.w))) }
                color = map(amount) { x in
                    guard let next = stops.firstIndex(where: { $0.at > x.x }) else { return stops[stops.count - 1].color }
                    guard next > 0 else { return stops[0].color }
                    let a = stops[next - 1], b = stops[next]
                    return a.color + (b.color - a.color) * shaped((x.x - a.at) / max(1e-9, b.at - a.at))
                }
            }
            return [color, used.contains(1) ? map(color) { Lane($0.w, $0.w, $0.w, 1) } : color]

        case .mixColor:
            let mode = Pattern.Blend(rawValue: node.setting("mode").stringValue ?? "")
                ?? Pattern.Blend(rawValue: node.setting("mode").stringValue?.lowercased() ?? "") ?? .mix
            let clamped = node.setting("clamp").boolValue ?? false
            return combine([number(node, spot, "Fac"), lane(node, spot, "ColorA"), lane(node, spot, "ColorB")]) { x, out in
                let made = Pattern.mix(x[1], x[2], max(0, min(1, x[0].x)), mode: mode)
                out[0] = clamped ? simd_clamp(made, .zero, .one) : made
            }

        case .colorCurves:
            let curves = node.curves, steps = 1024
            func table(_ channel: ShaderColorCurves.Channel) -> [Float] {
                (0...steps).map { i in Float(curves.value(curves.value(Double(i) / Double(steps), .combined), channel)) }
            }
            let red = table(.red), green = table(.green), blue = table(.blue)
            @Sendable func read(_ table: [Float], _ x: Float) -> Float {
                let t = Pattern.unit(x) * Float(steps), i = min(steps - 1, Int(t))
                return table[i] + (table[i + 1] - table[i]) * (t - Float(i))
            }
            return combine([number(node, spot, "Fac"), lane(node, spot, "Color")]) { x, out in
                let c = x[1], made = Lane(read(red, c.x), read(green, c.y), read(blue, c.z), c.w)
                out[0] = c + (made - c) * Pattern.unit(x[0].x)
            }

        case .hueSaturation:
            return combine([lane(node, spot, "Color"), number(node, spot, "Hue"), number(node, spot, "Saturation"), number(node, spot, "Value"),
                            number(node, spot, "Fac")]) { x, out in
                var c = Pattern.hsv(xyz(x[0]))
                c.x = Pattern.fract(c.x + x[1].x + 0.5)
                c.y = Pattern.unit(c.y * x[2].x)
                c.z *= x[3].x
                out[0] = x[0] + (Lane(simd_max(Pattern.rgb(c), .zero), x[0].w) - x[0]) * Pattern.unit(x[4].x)
            }

        case .brightnessContrast:
            return combine([lane(node, spot, "Color"), number(node, spot, "Brightness"), number(node, spot, "Contrast")]) { x, out in
                out[0] = Lane(simd_max(xyz(x[0]) * (1 + x[2].x) + (x[1].x - x[2].x * 0.5), .zero), x[0].w)
            }

        case .gamma:
            return combine([lane(node, spot, "Color"), number(node, spot, "Gamma")]) { x, out in
                let c = simd_max(xyz(x[0]), .zero), g = max(0, x[1].x)
                out[0] = Lane(powf(c.x, g), powf(c.y, g), powf(c.z, g), x[0].w)
            }

        case .invertColor:
            return combine([number(node, spot, "Fac"), lane(node, spot, "Color")]) { x, out in
                let c = xyz(x[1])
                out[0] = Lane(c + (1 - 2 * c) * Pattern.unit(x[0].x), x[1].w)
            }

        case .separateColor:
            let hsv = node.setting("mode").stringValue == "hsv"
            return combine([lane(node, spot, "Color")], outputs: 4) { x, out in
                let c = hsv ? Pattern.hsv(xyz(x[0])) : xyz(x[0])
                for (i, f) in [c.x, c.y, c.z, x[0].w].enumerated() { out[i] = Lane(f, f, f, 1) }
            }

        case .combineColor:
            let hsv = node.setting("mode").stringValue == "hsv"
            return combine([number(node, spot, "Red"), number(node, spot, "Green"), number(node, spot, "Blue")]) { x, out in
                let c = Point(x[0].x, x[1].x, x[2].x)
                out[0] = Lane(hsv ? Pattern.rgb(Point(c.x, Pattern.unit(c.y), c.z)) : c, 1)
            }

        case .colorToValue:
            return [map(lane(node, spot, "Color")) { c in Lane(Point(repeating: c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722), 1) }]

        case .separateVector:
            return combine([lane(node, spot, "Vector")], outputs: 3) { x, out in
                for i in 0..<3 { out[i] = Lane(Point(repeating: x[0][i]), 1) }
            }

        case .combineVector:
            return combine([number(node, spot, "X"), number(node, spot, "Y"), number(node, spot, "Z")]) { x, out in
                out[0] = Lane(x[0].x, x[1].x, x[2].x, 1)
            }

        case .vectorMath:
            let operation = Pattern.VectorSum(rawValue: node.setting("operation").stringValue ?? "") ?? .add
            return combine([lane(node, spot, "VectorA"), lane(node, spot, "VectorB"), number(node, spot, "Scale")], outputs: 2) { x, out in
                let (v, f) = Pattern.vector(operation, xyz(x[0]), xyz(x[1]), x[2].x)
                let good = Point(Pattern.safe(v.x), Pattern.safe(v.y), Pattern.safe(v.z))
                out[0] = Lane(good, 1)
                out[1] = Lane(Point(repeating: Pattern.safe(f ?? (v.x + v.y + v.z) / 3)), 1)
            }

        case .mapping:
            let from = vector(node, spot, mapped.contains(node.id) ? .map : .shape)
            return combine([from, lane(node, spot, "Location"), lane(node, spot, "Rotation"), lane(node, spot, "Scale")]) { x, out in
                var p = xyz(x[0]) * xyz(x[3])
                let turn = xyz(x[2]) * (.pi / 180)
                if turn.x != 0 { p = Point(p.x, p.y * cosf(turn.x) - p.z * sinf(turn.x), p.y * sinf(turn.x) + p.z * cosf(turn.x)) }
                if turn.y != 0 { p = Point(p.x * cosf(turn.y) + p.z * sinf(turn.y), p.y, p.z * cosf(turn.y) - p.x * sinf(turn.y)) }
                if turn.z != 0 { p = Point(p.x * cosf(turn.z) - p.y * sinf(turn.z), p.x * sinf(turn.z) + p.y * cosf(turn.z), p.z) }
                out[0] = Lane(p + xyz(x[1]), 1)
            }

        case .math:
            let name = node.setting("operation").stringValue?.lowercased() ?? "add"
            let operation = Pattern.olderSums[name] ?? Pattern.Sum(rawValue: name) ?? .add, clamped = node.setting("clamp").boolValue ?? false
            return combine([number(node, spot, "ValueA"), number(node, spot, "ValueB"), number(node, spot, "ValueC")]) { x, out in
                var f = Pattern.math(operation, x[0].x, x[1].x, x[2].x)
                if clamped { f = max(0, min(1, f)) }
                out[0] = Lane(Point(repeating: Pattern.safe(f)), 1)
            }

        case .mapRange:
            enum Blend: String { case linear, smooth, steps }
            let blend = choice(node, "interpolation", Blend.linear), clamped = node.setting("clamp").boolValue ?? true
            let steps = Float(max(1, node.setting("steps").intValue ?? 4))
            return combine(["Value", "FromMin", "FromMax", "ToMin", "ToMax"].map { number(node, spot, $0) }) { x, out in
                let span = x[2].x - x[1].x
                var t = abs(span) > 1e-12 ? (x[0].x - x[1].x) / span : 0
                switch blend {
                case .linear: if clamped { t = Pattern.unit(t) }
                case .smooth: t = Pattern.unit(t); t = t * t * (3 - 2 * t)
                case .steps:
                    t = floorf(t * (steps + 1)) / steps
                    if clamped { t = Pattern.unit(t) }
                }
                out[0] = Lane(Point(repeating: Pattern.safe(x[3].x + (x[4].x - x[3].x) * t)), 1)
            }

        case .clamp:
            return combine(["Value", "Min", "Max"].map { number(node, spot, $0) }) { x, out in
                out[0] = Lane(Point(repeating: min(max(x[0].x, x[1].x), x[2].x)), 1)
            }

        case .fresnel:
            return combine([number(node, spot, "IOR"), lane(node, spot, "Normal")]) { x, out in
                let ior = max(1, x[0].x), length = simd_length(xyz(x[1])), n = length > 1e-6 ? xyz(x[1]) / length : Point(0, 0, 1)
                let r = (1 - ior) / (1 + ior), f = r * r
                out[0] = Lane(Point(repeating: Pattern.unit(f + (1 - f) * powf(max(1 - Pattern.unit(n.z), 0), 5))), 1)
            }

        case .normalMap:
            return combine([lane(node, spot, "Color"), number(node, spot, "Strength")]) { x, out in
                let n = xyz(x[0]) * 2 - 1, bent = Point(n.x * x[1].x, n.y * x[1].x, max(n.z, 0.001)), length = simd_length(bent)
                out[0] = Lane(length.isFinite ? bent / length : Point(0, 0, 1), 1)
            }

        case .bump: return [bump(node, spot)]
        }
    }

    // MARK: Bumps

    /// Slopes in meters, in the directions the image runs, as normal maps hold them.
    private func bump(_ node: ShaderNode, _ spot: Spot) -> Int {
        let under = lane(node, spot, "Normal")
        guard isLinked(node, "Height"), spot.across + spot.down < Self.reach else { return under }
        let here = number(node, spot, "Height")
        let across = number(node, Spot(node: node.id, across: spot.across + 1, down: spot.down), "Height")
        let down = number(node, Spot(node: node.id, across: spot.across, down: spot.down + 1), "Height")
        let height = value(node, "distance") * (node.setting("invert").boolValue == true ? -1 : 1), strength = number(node, spot, "Strength")
        let follows = space.bounds != nil
        return add([here, across, down, strength, under]) { out in { frame in
            let o = frame[out], h = frame[here], hu = frame[across], hv = frame[down], amount = frame[strength], below = frame[under]
            let u = frame[follows ? NodeInput.positionAcross : NodeInput.uvAcross], v = frame[follows ? NodeInput.positionDown : NodeInput.uvDown]
            let normal = frame[NodeInput.normal]
            for i in 0..<frame.count {
                let rise = SIMD2(hu[i].x - h[i].x, hv[i].x - h[i].x) * height
                var pu = Point(u[i].x, u[i].y, u[i].z), pv = Point(v[i].x, v[i].y, v[i].z)
                var slope = SIMD2<Float>.zero
                if follows {
                    let n = Point(normal[i].x, normal[i].y, normal[i].z)
                    pu -= n * simd_dot(n, pu)
                    pv -= n * simd_dot(n, pv)
                    let length = simd_length(pu)
                    if length > 1e-12 {
                        let t = pu / length
                        var b = simd_cross(n, t)
                        if simd_dot(b, pv) < 0 { b = -b }
                        let deep = simd_dot(b, pv)
                        slope.x = rise.x / length
                        if deep > 1e-12 { slope.y = (rise.y - slope.x * simd_dot(t, pv)) / deep }
                    }
                } else if pu.x > 0, pv.y > 0 {
                    slope = SIMD2(rise.x / pu.x, rise.y / pv.y)
                }
                guard slope.x.isFinite, slope.y.isFinite else { o[i] = below[i]; continue }
                let raised = simd_normalize(Point(-slope.x, -slope.y, 1)), share = Pattern.unit(amount[i].x)
                let n = simd_normalize(Point(raised.x * share, raised.y * share, 1 + (raised.z - 1) * share))
                // Slopes add up, so bumps on top of a normal map keep both.
                let m = Point(below[i].x, below[i].y, max(below[i].z, 0.001))
                o[i] = Lane(simd_normalize(Point(m.x * n.z + n.x * m.z, m.y * n.z + n.y * m.z, m.z * n.z)), 1)
            }
        } }[0]
    }

    // MARK: Pictures

    private func picture(_ node: ShaderNode, _ spot: Spot) -> [Int] {
        guard let binding = node.texture else {
            note("‘\(node.name)’ has no picture yet.")
            return [constant(.color([0.8, 0.8, 0.8, 1])), constant(.float(1))]
        }
        let data = node.setting("colorSpace").stringValue == "data"
        guard let resource = images[binding.imageID], let picture = NodePicture.load(resource, srgb: !data) else {
            note("The picture of ‘\(node.name)’ is missing or cannot be read.")
            return [constant(.color([0.8, 0.8, 0.8, 1])), constant(.float(1))]
        }
        let box = node.setting("projection").stringValue == "box" && space.bounds != nil
        let from = vector(node, spot, box ? .shape : .map), blend = value(node, "blend")
        let made = add([from], outputs: 2) { out in { frame in
            let color = frame[out], alpha = frame[out + 1], p = frame[from], normal = frame[NodeInput.normal]
            let size = SIMD2(Float(picture.width), Float(picture.height))
            for i in 0..<frame.count {
                let q = p[i]
                // The gap to the closer neighbor tells how many image points fall on this one.
                var gap = Float.greatestFiniteMagnitude
                for k in [i - 1, i + 1] where k >= 0 && k < frame.count {
                    let d = p[k] - q
                    gap = min(gap, box ? max(abs(d.x), abs(d.y), abs(d.z)) * max(size.x, size.y) : max(abs(d.x) * size.x, abs(d.y) * size.y))
                }
                let level = gap < .greatestFiniteMagnitude && gap > 1 ? Int(min(16, log2f(gap) + 0.5)) : 0
                let c: Lane
                if box {
                    let n = simd_abs(Point(normal[i].x, normal[i].y, normal[i].z)), high = max(n.x, n.y, n.z)
                    var w = simd_max(n - high * (1 - max(0.001, blend)), .zero)
                    w /= max(w.x + w.y + w.z, 1e-9)
                    var sum = Lane.zero
                    if w.x > 0 { sum += picture.read(SIMD2(q.z, 1 - q.y), level, binding) * w.x }
                    if w.y > 0 { sum += picture.read(SIMD2(q.x, q.z), level, binding) * w.y }
                    if w.z > 0 { sum += picture.read(SIMD2(q.x, 1 - q.y), level, binding) * w.z }
                    c = sum
                } else {
                    c = picture.read(SIMD2(q.x, q.y), level, binding)
                }
                color[i] = c
                alpha[i] = Lane(c.w, c.w, c.w, 1)
            }
        } }
        return made
    }
}

/// A decoded picture with smaller copies, kept between bakes so that a moving slider does not decode it again.
final class NodePicture: Sendable {
    let levels: [MaterialMap]
    var width: Int { levels[0].width }
    var height: Int { levels[0].height }

    private nonisolated(unsafe) static let kept: NSCache<NSString, NodePicture> = {
        let cache = NSCache<NSString, NodePicture>()
        cache.totalCostLimit = 512 << 20
        return cache
    }()

    static func load(_ image: ImageResource, srgb: Bool) -> NodePicture? {
        let key = "\(image.sha256) \(srgb)" as NSString
        if let known = kept.object(forKey: key) { return known }
        guard !image.isMissingOrCorrupt, image.format != .hdr, (1...8192).contains(image.width), (1...8192).contains(image.height),
              let rgba = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: srgb),
              rgba.width == image.width, rgba.height == image.height else { return nil }
        let made = NodePicture(MaterialMap(width: rgba.width, height: rgba.height, pixels: rgba.bytes, srgb: srgb))
        kept.setObject(made, forKey: key, cost: rgba.bytes.count * 4 / 3)
        return made
    }

    init(_ map: MaterialMap) {
        var levels = [map]
        while let last = levels.last, max(last.width, last.height) > 1 { levels.append(Self.half(last)) }
        self.levels = levels
    }

    private static func half(_ map: MaterialMap) -> MaterialMap {
        let width = max(1, map.width / 2), height = max(1, map.height / 2)
        let linear = MaterialMap.linear.map(Float.init)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        map.pixels.withUnsafeBufferPointer { from in
            pixels.withUnsafeMutableBufferPointer { to in
                nonisolated(unsafe) let from = from, to = to
                DispatchQueue.concurrentPerform(iterations: height) { y in
                    let y0 = min(map.height - 1, y * 2), y1 = min(map.height - 1, y * 2 + 1)
                    for x in 0..<width {
                        let x0 = min(map.width - 1, x * 2), x1 = min(map.width - 1, x * 2 + 1), o = (y * width + x) * 4
                        let a = (y0 * map.width + x0) * 4, b = (y0 * map.width + x1) * 4, c = (y1 * map.width + x0) * 4, d = (y1 * map.width + x1) * 4
                        for k in 0..<4 {
                            if map.srgb && k < 3 {
                                let sum = linear[Int(from[a + k])] + linear[Int(from[b + k])] + linear[Int(from[c + k])] + linear[Int(from[d + k])]
                                to[o + k] = ColorService.linearToSRGB8(sum * 0.25)
                            } else {
                                to[o + k] = UInt8((Int(from[a + k]) + Int(from[b + k]) + Int(from[c + k]) + Int(from[d + k]) + 2) / 4)
                            }
                        }
                    }
                }
            }
        }
        return MaterialMap(width: width, height: height, pixels: pixels, srgb: map.srgb)
    }

    func read(_ uv: SIMD2<Float>, _ level: Int, _ binding: TextureBinding) -> SIMD4<Float> {
        guard abs(uv.x) < 1e6, abs(uv.y) < 1e6 else { return SIMD4(0, 0, 0, 1) }
        let c = levels[min(level, levels.count - 1)].sample(SIMD2(Double(uv.x), Double(uv.y)), binding)
        return SIMD4(Float(c.x), Float(c.y), Float(c.z), Float(c.w))
    }
}
