import XCTest
import simd
import PolyCore
import PolyEvaluation
import PolyStorage
@testable import PolyExchange

final class USDExchangeTests: XCTestCase {

    func testUSDVariantPathsThroughPackageAndReplacement() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("scene.usda"), library = folder.appendingPathComponent("parts.usda")
        func mesh(_ name: String, _ x: Int, _ selected: String) -> String {
            """
            def Mesh "\(name)" (
                variants = { string size = "\(selected)" }
                prepend variantSets = "size"
            ) {
                variantSet "size" = {
                    "Small" {
                        double3 xformOp:translate = (\(x), 0, 0)
                    }
                    "Large" {
                        double3 xformOp:translate = (\(x * 10), 0, 0)
                    }
                }
                int[] faceVertexCounts = [3]
                int[] faceVertexIndices = [0, 1, 2]
                point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
                uniform token[] xformOpOrder = ["xformOp:translate"]
            }
            """
        }
        func read(_ wanted: [String: String] = [:]) throws -> ExchangeImportResult {
            try SceneImportSettings().read(file, folder: folder, variants: wanted)
        }
        let a = "caf\u{E9}", b = "cafe\u{301}"
        for reversed in [false, true] {
            let parts = [mesh(a, 2, "Small"), mesh(b, -2, "Large")]
            let text = "#usda 1.0\n" + (reversed ? Array(parts.reversed()) : parts).joined(separator: "\n") + "\n"
            try Data(text.utf8).write(to: library)
            let references = """
            #usda 1.0
            def "East" (prepend references = @parts.usda@</\(a)>) {}
            def "West" (prepend references = @parts.usda@</\(b)>) {}
            """
            let sublayer = "#usda 1.0\n(subLayers = [@parts.usda@])\n"
            for (source, aliases) in [(text, false), (sublayer, false), (references, true)] {
                try Data(source.utf8).write(to: file)
                let original = try read()
                let url = folder.appendingPathComponent(UUID().uuidString + ".macpoly")
                _ = try PackageWriter().write(snapshot: original.snapshot, to: url)
                let saved = try PackageReader().read(at: url).snapshot
                let before = saved.semanticHash()
                XCTAssertEqual(before, original.snapshot.semanticHash())
                func id(_ name: String) throws -> ObjectID {
                    try XCTUnwrap(saved.objects.values.first { $0.importSource?.part.utf8.elementsEqual("\"\(name)\"".utf8) == true }?.id)
                }
                let east = try id(aliases ? "East" : a), west = try id(aliases ? "West" : b)
                XCTAssertEqual(saved.objects[east]?.transform.translation.x, 2)
                XCTAssertEqual(saved.objects[west]?.transform.translation.x, -20)
                if aliases {
                    XCTAssertEqual(original.variants.map(\.id), ["/East{size}", "/West{size}"])
                    XCTAssertEqual(original.variants.map(\.selected), ["Small", "Large"])
                    let incoming = try read(["/East{size}": "Large", "/West{size}": "Small"])
                    let preview = try XCTUnwrap(incoming.replacement(in: saved))
                    let applied = try DocumentReducer.apply(command: preview.command(), to: saved, selection: SelectionState()).get().snapshot
                    for scene in [preview.snapshot, applied] {
                        XCTAssertEqual(scene.objectOrder, saved.objectOrder)
                        XCTAssertEqual(scene.objects[east]?.transform.translation.x, 20)
                        XCTAssertEqual(scene.objects[west]?.transform.translation.x, -2)
                    }
                } else {
                    XCTAssertTrue(original.variants.isEmpty)
                    for (name, option) in [(a, "Large"), (b, "Small")] {
                        XCTAssertThrowsError(try read(["/\(name){size}": option]).replacement(in: saved)) {
                            XCTAssertTrue($0.localizedDescription.contains("ambiguous"), "\($0)")
                        }
                    }
                }
                XCTAssertEqual(saved.semanticHash(), before)
            }
        }
    }

    func testUSDVariantOverridesKeepDistinctAncestorSpellings() throws {
        let a = "caf\u{E9}", b = "cafe\u{301}"
        let main = try USDReader(Data("#usda 1.0\n".utf8))
        let left = SceneVariant(path: "/\(a)/Left", name: "size", options: ["Small", "Large"], selected: "Small")
        let right = SceneVariant(path: "/\(b)/Right", name: "size", options: ["Small", "Large"], selected: "Small")
        let result = try USDVariantFinder.apply([left.id: "Large", right.id: "Large"], to: [left, right], main: main, file: "Base.usda")
        let overlay = try USDReader(Data(XCTUnwrap(result.layer).utf8))
        XCTAssertNotNil(overlay.prims[left.path]?.metadata["variants"])
        XCTAssertNotNil(overlay.prims[right.path]?.metadata["variants"])
        XCTAssertNil(overlay.prims["/\(a)/Right"])
        XCTAssertNil(overlay.prims["/\(b)/Left"])
    }

    func testUSDVariantPickerRejectsAlternateSpellingsAndCollisions() throws {
        let a = "caf\u{E9}", b = "cafe\u{301}"
        let main = try USDReader(Data("#usda 1.0\n".utf8))
        let safe = SceneVariant(path: "/\(a)", name: "style", options: [a, "plain"], selected: "plain")
        let unsafe = SceneVariant(path: "/Other", name: "style", options: [a, b], selected: a)
        func apply(_ wanted: [String: String]) throws -> [SceneVariant] {
            try USDVariantFinder.apply(wanted, to: [safe, unsafe], main: main, file: "Base.usda").choices
        }
        XCTAssertEqual(try apply([:]), [safe])
        XCTAssertEqual(try apply([safe.id: a]).first?.selected.map { Data($0.utf8) }, Data(a.utf8))
        XCTAssertThrowsError(try apply(["/\(b){style}": a]))
        XCTAssertThrowsError(try apply([safe.id: b]))
        XCTAssertThrowsError(try apply([unsafe.id: a])) { XCTAssertTrue($0.localizedDescription.contains("ambiguous")) }

        // An ID outside the picker limit can still collide with a visible choice.
        let others = (1...255).map { SceneVariant(path: "/P\($0)", name: "style", options: ["plain"], selected: nil) }
        let twin = SceneVariant(path: "/\(b)", name: safe.name, options: safe.options, selected: nil)
        let all = [safe] + others + [twin]
        let defaults = try USDVariantFinder.apply([:], to: all, main: main, file: "Base.usda")
        XCTAssertEqual(defaults.choices, others)
        XCTAssertNil(defaults.layer)
        XCTAssertThrowsError(try USDVariantFinder.apply([safe.id: a], to: all, main: main, file: "Base.usda")) {
            XCTAssertTrue($0.localizedDescription.contains("ambiguous"))
        }
    }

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
