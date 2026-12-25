import Foundation
import PolyCore
import simd

/// A format-shaped scene in metres. It knows nothing about documents or evaluation,
/// and `encoded()` only spells it as binary FBX 7.4 records.
struct FBXScene {
    enum Kind {
        case null
        /// Percent of the screen height at which each following level takes over.
        case detailGroup(thresholds: [Double])
        case joint(length: Double)
        case mesh(geometry: Int)
        case camera(Camera)
    }

    /// A lens on film in millimetres. FBX cameras look along +X, so their node has to be turned.
    struct Camera {
        /// Width in metres of a view without perspective.
        var orthographicWidth: Double?
        var focalLength = 50.0
        var film = SIMD2<Double>(36, 24)
        var squeeze = 1.0
        var fitsHeight = false
        /// Millimetres to the right and up.
        var offset = SIMD2<Double>.zero
        var focus: (isOn: Bool, distance: Double, fStop: Double)?
        var near = 0.1, far = 1000.0
        /// Pixels of the finished picture.
        var picture = SIMD2<Double>(1920, 1080)

        /// Turns the view from -Z here to +X there.
        static let turn = Quatd(axis: [0, 1, 0], angleRadians: .pi / 2)
    }

    enum LensChannel: String { case focalLength = "FocalLength", offsetX = "FilmOffsetX", offsetY = "FilmOffsetY", focusDistance = "FocusDistance", fStop = "MacPolyFStop" }

    struct Node {
        var name: String
        var parent: Int?
        var kind: Kind
        var transform: Transform
        /// Name of the skeleton that starts at this joint. Readers show the joint's own name.
        var rig: String?
        /// Ordered as the geometry's material slots.
        var materials: [Int] = []
    }

    struct Shape {
        var name: String
        var weight: Double
        var points: [Int]
        var deltas: [SIMD3<Double>]
    }

    struct Cluster {
        var node: Int
        var points: [Int]
        var weights: [Double]
        /// Joint to world when the mesh was bound.
        var bind: simd_double4x4
    }

    struct Geometry {
        var name: String
        var points: [SIMD3<Double>]
        /// Three control point indices per triangle.
        var triangles: [Int]
        /// Index of each triangle corner in the per-corner attributes.
        var corners: [Int]
        var normals: [SIMD3<Double>]
        var maps: [(name: String, values: [SIMD2<Double>])] = []
        var colors: [(name: String, values: [SIMD4<Double>])] = []
        var slots: [Int] = []
        var shapes: [Shape] = []
        var clusters: [Cluster] = []
        /// Mesh to world when the skin was bound.
        var bind = matrix_identity_double4x4
    }

    struct Image {
        /// For a linked picture, its path as seen from the file.
        var filename: String
        /// Nil for a picture that stays a file of its own.
        var data: Data?
    }

    struct Texture {
        /// FBX material property that receives the image.
        var property: String
        var image: Int
        var map: String
        var repeats: (u: Bool, v: Bool)
    }

    struct Material {
        var name: String
        var color: SIMD3<Double>
        var opacity: Double
        var emission: SIMD3<Double>
        var metallic: Double
        var roughness: Double
        var textures: [Texture] = []
        /// Green in the relief picture points up. Only our own import reads the note.
        var reliefPointsUp = false
    }

    enum Channel { case translation, rotation, scale }

    struct Clip {
        var name: String
        /// Seconds from the clip's start.
        var times: [Double]
        var transforms: [(node: Int, channel: Channel, values: [SIMD3<Double>])] = []
        /// Weights from 0 to 1.
        var weights: [(geometry: Int, shape: Int, values: [Double])] = []
        /// Millimetres and metres, as in `Camera`.
        var lenses: [(node: Int, channel: LensChannel, values: [Double])] = []
    }

    var nodes = [Node]()
    var geometries = [Geometry]()
    var materials = [Material]()
    var images = [Image]()
    var clips = [Clip]()
    var framesPerSecond = 24.0

    /// FBX stores centimetres here so that engines need no import scale.
    static let unit = 100.0
    private static let ticks = 46_186_158_000.0

    /// Degrees for FBX's default order, where X turns first and Z last.
    static func euler(_ q: Quatd, near previous: SIMD3<Double>? = nil) -> SIMD3<Double> {
        let m = Transform(rotation: q).matrix
        let sine = max(-1, min(1, -m.columns.0.z))
        var angles: SIMD3<Double>
        if abs(sine) < 1 - 1e-12 {
            angles = [atan2(m.columns.1.z, m.columns.2.z), asin(sine), atan2(m.columns.0.y, m.columns.0.x)]
        } else {
            angles = [atan2(-m.columns.2.y, m.columns.1.y), asin(sine), 0]
        }
        angles *= 180 / .pi
        guard let previous else { return angles }
        // The same rotation has two spellings and any number of whole turns. Take the closest.
        func unwrapped(_ a: SIMD3<Double>) -> SIMD3<Double> { a + 360 * ((previous - a) / 360).rounded(.toNearestOrEven) }
        let first = unwrapped(angles), second = unwrapped([angles.x + 180, 180 - angles.y, angles.z + 180])
        return simd_distance_squared(first, previous) <= simd_distance_squared(second, previous) ? first : second
    }

    private static func matrix(_ m: simd_double4x4) -> FBXValue {
        var m = m
        m.columns.3 = SIMD4(SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z) * unit, 1)
        return .reals([m.columns.0, m.columns.1, m.columns.2, m.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] })
    }

    private static func title(_ name: String, _ type: String) -> FBXValue { .text(name + "\0\u{1}" + type) }

    private static func property(_ name: String, _ type: String, _ label: String, _ flags: String, _ values: [FBXValue]) -> FBXNode {
        .init("P", [.text(name), .text(type), .text(label), .text(flags)] + values)
    }

    private static func vector(_ v: SIMD3<Double>) -> [FBXValue] { [.real(v.x), .real(v.y), .real(v.z)] }

    func encoded() throws -> Data {
        var objects = [FBXNode](), links = [FBXNode](), last: Int64 = 1000
        func identifier() -> Int64 {
            last += 1
            return last
        }
        func link(_ child: Int64, _ parent: Int64, _ property: String? = nil) {
            links.append(.init("C", [.text(property == nil ? "OO" : "OP"), .id(child), .id(parent)] + (property.map { [.text($0)] } ?? [])))
        }
        typealias P = Self
        let nodeIDs = nodes.map { _ in identifier() }, geometryIDs = geometries.map { _ in identifier() }
        let materialIDs = materials.map { _ in identifier() }, imageIDs = images.map { _ in identifier() }
        var channelIDs = [[Int64]]()

        for (index, geometry) in geometries.enumerated() {
            objects.append(record(geometry, id: geometryIDs[index]))
            var channels = [Int64]()
            if !geometry.shapes.isEmpty {
                let blend = identifier()
                objects.append(.init("Deformer", [.id(blend), P.title(geometry.name, "Deformer"), .text("BlendShape")], [.init("Version", [.int(100)])]))
                link(blend, geometryIDs[index])
                for shape in geometry.shapes {
                    let channel = identifier(), target = identifier()
                    channels.append(channel)
                    objects.append(.init("Geometry", [.id(target), P.title(shape.name, "Geometry"), .text("Shape")], [
                        .init("Version", [.int(100)]), .init("Indexes", [.ints(shape.points)]),
                        .init("Vertices", [.reals(shape.deltas.flatMap { [$0.x * P.unit, $0.y * P.unit, $0.z * P.unit] })]),
                        // Zero offsets keep the base normals. Engines can recompute them.
                        .init("Normals", [.reals([Double](repeating: 0, count: shape.points.count * 3))])]))
                    objects.append(.init("Deformer", [.id(channel), P.title(shape.name, "SubDeformer"), .text("BlendShapeChannel")], [
                        .init("Version", [.int(100)]), .init("DeformPercent", [.real(shape.weight * 100)]),
                        .init("Properties70", [], [P.property("DeformPercent", "Number", "", "A", [.real(shape.weight * 100)])]),
                        .init("FullWeights", [.reals([100])])]))
                    link(target, channel)
                    link(channel, blend)
                }
            }
            channelIDs.append(channels)
            if !geometry.clusters.isEmpty {
                let skin = identifier()
                objects.append(.init("Deformer", [.id(skin), P.title(geometry.name, "Deformer"), .text("Skin")], [
                    .init("Version", [.int(101)]), .init("Link_DeformAcuracy", [.real(50)]), .init("SkinningType", [.text("Linear")])]))
                link(skin, geometryIDs[index])
                for cluster in geometry.clusters {
                    let id = identifier()
                    objects.append(.init("Deformer", [.id(id), P.title(nodes[cluster.node].name, "SubDeformer"), .text("Cluster")], [
                        .init("Version", [.int(100)]), .init("UserData", [.text(""), .text("")]),
                        .init("Indexes", [.ints(cluster.points)]), .init("Weights", [.reals(cluster.weights)]),
                        .init("Transform", [P.matrix(cluster.bind.inverse * geometry.bind)]), .init("TransformLink", [P.matrix(cluster.bind)])]))
                    link(id, skin)
                    link(nodeIDs[cluster.node], id)
                }
            }
        }

        var cameraIDs = [Int: Int64]()
        for (index, node) in nodes.enumerated() {
            let id = nodeIDs[index], type: String
            switch node.kind {
            case .null:
                type = "Null"
                attribute(id, type, [.init("TypeFlags", [.text("Null")])])
            case .detailGroup(let thresholds):
                type = "LodGroup"
                attribute(id, type, [.init("TypeFlags", [.text("LodGroup")]), .init("Properties70", [], [
                    P.property("ThresholdsUsedAsPercentage", "bool", "", "", [.int(1)]),
                    P.property("MinMaxDistance", "bool", "", "", [.int(0)]),
                    P.property("Thresholds", "Compound", "", "", [])
                ] + thresholds.enumerated().map { P.property("Thresholds|Level\($0)", "Number", "", "", [.real($1)]) })])
            case .joint(let length):
                type = "LimbNode"
                attribute(id, type, [.init("TypeFlags", [.text("Skeleton")]),
                                     .init("Properties70", [], [P.property("Size", "double", "Number", "", [.real(length * P.unit)])])], name: node.rig ?? "")
            case .mesh(let geometry):
                type = "Mesh"
                link(geometryIDs[geometry], id)
            case .camera(let camera):
                type = "Camera"
                cameraIDs[index] = last + 1
                attribute(id, type, record(camera, world: world(index)), name: node.name)
            }
            let t = node.transform
            objects.append(.init("Model", [.id(id), P.title(node.name, "Model"), .text(type)], [
                .init("Version", [.int(232)]),
                .init("Properties70", [], [
                    P.property("InheritType", "enum", "", "", [.int(1)]), P.property("DefaultAttributeIndex", "int", "Integer", "", [.int(0)]),
                    P.property("Lcl Translation", "Lcl Translation", "", "A", P.vector(t.translation * P.unit)),
                    P.property("Lcl Rotation", "Lcl Rotation", "", "A", P.vector(P.euler(t.rotation))),
                    P.property("Lcl Scaling", "Lcl Scaling", "", "A", P.vector(t.scale))]),
                .init("Culling", [.text("CullingOff")])]))
            link(id, node.parent.map { nodeIDs[$0] } ?? 0)
            for material in node.materials { link(materialIDs[material], id) }
        }
        func attribute(_ model: Int64, _ type: String, _ children: [FBXNode], name: String = "") {
            let id = identifier()
            objects.append(.init("NodeAttribute", [.id(id), P.title(name, "NodeAttribute"), .text(type)], children))
            link(id, model)
        }

        appendBindPose(identifier(), nodeIDs, to: &objects)

        for (index, material) in materials.enumerated() {
            objects.append(record(material, id: materialIDs[index]))
            for texture in material.textures {
                let id = identifier(), file = images[texture.image].filename, title = (file as NSString).lastPathComponent
                objects.append(.init("Texture", [.id(id), P.title(title, "Texture"), .text("")], [
                    .init("Type", [.text("TextureVideoClip")]), .init("Version", [.int(202)]), .init("TextureName", [P.title(title, "Texture")]),
                    .init("Properties70", [], [
                        P.property("UVSet", "KString", "", "", [.text(texture.map)]), P.property("UseMaterial", "bool", "", "", [.int(1)]),
                        P.property("WrapModeU", "enum", "", "", [.int(texture.repeats.u ? 0 : 1)]),
                        P.property("WrapModeV", "enum", "", "", [.int(texture.repeats.v ? 0 : 1)])]),
                    .init("Media", [P.title(title, "Video")]), .init("FileName", [.text(file)]), .init("RelativeFilename", [.text(file)]),
                    .init("Texture_Alpha_Source", [.text("None")])]))
                link(id, materialIDs[index], texture.property)
                link(imageIDs[texture.image], id)
            }
        }
        for (index, image) in images.enumerated() {
            objects.append(.init("Video", [.id(imageIDs[index]), P.title((image.filename as NSString).lastPathComponent, "Video"), .text("Clip")], [
                .init("Type", [.text("Clip")]), .init("Properties70", [], [P.property("Path", "KString", "XRefUrl", "", [.text(image.filename)])]),
                .init("UseMipMap", [.int(0)]), .init("Filename", [.text(image.filename)]), .init("RelativeFilename", [.text(image.filename)])]
                + (image.data.map { [.init("Content", [.raw($0)])] } ?? [])))
        }

        var takes = [FBXNode("Current", [.text(clips.first?.name ?? "")])]
        for clip in clips {
            let stop = Int64(((clip.times.last ?? 0) * P.ticks).rounded())
            let stack = identifier(), layer = identifier(), times = clip.times.map { Int64(($0 * P.ticks).rounded()) }
            objects.append(.init("AnimationStack", [.id(stack), P.title(clip.name, "AnimStack"), .text("")], [
                .init("Properties70", [], ["LocalStart", "ReferenceStart"].map { P.property($0, "KTime", "Time", "", [.id(0)]) }
                    + ["LocalStop", "ReferenceStop"].map { P.property($0, "KTime", "Time", "", [.id(stop)]) })]))
            objects.append(.init("AnimationLayer", [.id(layer), P.title(clip.name, "AnimLayer"), .text("")]))
            link(layer, stack)
            takes.append(.init("Take", [.text(clip.name)], [.init("FileName", [.text(clip.name + ".tak")]),
                                                           .init("LocalTime", [.id(0), .id(stop)]), .init("ReferenceTime", [.id(0), .id(stop)])]))
            func animate(_ target: Int64, _ property: String, _ label: String, _ components: [(String, [Double])]) {
                let node = identifier()
                objects.append(.init("AnimationCurveNode", [.id(node), P.title(label, "AnimCurveNode"), .text("")], [
                    .init("Properties70", [], components.map { P.property("d|" + $0.0, "Number", "", "A", [.real($0.1.first ?? 0)]) })]))
                link(node, layer)
                link(node, target, property)
                for (component, values) in components {
                    let curve = identifier()
                    objects.append(.init("AnimationCurve", [.id(curve), P.title("", "AnimCurve"), .text("")], [
                        .init("Default", [.real(values.first ?? 0)]), .init("KeyVer", [.int(4009)]), .init("KeyTime", [.longs(times)]),
                        .init("KeyValueFloat", [.floats(values)]),
                        // One linear attribute shared by every key.
                        .init("KeyAttrFlags", [.ints([4])]), .init("KeyAttrDataFloat", [.floats([0, 0, 0, 0])]),
                        .init("KeyAttrRefCount", [.ints([values.count])])]))
                    link(curve, node, "d|" + component)
                }
            }
            for track in clip.transforms {
                let property: String, label: String, factor: Double
                switch track.channel {
                case .translation: (property, label, factor) = ("Lcl Translation", "T", P.unit)
                case .rotation: (property, label, factor) = ("Lcl Rotation", "R", 1)
                case .scale: (property, label, factor) = ("Lcl Scaling", "S", 1)
                }
                animate(nodeIDs[track.node], property, label, [("X", track.values.map { $0.x * factor }), ("Y", track.values.map { $0.y * factor }),
                                                              ("Z", track.values.map { $0.z * factor })])
            }
            for track in clip.lenses {
                guard let id = cameraIDs[track.node] else { continue }
                let factor = switch track.channel {
                case .focalLength, .fStop: 1.0
                case .offsetX, .offsetY: 1 / P.inch
                case .focusDistance: P.unit
                }
                animate(id, track.channel.rawValue, track.channel.rawValue, [(track.channel.rawValue, track.values.map { $0 * factor })])
            }
            for track in clip.weights {
                animate(channelIDs[track.geometry][track.shape], "DeformPercent", "DeformPercent", [("DeformPercent", track.values.map { $0 * 100 })])
            }
        }
        return try document(objects, links, takes)
    }

    private static let inch = 25.4

    private func record(_ camera: Camera, world: simd_double4x4) -> [FBXNode] {
        typealias P = Self
        func number(_ name: String, _ v: Double) -> FBXNode { P.property(name, "Number", "", "A", [.real(v)]) }
        func size(_ name: String, _ v: Double) -> FBXNode { P.property(name, "double", "Number", "", [.real(v)]) }
        func choice(_ name: String, _ v: Int32) -> FBXNode { P.property(name, "enum", "", "", [.int(v)]) }
        func degrees(_ side: Double) -> Double { 2 * atan(side / 2 / camera.focalLength) * 180 / .pi }
        let place = world.transformPoint(.zero) * P.unit
        let ahead = world.transformPoint([1, 0, 0]) * P.unit - place, up = world.transformPoint([0, 1, 0]) * P.unit - place
        let focus = camera.focus.map { $0.distance * P.unit }, target = place + simd_normalize(ahead) * (focus ?? 100)
        let across = degrees(camera.film.x * camera.squeeze), tall = degrees(camera.film.y)
        var list = [
            P.property("Position", "Vector", "", "A", P.vector(place)), P.property("UpVector", "Vector", "", "A", P.vector(simd_normalize(up))),
            P.property("InterestPosition", "Vector", "", "A", P.vector(target)),
            // The picture has a fixed size in pixels.
            choice("AspectRatioMode", 2), size("AspectWidth", camera.picture.x), size("AspectHeight", camera.picture.y),
            number("FilmOffsetX", camera.offset.x / P.inch), number("FilmOffsetY", camera.offset.y / P.inch),
            size("FilmWidth", camera.film.x / P.inch), size("FilmHeight", camera.film.y / P.inch), size("FilmAspectRatio", camera.film.x / camera.film.y),
            size("FilmSqueezeRatio", camera.squeeze),
            // The focal length leads, and the angles follow.
            choice("ApertureMode", 3), choice("GateFit", camera.fitsHeight ? 1 : 2),
            P.property("FieldOfView", "FieldOfView", "", "A", [.real(across)]), P.property("FieldOfViewX", "FieldOfViewX", "", "A", [.real(across)]),
            P.property("FieldOfViewY", "FieldOfViewY", "", "A", [.real(tall)]), number("FocalLength", camera.focalLength),
            size("NearPlane", camera.near * P.unit), size("FarPlane", camera.far * P.unit),
            choice("CameraProjectionType", camera.orthographicWidth == nil ? 0 : 1),
            // Autodesk's programs count in steps of thirty units.
            size("OrthoZoom", (camera.orthographicWidth ?? 0.3) * P.unit / 30),
            P.property("UseDepthOfField", "bool", "", "", [.int(camera.focus?.isOn == true ? 1 : 0)]), choice("FocusSource", 1),
            size("FocusDistance", focus ?? 200)]
        if let focus = camera.focus { list.append(P.property(LensChannel.fStop.rawValue, "Number", "", "AU", [.real(focus.fStop)])) }
        return [.init("TypeFlags", [.text("Camera")]), .init("GeometryVersion", [.int(124)]), .init("Properties70", [], list),
                .init("Position", P.vector(place)), .init("Up", P.vector(simd_normalize(up))), .init("LookAt", P.vector(target)),
                .init("ShowInfoOnMoving", [.int(1)]), .init("ShowAudio", [.int(0)]), .init("AudioColor", P.vector([0, 1, 0])),
                .init("CameraOrthoZoom", [.real(1)])]
    }

    private func record(_ geometry: Geometry, id: Int64) -> FBXNode {
        func layer(_ type: String, _ index: Int, _ version: Int32, _ name: String, _ mapping: String, _ reference: String, _ values: [FBXNode]) -> FBXNode {
            .init(type, [.int(Int32(index))], [.init("Version", [.int(version)]), .init("Name", [.text(name)]),
                                               .init("MappingInformationType", [.text(mapping)]), .init("ReferenceInformationType", [.text(reference)])] + values)
        }
        let edges = smoothing(geometry)
        var children: [FBXNode] = [
            .init("GeometryVersion", [.int(124)]),
            .init("Vertices", [.reals(geometry.points.flatMap { [$0.x * Self.unit, $0.y * Self.unit, $0.z * Self.unit] })]),
            // A complemented index closes its polygon.
            .init("PolygonVertexIndex", [.ints(geometry.triangles.enumerated().map { $0 % 3 == 2 ? ~$1 : $1 })]),
            .init("Edges", [.ints(edges.map(\.corner))]),
            layer("LayerElementNormal", 0, 101, "", "ByPolygonVertex", "Direct", [
                .init("Normals", [.reals(geometry.corners.flatMap { let n = geometry.normals[$0]; return [n.x, n.y, n.z] })])]),
            layer("LayerElementSmoothing", 0, 102, "", "ByEdge", "Direct", [.init("Smoothing", [.ints(edges.map { $0.smooth ? 1 : 0 })])])
        ]
        for (index, map) in geometry.maps.enumerated() {
            // FBX measures V from the bottom of the image.
            children.append(layer("LayerElementUV", index, 101, map.name, "ByPolygonVertex", "IndexToDirect", [
                .init("UV", [.reals(map.values.flatMap { [$0.x, 1 - $0.y] })]), .init("UVIndex", [.ints(geometry.corners)])]))
        }
        for (index, color) in geometry.colors.enumerated() {
            children.append(layer("LayerElementColor", index, 101, color.name, "ByPolygonVertex", "IndexToDirect", [
                .init("Colors", [.reals(color.values.flatMap { [$0.x, $0.y, $0.z, $0.w] })]), .init("ColorIndex", [.ints(geometry.corners)])]))
        }
        if !geometry.slots.isEmpty {
            children.append(layer("LayerElementMaterial", 0, 101, "", "ByPolygon", "IndexToDirect", [.init("Materials", [.ints(geometry.slots)])]))
        }
        func element(_ type: String, _ index: Int) -> FBXNode {
            .init("LayerElement", [], [.init("Type", [.text(type)]), .init("TypedIndex", [.int(Int32(index))])])
        }
        for index in 0..<max(1, geometry.maps.count, geometry.colors.count) {
            var elements = index == 0 ? [element("LayerElementNormal", 0), element("LayerElementSmoothing", 0)] : []
            if index == 0, !geometry.slots.isEmpty { elements.append(element("LayerElementMaterial", 0)) }
            if index < geometry.maps.count { elements.append(element("LayerElementUV", index)) }
            if index < geometry.colors.count { elements.append(element("LayerElementColor", index)) }
            children.append(.init("Layer", [.int(Int32(index))], [.init("Version", [.int(100)])] + elements))
        }
        return .init("Geometry", [.id(id), Self.title(geometry.name, "Geometry"), .text("Mesh")], children)
    }

    /// An edge is hard when the normals on its two sides disagree. Importers that
    /// recompute normals, as Unreal does by default, depend on this.
    private func smoothing(_ geometry: Geometry) -> [(corner: Int, smooth: Bool)] {
        struct Pair: Hashable { let a: Int, b: Int }
        var result = [(corner: Int, smooth: Bool)](), seen = [Pair: (index: Int, a: Int, b: Int)]()
        for corner in geometry.triangles.indices {
            let next = corner % 3 == 2 ? corner - 2 : corner + 1
            let from = geometry.triangles[corner], to = geometry.triangles[next]
            // Attribute corners at the edge's lower and higher control point.
            let low = geometry.corners[from < to ? corner : next], high = geometry.corners[from < to ? next : corner]
            let key = Pair(a: min(from, to), b: max(from, to))
            if let other = seen[key] {
                let same = simd_dot(geometry.normals[low], geometry.normals[other.a]) > 0.99999
                    && simd_dot(geometry.normals[high], geometry.normals[other.b]) > 0.99999
                if !same { result[other.index].smooth = false }
            } else {
                seen[key] = (result.count, low, high)
                result.append((corner, true))
            }
        }
        return result
    }

    static let reliefNote = "MacPolyReliefGreen"

    private func record(_ material: Material, id: Int64) -> FBXNode {
        typealias P = Self
        func color(_ name: String, _ v: SIMD3<Double>) -> FBXNode { P.property(name, "Color", "", "A", P.vector(v)) }
        func number(_ name: String, _ v: Double) -> FBXNode { P.property(name, "Number", "", "A", [.real(v)]) }
        // Slots that Phong does not have are declared the way 3ds Max declares its own.
        let extra = material.textures.map(\.property).filter { $0.contains("|") }
        let own = extra.isEmpty ? [] : [P.property("MacPoly", "Compound", "", "", [])] + extra.map { P.property($0, "Reference", "", "A+U", []) }
        let relief = material.reliefPointsUp ? [P.property(Self.reliefNote, "KString", "", "U", [.text("up")])] : []
        return .init("Material", [.id(id), P.title(material.name, "Material"), .text("")], [
            .init("Version", [.int(102)]), .init("ShadingModel", [.text("Phong")]), .init("MultiLayer", [.int(0)]),
            .init("Properties70", [], [
                color("DiffuseColor", material.color), number("DiffuseFactor", 1),
                color("EmissiveColor", material.emission), number("EmissiveFactor", 1),
                color("TransparentColor", .init(repeating: 1 - material.opacity)), number("TransparencyFactor", 1 - material.opacity),
                number("Opacity", material.opacity),
                // Blender's convention for the two values Phong has no name for.
                number("Shininess", pow((1 - material.roughness) * 10, 2)), number("ShininessExponent", pow((1 - material.roughness) * 10, 2)),
                number("ReflectionFactor", material.metallic)] + own + relief)])
    }

    private func world(_ index: Int) -> simd_double4x4 {
        var matrix = nodes[index].transform.matrix, parent = nodes[index].parent
        while let current = parent {
            matrix = nodes[current].transform.matrix * matrix
            parent = nodes[current].parent
        }
        return matrix
    }

    private func appendBindPose(_ id: Int64, _ ids: [Int64], to objects: inout [FBXNode]) {
        var bound = [Int: simd_double4x4]()
        for (index, node) in nodes.enumerated() {
            guard case .mesh(let geometry) = node.kind, !geometries[geometry].clusters.isEmpty else { continue }
            bound[index] = geometries[geometry].bind
            for cluster in geometries[geometry].clusters { bound[cluster.node] = cluster.bind }
        }
        guard !bound.isEmpty else { return }
        // Unreal rejects a pose that leaves out an ancestor.
        for index in Array(bound.keys) {
            var parent = nodes[index].parent
            while let current = parent {
                if bound[current] == nil { bound[current] = world(current) }
                parent = nodes[current].parent
            }
        }
        objects.append(.init("Pose", [.id(id), Self.title("BindPose", "Pose"), .text("BindPose")], [
            .init("Type", [.text("BindPose")]), .init("Version", [.int(100)]), .init("NbPoseNodes", [.int(Int32(bound.count))])
        ] + bound.keys.sorted().map { .init("PoseNode", [], [.init("Node", [.id(ids[$0])]), .init("Matrix", [Self.matrix(bound[$0]!)])]) }))
    }

    private func document(_ objects: [FBXNode], _ links: [FBXNode], _ takes: [FBXNode]) throws -> Data {
        typealias P = Self
        let axes: [(String, Int32)] = [("UpAxis", 1), ("UpAxisSign", 1), ("FrontAxis", 2), ("FrontAxisSign", 1), ("CoordAxis", 0), ("CoordAxisSign", 1),
                                       ("OriginalUpAxis", 1), ("OriginalUpAxisSign", 1)]
        // FBX names the common rates. Fourteen means that the custom rate applies.
        let modes: [Double: Int32] = [120: 1, 100: 2, 60: 3, 50: 4, 48: 5, 30: 6, 25: 10, 24: 11]
        let stop = Int64(((clips.map { $0.times.last ?? 0 }.max() ?? 0) * P.ticks).rounded())
        let settings = axes.map { P.property($0, "int", "Integer", "", [.int($1)]) } + [
            P.property("UnitScaleFactor", "double", "Number", "", [.real(1)]), P.property("OriginalUnitScaleFactor", "double", "Number", "", [.real(1)]),
            P.property("TimeMode", "enum", "", "", [.int(modes[framesPerSecond] ?? 14)]),
            P.property("TimeSpanStart", "KTime", "Time", "", [.id(0)]), P.property("TimeSpanStop", "KTime", "Time", "", [.id(stop)]),
            P.property("CustomFrameRate", "double", "Number", "", [.real(framesPerSecond)])]
        var counts = [String: Int32]()
        for object in objects { counts[object.name, default: 0] += 1 }
        let records: [FBXNode] = [
            .init("FBXHeaderExtension", [], [.init("FBXHeaderVersion", [.int(1003)]), .init("FBXVersion", [.int(7400)]), .init("Creator", [.text("MacPoly")])]),
            .init("GlobalSettings", [], [.init("Version", [.int(1000)]), .init("Properties70", [], settings)]),
            .init("Documents", [], [.init("Count", [.int(1)]),
                                    .init("Document", [.id(1), .text("Scene"), .text("Scene")], [.init("RootNode", [.id(0)])])]),
            .init("References"),
            .init("Definitions", [], [.init("Version", [.int(100)]), .init("Count", [.int(counts.values.reduce(1, +))]),
                                      .init("ObjectType", [.text("GlobalSettings")], [.init("Count", [.int(1)])])]
                + counts.keys.sorted().map { .init("ObjectType", [.text($0)], [.init("Count", [.int(counts[$0]!)])]) }),
            .init("Objects", [], objects), .init("Connections", [], links), .init("Takes", [], takes)]
        var bytes = FBXNode.header
        bytes.appendLE(UInt32(7400))
        for record in records {
            record.append(to: &bytes)
            try ProfileMesh.check(bytes.count < ProfileMesh.bytes, "FBX data exceeds the file budget.")
        }
        bytes.append(Data(repeating: 0, count: 13))
        bytes.append(contentsOf: [0xfa,0xbc,0xab,0x09,0xd0,0xc8,0xd4,0x66,0xb1,0x76,0xfb,0x83,0x1c,0xf7,0x26,0x7e])
        bytes.append(Data(repeating: 0, count: 4))
        bytes.append(Data(repeating: 0, count: 16 - bytes.count % 16))
        bytes.appendLE(UInt32(7400))
        bytes.append(Data(repeating: 0, count: 120))
        bytes.append(contentsOf: [0xf8,0x5a,0x8c,0x6a,0xde,0xf5,0xd9,0x7e,0xec,0xe9,0x0c,0xe3,0x75,0x8f,0x29,0x0b])
        return bytes
    }
}
