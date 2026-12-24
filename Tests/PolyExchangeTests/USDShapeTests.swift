import Foundation
import PolyCore
import PolyEvaluation
import PolyGeometry
import simd
import XCTest
@testable import PolyExchange

/// Shapes without points, smoothing, curves, moving points, and parts that come in several versions.
final class USDShapeTests: XCTestCase {
    private func read(_ body: String, head: String = "upAxis = \"Y\"\n metersPerUnit = 1") throws -> USDImportResult {
        try USDImporter.importUSD(data: Data("#usda 1.0\n(\n \(head)\n)\n\(body)\n".utf8), name: "Shapes")
    }

    private func object(_ name: String, _ doc: DocumentSnapshot) throws -> SceneObject { try XCTUnwrap(doc.objects.values.first { $0.name == name }, name) }
    private func mesh(_ name: String, _ doc: DocumentSnapshot) throws -> MeshHandle { try XCTUnwrap(doc.meshes[XCTUnwrap(object(name, doc).kind.meshData, name).meshID]) }

    private func ring(_ mesh: MeshHandle, _ face: PGFaceRecord) -> [SIMD3<Double>] {
        withExtendedLifetime(mesh) {
            let place = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) }), corners = mesh.corners
            return (0..<Int(face.cornerCount)).map { place[corners[Int(face.cornerStart) + $0].vertexID]! }
        }
    }

    /// Positive when all faces look outward.
    private func volume(_ mesh: MeshHandle) -> Double {
        withExtendedLifetime(mesh) {
            mesh.faces.reduce(0) { sum, face in
                let ring = ring(mesh, face)
                return sum + (1..<ring.count - 1).reduce(0) { $0 + simd_dot(ring[0], simd_cross(ring[$1], ring[$1 + 1])) / 6 }
            }
        }
    }

    /// Every edge has a face on both sides.
    private func isClosed(_ mesh: MeshHandle) -> Bool {
        withExtendedLifetime(mesh) {
            var edges = Set<[UInt64]>()
            let corners = mesh.corners
            for face in mesh.faces {
                let ids = (0..<Int(face.cornerCount)).map { corners[Int(face.cornerStart) + $0].vertexID }
                for i in ids.indices { edges.insert([ids[i], ids[(i + 1) % ids.count]]) }
            }
            return edges.allSatisfy { edges.contains([$0[1], $0[0]]) }
        }
    }

    func testBuiltInShapes() throws {
        let doc = try read("""
        def Sphere "Ball" { double radius = 0.5
         color3f[] primvars:displayColor = [(1, 0, 0)] }
        def Cube "Box" { double size = 3 }
        def Cylinder "Can" { double radius = 0.5
         double height = 4
         uniform token axis = "X" }
        def Cone "Hat" { double radius = 1
         double height = 3
         uniform token axis = "Y" }
        def Capsule "Pill" { double radius = 0.5
         double height = 2 }
        def Plane "Floor" { double width = 6
         double length = 2
         uniform token axis = "Y" }
        def Sphere "Usual" { }
        def Sphere "Nothing" { double radius = 0 }
        """)
        let scene = doc.snapshot
        // A round shape of 32 sides holds slightly less than a perfect one.
        let round = 32 / (2 * Double.pi) * sin(2 * Double.pi / 32)
        for (name, size, amount, slack) in [("Ball", SIMD3<Double>(1, 1, 1), Double.pi / 6, 0.03), ("Box", [3, 3, 3], 27, 1e-9), ("Can", [4, 1, 1], .pi * round, 1e-9),
                                            ("Hat", [2, 3, 2], .pi * round, 1e-9), ("Pill", [1, 1, 3], .pi * (0.5 + 1.0 / 6), 0.05), ("Usual", [2, 2, 2], .pi * 4 / 3, 0.2)] {
            let mesh = try mesh(name, scene)
            XCTAssertLessThan(simd_distance(mesh.bounds.extents, size), 1e-9, name)
            XCTAssertEqual(volume(mesh), amount, accuracy: slack, name)
            XCTAssertTrue(isClosed(mesh), name)
        }
        let floor = try mesh("Floor", scene)
        XCTAssertLessThan(simd_distance(floor.bounds.extents, [6, 0, 2]), 1e-9)
        let ring = ring(floor, try XCTUnwrap(floor.faces.first))
        XCTAssertGreaterThan(simd_cross(ring[1] - ring[0], ring[2] - ring[1]).y, 0, "The floor looks up.")
        XCTAssertEqual(scene.materials.count, 1, "Only a color of the file makes a material.")
        XCTAssertEqual(try object("Box", scene).kind.meshData?.materialSlots ?? [], [])
        XCTAssertTrue(doc.warnings.contains { $0.contains("‘Nothing’") }, "\(doc.warnings)")
    }

    private static let square = """
     int[] faceVertexCounts = [4]
     int[] faceVertexIndices = [0, 1, 2, 3]
     point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]
    """

    func testOnlyWrittenSmoothingSmooths() throws {
        let doc = try read("""
        def Mesh "Smooth" {
        \(Self.square)
         uniform token subdivisionScheme = "catmullClark" }
        def Mesh "Plain" {
        \(Self.square)
         uniform token subdivisionScheme = "none" }
        def Mesh "Silent" {
        \(Self.square) }
        """).snapshot
        guard case .subdivide? = try object("Smooth", doc).kind.meshData?.modifiers.first?.kind else { return XCTFail("The written wish is kept.") }
        XCTAssertEqual(try object("Plain", doc).kind.meshData?.modifiers.count, 0)
        XCTAssertEqual(try object("Silent", doc).kind.meshData?.modifiers.count, 0)
    }

    func testPointsAndCurvesMove() throws {
        let result = try read("""
        def Mesh "Sheet" {
         int[] faceVertexCounts = [4]
         int[] faceVertexIndices = [0, 1, 2, 3]
         point3f[] points.timeSamples = {
          0: [(0, 0, 0), (100, 0, 0), (100, 100, 0), (0, 100, 0)],
          24: [(0, 0, 200), (100, 0, 200), (100, 100, 200), (0, 100, 200)],
          36: [(0, 0, 200), (100, 0, 200), (100, 100, 200), (0, 100, 500)],
         } }
        def BasisCurves "Rope" {
         uniform token type = "linear"
         int[] curveVertexCounts = [3, 2]
         float[] widths = [2] ( interpolation = "constant" )
         point3f[] points.timeSamples = {
          0: [(0, 0, 0), (100, 0, 0), (200, 0, 0), (0, 0, 50), (90, 0, 50)],
          24: [(0, 100, 0), (100, 100, 0), (200, 100, 0), (0, 0, 50), (90, 0, 50)],
         } }
        """, head: "upAxis = \"Y\"\n metersPerUnit = 0.01\n timeCodesPerSecond = 24")
        let doc = result.snapshot
        try doc.validateMeshCaches()
        XCTAssertEqual(doc.meshCaches.count, 3)
        let clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual([clip.startFrame, clip.endFrame], [0, 36])
        func points(_ name: String, _ frame: Int) throws -> [SIMD3<Double>] {
            let id = try object(name, doc).id, packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, frame: frame, quality: .full)
            let mesh = try XCTUnwrap(packet.meshes[XCTUnwrap(packet.instances.first { $0.objectID == id }).contentKey]).meshHandle
            return withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }
        }
        for (frame, height, last) in [(0, 0.0, 0.0), (12, 1, 1), (24, 2, 2), (30, 2, 3.5), (36, 2, 5)] {
            let sheet = try points("Sheet", frame)
            XCTAssertLessThan(simd_distance(sheet[0], [0, 0, height]), 1e-5, "Frame \(frame)")
            XCTAssertLessThan(simd_distance(sheet[3], [0, 1, last]), 1e-5, "Frame \(frame)")
        }
        let still = BoundingBox3d(points: try points("Rope", 0)), later = BoundingBox3d(points: try points("Rope", 24))
        XCTAssertEqual(still.center.y, 0, accuracy: 1e-5)
        XCTAssertEqual(later.center.y, 1, accuracy: 1e-5)
        XCTAssertEqual(later.extents.x, 2, accuracy: 0.03)
        XCTAssertEqual(try object("Rope 2", doc).parentID, try object("Rope", doc).id)
        XCTAssertTrue(result.warnings.isEmpty, "\(result.warnings)")
        XCTAssertTrue(doc.withoutMotion().meshCaches.isEmpty)
    }

    func testVersionsAcrossLayers() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Variants-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("""
        #usda 1.0
        ( defaultPrim = "Car" )
        def Xform "Car" (
         variants = { string size = "small" }
         prepend variantSets = ["size"]
        ) {
         variantSet "size" = {
          "small" {
           def Cube "Body" {
            double size = 1
           }
          }
          "large" ( doc = "Not { small }" ) {
           def Cube "Body" {
            double size = 4
           }
          }
         }
        }
        """.utf8).write(to: folder.appendingPathComponent("Car.usda"))
        let main = folder.appendingPathComponent("Lot.usda")
        try Data("""
        #usda 1.0
        (
         metersPerUnit = 0.5
         upAxis = "Y"
        )
        def Xform "Lot" {
         def "First" ( prepend references = @./Car.usda@ ) { }
         def "Second" (
          prepend references = @./Car.usda@
          variants = { string size = "large" }
         ) { }
        }
        """.utf8).write(to: main)
        func sizes(_ choice: [String: String]) throws -> (first: Double, second: Double, variants: [SceneVariant]) {
            let result = try ExchangeRegistry.read(.usda, from: main, authorizedRoot: folder, options: .init(variants: choice)), doc = result.snapshot
            func size(_ name: String) throws -> Double {
                let part = try object(name, doc), body = try XCTUnwrap(part.kind.meshData ?? doc.objects.values.first { $0.parentID == part.id }?.kind.meshData)
                return try XCTUnwrap(doc.meshes[body.meshID]).bounds.extents.x
            }
            return (try size("First"), try size("Second"), result.variants)
        }
        let plain = try sizes([:])
        XCTAssertEqual([plain.first, plain.second], [0.5, 2])
        XCTAssertEqual(plain.variants.map(\.id), ["/Lot/First{size}", "/Lot/Second{size}"])
        XCTAssertEqual(plain.variants.map(\.options), [["small", "large"], ["small", "large"]])
        XCTAssertEqual(plain.variants.map(\.selected), ["small", "large"])
        let other = try sizes(["/Lot/First{size}": "large", "/Lot/Second{size}": "small"])
        XCTAssertEqual([other.first, other.second], [2, 0.5], "The unit of the scene still counts.")
        XCTAssertEqual(other.variants.map(\.selected), ["large", "small"])
        XCTAssertThrowsError(try sizes(["/Lot/First{size}": "huge"])) { XCTAssertTrue($0.localizedDescription.contains("small, large")) }
        XCTAssertThrowsError(try sizes(["/Lot/Third{size}": "large"])) { XCTAssertTrue($0.localizedDescription.contains("/Lot/First{size}")) }
    }
}
