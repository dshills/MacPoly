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

                // Use the serialized scale before the native reader's independent 1e-5 floor.
                let range = try XCTUnwrap(mount.property("xformOp:scale").flatMap(reader.current))
                var base = try XCTUnwrap(reader.placement(mount).exact)
                base.scale = try XCTUnwrap(layer.triples(range).first)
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
                let local = try XCTUnwrap(reopened.objects.values.first { $0.name == "Panel" }).transform.matrix
                for i in 0..<4 {
                    XCTAssertLessThan(simd_distance(cameraWorld[i], expected[i]), 1e-10)
                    XCTAssertLessThan(simd_distance(local[i], panel.matrix[i]), 1e-12)
                }
            }
        }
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
