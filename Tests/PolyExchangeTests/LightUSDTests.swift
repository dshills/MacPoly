import PolyCore
import PolyEvaluation
import simd
@testable import PolyExchange
import XCTest

final class LightUSDTests: XCTestCase {
    private func scene(_ lights: [(String, LightData)]) throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        for (name, light) in lights {
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .light(light))
            scene = try DocumentReducer.apply(command: .addObject(object: object, mesh: nil), to: scene, selection: SelectionState()).get().snapshot
        }
        return scene
    }

    func testRoundAreaLightsBecomeDisks() throws {
        let area = LightKind.area(width: 2, height: 1)
        let text = try USDExporter.exportUSDA(snapshot: scene([("Round", .init(kind: .area(width: 3, height: 3), shaping: .init(outline: .ellipse)))]), options: .init()).0
        XCTAssertTrue(text.contains("def DiskLight") && text.contains("inputs:radius = 1.5"))
        XCTAssertFalse(text.contains("def RectLight") || text.contains("inputs:width"))
        let oval = try USDExporter.exportUSDA(snapshot: scene([("Oval", .init(kind: area, shaping: .init(outline: .ellipse)))]), options: .init()).0
        XCTAssertTrue(oval.contains("inputs:radius = 1\n") && oval.contains("double3 xformOp:scale = (1, 0.5, 1)"), oval)
        let plain = try USDExporter.exportUSDA(snapshot: scene([("Panel", .init(kind: area))]), options: .init()).0
        XCTAssertTrue(plain.contains("def RectLight") && plain.contains("inputs:width = 2") && !plain.contains("DiskLight"))
    }

    private func rig(_ light: LightData, parent: Transform = .identity, panel: Transform) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        let root = doc.rootCollectionID
        let mount = SceneObject(name: "Mount", collectionID: root, transform: parent, kind: .empty)
        let lamp = SceneObject(name: "Panel", collectionID: root, parentID: mount.id, transform: panel, kind: .light(light))
        // A sibling of the USD Light prim must still inherit the full object transform.
        let marker = SceneObject(name: "Marker", collectionID: root, parentID: lamp.id,
                                 transform: Transform(translation: [1, 2, 3]), kind: .light(.init(kind: .point)))
        for object in [mount, lamp, marker] {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[root]?.objectIDs.append(object.id)
        }
        return doc
    }

    // Compose the actual authored ops without converting the light through the importer.
    private func checkArea(_ doc: DocumentSnapshot, options: USDExportOptions = .init(), frames: [Int] = []) throws {
        let result = try USDExporter.exportUSDA(snapshot: doc, options: options)
        let layer = try USDReader(Data(result.usdaString.utf8))
        let reader = USDSceneBuilder(layer: layer, images: [:], usesCopies: false, name: "Area", warnings: [])
        let mount = try XCTUnwrap(reader.locate("/Scene/Mount"))
        let panel = try XCTUnwrap(reader.locate("/Scene/Mount/Panel"))
        let source = try XCTUnwrap(reader.locate("/Scene/Mount/Panel/Light"))
        let lampID = doc.objectOrder[1]
        let disk = doc.objects[lampID]?.kind.lightData?.shaping.outline == .ellipse
        XCTAssertEqual(source.type, disk ? "DiskLight" : "RectLight")
        let width = try XCTUnwrap(reader.number(source, disk ? "inputs:radius" : "inputs:width")) * (disk ? 2 : 1)
        let height = disk ? width : try XCTUnwrap(reader.number(source, "inputs:height"))
        for frame in [nil] + frames.map(Optional.some) {
            let time = frame.map { Double($0) }
            let packet = SceneEvaluator().evaluate(snapshot: doc, frame: frame ?? options.currentPoseFrame ?? 0, quality: .full)
            let light = try XCTUnwrap(packet.lights.first { $0.objectID == lampID })
            let base = reader.placement(mount, at: time).matrix * reader.placement(panel, at: time).matrix
            let world = base * reader.placement(source, at: time).matrix
            XCTAssertLessThan(simd_distance(world.transformPoint(.zero), light.worldPosition), 1e-8)
            XCTAssertLessThan(simd_distance(world.transformDirection([width, 0, 0]), light.worldRight * light.areaWidth), 1e-8)
            XCTAssertLessThan(simd_distance(world.transformDirection([0, height, 0]), light.worldUp * light.areaHeight), 1e-8)
            XCTAssertLessThan(simd_distance(world.transformDirection([0, 0, -1]), light.worldDirection), 1e-8)
            if options.selectedObjectIDs == nil {
                let marker = try XCTUnwrap(reader.locate("/Scene/Mount/Panel/Marker"))
                let point = try XCTUnwrap(reader.locate("/Scene/Mount/Panel/Marker/Light"))
                XCTAssertNil(point.property("xformOp:scale"))
                let actual = base * reader.placement(marker, at: time).matrix
                let expected = try XCTUnwrap(packet.worldMatrices[doc.objectOrder[2]])
                for column in 0..<4 { XCTAssertLessThan(simd_distance(actual[column], expected[column]), 1e-8) }
            }
        }
    }

    func testAreaDimensionsIgnoreSignedScale() throws {
        for outline: LightOutline in [.rectangle, .ellipse] {
            for height in [2.5, 1.5] {
                let light = LightData(kind: .area(width: 2.5, height: height), shaping: .init(outline: outline))
                for scale: SIMD3<Double> in [.one, [2, 0.5, 1.25], [-2, 0.5, -1.25], [2, -0.5, 1.25]] {
                    try checkArea(rig(light, panel: Transform(translation: [3, 1, -2], scale: scale)))
                }
            }
        }
    }

    func testScaledParentAndRotatedPanelKeepEvaluatedAxes() throws {
        let parent = Transform(translation: [1, 2, 3], rotation: .fromEulerXYZDegrees([10, 20, 30]), scale: [2, -0.5, 1.25])
        let panel = Transform(translation: [3, 1, -2], rotation: .fromEulerXYZDegrees([0, 0, 45]), scale: [-1, 2, 1])
        for outline: LightOutline in [.rectangle, .ellipse] {
            let doc = rig(.init(kind: .area(width: 3, height: 1), shaping: .init(outline: outline)), parent: parent, panel: panel)
            try checkArea(doc)
            try checkArea(doc, options: .init(selectedObjectIDs: [doc.objectOrder[1]]))
        }
    }

    func testTinyStaticPanelTurnsKeepSignedAxesAndCameraSibling() throws {
        let tiny = Quatd(axis: [0, 1, 0], angleRadians: 1e-8)
        let oblique = Quatd(axis: [2, -3, 4], angleRadians: -1e-7)
        for sign: Double in [-1, 1] {
            let parent = Transform(translation: [1, 2, 3], rotation: .fromEulerXYZDegrees([10, 20, 30]),
                                   scale: [sign * 2e-6, 1e-5, 1])
            for turn in [tiny, oblique.negated, Quatd(axis: [0, 0, 1], angleDegrees: 45)] {
                let panel = Transform(translation: [3, 1, -2], rotation: turn, scale: [-1, 2, 1])
                var doc = rig(.init(kind: .area(width: 2.5, height: 1.5)), parent: parent, panel: panel)
                let cameraID = doc.objectOrder[2]
                doc.objects[cameraID]?.kind = .camera(CameraData())
                doc.objects[cameraID]?.transform.rotation = tiny
                let pre = USDExporter.preflightUSDExport(snapshot: doc)
                XCTAssertFalse(pre.isBlocked)
                XCTAssertTrue(pre.requiredLossCodes.isEmpty)
                let data = Data(try USDExporter.exportUSDA(snapshot: doc).usdaString.utf8)
                let layer = try USDReader(data)
                let reader = USDSceneBuilder(layer: layer, images: [:], usesCopies: false, name: "Area", warnings: [])
                let mount = try XCTUnwrap(reader.locate("/Scene/Mount"))
                let node = try XCTUnwrap(reader.locate("/Scene/Mount/Panel"))
                let source = try XCTUnwrap(reader.locate("/Scene/Mount/Panel/Light"))
                let camera = try XCTUnwrap(reader.locate("/Scene/Mount/Panel/Marker"))
                XCTAssertNotNil(reader.locate("/Scene/Mount/Panel/Marker/Camera"))
                XCTAssertNotNil(camera.property("xformOp:orient"))
                // The native quaternion reader alone would also pass the broken OpenUSD case.
                let op = turn == tiny || turn == oblique.negated ? "xformOp:rotateXYZ" : "xformOp:orient"
                XCTAssertEqual(reader.words(node, "xformOpOrder"), ["xformOp:translate", op, "xformOp:scale"])
                XCTAssertNotNil(node.property(op))

                let base = try XCTUnwrap(reader.placement(mount).exact)
                XCTAssertEqual(base.scale, parent.scale)
                let world = base.matrix * reader.placement(node).matrix
                let lamp = world * reader.placement(source).matrix
                let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full)
                let light = try XCTUnwrap(packet.lights.first { $0.objectID == doc.objectOrder[1] })
                let width = try XCTUnwrap(reader.number(source, "inputs:width"))
                let height = try XCTUnwrap(reader.number(source, "inputs:height"))
                XCTAssertLessThan(simd_distance(lamp.transformDirection([width, 0, 0]), light.worldRight * light.areaWidth), 1e-8)
                XCTAssertLessThan(simd_distance(lamp.transformDirection([0, height, 0]), light.worldUp * light.areaHeight), 1e-8)
                XCTAssertLessThan(simd_distance(lamp.transformDirection([0, 0, -1]), light.worldDirection), 1e-8)
                let cameraWorld = world * reader.placement(camera).matrix
                let expected = try XCTUnwrap(packet.worldMatrices[cameraID])
                let reopened = try USDImporter.importUSD(data: data).snapshot
                let imported = SceneEvaluator().evaluate(snapshot: reopened, frame: 0, quality: .full)
                let area = try XCTUnwrap(imported.lights.first)
                XCTAssertLessThan(simd_distance(area.worldPosition, light.worldPosition), 1e-10)
                XCTAssertLessThan(simd_distance(area.worldRight, light.worldRight), 1e-10)
                XCTAssertLessThan(simd_distance(area.worldUp, light.worldUp), 1e-10)
                XCTAssertLessThan(simd_distance(area.worldDirection, light.worldDirection), 1e-10)
                let local = try XCTUnwrap(reopened.objects.values.first { $0.name == "Panel" }).transform.matrix
                for i in 0..<4 {
                    XCTAssertLessThan(simd_distance(cameraWorld[i], expected[i]), 1e-10)
                    XCTAssertLessThan(simd_distance(local[i], panel.matrix[i]), 1e-12)
                }
            }
        }
    }

    private func importedPanel(_ ops: String) throws -> Transform {
        let text = """
        #usda 1.0
        (
            metersPerUnit = 1
            upAxis = "Y"
        )
        def RectLight "Panel" {
            \(ops)
        }
        """
        let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        return try XCTUnwrap(doc.objects.values.first { $0.name == "Panel" }).transform
    }

    func testSignedScaleAtMinimumSurvivesXYZRotation() throws {
        // At 124° the length computed from a rotated 1e-6 column can round below
        // the legal minimum. Retain the signed components of an ordinary TRS.
        for sign: Double in [-1, 1] {
            for y in [4e-6, 124.0] {
                let x = sign * Transform.minScaleMagnitude
                let panel = try importedPanel("""
                double3 xformOp:translate = (3, 1, -2)
                double3 xformOp:rotateXYZ = (0, \(y), 0)
                double3 xformOp:scale = (\(x), -2, 1)
                uniform token[] xformOpOrder = ["xformOp:translate", "xformOp:rotateXYZ", "xformOp:scale"]
                """)
                XCTAssertEqual(panel.translation, [3, 1, -2])
                XCTAssertEqual(panel.scale, [x, -2, 1])
                let expected = Quatd(axis: [0, 1, 0], angleDegrees: y).toMatrix3x3()
                XCTAssertLessThan(simd_distance(panel.rotation.toMatrix3x3()[0], expected[0]), 1e-12)
            }
            let mixed = try importedPanel("""
            double3 xformOp:scale = (0, \(sign * 5e-7), \(sign * 2e-6))
            uniform token[] xformOpOrder = ["xformOp:scale"]
            """)
            XCTAssertEqual(mixed.scale, [1e-5, sign * 1e-5, sign * 2e-6])
        }
    }

    func testAdjacentRotationsPreserveMinimumScaleInBothOrders() throws {
        let z = Quatd(x: 0, y: 0, z: 1, w: 0)
        let y = Quatd(axis: [0, 1, 0], angleDegrees: 124)
        for x in [-1e-6, 1e-6] {
            for first in [true, false] {
                let ops = first ? ["orient", "rotateXYZ"] : ["rotateXYZ", "orient"]
                let panel = try importedPanel("""
                quatd xformOp:orient = (0, 0, 0, 1)
                double3 xformOp:rotateXYZ = (0, 124, 0)
                double3 xformOp:scale = (\(x), 1, 1)
                uniform token[] xformOpOrder = ["xformOp:\(ops[0])", "xformOp:\(ops[1])", "xformOp:scale"]
                """)
                let expected = (first ? z * y : y * z).toMatrix3x3()
                XCTAssertEqual(panel.scale, [x, 1, 1])
                for i in 0..<3 {
                    XCTAssertLessThan(simd_distance(panel.rotation.toMatrix3x3()[i], expected[i]), 1e-12)
                }
            }
        }
    }

    func testCombinedRotationsAndScaleMatchMatrix() throws {
        // Z quarter turn after an X quarter turn. Both operations must contribute.
        for x in [-2.0, -1e-5, -2e-6, -1e-6, 1e-6, 2e-6, 1e-5, 2.0] {
            let combined = try importedPanel("""
            quatd xformOp:orient = (0.7071067811865476, 0, 0, 0.7071067811865476)
            double3 xformOp:rotateXYZ = (90, 0, 0)
            double3 xformOp:scale = (\(x), 2, 1)
            uniform token[] xformOpOrder = ["xformOp:orient", "xformOp:rotateXYZ", "xformOp:scale"]
            """)
            let matrix = try importedPanel("""
            matrix4d xformOp:transform = ((0, \(x), 0, 0), (0, 0, 2, 0), (1, 0, 0, 0), (0, 0, 0, 1))
            uniform token[] xformOpOrder = ["xformOp:transform"]
            """)
            XCTAssertEqual(matrix.scale.x, x, accuracy: 1e-15)
            for i in 0..<4 {
                XCTAssertLessThan(simd_distance(combined.matrix[i], matrix.matrix[i]), 1e-12)
            }
        }
    }

    func testSmallSignedScaleSamplesSurviveImport() throws {
        for sign: Double in [-1, 1] {
            let text = """
            #usda 1.0
            (
                metersPerUnit = 1
                upAxis = "Y"
                timeCodesPerSecond = 24
                framesPerSecond = 24
            )
            def Xform "Mount" {
                double3 xformOp:scale.timeSamples = { 0: (\(sign * 2e-6), 1, 1), 2: (\(sign * 8e-6), 1, 1) }
                uniform token[] xformOpOrder = ["xformOp:scale"]
                def RectLight "Light" {}
            }
            """
            let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
            let clip = try XCTUnwrap(doc.clips.values.first)
            let id = try XCTUnwrap(doc.objects.values.first { $0.name == "Mount" }).id
            for (frame, scale) in [2e-6, 5e-6, 8e-6].enumerated() {
                let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, frame: frame, quality: .full)
                let m = try XCTUnwrap(packet.worldMatrices[id])
                XCTAssertEqual(m[0].x, sign * scale, accuracy: 1e-14)
            }
        }
    }

    func testMinimumScaleDoesNotChangeReflectionDuringUSDRotation() throws {
        // At 124° the rotated X column measures just under the minimum in Double.
        let parent = Transform(translation: [3, -2, 1], rotation: .fromEulerXYZDegrees([12, 35, -72])).matrix
        let scale = SIMD3<Double>(-1e-6, 2, 1)
        for (kind, order) in [
            ("pivot", ["translate", "translate:pivot", "orient", "rotateXYZ", "scale", "!invert!xformOp:translate:pivot"]),
            ("inverse", ["translate", "orient", "!invert!xformOp:orient", "rotateXYZ", "scale"]),
            ("reset", ["!resetXformStack!", "translate", "orient", "rotateXYZ", "scale"]),
            ("suffix", ["translate", "orient", "orient:second", "scale"])
        ] {
            let ops = order.map { $0.hasPrefix("!") ? $0 : "xformOp:" + $0 }
            let text = """
            #usda 1.0
            (
                metersPerUnit = 1
                upAxis = "Y"
                framesPerSecond = 24
                timeCodesPerSecond = 24
                startTimeCode = 0
                endTimeCode = 2
            )
            def Xform "Parent" {
                double3 xformOp:translate = (3, -2, 1)
                double3 xformOp:rotateXYZ = (12, 35, -72)
                double3 xformOp:scale = (1, 1, 1)
                uniform token[] xformOpOrder = ["xformOp:translate", "xformOp:rotateXYZ", "xformOp:scale"]
                def Xform "Child" {
                    double3 xformOp:translate = (0.2, 0.5, -1)
                    double3 xformOp:translate:pivot = (0.7, -0.2, 0.1)
                    quatd xformOp:orient = (1, 0, 0, 0)
                    double3 xformOp:rotateXYZ = (0, 0, 0)
                    double3 xformOp:rotateXYZ.timeSamples = { 0: (0, 0, 0), 1: (0, 124, 0), 2: (0, 0, 0) }
                    quatd xformOp:orient:second = (1, 0, 0, 0)
                    quatd xformOp:orient:second.timeSamples = {
                        0: (1, 0, 0, 0), 1: (0.46947156278589086, 0, 0.8829475928589269, 0), 2: (1, 0, 0, 0)
                    }
                    double3 xformOp:scale = (-1e-6, 2, 1)
                    uniform token[] xformOpOrder = \(ops)
                    def RectLight "Panel" {}
                }
            }
            """
            let result = try USDImporter.importUSD(data: Data(text.utf8))
            let doc = result.snapshot, clip = try XCTUnwrap(doc.clips.values.first)
            let child = try XCTUnwrap(doc.objects.values.first { $0.name == "Child" })
            XCTAssertEqual(child.transform.scale, scale, kind)
            XCTAssertFalse(clip.tracks.contains { $0.target == .objectScale(child.id) }, kind)
            XCTAssertFalse(result.warnings.contains { $0.contains("Slanted scale") }, kind)
            let pivot: SIMD3<Double> = kind == "pivot" ? [0.7, -0.2, 0.1] : .zero
            let base = kind == "reset" ? matrix_identity_double4x4 : parent
            func world(_ angle: Double) -> simd_double4x4 {
                let turn = Quatd(axis: [0, 1, 0], angleDegrees: angle)
                let local = Transform(translation: [0.2, 0.5, -1] + pivot, rotation: turn, scale: scale)
                return base * local.matrix * Transform(translation: -pivot).matrix
            }
            for (half, angle) in [0.0, 62, 124, 62, 0].enumerated() {
                let tick = TimeClock.secondsToTicks(Double(half) / 48)
                let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, tick: tick, quality: .full)
                XCTAssertFalse(packet.diagnostics.contains { $0.code == "ANIM_SCALE_ZERO_CROSSING" }, kind)
                let actual = try XCTUnwrap(packet.worldMatrices[child.id])
                var expected = world(angle)
                // The pivot's arc is sampled as linear translation between frames.
                if kind == "pivot" && half % 2 == 1 { expected[3] = (world(0)[3] + world(124)[3]) * 0.5 }
                for i in 0..<4 {
                    XCTAssertLessThan(simd_distance(actual[i], expected[i]), 1e-12, "\(kind), half frame \(half), column \(i)")
                }
            }
        }
    }

    func testResetReflectionStaysOnOneAxisAsParentScaleChanges() throws {
        let text = """
        #usda 1.0
        def Xform "Parent" {
            double3 xformOp:scale.timeSamples = { 0: (1, 1, 1), 1: (0.5, 0.5, 0.5), 2: (1, 1, 1) }
            uniform token[] xformOpOrder = ["xformOp:scale"]
            def RectLight "Panel" {
                double3 xformOp:scale = (2, -1e-6, 1)
                uniform token[] xformOpOrder = ["!resetXformStack!", "xformOp:scale"]
            }
        }
        """
        let doc = try USDImporter.importUSD(data: Data(text.utf8)).snapshot
        let clip = try XCTUnwrap(doc.clips.values.first)
        let panel = try XCTUnwrap(doc.objects.values.first { $0.name == "Panel" })
        for frame in 0...2 {
            let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, frame: frame, quality: .full)
            XCTAssertFalse(packet.diagnostics.contains { $0.code == "ANIM_SCALE_ZERO_CROSSING" })
            let world = try XCTUnwrap(packet.worldMatrices[panel.id])
            XCTAssertEqual(world[0].x, 2, accuracy: 1e-12)
            XCTAssertEqual(world[1].y, -1e-6, accuracy: 1e-15)
        }
    }

    func testUSDScaleRecoveryRequiresARepresentableLocalTransform() throws {
        let mixed = try importedPanel("""
        double3 xformOp:translate:pivot = (1, 2, 3)
        double3 xformOp:scale = (-5e-7, 2e-6, 1)
        uniform token[] xformOpOrder = ["xformOp:translate:pivot", "xformOp:scale", "!invert!xformOp:translate:pivot"]
        """)
        XCTAssertEqual(mixed.scale, [-1e-5, 2e-6, 1])

        let text = """
        #usda 1.0
        def Xform "Parent" {
            double3 xformOp:scale = (2, 1, 3)
            uniform token[] xformOpOrder = ["xformOp:scale"]
            def RectLight "Panel" {
                double3 xformOp:rotateXYZ = (0, 0, 45)
                double3 xformOp:scale = (1, 2, 1)
                uniform token[] xformOpOrder = ["!resetXformStack!", "xformOp:rotateXYZ", "xformOp:scale"]
            }
        }
        """
        let result = try USDImporter.importUSD(data: Data(text.utf8))
        XCTAssertTrue(result.warnings.contains { $0.contains("Slanted scale") })
    }

    func testTinyAreaAncestorUsesXYZOnlyForStaticExport() throws {
        let turn = Quatd(axis: [-2, 5, 1], angleRadians: 1e-8)
        let width = Double(Float(5.3))
        var doc = rig(.init(kind: .area(width: width, height: 2), shaping: .init(outline: .ellipse)),
                      parent: Transform(rotation: turn), panel: .identity)
        let mount = doc.objectOrder[0]
        let selected = USDExportOptions(selectedObjectIDs: [doc.objectOrder[1]])
        try checkArea(doc, options: selected)
        let text = try USDExporter.exportUSDA(snapshot: doc, options: selected).usdaString
        XCTAssertTrue(text.contains("double3 xformOp:rotateXYZ = "))
        XCTAssertTrue(text.contains("quatd xformOp:orient = (1, 0, 0, 0)"))

        var clip = AnimationClip(name: "Turn", fps: 24, startFrame: 0, endFrame: 4)
        clip.tracks = [.init(target: .objectRotation(mount), keyframes: [
            .init(tick: 0, value: .quat(turn)),
            .init(tick: clip.endTick, value: .quat(.fromEulerXYZDegrees([10, 20, 30])))])]
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        let animated = try USDExporter.exportUSDA(snapshot: doc, options: selected).usdaString
        XCTAssertTrue(animated.contains("quatd xformOp:orient.timeSamples"))
        XCTAssertFalse(animated.contains("xformOp:rotateXYZ"))
        try checkArea(doc, options: selected, frames: [0, 2, 4])
    }

    func testAreaMotionKeepsRigidTravelAndRefusesChangingSizeEvenWithApprovals() throws {
        let parent = Transform(scale: [2, 0.5, 1.25])
        var doc = rig(.init(kind: .area(width: 2.5, height: 1), shaping: .init(outline: .ellipse)),
                      parent: parent, panel: Transform(translation: [1, 2, 3]))
        let mount = doc.objectOrder[0], panel = doc.objectOrder[1]
        var clip = AnimationClip(name: "Travel", fps: 24, startFrame: 0, endFrame: 4)
        let turn = [Keyframe(tick: 0, value: .quat(.identity)),
                    Keyframe(tick: clip.endTick, value: .quat(.fromEulerXYZDegrees([0, 30, 0])))]
        clip.tracks = [.init(target: .objectRotation(mount), keyframes: turn)]
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        try checkArea(doc, frames: [0, 2, 4])

        let options = USDExportOptions(approvedLosses: Set(ExchangeLossCode.allCases))
        func rejected(_ changed: DocumentSnapshot) {
            let report = USDExporter.preflightUSDExport(snapshot: changed, options: options)
            XCTAssertTrue(report.errors.contains { $0.code == "exchange.usd.areaMotion" && $0.targetEntity == panel.uuidString })
            XCTAssertThrowsError(try USDExporter.exportUSDA(snapshot: changed, options: options))
        }
        clip.tracks = [.init(target: .objectRotation(panel), keyframes: turn)]
        doc.clips[clip.id] = clip
        rejected(doc)
        for id in [mount, panel] {
            clip.tracks = [.init(target: .objectScale(id), keyframes: [
                .init(tick: 0, value: .vec3(.one)), .init(tick: clip.endTick, value: .vec3([2, 1, 1]))])]
            doc.clips[clip.id] = clip
            rejected(doc)
            try checkArea(doc, options: .init(currentPoseFrame: 2, approvedLosses: [.animation]))
            // A transform-only ancestor has no light payload to compensate.
            let selected = USDExportOptions(selectedObjectIDs: [doc.objectOrder[2]])
            XCTAssertNoThrow(try USDExporter.exportUSDA(snapshot: doc, options: selected))
        }
    }

    func testUnwritableAreaScaleBlocksPreflightAndWriting() throws {
        // The reciprocal of this otherwise finite scale would serialize as zero.
        let doc = rig(.init(kind: .area(width: 2, height: 1)), panel: Transform(scale: [2e12, 1, 1]))
        let options = USDExportOptions(approvedLosses: Set(ExchangeLossCode.allCases))
        let report = USDExporter.preflightUSDExport(snapshot: doc, options: options)
        XCTAssertTrue(report.errors.contains { $0.code == "exchange.usd.areaScale" })
        XCTAssertThrowsError(try USDExporter.exportUSDZ(snapshot: doc, options: options))

        let collapsed = rig(.init(kind: .area(width: 2, height: 2), shaping: .init(outline: .ellipse)),
                            parent: Transform(scale: [1, 0, 1]), panel: .identity)
        XCTAssertTrue(USDExporter.preflightUSDExport(snapshot: collapsed, options: options).isBlocked)
        XCTAssertThrowsError(try USDExporter.exportUSDA(snapshot: collapsed, options: options))
    }

    func testNamesTheLightSettingsThatAreLeftOut() throws {
        let start = DocumentSnapshot.makeDefault(), profile = LightProfile.builtIn[0]
        let scene = try scene([
            ("Reach", .init(kind: .point, shaping: .init(reach: .except([try XCTUnwrap(start.objectOrder.first)])))),
            ("Pattern", .init(kind: .point, shaping: .init(pattern: .profile(profile)))),
            ("Group", .init(kind: .point, shaping: .init(group: "Window"))),
            ("Soft", .init(kind: .point, shaping: .init(sourceRadius: 0.2, temperatureKelvin: 2700, exposureStops: 1)))])
        let losses = USDExporter.preflightUSDExport(snapshot: scene, options: .init()).losses.filter { $0.code == .lighting }
        XCTAssertEqual(losses.map(\.affectedEntities), [["Reach"], ["Pattern"], ["Group"]])
        XCTAssertThrowsError(try USDExporter.exportUSDA(snapshot: scene, options: .init()), "a loss has to be accepted first")
        XCTAssertNoThrow(try USDExporter.exportUSDA(snapshot: scene, options: .init(approvedLosses: [.lighting])))
        XCTAssertFalse(USDExporter.preflightUSDExport(snapshot: start, options: .init()).losses.contains { $0.code == .lighting })
    }
}
