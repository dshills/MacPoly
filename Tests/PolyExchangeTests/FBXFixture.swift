import Foundation
import PolyCore
import PolyEvaluation
import XCTest
import simd
import zlib
@testable import PolyExchange

/// Hand-written FBX files, and positions measured the way the app draws them.
struct FBXFixture {
    var version = 7400
    var creator = "Test"
    var settings: [FBXNode] = []
    var definitions: [FBXNode] = []
    var objects: [FBXNode] = []
    var links: [FBXNode] = []
    var otherFlags: [FBXNode] = []

    static func property(_ name: String, _ values: [FBXValue]) -> FBXNode { .init("P", [.text(name), .text(""), .text(""), .text("A")] + values) }
    private static func property(_ name: String, _ type: String, _ label: String, _ value: FBXValue) -> FBXNode {
        .init("P", [.text(name), .text(type), .text(label), .text(""), value])
    }

    static func property(_ name: String, _ v: SIMD3<Double>) -> FBXNode { property(name, [.real(v.x), .real(v.y), .real(v.z)]) }
    static func property(_ name: String, _ v: Double) -> FBXNode { property(name, "double", "Number", .real(v)) }
    static func property(_ name: String, _ v: Int32) -> FBXNode {
        switch name {
        case "RotationActive": property(name, "bool", "", .int(v))
        case "RotationOrder", "InheritType", "TimeMode": property(name, "enum", "", .int(v))
        default: property(name, "int", "Integer", .int(v))
        }
    }

    mutating func add(_ kind: String, _ id: Int64, _ name: String, _ type: String, _ properties: [FBXNode] = [], _ children: [FBXNode] = []) {
        objects.append(.init(kind, [.id(id), .text(name + "\0\u{1}" + kind), .text(type)], [.init("Properties70", [], properties)] + children))
    }

    mutating func link(_ child: Int64, _ parent: Int64, _ property: String? = nil) {
        links.append(.init("C", [.text(property == nil ? "OO" : "OP"), .id(child), .id(parent)] + (property.map { [.text($0)] } ?? [])))
    }

    /// Three corners that tell every axis and mirror image apart.
    static let corner: [SIMD3<Double>] = [[0, 0, 0], [100, 0, 0], [0, 200, 0], [0, 0, 300]]

    mutating func addMesh(_ id: Int64, _ name: String = "Shape", points: [SIMD3<Double>] = corner, polygons: [[Int]] = [[0, 2, 1], [0, 1, 3], [0, 3, 2], [1, 2, 3]],
                          layers: [FBXNode] = []) {
        add("Geometry", id, name, "Mesh", [], [
            .init("Vertices", [.reals(points.flatMap { [$0.x, $0.y, $0.z] })]),
            .init("PolygonVertexIndex", [.ints(polygons.flatMap { $0.dropLast() + [~($0.last ?? 0)] })])] + layers)
    }

    static func layer(_ kind: String, name: String = "", _ mapping: String, _ reference: String, _ values: [FBXNode]) -> FBXNode {
        .init(kind, [.int(0)], [.init("Name", [.text(name)]), .init("MappingInformationType", [.text(mapping)]),
                                           .init("ReferenceInformationType", [.text(reference)])] + values)
    }

    static func matrix(_ m: simd_double4x4) -> FBXValue { .reals((0..<4).flatMap { c in (0..<4).map { m[c][$0] } }) }

    mutating func addCurve(_ id: Int64, times: [Int64], values: [Double], flags: [Int] = [4], data: [Double] = [0, 0, 0, 0], runs: [Int]? = nil) {
        add("AnimationCurve", id, "", "", [], [
            .init("KeyTime", [.longs(times)]), .init("KeyValueFloat", [.floats(values)]), .init("KeyAttrFlags", [.ints(flags)]),
            .init("KeyAttrDataFloat", [.floats(data)]), .init("KeyAttrRefCount", [.ints(runs ?? [values.count])])])
    }

    static let second: Int64 = 46_186_158_000

    mutating func addTake(_ id: Int64, _ name: String, start: Int64 = 0, stop: Int64) {
        add("AnimationStack", id, name, "", [Self.property("LocalStart", [.id(start)]), Self.property("LocalStop", [.id(stop)])])
        add("AnimationLayer", id + 1, name, "")
        link(id + 1, id)
    }

    /// Animates one property through a layer, with a curve for each axis that changes.
    mutating func animate(_ id: Int64, layer: Int64, _ target: Int64, _ property: String, _ curves: [String: [Double]], times: [Int64]? = nil, defaults: [FBXNode] = []) {
        add("AnimationCurveNode", id, "", "", defaults)
        link(id, layer)
        link(id, target, property)
        for (i, item) in curves.sorted(by: { $0.key < $1.key }).enumerated() {
            addCurve(id + Int64(i) + 1, times: times ?? (0..<item.value.count).map { Int64($0) * Self.second }, values: item.value)
            link(id + Int64(i) + 1, id, "d|" + item.key)
        }
    }

    func encoded(compressed: Bool = false) throws -> Data {
        let wide = version >= 7500
        var result = FBXNode.header
        result.appendLE(UInt32(version))
        let records: [FBXNode] = [
            .init("FBXHeaderExtension", [], [.init("Creator", [.text(creator)])] + (otherFlags.isEmpty ? [] : [.init("OtherFlags", [], otherFlags)])),
            .init("GlobalSettings", [], [.init("Properties70", [], settings)]), .init("Definitions", [], definitions),
            .init("Objects", [], objects), .init("Connections", [], links)]
        for record in records { try Self.write(record, wide: wide, compressed: compressed, to: &result) }
        result.append(Data(count: wide ? 25 : 13))
        return result
    }

    private static func write(_ node: FBXNode, wide: Bool, compressed: Bool, to buffer: inout Data) throws {
        let offset = buffer.count, size = wide ? 8 : 4
        buffer.append(Data(count: size * 3))
        buffer.append(UInt8(node.name.utf8.count))
        buffer.append(contentsOf: node.name.utf8)
        let start = buffer.count
        for value in node.properties {
            guard compressed, case .array(let kind, let raw) = value, !raw.isEmpty else { value.append(to: &buffer); continue }
            var length = compressBound(UInt(raw.count)), packed = Data(count: Int(length))
            let status = packed.withUnsafeMutableBytes { out in
                raw.withUnsafeBytes { compress(out.bindMemory(to: UInt8.self).baseAddress, &length, $0.bindMemory(to: UInt8.self).baseAddress, UInt(raw.count)) }
            }
            XCTAssertEqual(status, Z_OK)
            buffer.append(kind)
            buffer.appendLE(UInt32(raw.count / (FBXValue.width(kind) ?? 1)))
            buffer.appendLE(UInt32(1))
            buffer.appendLE(UInt32(length))
            buffer.append(packed.prefix(Int(length)))
        }
        let length = buffer.count - start
        for child in node.children { try write(child, wide: wide, compressed: compressed, to: &buffer) }
        if !node.children.isEmpty { buffer.append(Data(count: wide ? 25 : 13)) }
        for (i, number) in [buffer.count, node.properties.count, length].enumerated() {
            var field = Data()
            if wide { field.appendLE(UInt64(number)) } else { field.appendLE(UInt32(number)) }
            buffer.replaceSubrange(offset + i * size..<offset + (i + 1) * size, with: field)
        }
    }

    func imported(options: FBXImportOptions = .init()) throws -> ExchangeImportResult {
        try FBXImporter.importFBX(data: encoded(), name: "Test", options: options)
    }

    /// Every face of a file in world space, for tests that only care about the total shape.
    static func flattened(_ data: Data) throws -> (points: [SIMD3<Double>], counts: [Int]) {
        let doc = try FBXImporter.importFBX(data: data, name: "Flat").snapshot
        var points = [SIMD3<Double>](), counts = [Int]()
        for id in doc.objectOrder {
            guard let mesh = doc.objects[id]?.kind.meshData.flatMap({ doc.meshes[$0.meshID] }) else { continue }
            let world = doc.worldMatrix(objectID: id)
            points += mesh.vertices.map { world.transformPoint(SIMD3($0.position.x, $0.position.y, $0.position.z)) }
            counts += Array(repeating: 1, count: mesh.faceCount)
        }
        return (points, counts)
    }

    /// World position of every drawn triangle corner, by object name.
    static func corners(_ doc: DocumentSnapshot, clip: ClipID?, frame: Int) throws -> [String: [SIMD3<Double>]] {
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip, frame: frame, quality: .full)
        XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
        var result = [String: [SIMD3<Double>]]()
        for instance in packet.instances {
            let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
            result[instance.name] = withExtendedLifetime(mesh) {
                let vertices = mesh.vertices.map { v in
                    instance.worldMatrix.transformPoint([Double(v.position.x), Double(v.position.y), Double(v.position.z)])
                }
                return mesh.indices.map { vertices[Int($0)] }
            }
        }
        return result
    }

    /// World position of every mesh vertex in the order of the file, or in the order that
    /// the exporter meets them.
    static func points(_ doc: DocumentSnapshot, clip: ClipID?, frame: Int, exported: Bool = false) throws -> [String: [SIMD3<Double>]] {
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip, frame: frame, quality: .full)
        XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
        var result = [String: [SIMD3<Double>]]()
        for instance in packet.instances {
            let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
            result[instance.name] = withExtendedLifetime(mesh) {
                var seen = Set<UInt64>()
                let unique = mesh.vertices.filter { seen.insert($0.vertexID).inserted }
                return (exported ? unique : unique.sorted { $0.vertexID < $1.vertexID })
                    .map { instance.worldMatrix.transformPoint([Double($0.position.x), Double($0.position.y), Double($0.position.z)]) }
            }
        }
        return result
    }

    static func distance(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Double {
        a.count == b.count && !a.isEmpty ? zip(a, b).map { simd_distance($0, $1) }.max()! : .infinity
    }

    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Parity/fbx")
}
