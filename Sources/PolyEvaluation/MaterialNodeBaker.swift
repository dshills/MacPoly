import Foundation
import PolyCore
import simd
import Synchronization

/// Turns a visual material graph into the images and factors of its material. Everything here is plain
/// computation on a snapshot, so callers run it on a background task. Long work checks for cancellation.
public enum MaterialNodeBaker {
    public struct Result: Sendable {
        /// The material with its graph, factors and bindings to `images`.
        public let material: MaterialResource
        /// Only the images that are new.
        public let images: [ImageResource]
        public let notes: [String]
        /// A new UV map for the followed object, when one was asked for and needed.
        public let unwrap: DocumentCommand?

        /// One undo step. Nothing changes until it is committed.
        public func command(label: String = "Edit Material Nodes") -> DocumentCommand {
            let edit = DocumentCommand.setMaterialNodes(material: material, images: images, label: label)
            return unwrap.map { .batch(commands: [$0, edit], label: label) } ?? edit
        }
    }

    public enum SurfaceState: Sendable, Equatable {
        case flat
        case current
        case outOfDate
        case missing(String)
    }

    /// The followed object has no UV map that gives every face its own place. Baking with `unwrap` makes one.
    public struct NeedsUnwrap: LocalizedError, Sendable {
        public let objectID: ObjectID
        public let errorDescription: String?
    }

    /// The shape a new look should follow without asking anything: that of `object` when nothing else uses the material
    /// and its UV map already gives every face its own place.
    public static func startingSurface(_ object: ObjectID, material id: MaterialID?, in snapshot: DocumentSnapshot,
                                       evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) -> ShaderNodeMaps.Surface? {
        if let id, snapshot.objectsUsingMaterial(id).contains(where: { $0 != object }) { return nil }
        guard let target = try? SurfaceWearBaker.target(for: object, in: snapshot, evaluator: evaluator),
              target.problem == nil, target.layer != nil else { return nil }
        return .init(objectID: object)
    }

    /// Makes the images of `graph` for a material. `graph.maps` chooses the size and the shape to follow; a graph
    /// without it becomes live at the standard size.
    /// - Parameters:
    ///   - resolution: Overrides the size, for quick results while a slider moves.
    ///   - unwrap: Allow a new UV map on the followed object when it has none that works.
    public static func bake(_ graph: ShaderNodeGraph, for id: MaterialID, in snapshot: DocumentSnapshot, resolution: Int? = nil,
                            unwrap: Bool = false, evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) throws -> Result {
        guard let material = snapshot.materials[id] else { throw PolyCoreError.materialNotFound(id) }
        guard graph.program == nil else { throw PolyCoreError.invalidOperation("This material uses the advanced material editor.") }
        try graph.validateNodes()
        guard let surface = try graph.surfaceNode() else { throw PolyCoreError.invalidOperation("Add a Surface node, then connect the look to it.") }
        var maps = graph.maps ?? ShaderNodeMaps(), notes = [String](), command: DocumentCommand?, shape: NodeShape?
        let size = resolution ?? maps.resolution
        guard (8...4096).contains(size) else { throw PolyCoreError.invalidOperation("Choose an image size up to 4096.") }
        if let followed = maps.surface {
            var found = try self.shape(of: followed, material: id, in: snapshot, evaluator: evaluator)
            if let problem = found.target.problem {
                let name = snapshot.objects[followed.objectID]?.name ?? "The object"
                if let hint = SurfaceWearBaker.unwrapObstacle(followed.objectID, in: snapshot) {
                    throw PolyCoreError.invalidOperation("‘\(name)’: \(problem) \(hint)")
                }
                guard unwrap else {
                    throw NeedsUnwrap(objectID: followed.objectID, errorDescription: "‘\(name)’ needs a UV map of its own for this. \(problem)")
                }
                let made = try SurfaceWearBaker.unwrap(followed.objectID, in: snapshot, resolution: maps.resolution, purpose: "Material")
                let after = try DocumentReducer.apply(command: made, to: snapshot, selection: SelectionState()).get().snapshot
                found = try self.shape(of: followed, material: id, in: after, evaluator: evaluator)
                if found.target.problem != nil { throw PolyCoreError.invalidOperation("‘\(name)’ could not be unwrapped with its modifiers. Apply them first.") }
                command = made
            }
            guard let layer = found.target.layer else { throw PolyCoreError.invalidOperation("The shape has no UV map.") }
            notes += found.target.notes
            shape = try NodeShape(mesh: found.target.mesh, layer: layer, slots: found.target.slots)
            maps.surface?.uvLayerID = layer == found.target.mesh.renderUVLayerID ? nil : layer
            maps.surface?.source = try source(found.target, graph: graph, images: snapshot.images)
            let others = snapshot.objectsUsingMaterial(id).filter { $0 != followed.objectID }
            if !others.isEmpty {
                notes.append("Other objects with this material show the pattern made for ‘\(snapshot.objects[followed.objectID]?.name ?? "")’. Give them a copy of the material to follow their own shape.")
            }
        }

        let canvas = NodeCanvas(width: size, height: size, shape: shape)
        let look = try Look(graph, surface: surface.id, images: snapshot.images, space: canvas.space)
        notes += look.program.notes
        if shape != nil, look.program.usesMap, !look.program.usesShape, !look.program.kernels.isEmpty {
            notes.append("These patterns use the UV map, so they do not follow the shape. Take off the wire into Vector, or use the Object output of Texture Coordinates.")
        }
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: size * size * 20), priority: .foreground)
        defer { lease.release() }
        let made = try look.paint(canvas)

        // Pictures that did not change keep their identity, so nothing uploads them again.
        let present = (material.shaderGraph?.maps?.images ?? []).compactMap { snapshot.images[$0] }
        var images = [ImageResource]()
        maps.images = []
        func binding(_ part: Look.Part) -> TextureBinding? {
            guard let data = made.images[part] else { return nil }
            let known = present.first { $0.width == size && $0.encodedBytes == data }
            let image = known ?? images.first { $0.encodedBytes == data }
                ?? ImageResource(name: "\(String(material.name.prefix(80))) \(part.rawValue).png", format: .png, width: size, height: size, encodedBytes: data)
            if known == nil, !images.contains(where: { $0.id == image.id }) { images.append(image) }
            if !maps.images.contains(image.id) { maps.images.append(image.id) }
            let wrap: SamplerWrap = shape == nil ? .repeat : .clampToEdge
            return TextureBinding(imageID: image.id, wrapS: wrap, wrapT: wrap, uvLayerID: maps.surface?.uvLayerID)
        }
        var result = material
        let before = material.shaderGraph.flatMap { $0.maps == nil ? nil : $0 }
        result.baseColorTexture = binding(.color)
        result.baseColorFactor = made.color
        result.metallicRoughnessTexture = binding(.finish)
        result.metallicFactor = made.metallic
        result.roughnessFactor = made.roughness
        // Bumps and glow that somebody set by hand stay until the nodes take over.
        if look.bumps || before?.drives("Normal") == true {
            result.normalTexture = binding(.bumps)
            if look.bumps { result.normalScale = 1 }
        }
        if look.glows || before?.drivesGlow == true {
            result.emissiveTexture = binding(.glow)
            result.emissiveFactor = made.glow
        }
        if look.fades {
            if result.alphaMode.isOpaque { result.alphaMode = .blend }
        } else if before?.drivesOpacity == true, case .blend = result.alphaMode {
            result.alphaMode = .opaque
        }
        var live = graph
        live.maps = maps
        result.shaderGraph = live
        return Result(material: result, images: images, notes: notes, unwrap: command)
    }

    /// Keeps the present look as ordinary images and factors, without nodes.
    public static func detach(_ id: MaterialID, in snapshot: DocumentSnapshot) throws -> DocumentCommand {
        guard var material = snapshot.materials[id] else { throw PolyCoreError.materialNotFound(id) }
        guard let graph = material.shaderGraph, graph.program == nil else {
            throw PolyCoreError.invalidOperation("‘\(material.name)’ has no material nodes to remove.")
        }
        material.shaderGraph = nil
        return graph.maps == nil ? .setShaderGraph(materialID: id, graph: nil) : .setMaterialNodes(material: material, images: [], label: "Remove Material Nodes")
    }

    /// Whether the images still match the shape they follow and the pictures they were made from.
    public static func surfaceState(of id: MaterialID, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) -> SurfaceState {
        guard let graph = snapshot.materials[id]?.shaderGraph, let followed = graph.maps?.surface else { return .flat }
        do {
            let target = try shape(of: followed, material: id, in: snapshot, evaluator: evaluator).target
            let layer = target.layer == target.mesh.renderUVLayerID ? nil : target.layer
            guard target.problem == nil, layer == followed.uvLayerID else { return .outOfDate }
            return try source(target, graph: graph, images: snapshot.images) == followed.source ? .current : .outOfDate
        } catch { return .missing(error.localizedDescription) }
    }

    /// Small square pictures of what nodes make, as opaque RGBA bytes in sRGB. Keys are nodes with an output, plus the
    /// Surface node, which shows its color. Nodes that fail are left out.
    public static func pictures(of graph: ShaderNodeGraph, images: [ImageID: ImageResource], side: Int = 64) -> [NodeID: Data] {
        guard (1...512).contains(side), graph.program == nil, (try? graph.validateNodes()) != nil else { return [:] }
        let roots = graph.nodes.map { ($0.id, $0.kind.outputs.isEmpty ? MaterialNodeProgram.Root.input($0.id, "BaseColor") : .output($0.id)) }
        guard let program = try? MaterialNodeProgram(graph, roots: roots.map(\.1), images: images) else { return [:] }
        let shown = roots.compactMap { id, root -> (NodeID, Int, Bool, NodePixels)? in
            guard let value = program.roots[root], let kind = graph.nodes.first(where: { $0.id == id })?.kind else { return nil }
            return (id, value.register, kind.category == .bumps, NodePixels(count: side * side * 4))
        }
        let light = simd_normalize(SIMD3<Float>(-0.5, -0.6, 0.65))
        do {
            try NodeCanvas(width: side, height: side).run(program) { pixels, frame in
                for (_, register, bumps, picture) in shown {
                    let value = frame[register]
                    for i in 0..<frame.count {
                        var c = value[i]
                        if bumps { c = SIMD4(repeating: 0.55 * max(0, simd_dot(SIMD3(c.x, c.y, c.z), light))) }
                        picture.set(pixels[i], ColorService.linearToSRGB8(c.x), ColorService.linearToSRGB8(c.y), ColorService.linearToSRGB8(c.z), 255)
                    }
                }
            }
        } catch { return [:] }
        return Dictionary(uniqueKeysWithValues: shown.map { ($0.0, Data(buffer: $0.3.bytes)) })
    }

    // MARK: - Shape

    private static func shape(of followed: ShaderNodeMaps.Surface, material: MaterialID, in snapshot: DocumentSnapshot,
                              evaluator: SceneEvaluator) throws -> (target: SurfaceWearBaker.Target, slots: Set<Int>) {
        guard let object = snapshot.objects[followed.objectID] else {
            throw PolyCoreError.invalidOperation("The object this material follows is gone. Choose another one, or Flat UV Map.")
        }
        let slots = Set((object.kind.meshData?.materialSlots ?? []).indices.filter {
            snapshot.unwornMaterialID(objectID: object.id, slot: $0) == material
        })
        guard !slots.isEmpty else {
            throw PolyCoreError.invalidOperation("‘\(object.name)’ does not use this material. Put the material on it, or choose another object.")
        }
        let target = try SurfaceWearBaker.target(for: object.id, in: snapshot, evaluator: evaluator, only: slots, prefer: followed.uvLayerID)
        guard !target.slots.isEmpty else {
            throw PolyCoreError.invalidOperation("No face of ‘\(object.name)’ shows this material.")
        }
        return (target, slots)
    }

    /// Identities do not count, so a copy or a library import stays up to date.
    private static func source(_ target: SurfaceWearBaker.Target, graph: ShaderNodeGraph, images: [ImageID: ImageResource]) throws -> String {
        let layers = Set([target.mesh.renderUVLayerID, target.layer].compactMap { $0 })
        let shape = try SurfaceWear.source(mesh: target.mesh, layers: layers, originals: [], images: [:])
        let pictures = graph.nodes.compactMap(\.texture).map { images[$0.imageID]?.sha256 ?? "missing" }.sorted()
        return pictures.isEmpty ? shape : ImageResource.computeSHA256Hex(Data(([shape] + pictures).joined(separator: " ").utf8))
    }

    // MARK: - Older projects

    /// The two images that graphs from before 1.14 had, on the flat UV map.
    static func plainMaps(_ graph: ShaderNodeGraph, images: [ImageID: ImageResource], width: Int, height: Int,
                          compiledMSL: String) throws -> BakedShaderTextures {
        let color = NodePixels(count: width * height * 4), finish = NodePixels(count: width * height * 4)
        let surface = try graph.surfaceNode()
        func root(_ name: String) -> MaterialNodeProgram.Root? { surface.map { .input($0.id, name) } }
        let program = try MaterialNodeProgram(graph, roots: ["BaseColor", "Metallic", "Roughness"].compactMap(root), images: images)
        func register(_ name: String) -> Int? { root(name).flatMap { program.roots[$0]?.register } }
        let base = register("BaseColor"), metal = register("Metallic"), rough = register("Roughness")
        try NodeCanvas(width: width, height: height).run(program) { pixels, frame in
            for i in 0..<frame.count {
                let c = simd_clamp(base.map { frame[$0][i] } ?? SIMD4(0.8, 0.8, 0.8, 1), .zero, .one)
                color.set(pixels[i], ColorService.linearToSRGB8(c.x), ColorService.linearToSRGB8(c.y), ColorService.linearToSRGB8(c.z), ColorService.linearToUInt8(c.w))
                finish.set(pixels[i], 255, ColorService.linearToUInt8(max(0.04, min(1, rough.map { frame[$0][i].x } ?? 0.5))),
                           ColorService.linearToUInt8(max(0, min(1, metal.map { frame[$0][i].x } ?? 0))), 255)
            }
        }
        return BakedShaderTextures(baseColorPNG: try color.png(width: width, height: height, srgb: true, alpha: true),
                                   metallicRoughnessPNG: try finish.png(width: width, height: height, srgb: false, alpha: false),
                                   compiledMSL: compiledMSL,
                                   defaultMetallic: max(0, min(1, surface?.setting("metallic").floatValue ?? 0)),
                                   defaultRoughness: max(0.04, min(1, surface?.setting("roughness").floatValue ?? 0.5)))
    }
}

// MARK: - The finished surface

private extension ShaderNodeGraph {
    /// The last one counts when there are several.
    func surfaceNode() throws -> ShaderNode? {
        switch topologicalOrder() {
        case .failure(let cycle): throw PolyCoreError.invalidOperation(cycle.message)
        case .success(let order):
            let found = Dictionary(nodes.filter { $0.kind == .principledOutput }.map { ($0.id, $0) }) { a, _ in a }
            return order.last { found[$0] != nil }.flatMap { found[$0] }
        }
    }

    func drives(_ socket: String) -> Bool {
        guard let id = try? surfaceNode()?.id else { return false }
        return links.contains { $0.toNodeID == id && $0.toSocket.lowercased() == socket.lowercased() }
    }

    var drivesGlow: Bool { drives("EmissionStrength") || ((try? surfaceNode())?.setting("emissionStrength").floatValue ?? 0) > 0 }
    var drivesOpacity: Bool { drives("Alpha") || ((try? surfaceNode())?.setting("alpha").floatValue ?? 1) < 1 }
}

private struct Look {
    typealias Value = MaterialNodeProgram.Value

    enum Part: String, CaseIterable { case color = "Color", finish = "Metal and Roughness", bumps = "Bumps", glow = "Glow" }

    struct Made {
        var images = [Part: Data]()
        var color = SIMD4<Double>.one
        var metallic = 1.0
        var roughness = 1.0
        var glow = SIMD3<Double>.zero
    }

    let program: MaterialNodeProgram
    private let color: Value, metallic: Value, roughness: Value, normal: Value, emission: Value, strength: Value, alpha: Value
    let bumps: Bool

    init(_ graph: ShaderNodeGraph, surface: NodeID, images: [ImageID: ImageResource], space: NodeSpace) throws {
        let names = ["BaseColor", "Metallic", "Roughness", "Normal", "Emission", "EmissionStrength", "Alpha"]
        let program = try MaterialNodeProgram(graph, roots: names.map { .input(surface, $0) }, images: images, space: space)
        let values = names.compactMap { program.roots[.input(surface, $0)] }
        guard values.count == names.count else { throw PolyCoreError.invalidOperation("The Surface node could not be read.") }
        (color, metallic, roughness, normal) = (values[0], values[1], values[2], values[3])
        (emission, strength, alpha) = (values[4], values[5], values[6])
        self.program = program
        bumps = graph.drives("Normal")
    }

    var glows: Bool { (strength.constant?.x ?? 1) > 0 }
    var fades: Bool { (alpha.constant?.x ?? 0) < 1 }

    func paint(_ canvas: NodeCanvas) throws -> Made {
        let size = canvas.width, count = size * size * 4
        var made = Made()
        let flatColor = color.constant, flatAlpha = alpha.constant?.x, flatMetal = metallic.constant?.x, flatRough = roughness.constant?.x
        func unit(_ x: Float) -> Double { Double(NodePattern.unit(NodePattern.safe(x))) }
        if let c = flatColor { made.color = SIMD4(unit(c.x), unit(c.y), unit(c.z), 1) }
        if let a = flatAlpha { made.color.w = unit(a) }
        if let m = flatMetal { made.metallic = unit(m) }
        if let r = flatRough { made.roughness = max(0.04, unit(r)) }

        // Light brighter than an image can hold moves into the factor.
        var peak: Float = 1
        if glows {
            if let c = emission.constant, let s = strength.constant {
                made.glow = SIMD3(Double(max(0, c.x)), Double(max(0, c.y)), Double(max(0, c.z))) * Double(s.x)
            } else {
                let highest = Mutex<Float>(0), emission = emission.register, strength = strength.register
                try canvas.run(program) { _, frame in
                    var top: Float = 0
                    for i in 0..<frame.count {
                        let c = frame[emission][i], high = max(c.x, c.y, c.z) * frame[strength][i].x
                        if high.isFinite { top = max(top, high) }
                    }
                    highest.withLock { $0 = max($0, top) }
                }
                peak = min(highest.withLock { $0 }, 10_000)
                made.glow = SIMD3(repeating: Double(peak))
            }
        }

        let paintsColor = flatColor == nil || flatAlpha == nil, paintsFinish = flatMetal == nil || flatRough == nil
        let paintsBumps = bumps && normal.constant == nil, paintsGlow = glows && peak > 0 && (emission.constant == nil || strength.constant == nil)
        guard paintsColor || paintsFinish || paintsBumps || paintsGlow else { return made }
        let colors = NodePixels(count: paintsColor ? count : 0), finishes = NodePixels(count: paintsFinish ? count : 0)
        let normals = NodePixels(count: paintsBumps ? count : 0), glows = NodePixels(count: paintsGlow ? count : 0)
        let covered = NodePixels(count: canvas.shape == nil ? 0 : size * size)
        let color = color.register, alpha = alpha.register, metallic = metallic.register, roughness = roughness.register
        let normal = normal.register, emission = emission.register, strength = strength.register, scale = peak > 0 ? 1 / peak : 0
        let follows = canvas.shape != nil
        try canvas.run(program) { pixels, frame in
            for i in 0..<frame.count {
                let pixel = pixels[i]
                if follows { covered.bytes[pixel] = 1 }
                if paintsColor {
                    let c = flatColor == nil ? frame[color][i] : .one
                    colors.set(pixel, srgb(c.x), srgb(c.y), srgb(c.z), flatAlpha == nil ? plain(frame[alpha][i].x) : 255)
                }
                if paintsFinish {
                    finishes.set(pixel, 255, flatRough == nil ? plain(max(0.04, frame[roughness][i].x)) : 255,
                                 flatMetal == nil ? plain(frame[metallic][i].x) : 255, 255)
                }
                if paintsBumps {
                    let v = frame[normal][i], n = SIMD3(v.x, v.y, v.z), length = simd_length(n)
                    let m = length.isFinite && length > 1e-6 ? n / length : SIMD3(0, 0, 1)
                    normals.set(pixel, plain(m.x * 0.5 + 0.5), plain(m.y * 0.5 + 0.5), plain(m.z * 0.5 + 0.5), 255)
                }
                if paintsGlow {
                    let c = frame[emission][i] * (frame[strength][i].x * scale)
                    glows.set(pixel, srgb(c.x), srgb(c.y), srgb(c.z), 255)
                }
            }
        }
        let jobs: [(Part, NodePixels, Bool, Bool)] = [(.color, colors, true, flatAlpha == nil), (.finish, finishes, false, false),
                                                      (.bumps, normals, false, false), (.glow, glows, true, false)].filter { !$0.1.bytes.isEmpty }
        let done = Mutex([Part: Swift.Result<Data, any Error>]())
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            let (part, pixels, isColor, hasAlpha) = jobs[i]
            if follows { pixels.complete(covered: covered, size: size) }
            let png = Swift.Result { try pixels.png(width: size, height: size, srgb: isColor, alpha: hasAlpha) }
            done.withLock { $0[part] = png }
        }
        made.images = try done.withLock { try $0.mapValues { try $0.get() } }
        try Task.checkCancellation()
        return made
    }
}

@inline(__always) private func srgb(_ x: Float) -> UInt8 { ColorService.linearToSRGB8(NodePattern.unit(NodePattern.safe(x))) }
@inline(__always) private func plain(_ x: Float) -> UInt8 { ColorService.linearToUInt8(NodePattern.unit(NodePattern.safe(x))) }
