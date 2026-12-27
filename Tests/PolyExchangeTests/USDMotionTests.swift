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

    private func jointScene(_ animation: String, child: Bool = false) -> String {
        func matrix(_ x: Int) -> String { "((1,0,0,0),(0,1,0,0),(0,0,1,0),(\(x),0,0,1))" }
        return """
        #usda 1.0
        def SkelRoot "Face" {
            def Skeleton "Stand" (prepend apiSchemas = ["SkelBindingAPI"]) {
                uniform token[] joints = \(child ? "[\"Root\", \"Root/Child\"]" : "[\"Root\"]")
                uniform matrix4d[] bindTransforms = [\(child ? matrix(1) + ", " + matrix(3) : matrix(1))]
                uniform matrix4d[] restTransforms = [\(child ? matrix(3) + ", " + matrix(4) : matrix(3))]
                rel skel:animationSource = </Face/Talk>
            }
            def SkelAnimation "Talk" {
                \(animation)
            }
            def Mesh "Skin" (prepend apiSchemas = ["SkelBindingAPI"]) {
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0, 1, 2]
                point3f[] points = [(0,0,0), (1,0,0), (0,1,0)]
                uniform token subdivisionScheme = "none"
                rel skel:skeleton = </Face/Stand>
                int[] primvars:skel:jointIndices = [\(child ? 1 : 0)] (
                    elementSize = 1
                    interpolation = "constant"
                )
                float[] primvars:skel:jointWeights = [1] (
                    elementSize = 1
                    interpolation = "constant"
                )
            }
        }
        """
    }

    private let rootPose = """
    uniform token[] joints = ["Root"]
    float3[] translations = [(5,0,0)]
    quatf[] rotations = [(1,0,0,0)]
    half3[] scales = [(1,1,1)]
    """

    func testHeldJointOverridesPreserveBindAndUntimedPose() throws {
        for (samples, frames) in [("11: [(7,0,0)]", [11, 11]), ("10: [(7,0,0)], 12: [(7,0,0)]", [10, 12])] {
            let text = jointScene(rootPose + "\nfloat3[] translations.timeSamples = { \(samples) }")
            let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
            let rig = try XCTUnwrap(doc.skeletons.values.first), root = try XCTUnwrap(rig.joints.first)
            XCTAssertEqual(root.restLocalTransform.translation.x, 5)
            XCTAssertEqual(root.inverseBindMatrix.columns.3.x, -1)
            let clip = try XCTUnwrap(doc.clips.values.first)
            XCTAssertEqual([clip.startFrame, clip.endFrame], frames)
            XCTAssertEqual(clip.tracks.count, 1)
            XCTAssertEqual(clip.tracks.first?.target, .jointTranslation(rig.id, root.id))
            XCTAssertEqual(clip.tracks.first?.keyframes.count, 1)
            // UsdSkel gives 5 - 1 at default time and 7 - 1 at all numeric times.
            var still = doc
            still.renderSettings.activeClipID = nil
            XCTAssertEqual(try points(still, seconds: 0).first?.points.map(\.x).sorted(), [4, 4, 5])
            for time in [-1.0, 0, 10, 10.5, 11, 12, 40] {
                XCTAssertEqual(try points(doc, seconds: time / 24).first?.points.map(\.x).sorted(), [6, 6, 7])
            }
            try doc.validateActions()
        }
    }

    func testUSDCharacterRoundTripKeepsUntimedPoseSeparateFromPlayback() throws {
        let sparse = rootPose.replacingOccurrences(of: "Root", with: "Root/Child")
            .replacingOccurrences(of: "rotations = [(1,0,0,0)]", with: "rotations.timeSamples = { 11: [(1,0,0,0)] }")
        // UsdSkel at Default uses the explicit root pose or the sparse child's complete rest pose.
        // Both give X = 4 for the first point. Numeric time zero already uses the first sample.
        let cases: [(String, Bool, [Int], [Double])] = [
            ("11: [(7,0,0)]", false, [11, 11], [6, 6, 6]),
            ("10: [(7,0,0)], 12: [(7,0,0)]", false, [10, 12], [6, 6, 6]),
            ("11: [(7,0,0)]", true, [11, 11], [7, 7, 7]),
            ("10: [(7,0,0)], 12: [(9,0,0)]", false, [10, 12], [6, 7, 8]),
            ("10: [(5,0,0)], 12: [(9,0,0)]", false, [10, 12], [4, 6, 8])
        ]
        for (samples, child, range, expected) in cases {
            let text = jointScene((child ? sparse : rootPose) + "\nfloat3[] translations.timeSamples = { \(samples) }", child: child)
            let source = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
            let report = USDExporter.preflightUSDExport(snapshot: source)
            XCTAssertEqual(report.errors.map(\.message), [])
            XCTAssertFalse(report.requiredLossCodes.contains(.animation))
            let usd = try USDExporter.exportUSDA(snapshot: source, options: .init(approvedLosses: report.requiredLossCodes)).usdaString
            let reopened = try USDImporter.importUSD(data: Data(usd.utf8)).snapshot
            for var doc in [source, reopened] {
                XCTAssertEqual(doc.skeletons.values.first?.joints.count, child ? 2 : 1, samples)
                XCTAssertEqual(doc.clips.count, 1, samples)
                if let clip = doc.clips.values.first {
                    XCTAssertEqual([clip.startFrame, clip.endFrame], range, samples)
                    XCTAssertFalse(clip.tracks.isEmpty, samples)
                }
                for (frame, x) in zip([0.0, 11, 12], expected) {
                    XCTAssertEqual(try points(doc, seconds: frame / 24).first?.points.map(\.x).sorted(), [x, x, x + 1], samples)
                }
                doc.renderSettings.activeClipID = nil
                XCTAssertEqual(try points(doc, seconds: 0).first?.points.map(\.x).sorted(), [4, 4, 5], samples)
            }
        }
    }

    func testUSDCharacterWithoutClipAndFrozenFramesStayDistinct() throws {
        let text = jointScene(rootPose + "\nfloat3[] translations.timeSamples = { 10: [(7,0,0)], 12: [(9,0,0)] }")
        var source = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        func check(_ options: USDExportOptions, bones: Bool, x: Double) throws {
            var approved = options
            let report = USDExporter.preflightUSDExport(snapshot: source, options: options)
            XCTAssertEqual(report.errors.map(\.message), [])
            XCTAssertEqual(report.requiredLossCodes.contains(.animation), !bones)
            approved.approvedLosses = report.requiredLossCodes
            let usd = try USDExporter.exportUSDA(snapshot: source, options: approved).usdaString
            XCTAssertEqual(usd.contains("def Skeleton "), bones)
            XCTAssertFalse(usd.contains("translations.timeSamples"))
            let still = try USDImporter.importUSD(data: Data(usd.utf8)).snapshot
            XCTAssertTrue(still.clips.isEmpty)
            XCTAssertEqual(try points(still, seconds: 0).first?.points.map(\.x).sorted(), [x, x, x + 1])
        }
        try check(.init(includeAnimation: false), bones: false, x: 6)
        try check(.init(currentPoseFrame: 11), bones: false, x: 7)
        source.clips = [:]
        source.renderSettings.activeClipID = nil
        try check(.init(), bones: true, x: 4)
    }

    func testHeldRotationAndScaleRoundTrip() throws {
        let text = jointScene(rootPose + "\n" + """
        quatf[] rotations.timeSamples = { 10: [(0,0,0,1)] }
        half3[] scales.timeSamples = { 12: [(2,1,1)] }
        """)
        let source = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        let report = USDExporter.preflightUSDExport(snapshot: source)
        XCTAssertFalse(report.requiredLossCodes.contains(.animation))
        let usd = try USDExporter.exportUSDA(snapshot: source, options: .init(approvedLosses: report.requiredLossCodes)).usdaString
        XCTAssertFalse(usd.contains("translations.timeSamples"))
        var copy = try USDImporter.importUSD(data: Data(usd.utf8)).snapshot
        let clip = try XCTUnwrap(copy.clips.values.first)
        XCTAssertEqual([clip.startFrame, clip.endFrame], [10, 12])
        XCTAssertEqual(clip.tracks.count, 2)
        // A half turn around Z after doubling X moves the point at the origin to X = 5 + 2.
        for frame in [0.0, 10, 11, 12, 20] {
            XCTAssertEqual(try points(copy, seconds: frame / 24).first?.points.map(\.x).sorted(), [5, 7, 7])
        }
        copy.renderSettings.activeClipID = nil
        XCTAssertEqual(try points(copy, seconds: 0).first?.points.map(\.x).sorted(), [4, 4, 5])
    }

    func testSparseJointNeedsCompleteUntimedPose() throws {
        for (channel, value) in [("quatf[] rotations", "(1,0,0,0)"), ("half3[] scales", "(1,1,1)")] {
            let animation = rootPose.replacingOccurrences(of: "Root", with: "Root/Child")
                .replacingOccurrences(of: "\(channel) = [\(value)]", with: "\(channel).timeSamples = { 11: [\(value)] }")
                + "\nfloat3[] translations.timeSamples = { 11: [(7,0,0)] }"
            let text = jointScene(animation, child: true)
            var doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
            // UsdSkel uses the complete numeric pose at every numeric time, including zero.
            XCTAssertEqual(try points(doc, seconds: 0).first?.points.map(\.x).sorted(), [7, 7, 8], channel)
            doc.renderSettings.activeClipID = nil
            XCTAssertEqual(try points(doc, seconds: 0).first?.points.map(\.x).sorted(), [4, 4, 5], channel)
        }
    }

    func testSampleOnlyJointUsesRestWithoutExtendingTheClipForIdentitySamples() throws {
        let text = jointScene("""
        uniform token[] joints = ["Root"]
        float3[] translations.timeSamples = { 11: [(7,0,0)] }
        quatf[] rotations.timeSamples = { -200000: [(1,0,0,0)] }
        half3[] scales.timeSamples = { 200000: [(1,1,1)] }
        """)
        var doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        let clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual([clip.startFrame, clip.endFrame], [11, 11])
        XCTAssertEqual(clip.tracks.count, 1)
        let root = try XCTUnwrap(doc.skeletons.values.first?.joints.first)
        XCTAssertEqual(root.restLocalTransform.translation.x, 3)
        XCTAssertEqual(root.inverseBindMatrix.columns.3.x, -1)
        XCTAssertEqual(try points(doc, seconds: 0).first?.points.map(\.x).sorted(), [6, 6, 7])
        doc.renderSettings.activeClipID = nil
        XCTAssertEqual(try points(doc, seconds: 0).first?.points.map(\.x).sorted(), [2, 2, 3])
    }

    func testSampleOnlyScaleCompletesConstantTranslationAtNumericTimes() throws {
        let animation = rootPose.replacingOccurrences(of: "scales = [(1,1,1)]", with: "scales.timeSamples = { 11: [(1,1,1)] }")
        var doc = try USDImporter.importUSD(data: Data(jointScene(animation).utf8)).snapshot
        XCTAssertEqual(doc.skeletons.count, 1)
        XCTAssertEqual(try points(doc, seconds: 0).first?.points.map(\.x).sorted(), [4, 4, 5])
        doc.renderSettings.activeClipID = nil
        XCTAssertEqual(try points(doc, seconds: 0).first?.points.map(\.x).sorted(), [2, 2, 3])
    }

    func testAbsentScaleKeepsRestAndAllowsIndependentMorphMotion() throws {
        let motion = """
        uniform token[] joints = ["root", "Unused"]
        float3[] translations = [(5,0,0), (0,0,0)]
        float3[] translations.timeSamples = { 11: [(7,0,0), (0,0,0)] }
        quatf[] rotations.timeSamples = { 0: [(1,0,0,0), (1,0,0,0)], 200000: [(1,0,0,0), (0,0,0,1)] }
        """
        let text = morphScene(rest: "[0, 0, 0]", samples: "10: [0, 0, 0], 12: [1, 0, 0]")
            .replacingOccurrences(of: "def SkelAnimation \"Talk\" {", with: "def SkelAnimation \"Talk\" {\n\(motion)")
        let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        XCTAssertTrue(doc.skeletons.isEmpty)
        let clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual([clip.startFrame, clip.endFrame], [10, 12])
        XCTAssertEqual(clip.tracks.count, 1)
        let mesh = try XCTUnwrap(doc.objects.values.compactMap { $0.kind.meshData }.first)
        let smile = try XCTUnwrap(mesh.shapeKeys.first { $0.name == "Smile" })
        let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, tick: clip.tick(atFrame: 11))
        XCTAssertEqual(pose.shapeKeyWeights[smile.id], 0.5)
    }

    func testMappedJointChannelsAloneSetTheClipRange() throws {
        let text = jointScene("""
        uniform token[] joints = ["Root/Child", "Unused", "Root"]
        float3[] translations = [(5,0,0), (0,0,0), (3,0,0)]
        float3[] translations.timeSamples = { 11: [(7,0,0), (0,0,0), (3,0,0)] }
        quatf[] rotations = [(1,0,0,0), (1,0,0,0), (1,0,0,0)]
        quatf[] rotations.timeSamples = { -200000: [(-1,0,0,0), (1,0,0,0), (1,0,0,0)], 200000: [(1,0,0,0), (0,0,0,1), (1,0,0,0)] }
        half3[] scales = [(1,1,1), (1,1,1), (1,1,1)]
        half3[] scales.timeSamples = { 200000: [(1,1,1), (2,2,2), (1,1,1)] }
        """, child: true)
        let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        let rig = try XCTUnwrap(doc.skeletons.values.first), child = try XCTUnwrap(rig.joints.last)
        let clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual([clip.startFrame, clip.endFrame], [11, 11])
        XCTAssertEqual(clip.tracks.count, 1)
        XCTAssertEqual(clip.tracks.first?.target, .jointTranslation(rig.id, child.id))
        XCTAssertEqual(child.restLocalTransform.translation.x, 5)
        XCTAssertEqual(try points(doc, seconds: 11.0 / 24).first?.points.map(\.x).sorted(), [7, 7, 8])
    }

    func testJointRotationAndScaleOverridesAndMotionLimit() throws {
        let text = jointScene(rootPose + "\n" + """
        quatf[] rotations.timeSamples = { 10: [(0,0,0,1)] }
        half3[] scales.timeSamples = { 12: [(2,1,1)] }
        """)
        let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        let clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual([clip.startFrame, clip.endFrame], [10, 12])
        XCTAssertEqual(clip.tracks.count, 2)
        let root = try XCTUnwrap(doc.skeletons.values.first?.joints.first)
        let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, tick: clip.tick(atFrame: 11))
        XCTAssertEqual(abs(try XCTUnwrap(pose.jointRotations[root.id]).z), 1, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(pose.jointScales[root.id]).x, 2, accuracy: 1e-6)
        let long = text.replacingOccurrences(of: "12: [(2,1,1)]", with: "200000: [(2,1,1)]")
        let limited = try USDImporter.importUSD(data: Data(long.utf8))
        XCTAssertTrue(limited.snapshot.clips.isEmpty)
        XCTAssertTrue(limited.warnings.contains { $0.contains("100,000 frames") })
    }

    func testStillAndIncompleteJointsKeepStandInBehavior() throws {
        let sample = "\nfloat3[] translations.timeSamples = { 11: [(7,0,0)] }"
        for (animation, offset) in [
            (rootPose, 4.0),
            (rootPose + "\nquatf[] rotations.timeSamples = { 11: [(-1,0,0,0)] }", 4),
            (rootPose + "\nfloat3[] translations.timeSamples = { 11: [(5.0,0,0)] }", 4),
            (rootPose.replacingOccurrences(of: "Root", with: "Unused") + sample, 2),
            (rootPose.replacingOccurrences(of: "quatf[] rotations = [(1,0,0,0)]", with: "") + sample, 2),
            (rootPose.replacingOccurrences(of: "half3[] scales = [(1,1,1)]", with: "") + sample, 2)
        ] {
            let doc = try USDImporter.importUSD(data: Data(jointScene(animation).utf8)).snapshot
            XCTAssertTrue(doc.clips.isEmpty)
            XCTAssertTrue(doc.skeletons.isEmpty)
            XCTAssertEqual(try points(doc, seconds: 0).first?.points.map(\.x).min(), offset)
        }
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

    private func morphScene(rest: String, samples: String, sibling: String = "") -> String {
        """
        #usda 1.0
        def SkelRoot "Face" {
            def Skeleton "Stand" (prepend apiSchemas = ["SkelBindingAPI"]) {
                uniform token[] joints = ["root"]
                uniform matrix4d[] bindTransforms = [((1,0,0,0),(0,1,0,0),(0,0,1,0),(0,0,0,1))]
                rel skel:animationSource = </Face/Talk>
            }
            def SkelAnimation "Talk" {
                uniform token[] blendShapes = ["Smile", "Unused", "Wide"]
                float[] blendShapeWeights = \(rest)
                float[] blendShapeWeights.timeSamples = { \(samples) }
            }
            def Mesh "Mouth" (prepend apiSchemas = ["SkelBindingAPI"]) {
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0, 1, 2]
                point3f[] points = [(0,0,0), (1,0,0), (0,1,0)]
                uniform token subdivisionScheme = "none"
                rel skel:skeleton = </Face/Stand>
                uniform token[] skel:blendShapes = ["Wide", "Smile", "Still"]
                rel skel:blendShapeTargets = [</Face/Mouth/Wide>, </Face/Mouth/Smile>, </Face/Mouth/Still>]
                def BlendShape "Wide" {
                    uniform vector3f[] offsets = [(0,0,1)]
                    uniform int[] pointIndices = [0]
                }
                def BlendShape "Smile" {
                    uniform vector3f[] offsets = [(0,0,1)]
                    uniform int[] pointIndices = [1]
                }
                def BlendShape "Still" {
                    uniform vector3f[] offsets = [(0,0,1)]
                    uniform int[] pointIndices = [2]
                }
            }
        }
        \(sibling)
        """
    }

    func testOnlyAgreeingActiveSkeletalSourcesNameTheCombinedTimeline() throws {
        let joints = jointScene(rootPose + "\nfloat3[] translations.timeSamples = { 11: [(7,0,0)] }")
        let shapes = morphScene(rest: "[0, 0, 0]", samples: "10: [0, 0, 0], 12: [1, 0, 0]")
            .replacingOccurrences(of: "#usda 1.0", with: "")
            .replacingOccurrences(of: "Face", with: "Other")
        func named(_ stage: String, _ label: String) -> String {
            stage.replacingOccurrences(of: "def SkelAnimation \"Talk\" {",
                                       with: "def SkelAnimation \"Talk\" (displayName = \"\(label)\") {")
        }
        func name(_ text: String) throws -> String {
            let file = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
            XCTAssertEqual(file.clips.count, 1)
            return try XCTUnwrap(file.clips.values.first?.name)
        }
        let first = named(joints, "Café") + "\n"
        XCTAssertEqual(try name(first + named(shapes, "Café")), "Café")
        XCTAssertEqual(try name(first + named(shapes, "Cafe\u{301}")), "Animation")
        XCTAssertEqual(try name(first + shapes), "Animation")
        XCTAssertEqual(try name(first + named(shapes, "Other")), "Animation")
        XCTAssertEqual(try name(named(joints, "   ")), "Animation")
        XCTAssertEqual(try name(named(jointScene(rootPose), "Still") + "\n" + named(shapes, "Smile")), "Smile")
    }

    func testConstantMorphSamplesOverrideOnlyMappedWeightsAtNumericTimes() throws {
        for (samples, frames) in [("11: [0.75, 0, 0.5]", [11, 11]), ("10: [0.75, 0, 0.5], 12: [0.75, 0, 0.5]", [10, 12])] {
            let text = morphScene(rest: "[0.25, 1, 0.5]", samples: samples)
            let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
            let mesh = try XCTUnwrap(doc.objects.values.compactMap { $0.kind.meshData }.first)
            XCTAssertTrue(doc.skeletons.isEmpty)
            XCTAssertNil(mesh.skinBinding)
            XCTAssertEqual(mesh.shapeKeys.map(\.name), ["Wide", "Smile", "Still"])
            XCTAssertEqual(mesh.shapeKeys.map(\.weight), [0.5, 0.25, 0])
            let clip = try XCTUnwrap(doc.clips.values.first)
            XCTAssertEqual([clip.startFrame, clip.endFrame], frames)
            XCTAssertEqual(clip.tracks.count, 1)
            XCTAssertEqual(clip.tracks.first?.keyframes.count, 1)
            try doc.validateActions()
            for time in [-1.0, 0, 10, 10.5, 11, 12, 40] {
                let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, tick: TimeClock.secondsToTicks(time / 24))
                XCTAssertEqual(mesh.shapeKeys.map { pose.shapeKeyWeights[$0.id] ?? $0.weight }, [0.5, 0.75, 0])
            }
        }
    }

    func testSparseAndVaryingMorphSamplesUseAnimationOrder() throws {
        for (samples, expected) in [
            ("11: [0.25]", [[0.0, 0.25, 0], [0, 0.25, 0], [0, 0.25, 0]]),
            ("10: [0.25, 1, 0], 12: [0.25, 0, 1]", [[0.0, 0.25, 0], [0.5, 0.25, 0], [1, 0.25, 0]])
        ] {
            let text = morphScene(rest: "[0.25, 1, 0.5]", samples: samples)
            let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
            let mesh = try XCTUnwrap(doc.objects.values.compactMap { $0.kind.meshData }.first)
            let clip = try XCTUnwrap(doc.clips.values.first)
            XCTAssertEqual(clip.tracks.count, 1)
            for (index, frame) in [10, 11, 12].enumerated() {
                let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, tick: clip.tick(atFrame: frame))
                XCTAssertEqual(mesh.shapeKeys.map { pose.shapeKeyWeights[$0.id] ?? $0.weight }, expected[index])
            }
        }
    }

    func testUnmappedMorphChangesDoNotExtendAnotherClip() throws {
        let lamp = """
        def RectLight "Lamp" {
            float inputs:intensity.timeSamples = { 10: 5, 12: 10 }
        }
        """
        for samples in ["-200000: [0.25, 0, 0.5], 200000: [0.25, 1, 0.5]", "200000: [0.250, 0, 0.50]"] {
            let text = morphScene(rest: "[0.25, 0, 0.5]", samples: samples, sibling: lamp)
            let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
            let clip = try XCTUnwrap(doc.clips.values.first)
            XCTAssertEqual([clip.startFrame, clip.endFrame], [10, 12])
            XCTAssertEqual(clip.tracks.count, 1)
        }
        let long = morphScene(rest: "[0.25, 0, 0.5]", samples: "0: [0.5, 0, 0.5], 200000: [0.5, 0, 0.5]")
        let limited = try USDImporter.importUSD(data: Data(long.utf8))
        XCTAssertTrue(limited.snapshot.clips.isEmpty)
        XCTAssertTrue(limited.warnings.contains { $0.contains("100,000 frames") })
    }

    func testConstantCameraSamplesKeepUntimedOptics() throws {
        let text = """
        #usda 1.0
        ( metersPerUnit = 0.5 )
        def Camera "Lens" {
            float focalLength = 35
            float focalLength.timeSamples = { 11: 70 }
            float horizontalAperture = 36
            float horizontalAperture.timeSamples = { 10: 18, 12: 18 }
            float horizontalApertureOffset = 0
            float horizontalApertureOffset.timeSamples = { 11: 4.5 }
            float verticalApertureOffset = 0
            float verticalApertureOffset.timeSamples = { 11: -2.25 }
            float focusDistance = 4
            float focusDistance.timeSamples = { 11: 9 }
            float fStop = 2
            float fStop.timeSamples = { 11: 4 }
        }
        """
        let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        let lens = try XCTUnwrap(doc.objects.values.first), camera = try XCTUnwrap(lens.kind.cameraData)
        guard case .perspective(let focal) = camera.projection else { return XCTFail("Expected a perspective camera") }
        XCTAssertEqual(focal, 35)
        XCTAssertEqual(camera.optics.sensorWidthMM, 36)
        XCTAssertEqual([camera.optics.shiftX, camera.optics.shiftY], [0, 0])
        XCTAssertEqual(camera.optics.focus?.distance, 2)
        XCTAssertEqual(camera.optics.focus?.fStop, 2)
        let clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual([clip.startFrame, clip.endFrame], [10, 12])
        XCTAssertEqual(doc.propertyAnimation?.curves.count, 4)
        try doc.propertyAnimation?.validate(in: doc)
        for time in [0.0, 10, 10.5, 11, 12, 40] {
            let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, tick: TimeClock.secondsToTicks(time / 24))
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: pose)
            let optics = CameraOptics.evaluated(camera.optics, of: lens.id, pose: pose, worldMatrices: worlds)
            // OpenUSD resolves a 70 mm lens on an 18 mm aperture at every numeric time.
            XCTAssertEqual(pose.cameraFocalLengths[lens.id], 140)
            XCTAssertEqual([optics.shiftX, optics.shiftY], [0.25, -0.125])
            XCTAssertEqual(optics.focus?.distance, 4.5)
            XCTAssertEqual(optics.focus?.fStop, 4)
        }
    }

    func testSingleLensCurveRespectsAuthoredRange() throws {
        let text = """
        #usda 1.0
        (
            startTimeCode = 10
            endTimeCode = 12
        )
        def Camera "Lens" {
            float focusDistance = 4
            float fStop = 2
            float fStop.timeSamples = { 40: 4 }
        }
        """
        let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        let clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual([clip.startFrame, clip.endFrame], [10, 12])
        XCTAssertTrue(clip.tracks.isEmpty)
        let curve = try XCTUnwrap(doc.propertyAnimation?.curves.first)
        XCTAssertEqual(curve.keys.count, 1)
        let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, tick: clip.tick(atFrame: 11))
        XCTAssertEqual(pose.propertyValues[curve.target], 4)
    }

    func testConstantLampSamplesCombineIntensityAndExposure() throws {
        for (power, stops) in [("inputs:intensity", "inputs:exposure"), ("inputs:intensity", "exposure"), ("intensity", "inputs:exposure"), ("intensity", "exposure")] {
            let text = """
            #usda 1.0
            def RectLight "Lamp" {
                float \(power) = 5
                float \(power).timeSamples = { 10: 20, 12: 20 }
                float \(stops) = 1
                float \(stops).timeSamples = { 11: 2 }
            }
            """
            let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
            let lamp = try XCTUnwrap(doc.objects.values.first), clip = try XCTUnwrap(doc.clips.values.first)
            XCTAssertEqual(lamp.kind.lightData?.intensity, 10)
            XCTAssertEqual([clip.startFrame, clip.endFrame], [10, 12])
            XCTAssertEqual(clip.tracks.first?.keyframes.count, 1)
            for time in [0.0, 10, 10.5, 11, 12, 40] {
                let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, tick: TimeClock.secondsToTicks(time / 24))
                XCTAssertEqual(pose.lightIntensities[lamp.id], 80)
            }
        }
    }

    func testOnlyEffectiveCameraAndLightInputsSetMotionBounds() throws {
        let text = """
        #usda 1.0
        def Camera "Fixed" {
            float focalLength = 35
            float focalLength.timeSamples = { -200000: 35.0, 200000: 35e0 }
            float verticalAperture.timeSamples = { 0: 20, 200000: 30 }
            float fStop = 0
            float focusDistance.timeSamples = { 1: 4, 200000: 9 }
        }
        def Camera "Ortho" {
            token projection = "orthographic"
            float focalLength.timeSamples = { 1: 25, 200000: 50 }
            float horizontalApertureOffset = 0
            float horizontalAperture.timeSamples = { 1: 18, 200000: 36 }
        }
        def RectLight "FixedPower" {
            float inputs:intensity = 5
            float inputs:intensity.timeSamples = { 200000: 10 }
            float inputs:exposure = 1
            float inputs:exposure.timeSamples = { 0: 0 }
        }
        def RectLight "Lamp" {
            float intensity.timeSamples = { 0: 3, 200000: 7 }
            float inputs:width.timeSamples = { 1: 4, 200000: 8 }
            float inputs:intensity = 5
            float inputs:exposure = 1
            float inputs:exposure.timeSamples = { 11: 2 }
        }
        """
        let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        let lamp = try XCTUnwrap(doc.objects.values.first { $0.name == "Lamp" }), clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual([clip.startFrame, clip.endFrame], [11, 11])
        XCTAssertEqual(clip.tracks.count, 1)
        let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, tick: clip.tick(atFrame: 11))
        XCTAssertEqual(pose.lightIntensities[lamp.id], 20)

        let long = text.replacingOccurrences(of: "11: 2", with: "11: 2, 200000: 2")
        let limited = try USDImporter.importUSD(data: Data(long.utf8))
        XCTAssertTrue(limited.snapshot.clips.isEmpty)
        XCTAssertTrue(limited.warnings.contains { $0.contains("100,000 frames") })
    }

    func testConstantOrientOverridesOnlyNumericTimes() throws {
        for (times, frameCount) in [("11: (1, 0, 0, 0)", 1), ("10: (1, 0, 0, 0), 12: (1, 0, 0, 0)", 3)] {
            for first in [true, false] {
                let ops = first ? ["xformOp:orient", "xformOp:rotateXYZ"] : ["xformOp:rotateXYZ", "xformOp:orient"]
                let text = """
                #usda 1.0
                def RectLight "Lamp" {
                    quatd xformOp:orient = (0, 0, 0, 1)
                    quatd xformOp:orient.timeSamples = { \(times) }
                    double3 xformOp:rotateXYZ = (0, 90, 0)
                    uniform token[] xformOpOrder = \(ops)
                }
                """
                let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
                let lamp = try XCTUnwrap(doc.objects.values.first)
                let turn = Quatd(axis: [0, 1, 0], angleDegrees: 90), z = Quatd(x: 0, y: 0, z: 1, w: 0)
                let rest = Transform(rotation: first ? z * turn : turn * z).matrix
                for i in 0..<3 { XCTAssertLessThan(simd_distance(lamp.transform.matrix[i], rest[i]), 1e-12) }
                let clip = try XCTUnwrap(doc.clips.values.first)
                XCTAssertEqual(clip.tracks.count, 1)
                XCTAssertEqual(clip.tracks.first?.keyframes.count, 1)
                XCTAssertEqual(clip.frameCount, frameCount)
                let expected = Transform(rotation: turn).matrix
                for time in [-1.0, 0, 10, 10.5, 11, 12, 30] {
                    let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, tick: TimeClock.secondsToTicks(time / 24), quality: .full)
                    let actual = try XCTUnwrap(packet.worldMatrices[lamp.id])
                    for i in 0..<3 { XCTAssertLessThan(simd_distance(actual[i], expected[i]), 1e-12, "Time \(time)") }
                }
            }
        }
    }

    func testConstantSampleOnParentOrChildKeepsSeparateLight() throws {
        for movingParent in [true, false] {
            let parentTimes = movingParent ? "10: (1, 2, 3), 12: (5, 2, 3)" : "11: (-3, 2, 3)"
            let childTimes = movingParent ? "11: (0, 8, 0)" : "10: (0, 0, 0), 12: (0, 8, 0)"
            let text = """
            #usda 1.0
            def Xform "Parent" {
                double3 xformOp:translate = (1, 2, 3)
                double3 xformOp:translate.timeSamples = { \(parentTimes) }
                uniform token[] xformOpOrder = ["xformOp:translate"]
                def RectLight "Child" {
                    double3 xformOp:translate = (0, 0, 0)
                    double3 xformOp:translate.timeSamples = { \(childTimes) }
                    uniform token[] xformOpOrder = ["xformOp:translate"]
                }
            }
            """
            let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
            let parent = try XCTUnwrap(doc.objects.values.first { $0.name == "Parent" })
            let child = try XCTUnwrap(doc.objects.values.first { $0.name == "Child" })
            XCTAssertEqual(child.parentID, parent.id)
            XCTAssertNotNil(child.kind.lightData)
            XCTAssertEqual(parent.transform.translation, [1, 2, 3])
            XCTAssertEqual(child.transform.translation, .zero)
            let clip = try XCTUnwrap(doc.clips.values.first)
            XCTAssertEqual([clip.startFrame, clip.endFrame], [10, 12])
            let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, frame: 11, quality: .full)
            let base = try XCTUnwrap(packet.worldMatrices[parent.id])
            let lamp = try XCTUnwrap(packet.worldMatrices[child.id])
            XCTAssertEqual(base.transformPoint(.zero), movingParent ? [3, 2, 3] : [-3, 2, 3])
            XCTAssertEqual(lamp.transformPoint(.zero), movingParent ? [3, 10, 3] : [-3, 6, 3])
        }
    }

    func testOnlyActiveTransformOpsSetUnspecifiedClipRange() throws {
        let text = """
        #usda 1.0
        def RectLight "Lamp" {
            double3 xformOp:translate:unused = (0, 0, 0)
            double3 xformOp:translate:unused.timeSamples = { 200000: (0, 0, 9) }
            double3 xformOp:translate:discarded.timeSamples = { -20: (1, 0, 0), 0: (2, 0, 0) }
            double3 xformOp:translate = (0, 0, 0)
            double3 xformOp:translate.timeSamples = { 10: (1, 0, 0), 12: (5, 0, 0) }
            double3 xformOp:translate:offset = (0, 0, 0)
            double3 xformOp:translate:offset.timeSamples = { 40: (0, 3, 0) }
            uniform token[] xformOpOrder = ["xformOp:translate:discarded", "!resetXformStack!", "xformOp:translate", "!invert!xformOp:translate:offset"]
        }
        """
        let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        let lamp = try XCTUnwrap(doc.objects.values.first)
        let clip = try XCTUnwrap(doc.clips.values.first)
        XCTAssertEqual([clip.startFrame, clip.endFrame], [10, 40])
        let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, tick: clip.tick(atFrame: 11))
        XCTAssertEqual(try XCTUnwrap(pose.objectTransforms[lamp.id]).translation, [3, -3, 0])

        // The same large timestamp on an active operation must still hit the frame limit.
        let long = text.replacingOccurrences(of: "40: (0, 3, 0)", with: "200000: (0, 3, 0)")
        let limited = try USDImporter.importUSD(data: Data(long.utf8))
        XCTAssertTrue(limited.snapshot.clips.isEmpty)
        XCTAssertTrue(limited.warnings.contains { $0.contains("100,000 frames") })
    }

    func testEquivalentDefaultAndSampleKeepStaticLightFolded() throws {
        let text = """
        #usda 1.0
        def Xform "Parent" {
            def RectLight "Child" {
                double3 xformOp:translate = (0, 0, 0)
                double3 xformOp:translate.timeSamples = { 11: (0.0,0.0,0.0) }
                uniform token[] xformOpOrder = ["xformOp:translate"]
            }
        }
        """
        let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        XCTAssertTrue(doc.clips.isEmpty)
        XCTAssertEqual(doc.objects.count, 1)
        XCTAssertNotNil(doc.objects.values.first?.kind.lightData)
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
