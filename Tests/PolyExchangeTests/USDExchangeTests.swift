import XCTest
import simd
import PolyCore
import PolyEvaluation
@testable import PolyExchange

final class USDExchangeTests: XCTestCase {

    func testPrimIndexPreservesDistinctPathsInEitherOrder() throws {
        for (a, b) in [("Caf\u{E9}", "Cafe\u{301}"), ("East", "West"), ("Paint", "paint")] {
            for (first, second) in [(a, b), (b, a)] {
                let layer = try USDReader(Data("""
                #usda 1.0
                def Material "\(first)" { def Shader "Surface" {} }
                def Material "\(second)" { def Shader "Surface" {} }
                """.utf8))
                XCTAssertEqual(layer.prims.count, 4)
                XCTAssertEqual(layer.prims.values.count, 4)
                for (child, name) in zip(layer.root.children, [first, second]) {
                    let path = "/" + name
                    let prim = try XCTUnwrap(layer.prims[path])
                    XCTAssertTrue(prim === child)
                    XCTAssertEqual(Array(prim.name.utf8), Array(name.utf8))
                    let shader = try XCTUnwrap(layer.prims[path + "/Surface"])
                    XCTAssertTrue(shader.parent === prim)
                    XCTAssertEqual(Array(shader.path.utf8), Array((path + "/Surface").utf8))
                }
            }
        }
    }

    func testPrimIndexDoesNotResolveAnAbsentSpelling() throws {
        let a = "Caf\u{E9}", b = "Cafe\u{301}"
        for (present, missing) in [(a, b), (b, a)] {
            let layer = try USDReader(Data("""
            #usda 1.0
            def Material "\(present)" { def Shader "Surface" {} }
            """.utf8))
            XCTAssertEqual(layer.prims.count, 2)
            XCTAssertNotNil(layer.prims["/" + present])
            XCTAssertNil(layer.prims["/" + missing])
            XCTAssertNil(layer.prims["/" + missing + "/Surface"])
        }
    }

    func testPrimIndexKeepsLastExactDefinitionOrFirstOver() throws {
        let layer = try USDReader(Data("""
        #usda 1.0
        over "Caf\u{E9}" {}
        over "Cafe\u{301}" {}
        def Xform "Caf\u{E9}" {}
        def Scope "Caf\u{E9}" {}
        over "Caf\u{E9}" {}
        over "Cafe\u{301}" {}
        """.utf8))
        XCTAssertEqual(layer.prims.count, 2)
        let defined = try XCTUnwrap(layer.prims["/Caf\u{E9}"])
        XCTAssertEqual(defined.type, "Scope")
        let over = try XCTUnwrap(layer.prims["/Cafe\u{301}"])
        XCTAssertTrue(over === layer.root.children.dropFirst().first)
    }

    func testUSDZArchive64ByteAlignmentAndAnimatedTexturedScene() throws {
        var snapshot = DocumentSnapshot.makeEmpty(name: "USDWindmill")
        let rootCol = snapshot.rootCollectionID

        // Create crisp 4x4 PNG texture
        var rgba = [UInt8](repeating: 255, count: 4 * 4 * 4)
        for i in 0..<16 {
            rgba[i * 4 + 0] = UInt8((i * 16) % 256)
            rgba[i * 4 + 1] = 128
            rgba[i * 4 + 2] = 64
            rgba[i * 4 + 3] = 255
        }
        let pngData = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(rgba), width: 4, height: 4, isSRGB: true).get()
        let img = ImageResource(name: "BladeTex", format: .png, width: 4, height: 4, encodedBytes: pngData)
        snapshot.images[img.id] = img

        let mat = MaterialResource(
            name: "PaintedBlade",
            baseColorFactor: SIMD4<Double>(1, 1, 1, 1),
            metallicFactor: 0.1,
            roughnessFactor: 0.35,
            baseColorTexture: TextureBinding(imageID: img.id),
            clearcoatFactor: 0.4,
            clearcoatRoughness: 0.15
        )
        snapshot.materials[mat.id] = mat

        // Rotor empty + child Blade mesh
        let rotorID = ObjectID()
        let rotor = SceneObject(
            id: rotorID,
            name: "Rotor",
            collectionID: rootCol,
            transform: Transform(translation: SIMD3<Double>(0, 3, 1.25)),
            kind: .empty
        )
        let bladeMeshID = MeshID()
        let bladeMesh = MeshHandle.cube(id: bladeMeshID, size: SIMD3<Double>(0.4, 2.0, 0.1))
        snapshot.meshes[bladeMeshID] = bladeMesh
        snapshot.meshNames[bladeMeshID] = "BladeMesh"

        let bladeID = ObjectID()
        let blade = SceneObject(
            id: bladeID,
            name: "Blade 0",
            collectionID: rootCol,
            parentID: rotorID,
            transform: Transform(translation: SIMD3<Double>(0, 1.25, 0)),
            kind: .mesh(MeshObjectData(meshID: bladeMeshID, materialSlots: [mat.id]))
        )

        let camID = ObjectID()
        let cam = SceneObject(
            id: camID,
            name: "ShotCamera",
            collectionID: rootCol,
            transform: Transform(translation: SIMD3<Double>(0, 3, 10)),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 28.0)))
        )

        let lightID = ObjectID()
        let light = SceneObject(
            id: lightID,
            name: "SunLight",
            collectionID: rootCol,
            transform: Transform(translation: SIMD3<Double>(5, 8, 5)),
            kind: .light(LightData(kind: .directional, color: SIMD3<Double>(1, 0.98, 0.95), intensity: 4.0))
        )

        for obj in [rotor, blade, cam, light] {
            snapshot.objects[obj.id] = obj
            snapshot.objectOrder.append(obj.id)
            snapshot.collections[rootCol]?.objectIDs.append(obj.id)
        }
        snapshot.renderSettings.activeCameraID = camID

        // Animated Turn clip (24 fps, 0..12)
        let clipID = ClipID()
        var track = AnimationTrack(target: .objectRotation(rotorID))
        track.keyframes = [
            Keyframe(tick: TimeClock.frameToTicks(frame: 0, fps: 24), value: .quat(.identity), interpolation: .linear),
            Keyframe(tick: TimeClock.frameToTicks(frame: 12, fps: 24), value: .quat(Quatd(axis: SIMD3<Double>(0, 0, 1), angleRadians: .pi / 2)), interpolation: .linear)
        ]
        let clip = AnimationClip(id: clipID, name: "Turn", fps: 24, startFrame: 0, endFrame: 11, terminalKeyFrame: 12, tracks: [track])
        snapshot.clips[clipID] = clip
        snapshot.renderSettings.activeClipID = clipID

        // 1. Export USDA & verify content
        let (usda, textures, report) = try USDExporter.exportUSDA(snapshot: snapshot)
        XCTAssertFalse(report.isBlocked)
        XCTAssertEqual(textures.count, 1)
        XCTAssertTrue(usda.hasPrefix("#usda 1.0"))
        XCTAssertTrue(usda.contains("upAxis = \"Y\""))
        XCTAssertTrue(usda.contains("metersPerUnit = 1"))
        XCTAssertTrue(usda.contains("framesPerSecond = 24"))
        XCTAssertTrue(usda.contains("UsdPreviewSurface"))
        XCTAssertTrue(usda.contains("UsdUVTexture"))
        XCTAssertTrue(usda.contains("xformOp:orient.timeSamples"))
        XCTAssertTrue(usda.contains("primvars:st"))
        XCTAssertTrue(usda.contains("def Camera \"Camera\""))
        XCTAssertTrue(usda.contains("def DistantLight \"Light\""))

        // 2. Export USDZ & independently verify ZIP binary structure + 64-byte alignment + CRC-32
        let (usdzData, _) = try USDExporter.exportUSDZ(snapshot: snapshot)
        XCTAssertGreaterThan(usdzData.count, 128)

        var offset = 0
        var parsedNames: [String] = []
        while offset + 30 <= usdzData.count {
            let sig = readLE32(usdzData, offset)
            if sig == 0x02014b50 { break } // Central Directory reached
            XCTAssertEqual(sig, 0x04034b50, "Expected ZIP Local File Header signature at offset \(offset)")
            let method = readLE16(usdzData, offset + 8)
            XCTAssertEqual(method, 0, "USDZ entries must be uncompressed (method 0)")
            let expectedCRC = readLE32(usdzData, offset + 14)
            let compSize = Int(readLE32(usdzData, offset + 18))
            let uncompSize = Int(readLE32(usdzData, offset + 22))
            XCTAssertEqual(compSize, uncompSize)
            let nameLen = Int(readLE16(usdzData, offset + 26))
            let extraLen = Int(readLE16(usdzData, offset + 28))
            let nameStart = offset + 30
            let name = String(decoding: usdzData[nameStart..<(nameStart + nameLen)], as: UTF8.self)
            let dataStart = nameStart + nameLen + extraLen
            XCTAssertEqual(dataStart % 64, 0, "USDZ entry '\(name)' payload at offset \(dataStart) must be 64-byte aligned!")
            let payload = usdzData[dataStart..<(dataStart + compSize)]
            XCTAssertEqual(USDZArchiveWriter.computeCRC32(Data(payload)), expectedCRC, "CRC-32 mismatch for '\(name)'")
            parsedNames.append(name)
            offset = dataStart + compSize
        }
        XCTAssertEqual(parsedNames.first, "scene.usda", "First USDZ archive entry must be scene.usda")
        XCTAssertEqual(parsedNames.count, 2)

        // V2.0 Round-Trip Import verification via pure-Swift USDImporter!
        let imported = try USDImporter.importUSD(data: usdzData, name: "RoundTripUSDZ")
        XCTAssertEqual(imported.importedMeshCount, 1, "USDImporter must restore the exported mesh")
        XCTAssertEqual(imported.importedMaterialCount, 1, "USDImporter must restore UsdPreviewSurface material")
        XCTAssertEqual(imported.importedImageCount, 1, "USDImporter must extract embedded PNG texture from USDZ archive")
        XCTAssertGreaterThanOrEqual(imported.importedObjectCount, 3, "USDImporter must restore mesh, camera, and light objects")
        let restoredMat = try XCTUnwrap(imported.snapshot.materials.values.first)
        XCTAssertNotNil(restoredMat.baseColorTexture, "Restored material must preserve UsdUVTexture baseColor binding")
        XCTAssertEqual(restoredMat.metallicFactor, 0.1, accuracy: 1e-3)
        XCTAssertEqual(restoredMat.roughnessFactor, 0.35, accuracy: 1e-3)
    }

    private func constraintScene(_ kind: ObjectConstraintKind) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty()
        let tower = SceneObject(name: "Tower", collectionID: scene.rootCollectionID,
            transform: Transform(translation: SIMD3(0, 2, 0)), kind: .empty,
            constraints: [ObjectConstraint(kind: kind)])
        scene.objects[tower.id] = tower
        scene.objectOrder.append(tower.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(tower.id)
        let clip = AnimationClip(name: "Motion", fps: 24, startFrame: 12, endFrame: 47, terminalKeyFrame: 48)
        scene.clips[clip.id] = clip
        scene.renderSettings.activeClipID = clip.id
        return scene
    }

    func testQ04USDOrbitWithoutAuthoredKeysUsesAbsoluteAndTerminalTimeCodes() throws {
        let scene = constraintScene(.orbitAround(targetObjectID: nil, radius: 3,
            speedDegreesPerSecond: 90, axis: .y, phaseDegrees: 0))
        let (usda, _, report) = try USDExporter.exportUSDA(snapshot: scene)
        XCTAssertFalse(report.isBlocked)
        XCTAssertTrue(usda.contains("timeCodesPerSecond = 24"))
        XCTAssertTrue(usda.contains("startTimeCode = 12"))
        XCTAssertTrue(usda.contains("endTimeCode = 48"))
        XCTAssertTrue(usda.contains("24: (0, 0, 3)"))
        XCTAssertTrue(usda.contains("48: (-3, 0, 0)"))
        XCTAssertTrue(usda.contains("quatd xformOp:orient.timeSamples"))
        XCTAssertTrue(usda.contains("double3 xformOp:translate = (2.12132034"))
    }

    func testQ04USDFollowPathRetainsHiddenParentSpace() throws {
        var scene = constraintScene(.followPath(controlPoints: [.zero, SIMD3(0, 0, -8)],
            cyclic: false, speed: 0.5, phase: 0, alignToTangent: true))
        let child = try XCTUnwrap(scene.objectOrder.first)
        let parent = SceneObject(name: "Hidden", collectionID: scene.rootCollectionID,
            transform: Transform(translation: SIMD3(2, 0, 0)), renderVisible: false, kind: .camera(CameraData()))
        scene.objects[child]?.parentID = parent.id
        scene.objects[parent.id] = parent
        scene.objectOrder.append(parent.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(parent.id)
        let (usda, _, _) = try USDExporter.exportUSDA(snapshot: scene)
        XCTAssertTrue(usda.contains("def Xform \"Hidden\""))
        XCTAssertFalse(usda.contains("def Camera"))
        XCTAssertTrue(usda.contains("24: (-2, 0, -4)"))
        XCTAssertTrue(usda.contains("48: (-2, 0, -8)"))
    }

    func testQ04USDPreflightAndWriteRejectCyclesDespiteApprovedLosses() throws {
        var scene = constraintScene(.copyLocation(targetObjectID: nil, useX: true, useY: true,
            useZ: true, offset: .zero))
        let child = try XCTUnwrap(scene.objectOrder.first)
        let dependent = SceneObject(name: "Dependent", collectionID: scene.rootCollectionID,
            parentID: child, kind: .empty)
        scene.objects[dependent.id] = dependent
        scene.objectOrder.append(dependent.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(dependent.id)
        scene.objects[child]?.constraints = [ObjectConstraint(kind: .copyLocation(
            targetObjectID: dependent.id, useX: true, useY: true, useZ: true, offset: .zero))]
        let options = USDExportOptions(approvedLosses: Set(ExchangeLossCode.allCases))
        let report = USDExporter.preflightUSDExport(snapshot: scene, options: options)
        XCTAssertTrue(report.isBlocked)
        XCTAssertTrue(report.errors.contains { $0.message.localizedCaseInsensitiveContains("cycle") })
        XCTAssertThrowsError(try USDExporter.exportUSDZ(snapshot: scene, options: options)) { error in
            guard case ExchangeError.blocked = error else { return XCTFail("Expected blocked motion, got \(error)") }
        }
    }

    func testQ04USDFrozenPoseUsesExplicitClipAndAnimationApproval() throws {
        var scene = constraintScene(.orbitAround(targetObjectID: nil, radius: 3,
            speedDegreesPerSecond: 90, axis: .y, phaseDegrees: 0))
        let requested = try XCTUnwrap(scene.renderSettings.activeClipID)
        let other = AnimationClip(name: "Other", fps: 48)
        scene.clips[other.id] = other
        scene.renderSettings.activeClipID = other.id
        var options = USDExportOptions(currentPoseFrame: 24, clipID: requested, approvedLosses: [.lighting])
        XCTAssertThrowsError(try USDExporter.exportUSDA(snapshot: scene, options: options)) { error in
            guard case ExchangeError.unapprovedLosses(let codes, _) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(codes, [.animation])
        }
        options.approvedLosses = [.animation]
        let (usda, _, _) = try USDExporter.exportUSDA(snapshot: scene, options: options)
        XCTAssertFalse(usda.contains(".timeSamples"))
        XCTAssertFalse(usda.contains("startTimeCode"))
        XCTAssertTrue(usda.contains("xformOp:translate = (0, 0, 3)"))
    }

    private func readLE16(_ data: Data, _ off: Int) -> UInt16 {
        UInt16(data[off]) | (UInt16(data[off + 1]) << 8)
    }

    private func readLE32(_ data: Data, _ off: Int) -> UInt32 {
        UInt32(data[off])
            | (UInt32(data[off + 1]) << 8)
            | (UInt32(data[off + 2]) << 16)
            | (UInt32(data[off + 3]) << 24)
    }
}
