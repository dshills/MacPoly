import Foundation
import PolyCore
import simd

struct USDImage {
    let name: String
    let data: Data
}

/// Turns one composed USD layer into a document.
struct USDSceneBuilder {
    /// A prim with the prims it refers to inside the same layer, strongest first.
    struct Node {
        let prims: [USDPrim]
        var prim: USDPrim { prims[0] }
        // Earlier imports recorded displayName, which can itself look like a
        // path. Neither a USD identifier nor the old quoted-label reader can
        // supply a literal double quote, so keep the delimiters in the key.
        var importName: String { "\"\(prim.name)\"" }
        var type: String { prims.first { !$0.type.isEmpty }?.type ?? "" }
        var isDrawn: Bool { prims.contains { $0.specifier == .define } && prim.specifier != .abstract }

        func property(_ key: String) -> USDPrim.Property? { prims.lazy.compactMap { $0.properties[key] }.first }
        func metadata(_ key: String) -> Range<Int>? { prims.lazy.compactMap { $0.metadata[key] }.first }
    }

    private struct Shape {
        let mesh: MeshID
        /// The point of the file behind each vertex.
        let points: [Int]
        /// Colors that the whole mesh shares.
        let tint: SIMD4<Double>?
    }

    private struct FaceSet: Hashable {
        let slot: UInt32
        let faces: Range<Int>
    }

    // A Swift String key treats different UTF-8 spellings as equal. Keep the
    // source prim's exact bytes and the inputs baked into its geometry separate.
    private struct ShapeCacheKey: Hashable {
        let source: Data
        let parts: [FaceSet]
        let map: Data?
        let transformedSlots: [MaterialID?]
        let matrix: [SIMD4<Double>]
    }

    let layer: USDReader
    let samples: USDSamples
    /// Turns the file's up axis to Y.
    var up = matrix_identity_double4x4
    var places = [Place](), rigs = [Rig](), skinned = [Skinned](), settings = [Setting](), shapeWeights = [ShapeWeight](), movers = [Mover]()
    var restWorlds = [Int: simd_double4x4]()
    private let images: [String: USDImage]
    /// The images go by the name of a copy instead of the path in the file.
    private let usesCopies: Bool
    let unit: Double
    var snapshot: DocumentSnapshot
    private var warnings: [String]
    private var said: Set<String>
    private var omitted = [String: [String]]()
    private var relief = ReliefTurner()
    private var materials = [Data: MaterialID](), textures = [TextureKey: ImageID?](), tints = [SIMD4<Double>: MaterialID]()
    private struct TextureMap: Equatable {
        var name: String?
        var matrix = matrix_identity_float3x3
    }
    private var maps = [MaterialID: TextureMap]()
    private var shapes = [ShapeCacheKey: Shape?]()
    var authoredNames = [ObjectID: String]()
    var authoredParents = [ObjectID: ObjectID]()
    var splitMeshes = [ObjectID: ObjectID]()
    private var drawnMeshes = 0, visits = 0
    private var missing = Set<Data>()

    init(layer: USDReader, images: [String: USDImage], usesCopies: Bool, name: String, warnings: [String]) {
        self.layer = layer
        samples = USDSamples(layer)
        self.images = images
        self.usesCopies = usesCopies
        self.warnings = []
        said = []
        snapshot = .makeEmpty(name: name)
        // USD itself assumes centimetres. MacPoly has always read files that leave it out as metres.
        let written = layer.root.metadata["metersPerUnit"].flatMap { layer.numbers($0).first } ?? 1
        unit = written.isFinite && written > 1e-6 && written < 1e6 ? written : 1
        for text in warnings { warn(text) }
    }

    mutating func warn(_ text: String) { if said.insert(text).inserted { warnings.append(text) } }

    // MARK: - Lookup

    private func node(_ prims: [USDPrim]) -> Node {
        var all = [USDPrim](), seen = Set<ObjectIdentifier>(), pending = Array(prims.reversed())
        while let prim = pending.popLast(), all.count < 64 {
            guard seen.insert(ObjectIdentifier(prim)).inserted else { continue }
            all.append(prim)
            if let range = prim.metadata["references"] { pending += layer.all(range, "<", ">", limit: 64).compactMap { layer.prims[$0] }.reversed() }
        }
        return Node(prims: all)
    }

    func children(_ parent: Node) -> [Node] {
        if parent.prims.count == 1 { return parent.prim.children.map { node([$0]) } }
        var order = [Data](), named = [Data: [USDPrim]]()
        for prim in parent.prims { for child in prim.children {
            let name = Data(child.name.utf8)
            if named[name] == nil { order.append(name) }
            named[name, default: []].append(child)
        } }
        return order.map { node(named[$0]!) }
    }

    /// The prim at a path, which may lead through a reference.
    func locate(_ path: String) -> Node? {
        if let prim = layer.prims[path], prim.path.utf8.elementsEqual(path.utf8) { return node([prim]) }
        var current = Node(prims: [layer.root])
        let names = path.utf8.split(separator: UInt8(ascii: "/"), maxSplits: ExchangeLimits.maxHierarchyDepth)
        guard names.count <= ExchangeLimits.maxHierarchyDepth else { return nil }
        for name in names {
            guard let next = children(current).first(where: { $0.prim.name.utf8.elementsEqual(name) }) else { return nil }
            current = next
        }
        return current
    }

    func authoredName(_ node: Node) -> String {
        node.metadata("displayName").flatMap { layer.enclosed($0, "\"", "\"") }.flatMap { $0.isEmpty ? nil : $0 } ?? node.prim.name
    }

    func number(_ node: Node, _ key: String) -> Double? {
        node.property(key).flatMap(current).flatMap { layer.numbers($0, limit: 1).first }.flatMap { $0.isFinite ? $0 : nil }
    }

    /// Quoted words of a list.
    func words(_ node: Node, _ key: String) -> [String] { node.property(key).flatMap(current).map { layer.all($0, "\"", "\"") } ?? [] }

    private func vector(_ node: Node, _ key: String) -> SIMD3<Double>? {
        guard let range = node.property(key).flatMap(current) else { return nil }
        let n = layer.numbers(range, limit: 3)
        return n.count == 3 && n.allSatisfy(\.isFinite) ? [n[0], n[1], n[2]] : nil
    }

    func word(_ node: Node, _ key: String) -> String? {
        node.property(key).flatMap(current).flatMap { layer.enclosed($0, "\"", "\"") }
    }

    /// The value, or the first one in time.
    func current(_ property: USDPrim.Property) -> Range<Int>? { property.value ?? property.samples.flatMap(layer.firstSample) }

    mutating func omit(_ what: String, _ name: String) { omitted[what, default: []].append(name) }

    // MARK: - Scene

    mutating func build() throws -> USDImportResult {
        for prim in layer.root.children { collectMaterials(prim) }
        let turned = layer.root.metadata["upAxis"].flatMap { layer.enclosed($0, "\"", "\"") } == "Z"
        if turned { up = simd_double4x4(Quatd(axis: [1, 0, 0], angleRadians: -.pi / 2).toMatrix3x3()) }
        var bodies = [Int: [ObjectID]]()
        for child in children(Node(prims: [layer.root])) {
            // MacPoly and many others put everything inside one plain group.
            if child.prim.name == "Scene", ["Xform", "Scope", ""].contains(child.type),
               !uses("PhysicsRigidBodyAPI", on: child), child.property("material:binding:physics") == nil,
               case let place = placement(child), place.matrix == matrix_identity_double4x4,
               !place.moves, child.isDrawn, !isHidden(child), !isInactive(child) {
                for inner in children(child) { try add(inner, parent: nil, prefix: child.importName + ":", binding: binding(child), skin: SkinSource().below(child, layer), hidden: false, depth: 0, bodies: &bodies) }
            } else { try add(child, parent: nil, binding: nil, skin: SkinSource(), hidden: false, depth: 0, bodies: &bodies) }
        }
        // MacPoly attaches one rigid body to one mesh. An inherited body is safe
        // only when it describes a single collider, not a whole articulated group.
        for index in bodies.keys.sorted() where (bodies[index]?.count ?? 0) > 1 {
            for id in bodies[index] ?? [] { snapshot.objects[id]?.physics = nil }
            omit("Compound rigid bodies keep only their geometry", places[index].node.prim.name)
        }
        try addRigs()
        for item in skinned { try finish(item) }
        // Children still follow the holder in the scene, but their source
        // path goes through the authored mesh, including for nested splits.
        if !splitMeshes.isEmpty {
            for object in snapshot.objects.values {
                if let parent = authoredParents[object.id] ?? object.parentID, let mesh = splitMeshes[parent] {
                    authoredParents[object.id] = mesh
                }
            }
        }
        try addMotion()
        applyRigidParentScales()
        report()
        return USDImportResult(snapshot: snapshot, importedObjectCount: snapshot.objects.count, importedMeshCount: drawnMeshes,
                               importedMaterialCount: snapshot.materials.count, importedImageCount: snapshot.images.count, warnings: warnings,
                               authoredNames: authoredNames, authoredParents: authoredParents)
    }

    private func isHidden(_ node: Node) -> Bool {
        word(node, "visibility") == "invisible" || ["guide", "proxy"].contains(word(node, "purpose"))
    }

    private func isInactive(_ node: Node) -> Bool {
        node.metadata("active").map { ["false", "0"].contains(layer.text($0)) } ?? false
    }

    private static let lights: Set = ["DistantLight", "SphereLight", "RectLight", "DiskLight", "CylinderLight"]
    private static let resources: Set = ["Material", "Shader", "NodeGraph", "GeomSubset", "Skeleton", "SkelAnimation", "BlendShape"]

    private static func isContent(_ type: String) -> Bool { isSurface(type) || type == "Camera" || lights.contains(type) }
    private static func isSurface(_ type: String) -> Bool { type == "Mesh" || type == "BasisCurves" || USDShapes.types.contains(type) }

    private func isResourceGroup(_ node: Node, children known: [Node]? = nil) -> Bool {
        guard node.type == "Scope" || node.type.isEmpty else { return false }
        let kids = known ?? children(node)
        return !kids.isEmpty && kids.allSatisfy { Self.resources.contains($0.type) }
    }

    // Invisible objects still have a place in the scene. Only skip branches
    // that add no object, such as a prototype's material library.
    private func canSkipWhenFolding(_ node: Node) -> Bool {
        !node.isDrawn || isInactive(node) || Self.resources.contains(node.type) || isResourceGroup(node)
    }

    private mutating func add(_ node: Node, parent: Int?, prefix: String = "", displayName: String? = nil, binding inherited: String?, skin inheritedSkin: SkinSource, hidden: Bool, depth: Int, bodies: inout [Int: [ObjectID]]) throws {
        visits += 1
        guard visits <= 1_000_000 else { throw ExchangeError.invalidInput("The USD file repeats too many parts.") }
        guard node.isDrawn, !isInactive(node) else { return }
        guard depth < ExchangeLimits.maxHierarchyDepth else { throw ExchangeError.invalidInput("The USD hierarchy is more than \(ExchangeLimits.maxHierarchyDepth) levels deep.") }
        let type = node.type
        switch type {
        case "Skeleton":
            places.append(Place(node: node, parent: parent))
            rigs.append(Rig(place: places.count - 1, source: inheritedSkin.below(node, layer)))
            return
        case _ where Self.resources.contains(type): return
        case "", "Xform", "Scope", "SkelRoot", _ where Self.isContent(type): break
        case "RenderSettings", "RenderProduct", "RenderVar", "PhysicsScene": return omit("Render and physics settings were left out", node.prim.name)
        default: return omit("\(type) items cannot be opened here and were left out", node.prim.name)
        }
        if snapshot.objects.count % 64 == 0 { try Task.checkCancellation() }
        guard snapshot.objects.count < ExchangeLimits.maxObjectCount else { throw ExchangeError.invalidInput("The USD file has more than 100,000 objects.") }

        let binding = binding(node) ?? inherited, hidden = hidden || isHidden(node)
        var skin = inheritedSkin.below(node, layer)
        let kids = children(node)
        if isResourceGroup(node, children: kids) { return }

        // A group around one mesh, camera or light is one object here.
        var content = Self.isContent(type) ? node : nil
        var rest = kids, contentBinding = binding
        var namedMesh: USDPrim?
        if content == nil {
            let inside = kids.filter { Self.isContent($0.type) && $0.isDrawn && !isInactive($0) }
            // A folded path can identify a leaf. Folding a branch would
            // give siblings of the mesh and its children the same parent.
            if inside.count == 1, let child = inside.first, !isHidden(child) || hidden,
               case let own = placement(child), !own.resets, !own.moves, own.matrix == matrix_identity_double4x4 {
                if kids.allSatisfy({ $0.prim === child.prim || canSkipWhenFolding($0) }),
                   children(child).allSatisfy(canSkipWhenFolding) {
                    content = child
                    contentBinding = self.binding(child) ?? binding
                    skin = skin.below(child, layer)
                    rest = kids.filter { $0.prim !== child.prim }
                } else if child.type == "Mesh", child.prim.name == "Mesh", child.metadata("displayName") == nil {
                    // MacPoly writes the object's name on the transform and
                    // its geometry as "Mesh". Keep the same mesh label when
                    // an accessory requires a separate group. Both paths stay intact.
                    namedMesh = child.prim
                }
            }
        }

        let title = displayName ?? authoredName(node)
        let index = places.count
        places.append(Place(node: node, parent: parent))
        let local = self.local(index, at: nil, worlds: &restWorlds)
        var transform = local.transform
        if local.sheared { omit("Slanted scale cannot be kept, so the nearest straight scale was used", title) }
        if !((try? transform.validate()) != nil) {
            warn("The place of ‘\(title)’ is not valid. It was put at the center.")
            transform = .identity
        }
        places[index].moves = local.moves
        reportChanges(node, title: title)
        if let content, content.prim !== node.prim { reportChanges(content, title: title) }

        let kind: ObjectKind
        var waits = false, points = [Int]()
        switch content?.type {
        case "Mesh"?:
            // Skeletons may come later in the file, and the shape of a skinned mesh depends on them.
            waits = skin.skeleton != nil && ["skel:blendShapes", "primvars:skel:jointIndices"].contains { content!.property($0) != nil }
            kind = waits ? .empty : try mesh(content!, title: title, binding: contentBinding, points: &points).map(ObjectKind.mesh) ?? .empty
        case let type? where USDShapes.types.contains(type): kind = try mesh(content!, title: title, binding: contentBinding).map(ObjectKind.mesh) ?? .empty
        case "BasisCurves"?: kind = .empty
        case "Camera"?: kind = .camera(camera(content!, title: title))
        case let light?: kind = .light(self.light(content!, light, title: title))
        case nil: kind = .empty
        }
        var object = SceneObject(name: namedMesh == nil ? title : "\(title)_Group", collectionID: snapshot.rootCollectionID,
                                 parentID: parent.flatMap { places[$0].object }, childOrder: snapshot.objectOrder.count,
                                 transform: transform, viewportVisible: !hidden, renderVisible: !hidden, kind: kind)
        if kind.meshData != nil, let content {
            object.physics = physics(of: object.id, at: index, geometry: content, binding: contentBinding,
                                     title: title, bodies: &bodies)
        }
        // The parent chain already records the path, including the instance
        // through which we reached a reference. Only add prims folded here.
        var localName = prefix + node.importName
        if let content, content.prim !== node.prim { localName += "." + content.importName }
        authoredNames[object.id] = localName
        snapshot.objects[object.id] = object
        snapshot.objectOrder.append(object.id)
        snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(object.id)
        if case .camera = kind, snapshot.renderSettings.activeCameraID == nil { snapshot.renderSettings.activeCameraID = object.id }
        places[index].object = object.id
        if content?.type == "BasisCurves" { try addCurves(content!, to: object.id, title: title, binding: contentBinding) }
        if let mesh = kind.meshData, let content {
            if ["faceVertexCounts", "faceVertexIndices"].contains(where: { content.property($0).map(samples.varies) == true }) {
                omit("The faces change over time, which a mesh cannot do here. The first shape was kept", title)
            } else if content.property("points").map(samples.varies) == true { movers.append(Mover(object: object.id, mesh: mesh.meshID, content: content, points: points, strand: nil)) }
        }
        if waits { skinned.append(Skinned(place: index, content: content!, title: title, binding: contentBinding, source: skin)) }
        if content != nil, kind.cameraData != nil || kind.lightData != nil { settings.append(Setting(object: object.id, content: content!)) }
        for child in rest {
            try add(child, parent: index, displayName: child.prim === namedMesh ? title : nil,
                    binding: binding, skin: skin, hidden: hidden, depth: depth + 1, bodies: &bodies)
        }
    }

    struct Placement {
        var matrix = matrix_identity_double4x4
        /// The parts, when the file stores exactly those.
        var exact: Transform?
        var resets = false
        var moves = false
        var authoredScale: SIMD3<Double>?

        /// A pivot or a reset can hide an ordinary TRS. Dividing out its signed
        /// scale first avoids measuring a rotated minimum column just below 1e-6.
        /// Only accept the scale if the remaining linear map is a proper rotation.
        func withAuthoredScale(_ local: simd_double4x4) -> Transform? {
            guard var scale = authoredScale else { return nil }
            // A reset's authored scale is in world space. Keep the same local
            // reflection axis as decompose when a parent animates through unit scale.
            if resets {
                scale = abs(scale)
                if local.upperLeft3x3.determinant < 0 { scale.x = -scale.x }
            }
            var unscaled = local
            for i in 0..<3 { unscaled[i] /= scale[i] }
            guard var parts = try? Transform.decompose(matrix: unscaled, shearTolerance: 1e-6) else { return nil }
            parts.scale = .one
            let rigid = parts.matrix
            for i in 0..<3 where simd_distance(rigid[i], unscaled[i]) > 128 * Double.ulpOfOne { return nil }
            parts.scale = scale
            return parts
        }
    }

    private static let plainOrder = ["xformOp:translate", "xformOp:orient", "xformOp:scale"]

    /// Placement and clip timing must use the same operations. The last reset
    /// discards everything before it, including any motion on those properties.
    func transformOrder(_ node: Node) -> (resets: Bool, entries: ArraySlice<String>) {
        let order = node.property("xformOpOrder").flatMap(current).map { layer.all($0, "\"", "\"", limit: 256) } ?? Self.plainOrder
        if let reset = order.lastIndex(of: "!resetXformStack!") { return (true, order[(reset + 1)...]) }
        return (false, order[...])
    }

    func transformOp(_ entry: String, on node: Node) -> (key: String, inverted: Bool, property: USDPrim.Property)? {
        let inverted = entry.hasPrefix("!invert!"), key = inverted ? String(entry.dropFirst(8)) : entry
        guard key.hasPrefix("xformOp:"), let property = node.property(key) else { return nil }
        return (key, inverted, property)
    }

    /// Where a prim stands below its parent, at a time or without motion.
    func placement(_ node: Node, at time: Double? = nil) -> Placement {
        let order = transformOrder(node)
        var result = Placement(resets: order.resets)
        var parts = Transform.identity, isPlain = true, previous = -1
        var sawScale = false
        for entry in order.entries {
            guard let (key, inverted, property) = transformOp(entry, on: node),
                  let n = samples.numbers(property, at: time, turns: key.hasPrefix("xformOp:orient")) else { continue }
            if !result.moves && samples.needsTransformSampling(property) { result.moves = true }
            guard n.count <= 16, n.allSatisfy(\.isFinite), !n.isEmpty else { continue }
            // Decomposing a rotated column can round its length below the legal
            // minimum. Adjacent orient and rotateXYZ ops still form one TRS rotation.
            let xyz = key == "xformOp:rotateXYZ" && n.count == 3
            let step = xyz ? 1 : (Self.plainOrder.firstIndex(of: key) ?? -1)
            let combined = step == 1 && previous == 1
            isPlain = isPlain && !inverted && (step > previous || combined)
            previous = step
            var m = matrix_identity_double4x4
            switch key.split(separator: ":").dropFirst().first.map(String.init) ?? "" {
            case "translate" where n.count == 3:
                parts.translation = SIMD3(n[0], n[1], n[2]) * unit
                m = Transform(translation: parts.translation).matrix
            case "scale" where n.count == 3:
                // Preserve every legal USD component, including mixed-validity tuples.
                // Keep the existing fallback only for genuinely invalid magnitudes.
                let raw = SIMD3(n[0], n[1], n[2])
                let repaired = FBXImporter.usable(raw)
                parts.scale = raw
                for i in 0..<3 where abs(raw[i]) < Transform.minScaleMagnitude { parts.scale[i] = repaired[i] }
                // Only a single forward scale in the effective op order is a candidate.
                result.authoredScale = !sawScale && !inverted && raw == parts.scale ? raw : nil
                sawScale = true
                m = Transform(scale: parts.scale).matrix
            case "orient" where n.count == 4:
                result.authoredScale = nil
                // Written with the real part first.
                parts.rotation = Quatd(x: n[1], y: n[2], z: n[3], w: n[0]).normalized() ?? .identity
                m = Transform(rotation: parts.rotation).matrix
            case "transform" where n.count == 16:
                result.authoredScale = nil
                sawScale = true
                // USD multiplies from the left, so its rows are columns here.
                m = simd_double4x4(columns: ([n[0], n[1], n[2], n[3]], [n[4], n[5], n[6], n[7]], [n[8], n[9], n[10], n[11]],
                                             [n[12] * unit, n[13] * unit, n[14] * unit, n[15]]))
            case let turn where turn.hasPrefix("rotate"):
                result.authoredScale = nil
                let letters = Array(turn.dropFirst(6)), axes: [Character: SIMD3<Double>] = ["X": [1, 0, 0], "Y": [0, 1, 0], "Z": [0, 0, 1]]
                guard letters.count == n.count else { continue }
                for letter in letters {
                    guard let axis = axes[letter] else { continue }
                    let degrees = n.count == 1 ? n[0] : simd_dot(axis, [n[0], n[1], n[2]])
                    m = Transform(rotation: Quatd(axis: axis, angleRadians: degrees * .pi / 180)).matrix * m
                }
            default: continue
            }
            result.matrix = result.matrix * (inverted ? m.inverse : m)
            if isPlain && (xyz || combined) {
                parts.rotation = Quatd.fromRotationMatrix(result.matrix.upperLeft3x3)
            }
        }
        if !result.matrix.isFinite {
            result.matrix = matrix_identity_double4x4
            result.authoredScale = nil
        } else if isPlain, !result.resets {
            result.exact = parts
        }
        return result
    }

    // MARK: - Cameras and lights

    /// A setting at a time, or without motion.
    func number(_ node: Node, _ key: String, at time: Double?) -> Double? {
        node.property(key).flatMap { samples.numbers($0, at: time)?.first }.flatMap { $0.isFinite ? $0 : nil }
    }

    private func aperture(_ node: Node, at time: Double? = nil) -> Double {
        number(node, "horizontalAperture", at: time).flatMap { $0 > 0 ? $0 : nil } ?? 20.955
    }

    /// The camera's own sensor, and the picture width in millimetres that its lens belongs to.
    private func film(_ node: Node) -> (optics: CameraOptics, width: Double) {
        let width = aperture(node)
        var optics = CameraOptics.standard
        optics.sensorWidthMM = width
        if width != CameraMath.horizontalSensorMM, let height = number(node, "verticalAperture"), height > 0 { optics.sensorHeightMM = height }
        if let fit = word(node, "macpoly:sensorFit").flatMap(SensorFit.init(rawValue:)),
           let range = node.property("macpoly:sensor").flatMap(current), case let sensor = layer.numbers(range, limit: 2), sensor.count == 2 {
            (optics.fit, optics.sensorWidthMM, optics.sensorHeightMM) = (fit, sensor[0], sensor[1])
            optics.squeeze = number(node, "macpoly:squeeze") ?? 1
        }
        // An unusual sensor size keeps its field of view on a 36 mm wide frame.
        return (try? optics.validate()) == nil ? (.standard, CameraMath.horizontalSensorMM) : (optics, width)
    }

    /// The lens on the camera's own sensor. A picture width that changes over time becomes a zoom.
    func focalLength(_ node: Node, at time: Double? = nil) -> Double {
        min(10_000, max(1, (number(node, "focalLength", at: time) ?? 50) * film(node).width / aperture(node, at: time)))
    }

    func intensity(_ node: Node, at time: Double? = nil) -> Double {
        // Older files leave out the prefix.
        func value(_ key: String) -> Double? { number(node, "inputs:" + key, at: time) ?? number(node, key, at: time) }
        let result = (value("intensity") ?? 5) * pow(2, min(64, value("exposure") ?? 0))
        return min(1e12, max(0, result.isFinite ? result : 0))
    }

    /// Select a camera or light and its clip times from the same supported inputs.
    /// Constant inputs can cancel each other, e.g. twice the intensity at one stop less.
    func collectSettingTimes(_ node: Node, for kind: ObjectKind, into keys: inout Set<Double>) -> Bool {
        // For constant samples any numeric time, including zero, gives the held value.
        var selected = false
        func include(_ names: [String], ifChanged changed: @autoclosure () -> Bool) {
            let inputs = names.compactMap { node.property($0).flatMap(samples.scalarMotion) }
            guard !inputs.isEmpty, inputs.contains(where: { $0.varying }) || changed() else { return }
            for input in inputs { keys.formUnion(input.times.lazy.map(\.time)) }
            selected = true
        }
        switch kind {
        case .camera(let camera):
            if case .perspective(let rest) = camera.projection {
                include(["focalLength", "horizontalAperture"], ifChanged: focalLength(node, at: 0) != rest)
            }
            for (side, rest) in [("horizontal", camera.optics.shiftX), ("vertical", camera.optics.shiftY)] {
                let offset = side + "ApertureOffset"
                guard let property = node.property(offset), rest != 0 || samples.scalarMotion(property) != nil else { continue }
                include([offset, "horizontalAperture"], ifChanged: shift(node, side, of: camera, at: 0) != rest)
            }
            if let focus = camera.optics.focus {
                include(["focusDistance"], ifChanged: focusDistance(node, at: 0) != focus.distance)
                include(["fStop"], ifChanged: number(node, "fStop", at: 0) != focus.fStop)
            }
        case .light(let light):
            // Match intensity(_:at:) independently for each modern or legacy input.
            let names = ["intensity", "exposure"].map { number(node, "inputs:" + $0) == nil ? $0 : "inputs:" + $0 }
            include(names, ifChanged: intensity(node, at: 0) != light.intensity)
        default: break
        }
        return selected
    }

    private mutating func camera(_ node: Node, title: String) -> CameraData {
        let aperture = number(node, "horizontalAperture").flatMap { $0 > 0 ? $0 : nil }
        var data = CameraData()
        if word(node, "projection") == "orthographic" {
            data.projection = .orthographic(width: min(1e6, max(1e-4, (aperture ?? 20.955) / 10 * unit)))
        } else {
            data.optics = film(node).optics
            data.projection = .perspective(focalLengthMM: focalLength(node))
        }
        lens(node, title: title, into: &data)
        if let range = node.property("clippingRange").flatMap(current), case let clip = layer.numbers(range, limit: 2), clip.count == 2, clip[0] > 0, clip[1] > clip[0], clip[1].isFinite {
            data.nearClip = max(1e-4, clip[0] * unit)
            data.farClip = max(data.nearClip * 2, clip[1] * unit)
        }
        return data
    }

    /// Lens shift and depth of field. An f-stop of zero means everything is sharp.
    /// Lens shift as a part of the side that the sensor fits.
    func shift(_ node: Node, _ side: String, of camera: CameraData, at time: Double? = nil) -> Double {
        let film = aperture(node, at: time), offset = (number(node, side + "ApertureOffset", at: time) ?? 0) / film
        guard case .perspective = camera.projection, camera.optics.sensorWidthMM != CameraMath.horizontalSensorMM || camera.optics.fit != .horizontal else { return offset }
        return offset * aperture(node) / camera.optics.fittedSideMM
    }

    func focusDistance(_ node: Node, at time: Double? = nil) -> Double? { number(node, "focusDistance", at: time).map { $0 * unit } }

    private mutating func lens(_ node: Node, title: String, into data: inout CameraData) {
        var optics = data.optics
        (optics.shiftX, optics.shiftY) = (shift(node, "horizontal", of: data), shift(node, "vertical", of: data))
        if let fStop = number(node, "fStop"), fStop > 0, let distance = number(node, "focusDistance"), distance > 0 {
            optics.focus = CameraFocus(distance: max(CameraFocus.distanceRange.lowerBound, distance * unit), fStop: fStop)
        }
        if (try? optics.validate()) != nil { data.optics = optics } else { omit("Lens shift and focus beyond the limits were left out", title) }
    }

    private mutating func light(_ node: Node, _ type: String, title: String) -> LightData {
        func value(_ key: String) -> Double? { number(node, "inputs:" + key) ?? number(node, key) }
        let color = vector(node, "inputs:color") ?? vector(node, "color") ?? .one
        let kind: LightKind
        switch type {
        case "DistantLight": kind = .directional
        case "RectLight": kind = .area(width: max(0.05, (value("width") ?? 1) * unit), height: max(0.05, (value("height") ?? 1) * unit))
        case "DiskLight":
            let size = max(0.05, (value("radius") ?? 0.5) * unit * 2)
            kind = .area(width: size, height: size)
            omit("Round lights came in with the nearest shape", title)
        default:
            if type == "CylinderLight" { omit("Round lights came in with the nearest shape", title) }
            if let angle = value("shaping:cone:angle"), angle > 0, angle < 90 {
                let soft = min(1, max(0, value("shaping:cone:softness") ?? 0))
                kind = .spot(innerConeDegrees: angle * (1 - soft), outerConeDegrees: angle)
            } else { kind = .point }
        }
        return LightData(kind: kind, color: simd_clamp(color, .zero, .init(repeating: 1e6)), intensity: intensity(node))
    }

    // MARK: - Meshes

    /// Where each corner of the mesh finds a value.
    private func spread(_ count: Int, _ how: String?, _ corners: [Int], _ counts: [Int], points: Int) -> [Int]? {
        switch how {
        case "constant": return count >= 1 ? Array(repeating: 0, count: corners.count) : nil
        case "uniform": return count == counts.count ? counts.indices.flatMap { Array(repeating: $0, count: counts[$0]) } : nil
        case "faceVarying" where count == corners.count: return Array(corners.indices)
        case "vertex" where count == points, "varying" where count == points: return corners
        default:
            if count == points { return corners }
            return count == corners.count ? Array(corners.indices) : nil
        }
    }

    /// The value index for each corner, through the index list if there is one.
    private func corners(_ node: Node, _ key: String, values: Int, _ corners: [Int], _ counts: [Int], points: Int) -> [Int]? {
        let how = node.property(key)?.metadata["interpolation"].flatMap { layer.enclosed($0, "\"", "\"") }
        guard let range = node.property(key + ":indices").flatMap(current) else { return spread(values, how, corners, counts, points: points) }
        let list = layer.integers(range)
        guard list.allSatisfy({ $0 >= 0 && $0 < values }) else { return nil }
        return spread(list.count, how, corners, counts, points: points)?.map { list[$0] }
    }

    /// `matrix` moves every point first. `points` gets the point of the file behind each vertex.
    mutating func mesh(_ node: Node, title: String, binding: String?, matrix: simd_double4x4 = matrix_identity_double4x4, points: UnsafeMutablePointer<[Int]>? = nil) throws -> MeshObjectData? {
        // Materials on parts of the mesh win over one for all of it.
        var slots = [MaterialID?](), parts = [FaceSet]()
        if let binding, let material = material(binding) { slots = [material] }
        for part in children(node) where part.type == "GeomSubset" {
            guard let path = self.binding(part), let material = material(path), let faces = part.property("indices").flatMap(current) else { continue }
            if slots.isEmpty { slots = [] }
            let slot = slots.firstIndex(of: material) ?? slots.count
            if slot == slots.count { slots.append(material) }
            parts.append(FaceSet(slot: UInt32(slot), faces: faces))
        }
        let isShape = USDShapes.types.contains(node.type)
        guard let source = isShape ? node.prim : node.prims.first(where: { $0.properties["points"] != nil }) else {
            warn("‘\(title)’ has no points. It came in empty.")
            return nil
        }
        // Copies of one prim share their mesh.
        let coordinates = slots.map { $0.flatMap { maps[$0] } ?? TextureMap() }
        let map = coordinates.compactMap(\.name).first
        let transformed = coordinates.contains { $0.matrix != matrix_identity_float3x3 }
        let key = ShapeCacheKey(source: Data(source.path.utf8), parts: parts, map: map.map { Data($0.utf8) },
                                transformedSlots: transformed ? slots : [],
                                matrix: matrix == matrix_identity_double4x4 ? [] : [matrix[0], matrix[1], matrix[2], matrix[3]])
        let shape: Shape?
        if let known = shapes[key] { shape = known } else {
            shape = try isShape ? describe(node, title: title, slotCount: slots.count, matrix: matrix) : read(node, title: title, parts: parts, coordinates: coordinates, map: map, matrix: matrix)
            shapes[key] = .some(shape)
        }
        guard let shape else { return nil }
        points?.pointee = shape.points
        if slots.isEmpty, let tint = shape.tint {
            let material = tints[tint] ?? {
                var made = MaterialResource(name: "\(title) Color")
                made.baseColorFactor = tint
                if tint.w < 1 { made.alphaMode = .blend }
                snapshot.materials[made.id] = made
                tints[tint] = made.id
                return made.id
            }()
            slots = [material]
        }
        drawnMeshes += 1
        var data = MeshObjectData(meshID: shape.mesh, materialSlots: slots)
        // USD smooths every mesh that does not say otherwise. Most programs do not mean that, so only a written wish counts.
        if !isShape, word(node, "subdivisionScheme") == "catmullClark", node.property("normals") == nil, node.property("primvars:normals") == nil {
            let corners = word(node, "interpolateBoundary") ?? "edgeAndCorner"
            let written = number(node, "macpoly:subdivisionLevels").flatMap { Int(exactly: $0) }
            let levels = written.flatMap { (1...MeshBudget.subdivisionLevels).contains($0) ? $0 : nil } ?? 2
            data.modifiers = [ModifierSpec(name: "Subdivision", kind: .subdivide(levels: levels, viewportLevels: 1, preserveBoundaries: true, pinBoundaryCorners: corners == "edgeAndCorner"))]
        }
        return data
    }

    /// A shape that the file describes with a few numbers.
    private mutating func describe(_ node: Node, title: String, slotCount: Int, matrix: simd_double4x4) throws -> Shape? {
        let unit = unit
        guard var geometry = USDShapes.geometry(node.type, name: title, axis: word(node, "axis"), value: { number(node, $0) }) else {
            warn("‘\(title)’ has no size. It came in empty.")
            return nil
        }
        geometry.points = geometry.points.map { $0 * unit }
        if USDShapes.sizes.contains(where: { node.property($0).map(samples.varies) == true }) { omit("Shapes whose size changes over time keep their first size", title) }
        return try finish(geometry, slotCount: slotCount, matrix: matrix, tint: vector(node, "primvars:displayColor").map { SIMD4(simd_clamp($0, .zero, .one), min(1, max(0, number(node, "primvars:displayOpacity") ?? 1))) }, title: title)
    }

    private mutating func finish(_ geometry: FBXGeometry, slotCount: Int, matrix: simd_double4x4, tint: SIMD4<Double>?, title: String) throws -> Shape? {
        do {
            guard let built = try geometry.mesh(matrix: matrix, slotCount: slotCount) else {
                warn("‘\(title)’ has only faces without any area. It came in empty.")
                return nil
            }
            for text in built.notes { warn(text) }
            snapshot.meshes[built.mesh.meshID] = built.mesh
            snapshot.meshNames[built.mesh.meshID] = title
            return Shape(mesh: built.mesh.meshID, points: built.points, tint: tint)
        } catch let error as ExchangeError {
            warn(error.localizedDescription + " It came in empty.")
            return nil
        }
    }

    private mutating func addCurves(_ node: Node, to id: ObjectID, title: String, binding: String?) throws {
        guard let points = node.property("points").flatMap(current), let counts = node.property("curveVertexCounts").flatMap(current) else { return warn("‘\(title)’ has no points. It came in empty.") }
        let wrap = word(node, "wrap"), unit = unit
        let kind: CurveSet.Kind = switch word(node, "type") == "linear" ? "linear" : word(node, "basis") { case "linear": .linear; case "bspline": .bSpline; case "catmullRom": .catmullRom; default: .bezier }
        let widths = node.property("widths").flatMap(current).map { layer.numbers($0, limit: .max).map { $0 * unit } } ?? []
        let set = CurveSet(points: layer.triples(points).map { $0 * unit }, counts: layer.integers(counts), widths: widths, kind: kind, isClosed: wrap == "periodic", isPinned: wrap == "pinned")
        guard set.isValid else { return warn("‘\(title)’ has curves that are damaged. It came in empty.") }
        guard set.counts.count <= CurveSet.maximum else { return omit("Hair and other large groups of curves were left out", title) }
        guard let made = try snapshot.add(set, to: id, title: title, materialSlots: binding.flatMap { material($0) }.map { [$0] } ?? []) else { return omit("Curves of an unusual kind were left out", title) }
        for (index, item) in made.enumerated() where item.object != id {
            authoredNames[item.object] = node.importName + ".curve\(index)"
        }
        if node.property("points").map(samples.varies) == true { for item in made { movers.append(Mover(object: item.object, mesh: item.mesh.meshID, content: node, points: nil, strand: item.strand)) } }
    }

    private mutating func read(_ node: Node, title: String, parts: [FaceSet], coordinates: [TextureMap], map: String?, matrix: simd_double4x4) throws -> Shape? {
        func range(_ key: String) -> Range<Int>? { node.property(key).flatMap(current) }
        guard let pointRange = range("points"), let countRange = range("faceVertexCounts"), let indexRange = range("faceVertexIndices") else {
            warn("‘\(title)’ has no faces. It came in empty.")
            return nil
        }
        let points = layer.triples(pointRange).map { $0 * unit }
        var counts = layer.integers(countRange), corners = layer.integers(indexRange)
        var total = 0
        for count in counts where count >= 0 { total = min(1 << 40, total + count) }
        guard !points.isEmpty, !counts.isEmpty, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }),
              !counts.contains(where: { $0 < 0 }), total == corners.count, corners.allSatisfy({ points.indices.contains($0) }) else {
            warn("‘\(title)’ is damaged: its faces do not match its points. It came in empty.")
            return nil
        }

        // Values per corner, before faces are dropped or turned.
        let normalKey = node.property("primvars:normals") == nil ? "normals" : "primvars:normals"
        var normals: [SIMD3<Double>]?
        if let normalRange = range(normalKey) {
            let values = layer.triples(normalRange)
            if let list = self.corners(node, normalKey, values: values.count, corners, counts, points: points.count) {
                normals = list.map { let n = values[$0]; return n.x.isFinite && n.y.isFinite && n.z.isFinite ? n : .zero }
            } else { omit("Normals do not match the mesh and were left out", title) }
        }
        let flat = Set<Substring>(["texCoord2f[]", "texCoord2d[]", "texCoord2h[]", "float2[]", "double2[]", "half2[]"])
        var names = Set<String>()
        for prim in node.prims { for (key, value) in prim.properties where key.hasPrefix("primvars:") && flat.contains(value.type) { names.insert(String(key.dropFirst(9))) } }
        var slotOf = [UInt32](repeating: 0, count: counts.count)
        for part in parts { for face in layer.integers(part.faces) where slotOf.indices.contains(face) { slotOf[face] = part.slot } }
        // The map that the material asks for goes first.
        let first = map.flatMap { names.contains($0) ? $0 : nil } ?? (names.contains("st") ? "st" : names.min())
        var uvs = [(name: String, values: [SIMD2<Float>])]()
        for name in names.sorted(by: { ($0 != first ? 1 : 0, $0) < ($1 != first ? 1 : 0, $1) }) {
            guard let uvRange = range("primvars:" + name) else { continue }
            let values = layer.pairs(uvRange)
            guard let list = self.corners(node, "primvars:" + name, values: values.count, corners, counts, points: points.count) else { omit("Texture maps do not match the mesh and were left out", title); continue }
            // Bake each face's material transform in USD space before flipping V.
            // MacPoly counts down from the top of a picture, USD up from the bottom.
            var mapped = list.map { values[$0] }
            if name == first, coordinates.contains(where: { $0.matrix != matrix_identity_float3x3 }) {
                var start = 0
                for (face, count) in counts.enumerated() {
                    let transform = coordinates[Int(slotOf[face])].matrix
                    if transform != matrix_identity_float3x3 {
                        for index in start..<(start + count) {
                            let point = transform * SIMD3(mapped[index], 1)
                            if point.x.isFinite, point.y.isFinite { mapped[index] = [point.x, point.y] }
                        }
                    }
                    start += count
                }
            }
            for index in mapped.indices { mapped[index].y = 1 - mapped[index].y }
            uvs.append((name, mapped))
        }
        var tint: SIMD4<Double>?, colors: [SIMD4<Float>]?
        if let colorRange = range("primvars:displayColor") {
            let values = layer.triples(colorRange), key = "primvars:displayOpacity"
            let fades = range(key).map { layer.numbers($0, limit: .max).map { min(1, max(0, $0.isFinite ? $0 : 1)) } } ?? [], fade = fades.first ?? 1
            if values.count == 1 { tint = SIMD4(simd_clamp(values[0], .zero, .one), fade) } else if
                let list = self.corners(node, "primvars:displayColor", values: values.count, corners, counts, points: points.count) {
                let alpha = fades.count > 1 ? self.corners(node, key, values: fades.count, corners, counts, points: points.count) : nil
                colors = list.enumerated().map { place, value in
                    SIMD4(SIMD3<Float>(simd_clamp(values[value], .zero, .one)), Float(alpha.map { fades[$0[place]] } ?? fade))
                }
            }
        }
        if range("holeIndices").map({ !layer.integers($0).isEmpty }) == true { omit("Hidden faces show here", title) }
        if range("creaseIndices").map({ !layer.integers($0).isEmpty }) == true { omit("Creases were left out", title) }
        if word(node, "subdivisionScheme") == "loop" { omit("Loop subdivision was left out, so the plain cage shows", title) }

        let mirrored = word(node, "orientation") == "leftHanded"
        if mirrored || counts.contains(where: { $0 < 3 }) {
            var order = [Int](), kept = [Int](), start = 0
            order.reserveCapacity(corners.count)
            for (face, count) in counts.enumerated() {
                if count >= 3 {
                    kept.append(face)
                    let list = start..<(start + count)
                    if mirrored { order += list.reversed() } else { order += list }
                }
                start += count
            }
            corners = order.map { corners[$0] }
            normals = normals.map { old in order.map { old[$0] } }
            uvs = uvs.map { map in (map.name, order.map { map.values[$0] }) }
            colors = colors.map { old in order.map { old[$0] } }
            slotOf = kept.map { slotOf[$0] }
            counts = kept.map { counts[$0] }
        }
        guard !counts.isEmpty else { warn("‘\(title)’ has no faces. It came in empty."); return nil }

        var geometry = FBXGeometry(name: title)
        geometry.points = points
        geometry.counts = counts.map(UInt32.init)
        geometry.corners = corners.map(UInt32.init)
        geometry.normals = normals
        geometry.maps = uvs
        geometry.colors = colors.map { [(name: "displayColor", values: $0)] } ?? []
        geometry.slots = parts.isEmpty ? nil : slotOf.map(Int.init)
        return try finish(geometry, slotCount: coordinates.count, matrix: matrix, tint: tint, title: title)
    }

    // MARK: - USD Physics

    private func uses(_ schema: String, on node: Node) -> Bool {
        node.prims.contains { prim in
            guard let range = prim.metadata["apiSchemas"] else { return false }
            return layer.all(range, "\"", "\"").contains(schema)
        }
    }

    /// Static USD groups sometimes scale a collider and its sibling markers by
    /// slightly different amounts along each axis. Pass that scale to all children
    /// so the body can rotate freely. Preserve every world transform, or do nothing.
    private mutating func applyRigidParentScales() {
        let parents = Set(snapshot.objects.values.compactMap { $0.physics?.kind == .rigid ? $0.parentID : nil })
        guard !parents.isEmpty else { return }
        let animated = Set(places.compactMap { $0.moves ? $0.object : nil })
        let groups = Dictionary(grouping: snapshot.objectOrder, by: { snapshot.objects[$0]?.parentID })
        for id in snapshot.objectOrder where parents.contains(id) {
            guard let parent = snapshot.objects[id], case .empty = parent.kind, !animated.contains(id),
                  let children = groups[id] else { continue }
            let scale = parent.transform.scale
            guard scale.x != scale.y || scale.y != scale.z else { continue }
            var changes = [ObjectID: Transform]()
            for child in children {
                guard var local = snapshot.objects[child]?.transform, local.rotation == .identity,
                      !animated.contains(child) else { break }
                local.scale *= scale
                local.translation *= scale
                guard (try? local.validate()) != nil else { break }
                changes[child] = local
            }
            guard changes.count == children.count else {
                omit("Apply uneven group scale before simulating", parent.name)
                continue
            }
            snapshot.objects[id]?.transform.scale = .one
            for (child, transform) in changes { snapshot.objects[child]?.transform = transform }
        }
    }

    /// A mesh and its surrounding transform can each carry part of a rigid body.
    /// Ancestors can bind a physical material independently of the preview shader.
    private mutating func physics(of id: ObjectID, at index: Int, geometry: Node, binding: String?,
                                  title: String, bodies: inout [Int: [ObjectID]]) -> ObjectPhysics? {
        func materialPath(_ node: Node) -> String? {
            node.property("material:binding:physics")?.value.flatMap { layer.enclosed($0, "<", ">") }
        }
        let owner = places[index].node
        var nodes = owner.prim === geometry.prim ? [owner] : [owner, geometry]
        var body = nodes.contains { uses("PhysicsRigidBodyAPI", on: $0) } ? index : nil
        let collision = nodes.contains { uses("PhysicsCollisionAPI", on: $0) }
        guard body != nil || collision else { return nil }
        var path = materialPath(geometry) ?? materialPath(owner)
        var ancestor = places[index].parent
        while let place = ancestor {
            let group = places[place].node
            if body == nil, uses("PhysicsRigidBodyAPI", on: group) {
                body = place
                nodes.insert(group, at: 0)
            }
            if path == nil { path = materialPath(group) }
            ancestor = places[place].parent
        }
        func flag(_ name: String, fallback: Bool) -> Bool {
            for node in nodes {
                if let value = node.property(name).flatMap(current) { return ["true", "1"].contains(layer.text(value)) }
            }
            return fallback
        }
        // MacPoly does not have a collision-free rigid body.
        guard flag("physics:collisionEnabled", fallback: true) else {
            if body != nil { omit("Bodies with collisions disabled keep only their geometry", title) }
            return nil
        }
        let active = body != nil && flag("physics:rigidBodyEnabled", fallback: true)
        guard active || collision else { return nil }
        if let body, active { bodies[body, default: []].append(id) }
        let dynamic = active && !flag("physics:kinematicEnabled", fallback: false)
        var result = ObjectPhysics(kind: dynamic ? .rigid : .obstacle)
        if !collision { omit("Rigid bodies without a collider use their mesh to build one", title) }
        let shape = word(geometry, "physics:approximation") ?? word(owner, "physics:approximation")
        switch geometry.type {
        case "Cube": result.shape = .box
        case "Sphere": result.shape = .sphere
        case "Capsule": result.shape = .capsule
        case "Cylinder": result.shape = .cylinder
        default:
            switch shape {
            case "boundingCube": result.shape = .box
            case "boundingSphere": result.shape = .sphere
            case "convexHull": result.shape = .hull
            case "none", nil:
                result.shape = dynamic ? .hull : .mesh
                if dynamic { omit("Moving triangle meshes use a convex hull", title) }
            default:
                result.shape = dynamic ? .hull : .mesh
                omit(dynamic ? "Complex collisions use a convex hull" : "Complex collisions use the mesh", title)
            }
        }

        let material = path.flatMap(locate) ?? binding.flatMap(locate)
        if let mass = nodes.compactMap({ number($0, "physics:mass") }).first
            ?? nodes.compactMap({ number($0, "pxr:usd:physics_mass") }).first {
            let kilograms = layer.root.metadata["kilogramsPerUnit"].flatMap { layer.numbers($0, limit: 1).first } ?? 1
            if kilograms > 0, ObjectPhysics.massRange.contains(mass * kilograms) { result.mass = mass * kilograms }
            else { omit("Missing or unsupported mass uses the default", title) }
        }
        if let material {
            let sliding = number(material, "physics:dynamicFriction") ?? number(material, "pxr:usd:physics_dynamicFriction")
            let resting = number(material, "physics:staticFriction") ?? number(material, "pxr:usd:physics_staticFriction")
            if let friction = sliding ?? resting { result.friction = min(10, max(0, friction)) }
            if let bounce = number(material, "physics:restitution") ?? number(material, "pxr:usd:physics_restitution") {
                result.bounce = min(1, max(0, bounce))
            }
        }
        return result
    }

    // MARK: - Materials

    private func binding(_ node: Node) -> String? {
        for key in ["material:binding", "material:binding:preview", "material:binding:full"] {
            if let range = node.property(key)?.value, let path = layer.enclosed(range, "<", ">") { return path }
        }
        return nil
    }

    private mutating func collectMaterials(_ prim: USDPrim) {
        if prim.type == "Material" {
            // Physics-only materials have no surface and need no gray placeholder.
            if prim.properties["outputs:surface"] != nil || !uses("PhysicsMaterialAPI", on: node([prim])) {
                _ = material(prim.path)
            }
        }
        if prim.type == "Shader", prim.properties.values.contains(where: samples.varies) { omit("Materials that change over time keep their first look", prim.parent?.name ?? prim.name) }
        for child in prim.children { collectMaterials(child) }
    }

    private mutating func material(_ path: String) -> MaterialID? {
        // A binding through a reference can have a different path from
        // its source. Index both spellings exactly, including failed lookups.
        let binding = Data(path.utf8)
        if let known = materials[binding] { return known }
        guard !missing.contains(binding) else { return nil }
        guard let node = locate(path), node.type == "Material" else { missing.insert(binding); return nil }
        let source = Data(node.prim.path.utf8)
        let id = materials[source] ?? make(node)
        materials[binding] = id
        materials[source] = id
        return id
    }

    private enum Input {
        case value(Range<Int>)
        case texture(Node, channel: String)
    }

    /// Follows connections through groups and material settings to a value or a picture.
    private func input(_ node: Node, _ key: String, steps: Int = 0) -> Input? {
        guard steps < 32, let property = node.property(key) else { return nil }
        if let target = property.target.flatMap({ layer.enclosed($0, "<", ">") }), let dot = target.firstIndex(of: "."), let source = locate(String(target[..<dot])) {
            let output = String(target[target.index(after: dot)...])
            if word(source, "info:id") == "UsdUVTexture" { return .texture(source, channel: output.replacingOccurrences(of: "outputs:", with: "")) }
            if let found = input(source, output, steps: steps + 1) { return found }
        }
        return current(property).map { .value($0) }
    }

    private func shader(_ node: Node, depth: Int = 0) -> Node? {
        guard depth < 16 else { return nil }
        // A material can also contain an MDL graph or unused preview shaders.
        if let target = node.property("outputs:surface")?.target.flatMap({ layer.enclosed($0, "<", ">") }),
           let source = locate(String(target.prefix { $0 != "." })), word(source, "info:id") == "UsdPreviewSurface" {
            return source
        }
        for child in children(node) {
            if child.type == "Shader", word(child, "info:id") == "UsdPreviewSurface" { return child }
            if child.type == "NodeGraph", let found = shader(child, depth: depth + 1) { return found }
        }
        return nil
    }

    private mutating func make(_ node: Node) -> MaterialID {
        var made = MaterialResource(name: node.prim.name)
        defer { snapshot.materials[made.id] = made }
        guard let surface = shader(node) else {
            omit("Materials without a standard preview use a plain color", node.prim.name)
            return made.id
        }
        func number(_ key: String) -> Double? {
            guard case .value(let range)? = input(surface, "inputs:" + key) else { return nil }
            return layer.numbers(range, limit: 1).first.flatMap { $0.isFinite ? $0 : nil }
        }
        func color(_ key: String) -> SIMD3<Double>? {
            guard case .value(let range)? = input(surface, "inputs:" + key), case let n = layer.numbers(range, limit: 3), n.count == 3, n.allSatisfy(\.isFinite) else { return nil }
            return [n[0], n[1], n[2]]
        }
        func picture(_ key: String) -> (node: Node, channel: String, scale: SIMD4<Double>)? {
            guard case .texture(let node, let channel)? = input(surface, "inputs:" + key) else { return nil }
            let n = node.property("inputs:scale").flatMap(current).map { layer.numbers($0, limit: 4) } ?? []
            return (node, channel, n.count == 4 && n.allSatisfy(\.isFinite) ? [n[0], n[1], n[2], n[3]] : .one)
        }

        if let value = color("diffuseColor") { made.baseColorFactor = SIMD4(value, 1) }
        let base = picture("diffuseColor")
        if let base, let binding = texture(base.node, material: made.id, isBase: true) {
            made.baseColorTexture = binding
            made.baseColorFactor = SIMD4(base.scale.x, base.scale.y, base.scale.z, 1)
        }
        made.baseColorFactor.w = min(1, max(0, number("opacity") ?? 1))
        let cutoff = number("opacityThreshold") ?? 0
        if let fade = picture("opacity") {
            if let base, base.node.prim === fade.node.prim, fade.channel == "a" {
                made.baseColorFactor.w = min(1, max(0, fade.scale.w))
                made.alphaMode = .blend
            } else { omit("Separate opacity images were left out", node.prim.name) }
        } else if made.baseColorFactor.w < 1 { made.alphaMode = .blend }
        if cutoff > 0 { made.alphaMode = .mask(cutoff: min(1, cutoff)) }

        if let value = number("metallic") { made.metallicFactor = min(1, max(0, value)) }
        if let value = number("roughness") { made.roughnessFactor = min(1, max(0, value)) }
        let metal = picture("metallic"), rough = picture("roughness")
        if metal != nil || rough != nil {
            // One picture holds both here: roughness in green and metal in blue.
            let shared = metal == nil || rough == nil || metal!.node.prim === rough!.node.prim
            let channels = SurfaceChannels(roughness: rough?.channel, metallic: metal?.channel)
            let direct = (rough?.channel == "g" || (rough == nil && made.roughnessFactor == 0))
                && (metal?.channel == "b" || (metal == nil && made.metallicFactor == 0))
            if shared, let binding = texture((metal ?? rough)!.node, material: made.id, pack: direct ? nil : channels) {
                made.metallicRoughnessTexture = binding
                if let metal { made.metallicFactor = channels.factor(metal.scale, metal.channel) }
                if let rough { made.roughnessFactor = channels.factor(rough.scale, rough.channel) }
            } else { omit("Separate roughness and metal images were left out", node.prim.name) }
        }
        if let normal = picture("normal"), let binding = texture(normal.node, material: made.id) {
            // Green points up in USD, unless a negative scale turns it around.
            made.normalTexture = normal.scale.y < 0 ? binding : relief.turned(binding, in: &snapshot.images)
            let strength = abs(normal.scale.x / normal.scale.z)
            if strength.isFinite { made.normalScale = min(100, strength) }
        }
        if let shade = picture("occlusion") {
            if shade.channel == "r", let binding = texture(shade.node, material: made.id) { made.occlusionTexture = binding } else { omit("Occlusion images were left out", node.prim.name) }
        }
        if let value = color("emissiveColor") { made.emissiveFactor = simd_clamp(value, .zero, .init(repeating: 1e6)) }
        if let glow = picture("emissiveColor"), let binding = texture(glow.node, material: made.id) {
            made.emissiveTexture = binding
            made.emissiveFactor = [glow.scale.x, glow.scale.y, glow.scale.z]
        }
        if let value = number("clearcoat") { made.clearcoatFactor = min(1, max(0, value)) }
        if let value = number("clearcoatRoughness") { made.clearcoatRoughness = min(1, max(0, value)) }
        if let value = number("ior"), value >= 1 { made.ior = min(4, value) }
        if number("useSpecularWorkflow") == 1 { omit("Specular colors were left out", node.prim.name) }
        if surface.property("inputs:displacement") != nil, picture("displacement") != nil { omit("Displacement images were left out", node.prim.name) }
        return made.id
    }

    private mutating func texture(_ node: Node, material: MaterialID, isBase: Bool = false, pack: SurfaceChannels? = nil) -> TextureBinding? {
        guard let token = node.property("inputs:file").flatMap(current).flatMap({ layer.enclosed($0, "@", "@") }), !token.isEmpty else { return nil }
        guard let image = image(TextureKey(token: token, pack: pack)) else { return nil }
        func wrap(_ key: String) -> SamplerWrap {
            switch word(node, key) {
            case "clamp", "black": .clampToEdge
            case "mirror": .mirroredRepeat
            default: .repeat
            }
        }
        // The coordinates may pass through a transform before they reach the picture.
        var reader = node, steps = 0, map = TextureMap()
        while steps < 8, let target = reader.property(steps == 0 ? "inputs:st" : "inputs:in")?.target.flatMap({ layer.enclosed($0, "<", ">") }),
              let next = locate(String(target.prefix { $0 != "." })) {
            reader = next
            steps += 1
            if word(reader, "info:id") == "UsdTransform2d" {
                guard let transform = textureTransform(reader), steps < 8 else {
                    omit("Unsupported texture transform", node.prim.name)
                    map.matrix = matrix_identity_float3x3
                    break
                }
                map.matrix = map.matrix * transform
            }
        }
        map.name = word(reader, "inputs:varname")
        if let prior = maps[material], prior != map {
            omit("Images with different texture coordinates use the first map", node.prim.name)
        }
        if isBase || maps[material] == nil { maps[material] = map }
        return TextureBinding(imageID: image, wrapS: wrap("inputs:wrapS"), wrapT: wrap("inputs:wrapT"))
    }

    /// UsdTransform2d applies scale, then a rotation in degrees, then translation.
    private func textureTransform(_ node: Node) -> simd_float3x3? {
        func values(_ name: String, _ fallback: [Float]) -> [Float]? {
            let key = "inputs:" + name
            guard node.property(key) != nil else { return fallback }
            guard case .value(let range)? = input(node, key) else { return nil }
            let numbers = layer.numbers(range, limit: fallback.count + 1).map(Float.init)
            return numbers.count == fallback.count && numbers.allSatisfy(\.isFinite) ? numbers : nil
        }
        guard let scale = values("scale", [1, 1]), let angle = values("rotation", [0])?.first,
              let shift = values("translation", [0, 0]) else { return nil }
        let radians = angle * (.pi / 180), c = cos(radians), s = sin(radians)
        return simd_float3x3(columns: ([scale[0] * c, scale[0] * s, 0],
                                       [-scale[1] * s, scale[1] * c, 0], [shift[0], shift[1], 1]))
    }

    private struct TextureKey: Hashable {
        let token: String
        let pack: SurfaceChannels?
    }

    /// A preview shader may read any channel, or use a constant alongside a
    /// texture. A white channel keeps the constant factor unchanged in MacPoly.
    private struct SurfaceChannels: Hashable {
        let roughness, metallic: String?
        static let offsets = ["r": 0, "g": 1, "b": 2, "a": 3]

        func factor(_ scale: SIMD4<Double>, _ channel: String) -> Double {
            min(1, max(0, scale[Self.offsets[channel] ?? 0]))
        }

        func packed(_ data: Data) -> Data? {
            let g = roughness.flatMap { Self.offsets[$0] }, b = metallic.flatMap { Self.offsets[$0] }
            guard g != nil || roughness == nil, b != nil || metallic == nil,
                  let raw = ColorService.decodeRGBA8(data: data, isSRGB: false) else { return nil }
            var pixels = raw.bytes
            pixels.withUnsafeMutableBufferPointer { p in
                for i in stride(from: 0, to: p.count, by: 4) {
                    let rough = g.map { p[i + $0] } ?? 255, metal = b.map { p[i + $0] } ?? 255
                    p[i + 1] = rough
                    p[i + 2] = metal
                    p[i + 3] = 255
                }
            }
            return try? MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: raw.width, height: raw.height, isSRGB: false).get()
        }
    }

    private mutating func image(_ key: TextureKey) -> ImageID? {
        if let known = textures[key] { return known }
        // After composition the paths are absolute.
        guard let source = images[usesCopies ? (key.token as NSString).lastPathComponent : key.token] else { return nil }
        guard let header = try? ExchangeImageValidator.validateImageHeader(data: source.data) else {
            warn("The image ‘\(source.name)’ is not a PNG or JPEG file up to 8,192 pixels wide. It was left out.")
            textures[key] = .some(nil)
            return nil
        }
        let data: Data
        if let channels = key.pack {
            guard let packed = channels.packed(source.data) else {
                textures[key] = .some(nil)
                return nil
            }
            data = packed
        } else { data = source.data }
        let resource = ImageResource(name: source.name.isEmpty ? "Texture" : source.name, format: key.pack == nil ? header.format : .png,
                                     width: header.width, height: header.height, encodedBytes: data)
        snapshot.images[resource.id] = resource
        textures[key] = resource.id
        return resource.id
    }

    // MARK: - Report

    private mutating func report() {
        relief.finish(snapshot.materials.values, in: &snapshot.images)
        for name in relief.unreadable { warn(ReliefTurner.unreadable(name)) }
        for (what, names) in omitted.sorted(by: { $0.key < $1.key }) { warn("\(what): \(FBXImporter.list(Set(names))).") }
    }
}
