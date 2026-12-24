import Foundation
import PolyCore
import simd

/// Named access to the objects, links and settings of a parsed file. Links refer to
/// objects by number, and property templates supply values that objects leave out.
struct FBXDocument {
    struct Object {
        let id: Int64
        let name: String
        /// Record name, such as Model, Geometry or Deformer.
        let kind: String
        /// Mesh, LimbNode, Skin and so on.
        let type: String
        let node: FBXNode
        fileprivate(set) var values = [String: [FBXValue]]()
        fileprivate(set) var defaults = [String: [FBXValue]]()

        func property(_ key: String) -> [FBXValue]? { values[key] ?? defaults[key] }
        func number(_ key: String) -> Double? { property(key)?.first?.number.flatMap { $0.isFinite ? $0 : nil } }
        func text(_ key: String) -> String? { property(key)?.first?.string.flatMap { $0.isEmpty ? nil : $0 } }

        func vector(_ key: String) -> SIMD3<Double>? {
            guard let numbers = property(key)?.compactMap(\.number), numbers.count >= 3 else { return nil }
            let result = SIMD3(numbers[0], numbers[1], numbers[2])
            return result.isFinite ? result : nil
        }
    }

    struct Link {
        let id: Int64
        /// Set when the link drives one property of its target.
        let property: String?
    }

    let version: Int
    let creator: String
    private(set) var order = [Int64]()
    private(set) var objects = [Int64: Object]()
    private(set) var settings = [String: [FBXValue]]()
    /// Things linked into an object, in file order.
    private(set) var children = [Int64: [Link]]()
    private(set) var parents = [Int64: [Link]]()
    private(set) var takes = [String: ClosedRange<Int64>]()
    let ticksPerSecond: Double

    init(_ data: Data) throws {
        let (version, root) = try FBXReader.read(data)
        self.version = version
        let header = root["FBXHeaderExtension"]
        creator = header?["Creator"]?.properties.first?.string ?? root["Creator"]?.properties.first?.string ?? ""
        // Newer files choose their clock explicitly.
        let clock = header?["OtherFlags"]?["TCDefinition"]?.properties.first?.integer
        ticksPerSecond = clock == nil || clock == 127 ? 46_186_158_000 : 141_120_000
        if let node = root["GlobalSettings"] { settings = Self.properties(node) }

        var templates = [String: [String: [FBXValue]]]()
        for type in root["Definitions"]?.children ?? [] where type.name == "ObjectType" {
            guard let name = type.properties.first?.string, let template = type["PropertyTemplate"] else { continue }
            templates[name] = Self.properties(template)
        }
        for node in root["Objects"]?.children ?? [] {
            // Numbers are unique in valid files. Scene settings without one are not needed.
            guard let id = node.properties.first?.integer else { continue }
            guard id != 0, objects[id] == nil else { throw ExchangeError.invalidInput("The FBX file has a missing or duplicate object number.") }
            let title = node.properties.dropFirst().first?.string ?? ""
            var object = Object(id: id, name: title.components(separatedBy: "\0").first ?? title, kind: node.name,
                                type: node.properties.count > 2 ? node.properties[2].string ?? "" : "", node: node)
            object.values = Self.properties(node)
            object.defaults = templates[node.name] ?? [:]
            objects[id] = object
            order.append(id)
        }
        struct Pair: Hashable { let child: Int64, parent: Int64, property: String? }
        var seen = Set<Pair>()
        for node in root["Connections"]?.children ?? [] {
            let p = node.properties
            guard p.count >= 3, let type = p[0].string, let child = p[1].integer, let parent = p[2].integer else { continue }
            let property = type == "OP" && p.count > 3 ? p[3].string : nil
            // A repeated link adds nothing but work.
            guard seen.insert(.init(child: child, parent: parent, property: property)).inserted else { continue }
            children[parent, default: []].append(.init(id: child, property: property))
            parents[child, default: []].append(.init(id: parent, property: property))
        }
        for take in root["Takes"]?.children ?? [] where take.name == "Take" {
            guard let name = take.properties.first?.string, let time = take["LocalTime"]?.properties.compactMap(\.integer), time.count == 2,
                  time[0] <= time[1] else { continue }
            takes[name] = time[0]...time[1]
        }
    }

    private static func properties(_ node: FBXNode) -> [String: [FBXValue]] {
        var result = [String: [FBXValue]]()
        for p in node["Properties70"]?.children ?? [] where p.name == "P" {
            if let key = p.properties.first?.string { result[key] = Array(p.properties.dropFirst(4)) }
        }
        return result
    }

    func setting(_ key: String) -> Double? { settings[key]?.first?.number.flatMap { $0.isFinite ? $0 : nil } }

    func all(_ kind: String) -> [Object] { order.compactMap { objects[$0] }.filter { $0.kind == kind } }

    func linked(to id: Int64, kind: String, type: String? = nil) -> [Object] {
        (children[id] ?? []).compactMap { objects[$0.id] }.filter { $0.kind == kind && (type == nil || $0.type == type) }
    }

    func parent(of id: Int64, kind: String) -> Object? {
        (parents[id] ?? []).lazy.compactMap { objects[$0.id] }.first { $0.kind == kind }
    }

    // MARK: - Space

    /// File space to right handed metres with Y up. The axes are a signed permutation,
    /// so the result may mirror.
    func conversion() throws -> simd_double4x4 {
        func axis(_ name: String, _ fallback: Int) throws -> SIMD3<Double> {
            let index = setting(name + "Axis") ?? Double(fallback), sign = setting(name + "AxisSign") ?? 1
            guard [0, 1, 2].contains(index), abs(sign) == 1 else { throw ExchangeError.invalidInput("The FBX file has invalid axis settings.") }
            var row = SIMD3<Double>.zero
            row[Int(index)] = sign
            return row
        }
        let axes = simd_double3x3(rows: [try axis("Coord", 0), try axis("Up", 1), try axis("Front", 2)])
        let unit = (setting("UnitScaleFactor") ?? 1) / 100
        guard abs(axes.determinant) == 1 else { throw ExchangeError.invalidInput("The FBX file uses one axis twice.") }
        guard unit >= 1e-6, unit <= 1e6 else { throw ExchangeError.invalidInput("The FBX file has an invalid unit.") }
        return simd_double4x4(axes) * simd_double4x4(diagonal: [unit, unit, unit, 1])
    }

    /// The file's named frame rates. Nil asks for the default.
    var frameRate: Double? {
        switch Int(setting("TimeMode") ?? 0) {
        case 1: return 120
        case 2: return 100
        case 3: return 60
        case 4: return 50
        case 5: return 48
        case 6, 7: return 30
        case 8, 9: return 30_000 / 1001
        case 10: return 25
        case 11: return 24
        case 12: return 1000
        case 13: return 24_000 / 1001
        case 14: return setting("CustomFrameRate").flatMap { $0 > 0 ? $0 : nil }
        case 15: return 96
        case 16: return 72
        case 17: return 60_000 / 1001
        case 18: return 120_000 / 1001
        default: return nil
        }
    }
}

extension simd_double4x4 {
    init(_ m: simd_double3x3) {
        self.init(SIMD4(m.columns.0, 0), SIMD4(m.columns.1, 0), SIMD4(m.columns.2, 0), [0, 0, 0, 1])
    }

    init(translation t: SIMD3<Double>) {
        self.init(diagonal: .one)
        columns.3 = SIMD4(t, 1)
    }

    /// Rotation and position without scale, mirroring or shear.
    var rigid: simd_double4x4 {
        let m = upperLeft3x3
        guard let x = m.columns.0.normalized(), let y = (m.columns.1 - simd_dot(m.columns.1, x) * x).normalized() else {
            return simd_double4x4(translation: SIMD3(columns.3.x, columns.3.y, columns.3.z))
        }
        var result = simd_double4x4(simd_double3x3(x, y, simd_cross(x, y)))
        result.columns.3 = columns.3
        return result
    }

    /// Largest difference between two matrices, with positions in metres.
    func distance(to other: simd_double4x4) -> Double {
        (0..<4).map { simd_reduce_max(abs(self[$0] - other[$0])) }.max() ?? 0
    }
}

/// A model's local transform with everything FBX puts between the three animated channels.
struct FBXTransform {
    var translation: SIMD3<Double>
    /// Degrees.
    var rotation: SIMD3<Double>
    var scale: SIMD3<Double>
    private let before: simd_double4x4
    private let pre: simd_double3x3
    private let post: simd_double3x3
    private let rotationPivot: SIMD3<Double>
    private let scalingOffset: SIMD3<Double>
    private let scalingPivot: SIMD3<Double>
    let order: Int
    /// 0 is RrSs, 1 is RSrs, 2 is Rrs. Capital letters belong to the parent.
    let inheritance: Int
    /// Applies to the attached mesh only, never to children.
    let geometric: simd_double4x4

    init(_ model: FBXDocument.Object) {
        translation = model.vector("Lcl Translation") ?? .zero
        rotation = model.vector("Lcl Rotation") ?? .zero
        scale = model.vector("Lcl Scaling") ?? .one
        rotationPivot = model.vector("RotationPivot") ?? .zero
        before = simd_double4x4(translation: (model.vector("RotationOffset") ?? .zero) + rotationPivot)
        scalingOffset = model.vector("ScalingOffset") ?? .zero
        scalingPivot = model.vector("ScalingPivot") ?? .zero
        // Order, pre and post rotation count only while rotation is active. Some writers never say.
        let active = (model.number("RotationActive") ?? 1) != 0
        let requested = Int(model.number("RotationOrder") ?? 0)
        order = active && (0...5).contains(requested) ? requested : 0
        pre = active ? Self.matrix(model.vector("PreRotation") ?? .zero, order: 0) : matrix_identity_double3x3
        post = active ? Self.matrix(model.vector("PostRotation") ?? .zero, order: 0).transpose : matrix_identity_double3x3
        inheritance = Int(model.number("InheritType") ?? 1)
        var g = simd_double4x4(Self.matrix(model.vector("GeometricRotation") ?? .zero, order: 0)
            * simd_double3x3(diagonal: model.vector("GeometricScaling") ?? .one))
        g.columns.3 = SIMD4(model.vector("GeometricTranslation") ?? .zero, 1)
        geometric = g
    }

    /// The letters name the order in which the axes turn, so XYZ is Z · Y · X as a product.
    static func matrix(_ degrees: SIMD3<Double>, order: Int) -> simd_double3x3 {
        let a = degrees * (.pi / 180)
        let x = simd_double3x3(simd_quatd(angle: a.x, axis: [1, 0, 0]))
        let y = simd_double3x3(simd_quatd(angle: a.y, axis: [0, 1, 0]))
        let z = simd_double3x3(simd_quatd(angle: a.z, axis: [0, 0, 1]))
        switch order {
        case 1: return y * z * x
        case 2: return x * z * y
        case 3: return z * x * y
        case 4: return y * x * z
        case 5: return x * y * z
        default: return z * y * x
        }
    }

    /// Undoes `matrix(_:order:)`.
    static func degrees(_ m: simd_double3x3, order: Int) -> SIMD3<Double> {
        // Axes in the order in which they turn.
        let (i, j, k) = [(0, 1, 2), (0, 2, 1), (1, 2, 0), (1, 0, 2), (2, 0, 1), (2, 1, 0)][(0...5).contains(order) ? order : 0]
        let sign = (j - i + 3) % 3 == 1 ? 1.0 : -1.0
        func at(_ row: Int, _ column: Int) -> Double { m[column][row] }
        let sine = max(-1, min(1, -sign * at(k, i)))
        var result = SIMD3<Double>.zero
        result[j] = asin(sine)
        if abs(sine) < 1 - 1e-12 {
            result[i] = atan2(sign * at(k, j), at(k, k))
            result[k] = atan2(sign * at(j, i), at(i, i))
        } else { result[i] = atan2(-sign * at(j, k), at(j, j)) }
        return result * (180 / .pi)
    }

    var localRotation: simd_double3x3 { pre * Self.matrix(rotation, order: order) * post }

    var matrix: simd_double4x4 {
        var middle = simd_double4x4(localRotation)
        middle.columns.3 = [0, 0, 0, 1]
        let scaling = simd_double4x4(diagonal: SIMD4(scale, 1))
        return simd_double4x4(translation: translation) * before * middle
            * simd_double4x4(translation: scalingOffset + scalingPivot - rotationPivot) * scaling
            * simd_double4x4(translation: -scalingPivot)
    }

    /// World transform below `parent`, following the model's scale inheritance.
    func world(parent: simd_double4x4?, parentScale: SIMD3<Double>) -> simd_double4x4 {
        let local = matrix
        guard let parent else { return local }
        let plain = parent * local
        guard inheritance != 1 else { return plain }
        let turn = parent.rigid.upperLeft3x3
        var stretch = turn.transpose * parent.upperLeft3x3
        if inheritance == 2 { stretch = stretch * simd_double3x3(diagonal: 1 / parentScale) }
        var result = simd_double4x4(turn * localRotation * stretch * simd_double3x3(diagonal: scale))
        result.columns.3 = plain.columns.3
        return result
    }
}
