import Foundation
import PolyCore
import PolyEvaluation
import simd
import XCTest
@testable import PolyExchange

/// Motion in USD files, compared with positions that the USD library worked out.
final class USDMotionTests: XCTestCase {
    private struct Shape: Decodable { let name: String, points: [Double] }

    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Parity/usd")

    private func points(_ doc: DocumentSnapshot, seconds: Double) throws -> [(name: String, points: [SIMD3<Double>])] {
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID, tick: TimeClock.secondsToTicks(seconds), quality: .full)
        XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
        return try packet.instances.map { instance in
            let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
            return (instance.name, withExtendedLifetime(mesh) {
                var seen = Set<UInt64>()
                return mesh.vertices.filter { seen.insert($0.vertexID).inserted }.sorted { $0.vertexID < $1.vertexID }
                    .map { instance.worldMatrix.transformPoint([Double($0.position.x), Double($0.position.y), Double($0.position.z)]) }
            })
        }
    }

    func testEveryPointMatchesTheLibraryAtSeveralTimes() throws {
        let result = try USDImporter.importUSD(data: Data(contentsOf: Self.folder.appendingPathComponent("motion.usda"))), doc = result.snapshot
        let expected = try JSONDecoder().decode([String: [Shape]].self, from: Data(contentsOf: Self.folder.appendingPathComponent("motion.json")))
        XCTAssertEqual(expected.count, 6)
        let clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual([clip.fps, clip.startFrame, clip.endFrame], [24, 0, 48])
        for (time, shapes) in expected.sorted(by: { Double($0.key)! < Double($1.key)! }) {
            let made = try points(doc, seconds: Double(time)! / 48)
            XCTAssertEqual(made.count, shapes.count)
            for shape in shapes {
                let wanted = stride(from: 0, to: shape.points.count, by: 3).map { SIMD3(shape.points[$0], shape.points[$0 + 1], shape.points[$0 + 2]) }
                let error = made.map { FBXFixture.distance($0.points, wanted) }.min() ?? .infinity
                // Between its samples the library slants this block a little, by blending matrices. Objects here keep right angles.
                XCTAssertLessThan(error, shape.name == "Block" ? 1e-4 : 2e-5, "\(shape.name) at \(time)")
            }
        }
        // One rig for each copy, and none for the stand-in.
        XCTAssertEqual(doc.skeletons.count, 2)
        XCTAssertEqual(result.warnings, [])
        try doc.validateActions()
    }

    func testCamerasAndLightsChange() throws {
        let doc = try USDImporter.importUSD(data: Data(contentsOf: Self.folder.appendingPathComponent("motion.usda"))).snapshot
        let lens = try XCTUnwrap(doc.objects.values.first { $0.name == "Lens" }), lamp = try XCTUnwrap(doc.objects.values.first { $0.name == "Lamp" })
        let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID, tick: TimeClock.secondsToTicks(0.5))
        // The file's 24 mm sensor is kept, so its lens is too. On a full frame this is a 45 mm lens.
        XCTAssertEqual(lens.kind.cameraData?.optics.sensorWidthMM, 24)
        XCTAssertEqual(try XCTUnwrap(pose.cameraFocalLengths[lens.id]), 30, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(pose.lightIntensities[lamp.id]), 20, accuracy: 1e-4)
    }

    func testReferencedSkeletonAnimationsKeepDistinctUTF8Paths() throws {
        func animation(_ name: String, x: Int) -> String {
            """
            def SkelAnimation "\(name)" {
                uniform token[] joints = ["Root"]
                float3[] translations.timeSamples = { 0: [(0, 0, 0)], 24: [(\(x), 0, 0)] }
                quatf[] rotations = [(1, 0, 0, 0)]
                half3[] scales = [(1, 1, 1)]
            }
            """
        }
        func actor(_ suffix: String, source: String) -> String {
            let identity = "((1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 0, 0, 1))"
            return """
            def SkelRoot "Actor\(suffix)" {
                def Skeleton "Rig\(suffix)" (prepend apiSchemas = ["SkelBindingAPI"]) {
                    uniform token[] joints = ["Root"]
                    uniform matrix4d[] bindTransforms = [\(identity)]
                    uniform matrix4d[] restTransforms = [\(identity)]
                    rel skel:animationSource = </Scene/Clips/\(source)>
                }
            }
            """
        }

        for (a, b) in [("CafeA", "CafeB"), ("caf\u{E9}", "cafe\u{301}")] {
            let left = animation(a, x: 2), right = animation(b, x: -2)
            for reversed in [false, true] {
                let text = """
                #usda 1.0
                ( metersPerUnit = 1 upAxis = "Y" framesPerSecond = 24 timeCodesPerSecond = 24 )
                class Scope "AnimLib" {
                    \(reversed ? right : left)
                    \(reversed ? left : right)
                }
                def Xform "Scene" {
                    def Scope "Clips" (prepend references = </AnimLib>) {}
                    \(actor("A", source: a))
                    \(actor("B", source: b))
                }
                """
                let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
                let clipID = try XCTUnwrap(doc.renderSettings.activeClipID)
                let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clipID, frame: 24)
                for (name, expected) in [("RigA", 2.0), ("RigB", -2.0)] {
                    let rig = try XCTUnwrap(doc.skeletons.values.first { $0.name == name })
                    let root = try XCTUnwrap(rig.joints.first { $0.name == "Root" })
                    let translation = try XCTUnwrap(pose.jointTranslations[root.id])
                    XCTAssertEqual(translation.x, expected, accuracy: 1e-6, "\(name), \(a), reversed: \(reversed)")
                }
            }
        }
    }

    func testGapsAndDamageAreReported() throws {
        let text = """
        #usda 1.0
        ( startTimeCode = 5 )
        def Xform "Box"
        {
            token visibility.timeSamples = { 0: "inherited", 4: "invisible" }
            double3 xformOp:translate.timeSamples = { 0: (0, 0, 0), 5: None, 10: (10, 0, 0), }
            uniform token[] xformOpOrder = ["xformOp:translate"]
            def Mesh "Shape" (prepend apiSchemas = ["SkelBindingAPI"])
            {
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0, 1, 2]
                point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
                int[] primvars:skel:jointIndices = [0, 0, 0] (elementSize = 1 interpolation = "vertex")
                float[] primvars:skel:jointWeights = [1, 1, 1] (elementSize = 1 interpolation = "vertex")
                rel skel:skeleton = </Nowhere>
            }
            def Skeleton "Bones"
            {
                uniform token[] joints = ["a", "a/b"]
                uniform matrix4d[] bindTransforms = [( (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 0, 0, 1) )]
            }
        }

        """
        let result = try USDImporter.importUSD(data: Data(text.utf8)), box = try XCTUnwrap(result.snapshot.objects.values.first)
        for part in ["appear or disappear", "skeleton is missing", "‘Bones’ is damaged"] { XCTAssertTrue(result.warnings.contains { $0.contains(part) }, "\(part) in \(result.warnings)") }
        let pose = AnimationEvaluator.evaluate(snapshot: result.snapshot, clipID: result.snapshot.clips.keys.first, tick: TimeClock.secondsToTicks(7.0 / 24))
        XCTAssertEqual(try XCTUnwrap(pose.objectTransforms[box.id]).translation.x, 7, accuracy: 1e-5)
        XCTAssertEqual(result.snapshot.clips.values.first?.startFrame, 5)
    }

    /// Up to eight bones stay on a point, and the import says when it had more.
    func testPointsKeepUpToEightBones() throws {
        for count in [6, 10] {
            let shares = (0..<count).map { Double($0 + 1) / Double(count * (count + 1) / 2) }, unit = "( (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 0, 0, 1) )"
            let list = { (values: [String]) in values.joined(separator: ", ") }
            let text = """
            #usda 1.0
            ( metersPerUnit = 1 upAxis = "Y" )
            def SkelRoot "Root"
            {
                def Mesh "Skin" (prepend apiSchemas = ["SkelBindingAPI"])
                {
                    int[] faceVertexCounts = [3]
                    int[] faceVertexIndices = [0, 1, 2]
                    point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
                    int[] primvars:skel:jointIndices = [\(list((0..<3).flatMap { _ in (0..<count).map(String.init) }))] (elementSize = \(count) interpolation = "vertex")
                    float[] primvars:skel:jointWeights = [\(list((0..<3).flatMap { _ in shares.map { "\($0)" } }))] (elementSize = \(count) interpolation = "vertex")
                    rel skel:skeleton = </Root/Bones>
                }
                def Skeleton "Bones"
                {
                    uniform token[] joints = [\(list((0..<count).map { "\"b\($0)\"" }))]
                    uniform matrix4d[] bindTransforms = [\(list((0..<count).map { _ in unit }))]
                    uniform matrix4d[] restTransforms = [\(list((0..<count).map { _ in unit }))]
                }
            }

            """
            let result = try USDImporter.importUSD(data: Data(text.utf8))
            let skin = try XCTUnwrap(result.snapshot.objects.values.compactMap { $0.kind.meshData?.skinBinding }.first, "\(result.warnings)")
            let point = try XCTUnwrap(skin.vertexWeights.values.first)
            XCTAssertEqual(point.shares.map { Int($0.bone) }, (0..<count).reversed().prefix(8).map { $0 })
            XCTAssertEqual(point.shares.reduce(0) { $0 + $1.share }, 1, accuracy: 1e-6)
            XCTAssertEqual(result.warnings.contains { $0.contains("3 points of ‘Skin’ followed more than eight bones. The eight strongest were kept.") }, count > 8, "\(result.warnings)")
        }
    }
}
