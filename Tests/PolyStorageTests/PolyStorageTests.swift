import XCTest
import simd
import PolyCore
@testable import PolyStorage

final class PolyStorageTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PolyStorageTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot, FileManager.default.fileExists(atPath: tempRoot.path) {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - Module Version

    func testModuleVersion() {
        XCTAssertEqual(PolyStorageModule.version, PolyCoreModule.version)
    }

    // MARK: - Fixture Builders

    /// Builds a valid minimal PNG file header + IHDR + IDAT + IEND for the given dimensions (without allocating pixels).
    private func makePNGFixture(width: UInt32, height: UInt32, extraPayloadByte: UInt8 = 0x00) -> Data {
        var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        func appendUInt32BE(_ v: UInt32, to d: inout Data) {
            d.append(UInt8((v >> 24) & 0xFF))
            d.append(UInt8((v >> 16) & 0xFF))
            d.append(UInt8((v >> 8) & 0xFF))
            d.append(UInt8(v & 0xFF))
        }

        // IHDR chunk (length 13)
        appendUInt32BE(13, to: &data)
        data.append(contentsOf: [0x49, 0x48, 0x44, 0x52]) // "IHDR"
        appendUInt32BE(width, to: &data)
        appendUInt32BE(height, to: &data)
        data.append(contentsOf: [
            8, // bit depth
            6, // color type RGBA
            0, // compression
            0, // filter
            0  // interlace
        ])
        appendUInt32BE(0x12345678, to: &data) // placeholder CRC

        // Minimal IDAT chunk with extraPayloadByte so we can make distinct valid PNGs
        appendUInt32BE(2, to: &data)
        data.append(contentsOf: [0x49, 0x44, 0x41, 0x54, extraPayloadByte, 0x01])
        appendUInt32BE(0, to: &data)

        // IEND chunk
        appendUInt32BE(0, to: &data)
        data.append(contentsOf: [0x49, 0x45, 0x4E, 0x44])
        appendUInt32BE(0xAE426082, to: &data)
        return data
    }

    /// Builds a valid minimal JPEG byte stream containing SOI + APP0 + SOF0(width, height) + EOI.
    private func makeJPEGFixture(width: UInt16, height: UInt16) -> Data {
        var data = Data([0xFF, 0xD8]) // SOI
        // APP0 segment (length 16)
        data.append(contentsOf: [0xFF, 0xE0, 0x00, 0x10])
        data.append(contentsOf: [0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00])
        // SOF0 segment (length 17: 2 + 1 precision + 2 height + 2 width + 1 components + 3*3 component specs)
        data.append(contentsOf: [0xFF, 0xC0, 0x00, 0x11, 0x08])
        data.append(UInt8((height >> 8) & 0xFF))
        data.append(UInt8(height & 0xFF))
        data.append(UInt8((width >> 8) & 0xFF))
        data.append(UInt8(width & 0xFF))
        data.append(0x03) // 3 components (YCbCr)
        data.append(contentsOf: [0x01, 0x11, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01])
        // EOI
        data.append(contentsOf: [0xFF, 0xD9])
        return data
    }

    /// Builds a rich DocumentSnapshot exercising EVERY resource type, object kind, modifier, material, image, and clip.
    private func makeRichSnapshot(name: String = "Windmill") -> DocumentSnapshot {
        let rootColID = CollectionID()
        let propColID = CollectionID()

        let towerMeshID = MeshID()
        let bladeMeshID = MeshID()
        let towerMesh = MeshHandle.cube(id: towerMeshID, size: SIMD3<Double>(2.0, 4.0, 2.0))
        let bladeMesh = MeshHandle.plane(id: bladeMeshID, width: 0.4, depth: 2.0, segX: 1, segZ: 1)

        let pngBytes = makePNGFixture(width: 64, height: 64, extraPayloadByte: 0x2A)
        let jpgBytes = makeJPEGFixture(width: 128, height: 64)
        let albedoImage = ImageResource(name: "Quadrants.png", format: .png, width: 64, height: 64, encodedBytes: pngBytes)
        let duplicateAlbedo = ImageResource(name: "QuadrantsCopy.png", format: .png, width: 64, height: 64, encodedBytes: pngBytes)
        let normalImage = ImageResource(name: "StoneNormal.jpg", format: .jpeg, width: 128, height: 64, encodedBytes: jpgBytes)

        let matID = MaterialID()
        let material = MaterialResource(
            id: matID,
            name: "WindmillWood",
            baseColorFactor: SIMD4<Double>(0.8, 0.7, 0.6, 1.0),
            metallicFactor: 0.15,
            roughnessFactor: 0.45,
            normalScale: 1.25,
            occlusionStrength: 0.9,
            emissiveFactor: SIMD3<Double>(0.05, 0.02, 0.0),
            doubleSided: true,
            alphaMode: .mask(cutoff: 0.35),
            baseColorTexture: TextureBinding(
                imageID: albedoImage.id,
                wrapS: .repeat,
                wrapT: .clampToEdge,
                minFilter: .linear,
                magFilter: .nearest
            ),
            metallicRoughnessTexture: nil,
            normalTexture: TextureBinding(
                imageID: normalImage.id,
                wrapS: .repeat,
                wrapT: .repeat,
                minFilter: .linear,
                magFilter: .linear
            ),
            occlusionTexture: nil,
            emissiveTexture: TextureBinding(
                imageID: duplicateAlbedo.id,
                wrapS: .clampToEdge,
                wrapT: .clampToEdge,
                minFilter: .nearest,
                magFilter: .nearest
            )
        )

        let towerObjID = ObjectID()
        let rotorObjID = ObjectID()
        let bladeObjID = ObjectID()
        let perspCamID = ObjectID()
        let orthoCamID = ObjectID()
        let dirLightID = ObjectID()
        let pointLightID = ObjectID()
        let spotLightID = ObjectID()

        let modifiers: [ModifierSpec] = [
            ModifierSpec(name: "MirrorX", enabled: true, kind: .mirror(axis: .x, weldCenter: true, weldTolerance: 0.001, bisect: true)),
            ModifierSpec(name: "Array4", enabled: true, kind: .array(count: 4, offset: SIMD3<Double>(0, 0, 0.5), rotationDegrees: SIMD3<Double>(0, 0, 90), scale: SIMD3<Double>(1, 1, 1))),
            ModifierSpec(name: "TrimBevel", enabled: true, kind: .bevel(width: 0.05, segments: 3, filter: .angle, angleDegrees: 30.0, shape: .earlier)),
            ModifierSpec(name: "Shell", enabled: false, kind: .solidify(thickness: 0.02, offset: -0.5, createRim: true)),
            ModifierSpec(name: "SmoothSubd", enabled: true, kind: .subdivide(levels: 2, viewportLevels: 1, preserveBoundaries: true))
        ]

        let towerObj = SceneObject(
            id: towerObjID,
            name: "Tower",
            collectionID: rootColID,
            parentID: nil,
            childOrder: 0,
            transform: Transform(translation: SIMD3<Double>(0, 2, 0), rotation: .identity, scale: SIMD3<Double>(1, 1, 1)),
            viewportVisible: true,
            renderVisible: true,
            locked: false,
            kind: .mesh(MeshObjectData(meshID: towerMeshID, materialSlots: [matID, nil], modifiers: modifiers))
        )

        let rotorObj = SceneObject(
            id: rotorObjID,
            name: "Rotor",
            collectionID: propColID,
            parentID: towerObjID,
            childOrder: 0,
            transform: Transform(translation: SIMD3<Double>(0, 1, 1.25), rotation: .identity, scale: SIMD3<Double>(1, 1, 1)),
            viewportVisible: true,
            renderVisible: true,
            locked: false,
            kind: .empty
        )

        let bladeObj = SceneObject(
            id: bladeObjID,
            name: "Blade_0",
            collectionID: propColID,
            parentID: rotorObjID,
            childOrder: 0,
            transform: Transform(
                translation: SIMD3<Double>(0, 1.25, 0),
                rotation: Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: 90.0),
                scale: SIMD3<Double>(1, 1, 1)
            ),
            viewportVisible: true,
            renderVisible: true,
            locked: true,
            kind: .mesh(MeshObjectData(meshID: bladeMeshID, materialSlots: [matID], modifiers: []))
        )

        let perspCam = SceneObject(
            id: perspCamID,
            name: "ShotCamera",
            collectionID: rootColID,
            parentID: nil,
            childOrder: 1,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 3, 11), target: SIMD3<Double>(0, 3, 0)),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 28.0), nearClip: 0.1, farClip: 500.0, showSafeFrame: true, lockedToView: false))
        )

        let orthoCam = SceneObject(
            id: orthoCamID,
            name: "OrthoCamera",
            collectionID: rootColID,
            parentID: nil,
            childOrder: 2,
            transform: .identity,
            viewportVisible: false,
            renderVisible: false,
            kind: .camera(CameraData(projection: .orthographic(width: 12.0), nearClip: 0.05, farClip: 200.0, showSafeFrame: false, lockedToView: true))
        )

        let dirLight = SceneObject(
            id: dirLightID,
            name: "Sun",
            collectionID: rootColID,
            parentID: nil,
            childOrder: 3,
            transform: .identity,
            kind: .light(LightData(kind: .directional, color: SIMD3<Double>(1.0, 0.96, 0.9), intensity: 8.0, range: nil, castsShadows: true))
        )

        let pointLight = SceneObject(
            id: pointLightID,
            name: "Lantern",
            collectionID: propColID,
            parentID: towerObjID,
            childOrder: 1,
            transform: Transform(translation: SIMD3<Double>(1, 2, 1)),
            kind: .light(LightData(kind: .point, color: SIMD3<Double>(1.0, 0.6, 0.2), intensity: 120.0, range: 15.0, castsShadows: false))
        )

        let spotLight = SceneObject(
            id: spotLightID,
            name: "SpotKey",
            collectionID: propColID,
            parentID: nil,
            childOrder: 4,
            transform: Transform(translation: SIMD3<Double>(-3, 5, 4)),
            kind: .light(LightData(kind: .spot(innerConeDegrees: 15.0, outerConeDegrees: 35.0), color: SIMD3<Double>(0.9, 0.95, 1.0), intensity: 400.0, range: 25.0, castsShadows: true))
        )

        let clipID = ClipID()
        let rotTrack = AnimationTrack(
            target: .objectRotation(rotorObjID),
            keyframes: [
                Keyframe(tick: TimeClock.frameToTicks(frame: 0, fps: 24), value: .quat(.identity), interpolation: .linear),
                Keyframe(tick: TimeClock.frameToTicks(frame: 12, fps: 24), value: .quat(Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: 90.0)), interpolation: .linear),
                Keyframe(tick: TimeClock.frameToTicks(frame: 48, fps: 24), value: .quat(.identity), interpolation: .step)
            ]
        )
        let transTrack = AnimationTrack(
            target: .objectTranslation(towerObjID),
            keyframes: [
                Keyframe(tick: 0, value: .vec3(SIMD3<Double>(0, 2, 0)), interpolation: .cubicHermite, inTangent: [0, 0, 0], outTangent: [0, 0.5, 0]),
                Keyframe(tick: 1_000_000_000_000, value: .vec3(SIMD3<Double>(0, 2.5, 0)), interpolation: .cubicHermite, inTangent: [0, -0.5, 0], outTangent: [0, 0, 0])
            ]
        )
        let lightTrack = AnimationTrack(
            target: .lightIntensity(pointLightID),
            keyframes: [
                Keyframe(tick: 0, value: .scalar(120.0), interpolation: .cubicHermite, inTangent: [0.0], outTangent: [10.0]),
                Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: 24), value: .scalar(180.0), interpolation: .linear)
            ]
        )
        let clip = AnimationClip(
            id: clipID,
            name: "Turn",
            fps: 24,
            startFrame: 0,
            endFrame: 47,
            terminalKeyFrame: 48,
            tracks: [rotTrack, transTrack, lightTrack]
        )

        let rootCol = CollectionNode(
            id: rootColID,
            name: "Scene",
            parentID: nil,
            childCollectionIDs: [propColID],
            objectIDs: [towerObjID, perspCamID, orthoCamID, dirLightID],
            viewportVisible: true,
            renderVisible: true,
            locked: false
        )
        let propCol = CollectionNode(
            id: propColID,
            name: "Props",
            parentID: rootColID,
            childCollectionIDs: [],
            objectIDs: [rotorObjID, bladeObjID, pointLightID, spotLightID],
            viewportVisible: true,
            renderVisible: true,
            locked: false
        )

        let env = EnvironmentSettings(
            preset: .daylight,
            backgroundColor: SIMD3<Double>(0.2, 0.4, 0.7),
            exposureStops: 0.5,
            ambientIntensity: 0.45,
            studioPreviewOverride: false
        )
        let render = RenderSettings(
            width: 1920,
            height: 1080,
            samplesPerPixel: 4,
            transparentBackground: true,
            activeCameraID: perspCamID,
            activeClipID: clipID
        )

        return DocumentSnapshot(
            name: name,
            displayUnit: .centimeters,
            rootCollectionID: rootColID,
            collections: [rootColID: rootCol, propColID: propCol],
            objects: [
                towerObjID: towerObj,
                rotorObjID: rotorObj,
                bladeObjID: bladeObj,
                perspCamID: perspCam,
                orthoCamID: orthoCam,
                dirLightID: dirLight,
                pointLightID: pointLight,
                spotLightID: spotLight
            ],
            objectOrder: [towerObjID, rotorObjID, bladeObjID, perspCamID, orthoCamID, dirLightID, pointLightID, spotLightID],
            meshes: [towerMeshID: towerMesh, bladeMeshID: bladeMesh],
            meshNames: [towerMeshID: "TowerMesh", bladeMeshID: "BladeMesh"],
            materials: [matID: material],
            images: [
                albedoImage.id: albedoImage,
                duplicateAlbedo.id: duplicateAlbedo,
                normalImage.id: normalImage
            ],
            clips: [clipID: clip],
            environment: env,
            renderSettings: render
        )
    }

    // MARK: - T02: Full Round-Trip, Determinism, SHA-256, Deduplication, Zero Absolute Paths

    func testT02FullRoundTripAndDeterminism() throws {
        let snapshot = makeRichSnapshot()
        let writer = PackageWriter()
        let reader = PackageReader()

        let pkgA = tempRoot.appendingPathComponent("WindmillA.macpoly", isDirectory: true)
        let pkgB = tempRoot.appendingPathComponent("WindmillB.macpoly", isDirectory: true)

        let previewBytes = makePNGFixture(width: 32, height: 32, extraPayloadByte: 0x55)
        let writeA = try writer.write(snapshot: snapshot, to: pkgA, options: PackageWriteOptions(previewPNGData: previewBytes))
        let writeB = try writer.write(snapshot: snapshot, to: pkgB)

        XCTAssertEqual(writeA.generation, 1)
        XCTAssertEqual(writeA.documentID, snapshot.documentID)
        // Manifest & preview.png must be excluded from inventory (DOC-01)
        XCTAssertFalse(writeA.manifest.inventory.contains { $0.path == "manifest.json" || $0.path == "preview.png" })
        // Image deduplication: 3 ImageResources (2 share same PNG bytes) -> only 2 image files on disk
        let imageEntries = writeA.manifest.inventory.filter { $0.path.hasPrefix("images/") }
        XCTAssertEqual(imageEntries.count, 2)

        // Byte-for-byte deterministic required payloads across repeat saves
        XCTAssertEqual(writeA.manifest.inventory, writeB.manifest.inventory)
        for entry in writeA.manifest.inventory {
            let bytesA = try Data(contentsOf: pkgA.appendingPathComponent(entry.path))
            let bytesB = try Data(contentsOf: pkgB.appendingPathComponent(entry.path))
            XCTAssertEqual(bytesA, bytesB, "Required member \(entry.path) was not byte-for-byte deterministic")
            XCTAssertEqual(PackageCodec.sha256Hex(bytesA), entry.sha256)
            // Zero absolute paths in any JSON member
            if entry.path.hasSuffix(".json"), let text = String(data: bytesA, encoding: .utf8) {
                XCTAssertFalse(text.contains("/Users/"), "Found absolute path in \(entry.path)")
                XCTAssertFalse(text.contains("/var/"), "Found absolute path in \(entry.path)")
                XCTAssertFalse(text.contains("/tmp/"), "Found absolute path in \(entry.path)")
            }
        }

        // Full decode round-trip & semantic hash identity
        let loaded = try reader.read(at: pkgA)
        XCTAssertFalse(loaded.wasMigrated)
        XCTAssertFalse(loaded.requiresRepair)
        XCTAssertFalse(loaded.snapshot.isReadOnly)
        XCTAssertEqual(loaded.snapshot.documentID, snapshot.documentID)
        XCTAssertEqual(loaded.snapshot.generation, 1)
        XCTAssertEqual(loaded.snapshot.displayUnit, .centimeters)
        XCTAssertEqual(loaded.snapshot.objectOrder, snapshot.objectOrder)
        XCTAssertEqual(loaded.snapshot.meshes.count, 2)
        XCTAssertEqual(loaded.snapshot.materials.count, 1)
        XCTAssertEqual(loaded.snapshot.images.count, 3)
        XCTAssertEqual(loaded.snapshot.clips.count, 1)
        XCTAssertEqual(loaded.snapshot.semanticHash(), snapshot.semanticHash())

        // Verify 64-bit tick decimal string survived > 32-bit value
        let clip = try XCTUnwrap(loaded.snapshot.clips.values.first)
        let transTrack = try XCTUnwrap(clip.tracks.first { if case .objectTranslation = $0.target { return true }; return false })
        XCTAssertEqual(transTrack.keyframes.last?.tick, 1_000_000_000_000)

        // Verify empty directories are omitted for minimal package
        let emptySnap = DocumentSnapshot.makeEmpty(name: "Minimal")
        let emptyURL = tempRoot.appendingPathComponent("Minimal.macpoly", isDirectory: true)
        _ = try writer.write(snapshot: emptySnap, to: emptyURL)
        let topEntries = Set(try FileManager.default.contentsOfDirectory(atPath: emptyURL.path))
        XCTAssertEqual(topEntries, ["manifest.json", "scene.json", "render.json"])
    }

    func testT02SaveCopyGeneratesDistinctDocumentUUIDRetainingInternalIDs() throws {
        let snapshot = makeRichSnapshot()
        let writer = PackageWriter()
        let reader = PackageReader()

        let origURL = tempRoot.appendingPathComponent("Orig.macpoly", isDirectory: true)
        let copyURL = tempRoot.appendingPathComponent("Copy.macpoly", isDirectory: true)

        _ = try writer.write(snapshot: snapshot, to: origURL)
        let copyWrite = try writer.write(snapshot: snapshot, to: copyURL, options: PackageWriteOptions(isSaveCopy: true))

        XCTAssertNotEqual(copyWrite.documentID, snapshot.documentID)
        XCTAssertEqual(copyWrite.generation, 1)

        let loadedCopy = try reader.read(at: copyURL)
        XCTAssertEqual(loadedCopy.snapshot.documentID, copyWrite.documentID)
        XCTAssertEqual(loadedCopy.snapshot.objectOrder, snapshot.objectOrder)
        XCTAssertEqual(Set(loadedCopy.snapshot.meshes.keys), Set(snapshot.meshes.keys))
        XCTAssertEqual(Set(loadedCopy.snapshot.materials.keys), Set(snapshot.materials.keys))
        XCTAssertEqual(loadedCopy.snapshot.semanticHash(), snapshot.semanticHash())
    }

    func testT02RenderJSONRejectsAbsolutePaths() throws {
        let snapshot = DocumentSnapshot.makeEmpty(name: "PathTest")
        let pkgURL = tempRoot.appendingPathComponent("BadRenderPath.macpoly", isDirectory: true)
        _ = try PackageWriter().write(snapshot: snapshot, to: pkgURL)

        // Inject forbidden outputPath into render.json and update manifest inventory
        let renderURL = pkgURL.appendingPathComponent("render.json")
        var renderObj = try CanonicalJSONParser.parseObject(data: Data(contentsOf: renderURL), memberName: "render.json")
        renderObj["outputPath"] = .string("/Users/artist/Desktop/out.png")
        let modifiedRender = try CanonicalJSONEncoder.encode(.object(renderObj))
        try modifiedRender.write(to: renderURL)
        try updateManifestInventory(at: pkgURL, updatedMember: "render.json", newData: modifiedRender)

        XCTAssertThrowsError(try PackageReader().read(at: pkgURL)) { error in
            guard case StorageError.absolutePathProhibited(let member, let key, _) = error else {
                return XCTFail("Expected absolutePathProhibited, got \(error)")
            }
            XCTAssertEqual(member, "render.json")
            XCTAssertEqual(key, "outputPath")
        }
    }

    // MARK: - T02: Migration 0.9 -> 1.0 In Memory Without Mutating Source

    func testT02Migration0_9To1_0InMemoryPreservesSource() throws {
        let pkgURL = tempRoot.appendingPathComponent("Legacy09.macpoly", isDirectory: true)
        try FileManager.default.createDirectory(at: pkgURL.appendingPathComponent("clips"), withIntermediateDirectories: true)

        let docID = DocumentID()
        let colID = CollectionID()
        let objID = ObjectID()
        let clipID = ClipID()
        let trackID = TrackID()

        let legacyScene = """
        {
          "name": "LegacyScene",
          "units": "millimeters",
          "activeCamera": null,
          "collections": [
            {
              "id": "\(colID.uuidString)",
              "name": "Scene",
              "parentID": null,
              "viewportVisible": true,
              "renderVisible": true,
              "locked": false
            }
          ],
          "objects": [
            {
              "id": "\(objID.uuidString)",
              "name": "EmptyNode",
              "kind": "empty",
              "collectionID": "\(colID.uuidString)",
              "parentID": null,
              "transform": {
                "translation": [1, 2, 3],
                "rotation": [0, 0, 0, 1],
                "scale": [1, 1, 1]
              },
              "viewportVisible": true,
              "renderVisible": false,
              "locked": false
            }
          ]
        }
        """.data(using: .utf8)!

        let legacyRender = """
        {
          "width": 1280,
          "height": 720,
          "samplesPerPixel": 1
        }
        """.data(using: .utf8)!

        let legacyClip = """
        {
          "id": "\(clipID.uuidString)",
          "name": "LegacyClip",
          "fps": 24,
          "startFrame": 0,
          "endFrame": 23,
          "tracks": [
            {
              "id": "\(trackID.uuidString)",
              "targetObjectID": "\(objID.uuidString)",
              "property": "translation",
              "keys": [
                { "tick": 0, "interpolation": "linear", "value": [0, 0, 0] },
                { "tick": 27720000, "interpolation": "linear", "value": [1, 0, 0] }
              ]
            }
          ]
        }
        """.data(using: .utf8)!

        let clipRelPath = "clips/\(clipID.uuidString).json"
        try legacyScene.write(to: pkgURL.appendingPathComponent("scene.json"))
        try legacyRender.write(to: pkgURL.appendingPathComponent("render.json"))
        try legacyClip.write(to: pkgURL.appendingPathComponent(clipRelPath))

        let legacyManifest = """
        {
          "format": "com.macpoly.scene",
          "major": 0,
          "minor": 9,
          "documentUUID": "\(docID.uuidString)",
          "generation": 2,
          "inventory": [
            { "path": "\(clipRelPath)", "bytes": \(legacyClip.count), "sha256": "\(PackageCodec.sha256Hex(legacyClip))" },
            { "path": "render.json", "bytes": \(legacyRender.count), "sha256": "\(PackageCodec.sha256Hex(legacyRender))" },
            { "path": "scene.json", "bytes": \(legacyScene.count), "sha256": "\(PackageCodec.sha256Hex(legacyScene))" }
          ]
        }
        """.data(using: .utf8)!
        let manifestURL = pkgURL.appendingPathComponent("manifest.json")
        try legacyManifest.write(to: manifestURL)

        let beforeManifestBytes = try Data(contentsOf: manifestURL)
        let result = try PackageReader().read(at: pkgURL)
        let afterManifestBytes = try Data(contentsOf: manifestURL)

        // Source file must remain completely untouched
        XCTAssertEqual(beforeManifestBytes, afterManifestBytes)
        XCTAssertTrue(result.wasMigrated)
        XCTAssertEqual(result.migratedFromVersion, "0.9")
        XCTAssertEqual(result.manifest.major, 1)
        XCTAssertEqual(result.manifest.minor, 0)
        XCTAssertEqual(result.snapshot.displayUnit, .millimeters)
        XCTAssertEqual(result.snapshot.objects[objID]?.renderVisible, false)
        XCTAssertEqual(result.snapshot.renderSettings.width, 1280)
        XCTAssertEqual(result.snapshot.renderSettings.samplesPerPixel, 1)
        XCTAssertEqual(result.snapshot.clips[clipID]?.tracks.first?.keyframes.last?.tick, 27_720_000)
        let destination = tempRoot.appendingPathComponent("Migrated.macpoly")
        XCTAssertThrowsError(try PackageMigration.migrateCopy(from: pkgURL, to: pkgURL))
        XCTAssertThrowsError(try PackageMigration.migrateCopy(from: pkgURL, to: pkgURL.appendingPathComponent("Nested.macpoly")))
        let alias = tempRoot.appendingPathComponent("LegacyAlias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: pkgURL)
        let nested = alias.appendingPathComponent("Missing/Child.macpoly")
        XCTAssertThrowsError(try PackageMigration.migrateCopy(from: pkgURL, to: nested)) { error in
            guard case StorageError.readOnlyDocument = error else { return XCTFail("Unexpected error: \(error)") }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: pkgURL.appendingPathComponent("Missing").path))
        XCTAssertThrowsError(try PackageWriter().write(snapshot: result.snapshot, to: pkgURL))
        _ = try PackageMigration.migrateCopy(from: pkgURL, to: destination)
        let migrated = try PackageReader().read(at: destination)
        XCTAssertFalse(migrated.wasMigrated)
        XCTAssertEqual(migrated.snapshot.semanticHash(), result.snapshot.semanticHash())
        XCTAssertNotEqual(migrated.snapshot.documentID, result.snapshot.documentID)
        XCTAssertEqual(try Data(contentsOf: manifestURL), beforeManifestBytes)
    }

    func testQ05OpaqueNestedSceneMetadataSurvivesButUnknownConstraintIsProtected() throws {
        let source = tempRoot.appendingPathComponent("Nested.macpoly")
        let scene = makeRichSnapshot()
        _ = try PackageWriter().write(snapshot: scene, to: source)
        let url = source.appendingPathComponent("scene.json")
        var content = try CanonicalJSONParser.parseObject(data: Data(contentsOf: url))
        var objects = try XCTUnwrap(content["objects"]?.arrayValue)
        var object = try XCTUnwrap(objects.first?.objectValue)
        let id = try XCTUnwrap(object["id"]?.stringValue)
        var transform = try XCTUnwrap(object["transform"]?.objectValue)
        transform["futurePivot"] = .array([.int64(4), .int64(3), .int64(2)])
        object["transform"] = .object(transform)
        let path: CanonicalJSONValue = .object(["documentID": .string(scene.documentID.uuidString),
            "kind": .string("object"), "entityID": .string(id), "property": .string("transform.translation")])
        content["featureDescriptors"] = .object(["actions": .array([.object([
            "id": .string(UUID().uuidString), "version": .int64(1), "targets": .array([path])
        ])])])
        func replaceScene() throws {
            objects[0] = .object(object)
            content["objects"] = .array(objects)
            let data = try CanonicalJSONEncoder.encode(.object(content))
            try data.write(to: url)
            try updateManifestInventory(at: source, updatedMember: "scene.json", newData: data)
        }
        try replaceScene()
        let copy = tempRoot.appendingPathComponent("Metadata.macpoly")
        try PackageMigration.migrateCopy(from: source, to: copy)
        let loaded = try PackageReader().read(at: copy)
        XCTAssertNotNil(loaded.snapshot.unknownOptionalJSON["scene.transform:\(id):futurePivot"])
        XCTAssertNotNil(loaded.snapshot.unknownOptionalJSON["scene:featureDescriptors"])
        object["constraints"] = .array([.object(["kind": .string("futureSolve")])])
        try replaceScene()
        XCTAssertTrue(try PackageReader().read(at: source).snapshot.isReadOnly)
    }

    func testQ05PreserveOrProtectUnknownFields() throws {
        let source = tempRoot.appendingPathComponent("Forward.macpoly")
        _ = try PackageWriter().write(snapshot: .makeEmpty(), to: source)
        let header = source.appendingPathComponent("manifest.json")
        var manifest = try CanonicalJSONParser.parseObject(data: Data(contentsOf: header))
        manifest["futureSetting"] = .object(["mode": .string("future")])
        try CanonicalJSONEncoder.encode(.object(manifest)).write(to: header)
        let copy = tempRoot.appendingPathComponent("Preserved.macpoly")
        _ = try PackageMigration.migrateCopy(from: source, to: copy)
        let reopened = try PackageReader().read(at: copy)
        XCTAssertNotNil(reopened.snapshot.unknownOptionalJSON["manifest:futureSetting"])

        var entries = try XCTUnwrap(manifest["inventory"]?.arrayValue)
        var entry = try XCTUnwrap(entries.first?.objectValue)
        entry["futureEncoding"] = .string("opaque")
        entries[0] = .object(entry)
        manifest["inventory"] = .array(entries)
        let protected = try CanonicalJSONEncoder.encode(.object(manifest))
        try protected.write(to: header)
        let future = try PackageReader().read(at: source)
        XCTAssertTrue(future.snapshot.isReadOnly)
        XCTAssertThrowsError(try PackageWriter().write(snapshot: future.snapshot, to: source))
        XCTAssertThrowsError(try PackageWriter().write(snapshot: future.snapshot, to: source, options: .init(isSaveCopy: true)))
        XCTAssertThrowsError(try PackageMigration.migrateCopy(from: source, to: tempRoot.appendingPathComponent("Lossy.macpoly")))
        XCTAssertEqual(try Data(contentsOf: header), protected)
        manifest["requiredFeatures"] = .array([.string("future.deformation")])
        let unsupported = try CanonicalJSONEncoder.encode(.object(manifest))
        try unsupported.write(to: header)
        XCTAssertThrowsError(try PackageMigration.migrateCopy(from: source, to: tempRoot.appendingPathComponent("Unknown.macpoly")))
        XCTAssertEqual(try Data(contentsOf: header), unsupported)
    }

    func testQ05LinkedImagesRemainPortableOfflineAndRecoverable() async throws {
        var scene = makeRichSnapshot()
        let skeleton = SkeletonResource(name: "Rest rig")
        scene.skeletons[skeleton.id] = skeleton
        let image = try XCTUnwrap(scene.images.values.first)
        let path = "original.png"
        let file = tempRoot.appendingPathComponent(path)
        try image.encodedBytes.write(to: file)
        XCTAssertThrowsError(try PackageLinks.relink(&scene, imageID: image.id, path: "../original.png", authorizedRoot: tempRoot))
        let alias = tempRoot.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        XCTAssertThrowsError(try PackageLinks.relink(&scene, imageID: image.id, path: "alias", authorizedRoot: tempRoot))
        try PackageLinks.relink(&scene, imageID: image.id, path: path, authorizedRoot: tempRoot)
        let source = try XCTUnwrap(PackageLinks.inventory(in: scene).first)
        XCTAssertEqual(try PackageLinks.status(of: source, in: scene, authorizedRoot: tempRoot), .available)
        let url = tempRoot.appendingPathComponent("Linked.macpoly")
        let write = try PackageWriter().write(snapshot: scene, to: url)
        XCTAssertEqual(write.manifest.requiredFeatures, ["linked-images.v1"])
        XCTAssertEqual(write.manifest.minimumReaderVersion, "1.1.0")

        try Data("replacement".utf8).write(to: file)
        XCTAssertEqual(try PackageLinks.status(of: source, in: scene, authorizedRoot: tempRoot), .changed)
        XCTAssertThrowsError(try PackageLinks.relink(&scene, imageID: image.id, path: path, authorizedRoot: tempRoot))
        try FileManager.default.removeItem(at: file)
        let reopened = try PackageReader().read(at: url)
        XCTAssertEqual(try PackageLinks.status(of: source, in: reopened.snapshot, authorizedRoot: tempRoot), .offline)
        XCTAssertEqual(reopened.snapshot.semanticHash(), scene.semanticHash())

        let manager = RecoveryManager(baseDirectory: tempRoot.appendingPathComponent("Recovery"))
        _ = try await manager.writeCheckpoint(for: reopened.snapshot, isUntitled: true)
        let recoverables = try await manager.discoverRecoverableDocuments()
        let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(recoverables.first))
        XCTAssertEqual(recovered.snapshot.skeletons[skeleton.id]?.name, "Rest rig")
        XCTAssertEqual(try PackageLinks.inventory(in: recovered.snapshot), [source])

        var local = reopened.snapshot
        try PackageLinks.makeLocal(&local, imageID: image.id)
        XCTAssertTrue(try PackageLinks.inventory(in: local).isEmpty)
        let history = TransactionHistory(initialSnapshot: local)
        XCTAssertTrue(history.commit(command: try PackageLinks.command(for: scene)).isCommitted)
        XCTAssertEqual(try PackageLinks.inventory(in: history.currentSnapshot), [source])
        XCTAssertTrue(history.lastChanges?.domains.contains(.externalInputs) == true)
        _ = try history.undo().get()
        XCTAssertTrue(try PackageLinks.inventory(in: history.currentSnapshot).isEmpty)
        _ = try history.redo().get()
        XCTAssertEqual(try PackageLinks.inventory(in: history.currentSnapshot), [source])
        try PackageLinks.pack(&scene)
        XCTAssertEqual(local.semanticHash(), scene.semanticHash())
        let portable = try PackageWriter().write(snapshot: local, to: tempRoot.appendingPathComponent("Packed.macpoly"))
        XCTAssertEqual(portable.manifest.requiredFeatures, [])
        XCTAssertEqual(portable.manifest.minimumReaderVersion, "1.0.0")
        XCTAssertEqual(local.images[image.id]?.encodedBytes, image.encodedBytes)

        let header = url.appendingPathComponent("manifest.json")
        var manifest = try CanonicalJSONParser.parseObject(data: Data(contentsOf: header))
        manifest["minimumReaderVersion"] = .string("1.0.0")
        try CanonicalJSONEncoder.encode(.object(manifest)).write(to: header)
        XCTAssertThrowsError(try PackageReader().read(at: url))
        manifest["requiredFeatures"] = .array([])
        try CanonicalJSONEncoder.encode(.object(manifest)).write(to: header)
        XCTAssertThrowsError(try PackageReader().read(at: url))
    }

    func testQ05InterruptedMigrationPreservesSourceAtEveryWriteStage() throws {
        let source = tempRoot.appendingPathComponent("Source.macpoly")
        let scene = makeRichSnapshot()
        let manifest = try PackageWriter().write(snapshot: scene, to: source).manifest
        let header = try Data(contentsOf: source.appendingPathComponent("manifest.json"))
        let faults: [StorageFault] = [.diskFull, .failBeforeStaging, .failMidMember(pathSubstring: "scene.json"),
            .diskFullOnWrite(pathSubstring: "manifest.json"), .diskFullOnSync(pathSubstring: "scene.json"),
            .diskFullOnSync(pathSubstring: "manifest.json"), .diskFullOnPublish, .failBeforeReplacement,
            .failAfterReplacement] + manifest.inventory.map { .diskFullOnWrite(pathSubstring: $0.path) }
        for (index, fault) in faults.enumerated() {
            let dest = tempRoot.appendingPathComponent("Copy-\(index).macpoly")
            let fs = FaultInjectingFileSystem(base: LocalFileSystem(), faults: [fault])
            XCTAssertThrowsError(try PackageMigration.migrateCopy(from: source, to: dest, fileSystem: fs))
            XCTAssertTrue(fs.recordedTriggeredFaults.contains(fault), "\(fault)")
            XCTAssertEqual(try Data(contentsOf: source.appendingPathComponent("manifest.json")), header)
            XCTAssertEqual(try PackageReader().read(at: source).snapshot.semanticHash(), scene.semanticHash())
            XCTAssertTrue(stagingDirectories(in: tempRoot).isEmpty)
            if fault == .failAfterReplacement {
                XCTAssertEqual(try PackageReader().read(at: dest).snapshot.semanticHash(), scene.semanticHash())
            } else {
                XCTAssertFalse(FileManager.default.fileExists(atPath: dest.path))
            }
        }
    }

    // MARK: - T02: Unknown Optional Fields Preservation

    func testT02UnknownOptionalFieldsPreservedRoundTrip() throws {
        let snapshot = makeRichSnapshot()
        let pkgURL = tempRoot.appendingPathComponent("UnknownFields.macpoly", isDirectory: true)
        _ = try PackageWriter().write(snapshot: snapshot, to: pkgURL)

        // Add unknown optional fields to scene.json and manifest.json
        let sceneURL = pkgURL.appendingPathComponent("scene.json")
        var sceneObj = try CanonicalJSONParser.parseObject(data: Data(contentsOf: sceneURL), memberName: "scene.json")
        sceneObj["futureSceneExtension"] = .object(["tag": .string("v1.1-preview"), "weight": .double(0.75)])
        let newSceneData = try CanonicalJSONEncoder.encode(.object(sceneObj))
        try newSceneData.write(to: sceneURL)
        try updateManifestInventory(at: pkgURL, updatedMember: "scene.json", newData: newSceneData)

        let manifestURL = pkgURL.appendingPathComponent("manifest.json")
        var manObj = try CanonicalJSONParser.parseObject(data: Data(contentsOf: manifestURL), memberName: "manifest.json")
        manObj["futureManifestNote"] = .string("keep-me")
        try CanonicalJSONEncoder.encode(.object(manObj)).write(to: manifestURL)

        let loaded = try PackageReader().read(at: pkgURL)
        XCTAssertFalse(loaded.snapshot.isReadOnly)
        XCTAssertNotNil(loaded.snapshot.unknownOptionalJSON["scene:futureSceneExtension"])
        XCTAssertNotNil(loaded.snapshot.unknownOptionalJSON["manifest:futureManifestNote"])

        // Re-save to new URL and verify unknown optional fields survived
        let resavedURL = tempRoot.appendingPathComponent("UnknownFieldsResaved.macpoly", isDirectory: true)
        _ = try PackageWriter().write(snapshot: loaded.snapshot, to: resavedURL, options: PackageWriteOptions(isSaveCopy: true))

        let resavedScene = try CanonicalJSONParser.parseObject(data: Data(contentsOf: resavedURL.appendingPathComponent("scene.json")))
        let resavedManifest = try CanonicalJSONParser.parseObject(data: Data(contentsOf: resavedURL.appendingPathComponent("manifest.json")))
        XCTAssertEqual(resavedScene["futureSceneExtension"], .object(["tag": .string("v1.1-preview"), "weight": .double(0.75)]))
        XCTAssertEqual(resavedManifest["futureManifestNote"], .string("keep-me"))
    }

    // MARK: - T02: Future Major Version, Minimum Reader Version, Unknown Required Features

    func testT02FutureVersionAndUnknownRequiredFeaturesRefusedWithoutMutatingSource() throws {
        let snapshot = DocumentSnapshot.makeEmpty(name: "CompatTest")
        let pkgURL = tempRoot.appendingPathComponent("FutureCompat.macpoly", isDirectory: true)
        _ = try PackageWriter().write(snapshot: snapshot, to: pkgURL)
        let manifestURL = pkgURL.appendingPathComponent("manifest.json")

        // 1. major = 2
        var manObj = try CanonicalJSONParser.parseObject(data: Data(contentsOf: manifestURL))
        manObj["major"] = .int64(2)
        let major2Bytes = try CanonicalJSONEncoder.encode(.object(manObj))
        try major2Bytes.write(to: manifestURL)

        XCTAssertThrowsError(try PackageReader().read(at: pkgURL)) { error in
            XCTAssertEqual(error as? StorageError, .unsupportedMajorVersion(found: 2, maxSupported: 1))
        }
        XCTAssertEqual(try Data(contentsOf: manifestURL), major2Bytes)

        // 2. minimumReaderVersion = "2.5.0"
        manObj["major"] = .int64(1)
        manObj["minimumReaderVersion"] = .string("2.5.0")
        let minReaderBytes = try CanonicalJSONEncoder.encode(.object(manObj))
        try minReaderBytes.write(to: manifestURL)

        XCTAssertThrowsError(try PackageReader().read(at: pkgURL)) { error in
            XCTAssertEqual(error as? StorageError, .unsupportedMinimumReaderVersion(required: "2.5.0", current: PolyStorageModule.currentReaderVersion))
        }
        XCTAssertEqual(try Data(contentsOf: manifestURL), minReaderBytes)

        // 3. unknown requiredFeatures
        manObj["minimumReaderVersion"] = .string("1.0.0")
        manObj["requiredFeatures"] = .array([.string("procedural.graphs"), .string("character.rigging")])
        let featBytes = try CanonicalJSONEncoder.encode(.object(manObj))
        try featBytes.write(to: manifestURL)

        XCTAssertThrowsError(try PackageReader().read(at: pkgURL)) { error in
            XCTAssertEqual(error as? StorageError, .unsupportedRequiredFeatures(["character.rigging", "procedural.graphs"]))
            XCTAssertEqual(error.localizedDescription, "This project uses something this version of MacPoly doesn't know yet. Open it with a newer MacPoly.")
            XCTAssertEqual((error as? StorageError)?.unknownFeatures, ["character.rigging", "procedural.graphs"], "Agents still learn the names.")
        }
        XCTAssertEqual(try Data(contentsOf: manifestURL), featBytes)
    }

    // MARK: - T02: Corrupt/Missing Image Opens in Explicit Repair Mode & Blocks Save

    func testT02CorruptImageOpensInRepairModeAndBlocksSave() throws {
        let snapshot = makeRichSnapshot()
        let pkgURL = tempRoot.appendingPathComponent("CorruptImage.macpoly", isDirectory: true)
        let writeRes = try PackageWriter().write(snapshot: snapshot, to: pkgURL)

        // Corrupt one image file on disk
        let firstImageEntry = try XCTUnwrap(writeRes.manifest.inventory.first { $0.path.hasPrefix("images/") })
        let imageURL = pkgURL.appendingPathComponent(firstImageEntry.path)
        var corrupted = try Data(contentsOf: imageURL)
        corrupted[0] ^= 0xFF
        corrupted[1] ^= 0xFF
        try corrupted.write(to: imageURL)

        let loaded = try PackageReader().read(at: pkgURL)
        XCTAssertTrue(loaded.requiresRepair)
        XCTAssertFalse(loaded.snapshot.repairIssues.isEmpty)
        let brokenImages = loaded.snapshot.images.values.filter(\.isMissingOrCorrupt)
        XCTAssertFalse(brokenImages.isEmpty)
        for img in brokenImages {
            XCTAssertEqual(img.originalRelativePath, firstImageEntry.path)
        }

        // Normal save must be blocked until repaired (DOC-02)
        let outURL = tempRoot.appendingPathComponent("ShouldFailSave.macpoly", isDirectory: true)
        XCTAssertThrowsError(try PackageWriter().write(snapshot: loaded.snapshot, to: outURL)) { error in
            guard case StorageError.repairRequired = error else {
                return XCTFail("Expected repairRequired, got \(error)")
            }
        }

        // Repairing/replacing the corrupt image unlocks saving
        var repaired = loaded.snapshot
        let replacementBytes = makePNGFixture(width: 64, height: 64, extraPayloadByte: 0x99)
        for img in brokenImages {
            repaired.images[img.id] = ImageResource(
                id: img.id,
                name: img.name,
                format: .png,
                width: 64,
                height: 64,
                encodedBytes: replacementBytes,
                isMissingOrCorrupt: false
            )
        }
        repaired.repairIssues.removeAll()

        let repairedWrite = try PackageWriter().write(snapshot: repaired, to: outURL, options: PackageWriteOptions(isSaveCopy: true))
        XCTAssertEqual(repairedWrite.generation, 1)
    }

    // MARK: - T02: Structural Corruption (.mpmesh, manifest.json) Blocks Editable Open

    func testMeshValidationHandlesSparseIDsAndRejectsCrossDomainCollisions() throws {
        let mesh = MeshHandle.sinusoidGrid(quadsX: 9, quadsZ: 9, sizeX: 1, sizeZ: 1, amplitude: 0.1, seed: 421)
        var bytes = try mesh.encodeMPMesh().get()
        func replace(_ offset: Int, _ id: UInt64) {
            withUnsafeBytes(of: id.littleEndian) {
                bytes.replaceSubrange(offset..<(offset + 8), with: $0)
            }
        }
        // Each v1 directory entry starts with type, stride, and payload offset.
        let cornerStart = bytes.withUnsafeBytes {
            Int(UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: 40 + 3 * 32 + 8, as: UInt64.self)))
        }
        let sparseID = UInt64.max - 42
        replace(24, sparseID + 1)
        replace(cornerStart, sparseID)
        let decoded = try MeshHandle.decodeMPMesh(data: bytes).get().mesh
        XCTAssertEqual(decoded.corners[0].id, sparseID)
        XCTAssertEqual(try decoded.encodeMPMesh().get(), bytes)

        for duplicate in [mesh.edges[0].id, mesh.faces[0].id, sparseID] {
            replace(cornerStart + 48, duplicate)
            guard case .failure(.geometryFailure(_, _, let diagnostics)) = MeshHandle.decodeMPMesh(data: bytes) else {
                return XCTFail("Accepted a duplicate element ID")
            }
            XCTAssertTrue(diagnostics.contains { $0.message.contains("Duplicate or zero") })
        }
    }

    func testPackageRejectsPinchedVertexEvenWithValidInventory() throws {
        let positions: [SIMD3<Double>] = [.zero, SIMD3(1, 0, 0), SIMD3(0, 1, 0),
                                          SIMD3(-1, 0, 0), SIMD3(0, -1, 0)]
        let sphere = MeshHandle.uvSphere(segments: 64, rings: 8)
        let preview = try MeshHandle.buildFromRaw(id: sphere.meshID, positions: positions, faceCornerCounts: [3, 3],
            faceVertexIndices: [0, 1, 2, 0, 3, 4], allowReadOnlyFallback: true).get()
        XCTAssertEqual(preview.status, .nonManifold)
        let url = tempRoot.appendingPathComponent("Pinched.macpoly", isDirectory: true)
        var snapshot = DocumentSnapshot.makeDefault()
        snapshot.meshes[sphere.meshID] = sphere
        let saved = try PackageWriter().write(snapshot: snapshot, to: url)
        let reopened = try PackageReader().read(at: url)
        XCTAssertEqual(reopened.snapshot.meshes[sphere.meshID]?.contentHashHex, sphere.contentHashHex)
        let member = try XCTUnwrap(saved.manifest.inventory.first { $0.path.contains(sphere.meshID.uuidString) })
        let data = try preview.mesh.encodeMPMesh().get()
        try data.write(to: url.appendingPathComponent(member.path))
        try updateManifestInventory(at: url, updatedMember: member.path, newData: data)
        XCTAssertThrowsError(try PackageReader().read(at: url)) { error in
            guard case StorageError.corruptMesh(_, _, let detail) = error else {
                return XCTFail("Expected a corrupt mesh diagnostic, got \(error)")
            }
            XCTAssertTrue(detail.contains("touch at a single vertex"), detail)
        }
    }

    func testT02CorruptMeshAndManifestBlockOpen() throws {
        let snapshot = makeRichSnapshot()
        let pkgURL = tempRoot.appendingPathComponent("CorruptMesh.macpoly", isDirectory: true)
        let writeRes = try PackageWriter().write(snapshot: snapshot, to: pkgURL)

        // Corrupt .mpmesh payload AND update manifest SHA-256 so binary decoder rejects it as corruptMesh
        let meshEntry = try XCTUnwrap(writeRes.manifest.inventory.first { $0.path.hasPrefix("meshes/") })
        let garbage = Data("NOT_A_VALID_MPMS_BINARY_PAYLOAD_1234567890".utf8)
        try garbage.write(to: pkgURL.appendingPathComponent(meshEntry.path))
        try updateManifestInventory(at: pkgURL, updatedMember: meshEntry.path, newData: garbage)

        XCTAssertThrowsError(try PackageReader().read(at: pkgURL)) { error in
            guard case StorageError.corruptMesh = error else {
                return XCTFail("Expected corruptMesh, got \(error)")
            }
        }

        // Corrupt manifest.json syntax
        let badManURL = tempRoot.appendingPathComponent("CorruptManifest.macpoly", isDirectory: true)
        _ = try PackageWriter().write(snapshot: snapshot, to: badManURL)
        try Data("{ invalid json".utf8).write(to: badManURL.appendingPathComponent("manifest.json"))

        XCTAssertThrowsError(try PackageReader().read(at: badManURL, recoveryAvailable: true)) { error in
            guard case StorageError.structuralCorruption(let member, _, let recoveryAvailable) = error else {
                return XCTFail("Expected structuralCorruption, got \(error)")
            }
            XCTAssertEqual(member, "manifest.json")
            XCTAssertTrue(recoveryAvailable)
        }
    }

    // MARK: - T02 & T19: Untrusted Input Validation (Duplicate Keys, Invalid UTF-8, Symlinks, Traversal, Oversized Images)

    func testT02DuplicateJSONKeyAndInvalidUTF8Rejected() throws {
        let dupJSON = Data("{\"a\":1,\"b\":2,\"a\":3}".utf8)
        XCTAssertThrowsError(try CanonicalJSONParser.parse(data: dupJSON, memberName: "scene.json")) { error in
            XCTAssertEqual(error as? StorageError, .duplicateJSONKey(member: "scene.json", key: "a", path: "$"))
        }

        // Nested duplicate key
        let nestedDup = Data("{\"outer\":{\"x\":1,\"x\":2}}".utf8)
        XCTAssertThrowsError(try CanonicalJSONParser.parse(data: nestedDup, memberName: "scene.json")) { error in
            XCTAssertEqual(error as? StorageError, .duplicateJSONKey(member: "scene.json", key: "x", path: "$.outer"))
        }

        // Invalid UTF-8 bytes (overlong / invalid continuation)
        let badUTF8 = Data([0x7B, 0x22, 0xFF, 0xFE, 0x22, 0x3A, 0x31, 0x7D])
        XCTAssertThrowsError(try CanonicalJSONParser.parse(data: badUTF8, memberName: "manifest.json")) { error in
            XCTAssertEqual(error as? StorageError, .invalidUTF8(member: "manifest.json"))
        }

        // Non-finite float rejected on encode
        XCTAssertThrowsError(try CanonicalJSONEncoder.encode(.double(.nan), memberName: "scene.json")) { error in
            guard case StorageError.nonFiniteNumber = error else {
                return XCTFail("Expected nonFiniteNumber, got \(error)")
            }
        }
        XCTAssertThrowsError(try CanonicalJSONEncoder.encode(.double(.infinity), memberName: "scene.json")) { error in
            guard case StorageError.nonFiniteNumber = error else {
                return XCTFail("Expected nonFiniteNumber, got \(error)")
            }
        }
    }

    func testT02SymlinkTraversalAndCaseCollisionRejected() throws {
        // Path traversal & absolute path validation
        XCTAssertThrowsError(try PackagePathValidator.validateRelativeMemberPath("../secret.txt"))
        XCTAssertThrowsError(try PackagePathValidator.validateRelativeMemberPath("meshes/../../etc/passwd"))
        XCTAssertThrowsError(try PackagePathValidator.validateRelativeMemberPath("/etc/passwd"))
        XCTAssertThrowsError(try PackagePathValidator.validateRelativeMemberPath("meshes\\a.mpmesh"))
        XCTAssertThrowsError(try PackagePathValidator.validateCaseFoldedUniqueness(["scene.json", "Scene.JSON"]))

        // Symlink inside package rejected before reading
        let snapshot = DocumentSnapshot.makeEmpty(name: "SymlinkTest")
        let pkgURL = tempRoot.appendingPathComponent("HasSymlink.macpoly", isDirectory: true)
        _ = try PackageWriter().write(snapshot: snapshot, to: pkgURL)

        let outsideFile = tempRoot.appendingPathComponent("outside.txt")
        try Data("secret".utf8).write(to: outsideFile)
        try FileManager.default.createSymbolicLink(
            at: pkgURL.appendingPathComponent("evil_link.txt"),
            withDestinationURL: outsideFile
        )

        XCTAssertThrowsError(try PackageReader().read(at: pkgURL)) { error in
            guard case StorageError.symlinkRejected(let path) = error else {
                return XCTFail("Expected symlinkRejected, got \(error)")
            }
            XCTAssertEqual(path, "evil_link.txt")
        }
    }

    func testT02OversizedImageHeaderRejectedBeforeAllocation() throws {
        // 9000x9000 PNG header (only 45 bytes total on disk!) -> rejected immediately without decoding pixels
        let hugePNG = makePNGFixture(width: 9000, height: 9000)
        XCTAssertThrowsError(
            try ImageHeaderInspector.inspect(data: hugePNG, expectedFormat: .png, memberName: "images/huge.png")
        ) { error in
            XCTAssertEqual(
                error as? StorageError,
                .limitExceeded(kind: "textureAxis", measured: 9000, limit: 8192, member: "images/huge.png")
            )
        }

        // 9000x9000 JPEG header -> rejected immediately
        let hugeJPEG = makeJPEGFixture(width: 9000, height: 9000)
        XCTAssertThrowsError(
            try ImageHeaderInspector.inspect(data: hugeJPEG, expectedFormat: .jpeg, memberName: "images/huge.jpg")
        ) { error in
            XCTAssertEqual(
                error as? StorageError,
                .limitExceeded(kind: "textureAxis", measured: 9000, limit: 8192, member: "images/huge.jpg")
            )
        }

        // Cumulative decoded RGBA8 texture budget > 1 GiB rejected in PackageReader
        // One 8192x8192 RGBA8 image = 268,435,456 bytes (256 MiB); 5 distinct images = 1.25 GiB > 1 GiB limit!
        var snap = DocumentSnapshot.makeEmpty(name: "HugeTextures")
        for i in 0..<5 {
            let png = makePNGFixture(width: 8192, height: 8192, extraPayloadByte: UInt8(i))
            let img = ImageResource(name: "Tex\(i).png", format: .png, width: 8192, height: 8192, encodedBytes: png)
            snap.images[img.id] = img
        }
        let overBudgetURL = tempRoot.appendingPathComponent("OverBudget.macpoly", isDirectory: true)
        XCTAssertThrowsError(try PackageWriter().write(snapshot: snap, to: overBudgetURL)) { error in
            guard case StorageError.limitExceeded(let kind, let measured, let limit, _) = error else {
                return XCTFail("Expected limitExceeded(decodedTextureBytes), got \(error)")
            }
            XCTAssertEqual(kind, "decodedTextureBytes")
            XCTAssertGreaterThan(measured, limit)
        }
    }

    // MARK: - T03: Fault Injection Across Every Save Stage

    func testT03FaultInjectionLeavesCompleteOldOrNewGeneration() throws {
        let pkgURL = tempRoot.appendingPathComponent("FaultTarget.macpoly", isDirectory: true)
        let localFS = LocalFileSystem()
        let reader = PackageReader(fileSystem: localFS)

        // Write clean generation 1 ("Gen1")
        var snap1 = makeRichSnapshot(name: "Gen1")
        let gen1Write = try PackageWriter(fileSystem: localFS).write(snapshot: snap1, to: pkgURL)
        snap1.generation = gen1Write.generation
        let gen1Hash = snap1.semanticHash()

        var snap2 = snap1
        snap2.name = "Gen2"
        snap2.revision = 5
        let gen2Hash = snap2.semanticHash()
        XCTAssertNotEqual(gen1Hash, gen2Hash)

        // 1. Fail before staging -> Gen1 intact, no leftover staging dirs
        let fsBeforeStaging = FaultInjectingFileSystem(base: localFS, faults: [.failBeforeStaging])
        XCTAssertThrowsError(try PackageWriter(fileSystem: fsBeforeStaging).write(snapshot: snap2, to: pkgURL))
        let after1 = try reader.read(at: pkgURL)
        XCTAssertEqual(after1.snapshot.generation, 1)
        XCTAssertEqual(after1.snapshot.name, "Gen1")
        XCTAssertEqual(after1.snapshot.semanticHash(), gen1Hash)
        XCTAssertTrue(stagingDirectories(in: tempRoot).isEmpty)

        // 2. Fail mid-member ("scene.json") -> Gen1 intact, staging dir cleaned up
        let fsMidMember = FaultInjectingFileSystem(base: localFS, faults: [.failMidMember(pathSubstring: "scene.json")])
        XCTAssertThrowsError(try PackageWriter(fileSystem: fsMidMember).write(snapshot: snap2, to: pkgURL))
        let after2 = try reader.read(at: pkgURL)
        XCTAssertEqual(after2.snapshot.generation, 1)
        XCTAssertEqual(after2.snapshot.name, "Gen1")
        XCTAssertEqual(after2.snapshot.semanticHash(), gen1Hash)
        XCTAssertTrue(stagingDirectories(in: tempRoot).isEmpty)

        // 3. Fail before replacement -> Gen1 intact, staging dir cleaned up
        let fsBeforeReplace = FaultInjectingFileSystem(base: localFS, faults: [.failBeforeReplacement])
        XCTAssertThrowsError(try PackageWriter(fileSystem: fsBeforeReplace).write(snapshot: snap2, to: pkgURL))
        let after3 = try reader.read(at: pkgURL)
        XCTAssertEqual(after3.snapshot.generation, 1)
        XCTAssertEqual(after3.snapshot.name, "Gen1")
        XCTAssertTrue(stagingDirectories(in: tempRoot).isEmpty)

        // 4. Disk full & permission denied -> Gen1 intact
        let fsDiskFull = FaultInjectingFileSystem(base: localFS, faults: [.diskFull])
        XCTAssertThrowsError(try PackageWriter(fileSystem: fsDiskFull).write(snapshot: snap2, to: pkgURL)) { err in
            guard case StorageError.diskFull = err else { return XCTFail("Expected diskFull, got \(err)") }
        }
        let fsPerm = FaultInjectingFileSystem(base: localFS, faults: [.permissionDenied])
        XCTAssertThrowsError(try PackageWriter(fileSystem: fsPerm).write(snapshot: snap2, to: pkgURL)) { err in
            guard case StorageError.permissionDenied = err else { return XCTFail("Expected permissionDenied, got \(err)") }
        }
        XCTAssertEqual(try reader.read(at: pkgURL).snapshot.name, "Gen1")

        // 5. Fail immediately AFTER replacement -> error returned, but reopen yields COMPLETE new Gen2!
        let fsAfterReplace = FaultInjectingFileSystem(base: localFS, faults: [.failAfterReplacement])
        XCTAssertThrowsError(try PackageWriter(fileSystem: fsAfterReplace).write(snapshot: snap2, to: pkgURL))
        let after5 = try reader.read(at: pkgURL)
        XCTAssertEqual(after5.snapshot.generation, 2)
        XCTAssertEqual(after5.snapshot.name, "Gen2")
        XCTAssertEqual(after5.snapshot.semanticHash(), gen2Hash)
        XCTAssertTrue(stagingDirectories(in: tempRoot).isEmpty)
    }

    // MARK: - T03: External Writer Conflict Detection & Dirty State During Save

    func testT03ExternalWriterConflictAndDirtyStateTracking() throws {
        let pkgURL = tempRoot.appendingPathComponent("Conflict.macpoly", isDirectory: true)
        let localFS = LocalFileSystem()

        var snap = makeRichSnapshot(name: "SharedDoc")
        let initialWrite = try PackageWriter(fileSystem: localFS).write(snapshot: snap, to: pkgURL)
        snap.generation = initialWrite.generation

        // Simulate external writer bumping generation during staging (right before atomic replacement)
        let faultFS = FaultInjectingFileSystem(base: localFS, faults: [.simulateExternalWriter(bumpGeneration: 1)])
        var localEdit = snap
        localEdit.name = "LocalEdit"
        localEdit.revision = 2

        XCTAssertThrowsError(
            try PackageWriter(fileSystem: faultFS).write(
                snapshot: localEdit,
                to: pkgURL,
                options: PackageWriteOptions(
                    expectedGeneration: initialWrite.generation,
                    expectedFileIdentity: initialWrite.fileIdentity
                )
            )
        ) { error in
            guard case StorageError.externalConflict(let expected, let actual, _) = error else {
                return XCTFail("Expected externalConflict, got \(error)")
            }
            XCTAssertEqual(expected, 1)
            XCTAssertEqual(actual, 2)
        }

        // Verify the external writer's generation 2 was NOT overwritten
        let diskAfterConflict = try PackageReader(fileSystem: localFS).read(at: pkgURL)
        XCTAssertEqual(diskAfterConflict.snapshot.generation, 2)
        XCTAssertEqual(diskAfterConflict.snapshot.name, "SharedDoc")

        // Verify dirty state tracking when a new edit happens while a save of revision 1 is in flight (DOC-03)
        var saveState = DocumentSaveState(currentRevision: 1)
        XCTAssertTrue(saveState.isDirty)

        // Capture immutable revision 1 for save
        var rev1Snap = makeRichSnapshot(name: "Rev1")
        rev1Snap.revision = 1
        // New edit commits revision 2 before save completes
        saveState.recordCommit(revision: 2)
        let writeRes = try PackageWriter(fileSystem: localFS).write(
            snapshot: rev1Snap,
            to: tempRoot.appendingPathComponent("DirtyCheck.macpoly", isDirectory: true)
        )
        saveState.recordSaveCompletion(writeRes)
        // Only revision 1 was saved, so document MUST remain dirty because currentRevision == 2!
        XCTAssertEqual(saveState.lastSavedRevision, 1)
        XCTAssertTrue(saveState.isDirty)

        // Saving revision 2 clears dirty flag
        var rev2Snap = rev1Snap
        rev2Snap.generation = writeRes.generation
        rev2Snap.revision = 2
        let writeRes2 = try PackageWriter(fileSystem: localFS).write(
            snapshot: rev2Snap,
            to: tempRoot.appendingPathComponent("DirtyCheck.macpoly", isDirectory: true),
            options: PackageWriteOptions(
                expectedGeneration: writeRes.generation,
                expectedFileIdentity: writeRes.fileIdentity
            )
        )
        saveState.recordSaveCompletion(writeRes2)
        XCTAssertFalse(saveState.isDirty)
    }

    // MARK: - T03: Recovery Checkpoints, Blob Deduplication, Corrupt Newest Fallback, Coalescing, Retirement

    func testT03RecoveryUntitledCrashFallbackAndRetirement() async throws {
        let recoveryBase = tempRoot.appendingPathComponent("RecoveryStore", isDirectory: true)
        let manager = RecoveryManager(baseDirectory: recoveryBase)

        // Untitled document with images -> write 3 checkpoints, verify only 2 retained and blobs deduplicated
        var doc = makeRichSnapshot(name: "UntitledProp")
        doc.revision = 1
        _ = try await manager.writeCheckpoint(for: doc, isUntitled: true)

        doc.revision = 2
        doc.name = "UntitledProp_Rev2"
        _ = try await manager.writeCheckpoint(for: doc, isUntitled: true)

        doc.revision = 3
        doc.name = "UntitledProp_Rev3"
        let cp3 = try await manager.writeCheckpoint(for: doc, isUntitled: true)

        // Retain up to 2 verified checkpoints
        let retainedDirs = try await manager.checkpointDirectories(for: doc.documentID)
        XCTAssertEqual(retainedDirs.count, 2)

        // Shared blobs directory deduplicates images across all checkpoints (3 ImageResources -> 2 unique blobs)
        let blobFiles = try FileManager.default.contentsOfDirectory(atPath: recoveryBase.appendingPathComponent("blobs").path)
        XCTAssertEqual(blobFiles.count, 2)

        // Corrupt the NEWEST checkpoint (rev 3) by truncating its scene.json -> verify automatic fallback to valid rev 2!
        let newestSceneURL = cp3.checkpointURL.appendingPathComponent("scene.json")
        try Data("{\"corrupt".utf8).write(to: newestSceneURL)

        let discovered = try await manager.discoverRecoverableDocuments()
        XCTAssertEqual(discovered.count, 1)
        let info = try XCTUnwrap(discovered.first)
        XCTAssertEqual(info.documentID, doc.documentID)
        XCTAssertEqual(info.revision, 2)
        XCTAssertEqual(info.documentName, "UntitledProp_Rev2")
        XCTAssertTrue(info.isUntitled)
        XCTAssertTrue(info.fellBackFromCorruptCheckpoint)

        // Open recovered copy -> MUST have a brand new DocumentID and generation == 0 (unsaved copy!)
        let recovered = try await manager.openRecoveredCopy(from: info)
        XCTAssertNotEqual(recovered.snapshot.documentID, doc.documentID)
        XCTAssertEqual(recovered.snapshot.generation, 0)
        XCTAssertEqual(recovered.snapshot.revision, 2)
        XCTAssertEqual(recovered.snapshot.name, "UntitledProp_Rev2")
        XCTAssertFalse(recovered.requiresRepair)
        XCTAssertEqual(recovered.snapshot.images.count, 3)

        // Clean close retires checkpoints AND garbage-collects unreferenced shared blobs
        try await manager.retireCheckpoints(for: doc.documentID)
        let afterRetire = try await manager.discoverRecoverableDocuments()
        XCTAssertTrue(afterRetire.isEmpty)
        let blobsAfterRetire = try FileManager.default.contentsOfDirectory(atPath: recoveryBase.appendingPathComponent("blobs").path)
        XCTAssertTrue(blobsAfterRetire.isEmpty)
    }

    func testRecoveryReloadAcceptsReusedRevisionAndRetiresOnlyAPreviousHistory() async throws {
        let package = tempRoot.appendingPathComponent("Shot.macpoly")
        _ = try PackageWriter().write(snapshot: .makeDefault(), to: package)
        let reader = PackageReader()
        let manager = RecoveryManager(baseDirectory: tempRoot.appendingPathComponent("Recovery"))
        var session = RecoverySession()
        XCTAssertNil(session.beginNewHistory(), "First open has no checkpoints to retire")

        let original = try reader.read(at: package).snapshot
        let object = try XCTUnwrap(original.objectOrder.first)
        let before = TransactionHistory(initialSnapshot: original)
        XCTAssertTrue(before.commit(command: .renameObject(objectID: object, newName: "Discarded")).isCommitted)
        let old = try XCTUnwrap(session.requestCheckpoint(before.committedSnapshot))
        _ = try await manager.writeCheckpoint(for: old)
        XCTAssertNil(session.requestCheckpoint(before.committedSnapshot))

        let reloaded = try reader.read(at: package).snapshot
        let previous = try XCTUnwrap(session.beginNewHistory())
        XCTAssertEqual(previous, old.documentID)
        XCTAssertNotEqual(previous, session.id)
        let after = TransactionHistory(initialSnapshot: reloaded)
        XCTAssertTrue(after.commit(command: .renameObject(objectID: object, newName: "Keep")).isCommitted)
        XCTAssertEqual(after.committedSnapshot.revision, old.revision)
        let replacement = try XCTUnwrap(session.requestCheckpoint(after.committedSnapshot))
        _ = try await manager.writeCheckpoint(for: replacement)
        // Even a delayed retirement cannot affect the reloaded document.
        try await manager.retireCheckpoints(for: previous)
        let choices = try await manager.discoverRecoverableDocuments()
        XCTAssertEqual(choices.map(\.documentID), [session.id])
        let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(choices.first))
        XCTAssertEqual(recovered.snapshot.objects[object]?.name, "Keep")
    }

    func testRecoveryUndoAfterCleanSaveReplacesCancelledRetry() async throws {
        let fs = HookedFileSystem()
        let manager = RecoveryManager(baseDirectory: tempRoot.appendingPathComponent("Recovery"),
                                      fileSystem: fs, retrySchedule: { _ in .seconds(60) })
        var session = RecoverySession()
        let scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objectOrder.first)
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: .renameObject(objectID: object, newName: "Earlier")).isCommitted)
        let first = try XCTUnwrap(session.requestCheckpoint(history.committedSnapshot))
        fs.onWrite = { _ in throw StorageError.diskFull(requiredBytes: 1, availableBytes: 0) }
        await manager.scheduleCheckpoint(for: first)
        await manager.waitForIdle(documentID: session.id)
        let warning = await manager.protectionWarning(for: session.id)
        XCTAssertNotNil(warning)

        // Completing an older save must not reset the outstanding request.
        XCTAssertFalse(session.recordSave(writtenRevision: scene.revision, currentRevision: first.revision))
        XCTAssertNil(session.requestCheckpoint(history.committedSnapshot))

        XCTAssertTrue(history.commit(command: .renameObject(objectID: object, newName: "Saved")).isCommitted)
        let result = try PackageWriter().write(snapshot: history.committedSnapshot, to: tempRoot.appendingPathComponent("Saved.macpoly"))
        history.markSaved(revision: result.writtenRevision, newGeneration: result.generation, packageURL: result.url)
        let current = session.recordSave(writtenRevision: result.writtenRevision, currentRevision: history.committedSnapshot.revision)
        XCTAssertTrue(current)
        await manager.recordSave(of: session.id, revision: result.writtenRevision, isCurrentRevision: current)
        let cleared = await manager.protectionWarning(for: session.id)
        XCTAssertNil(cleared)

        fs.onWrite = nil
        _ = try history.undo().get()
        XCTAssertTrue(history.isDirty)
        XCTAssertEqual(history.committedSnapshot.revision, first.revision)
        let retry = try XCTUnwrap(session.requestCheckpoint(history.committedSnapshot))
        XCTAssertNil(session.requestCheckpoint(history.committedSnapshot))
        await manager.scheduleCheckpoint(for: retry)
        await manager.waitForIdle(documentID: session.id)
        let choices = try await manager.discoverRecoverableDocuments()
        let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(choices.first))
        XCTAssertEqual(recovered.snapshot.objects[object]?.name, "Earlier")
        XCTAssertTrue(session.recordSave(writtenRevision: retry.revision, currentRevision: retry.revision))
        XCTAssertEqual(session.beginNewHistory(), retry.documentID, "Resetting duplicate suppression must not forget ownership")
    }

    func testRecoveryRetriesFailedSequenceScanWithoutLosingTheNewestEdit() async throws {
        let initial = RecoveryManager(baseDirectory: tempRoot)
        var scene = DocumentSnapshot.makeEmpty(name: "Restart")
        for revision in UInt64(1)...3 {
            scene.revision = revision
            _ = try await initial.writeCheckpoint(for: scene)
        }
        let fs = HookedFileSystem()
        let restored = expectation(description: "checkpoint retried and protected")
        let warnings = LockedBox<[String?]>([])
        let manager = RecoveryManager(baseDirectory: tempRoot, fileSystem: fs,
            retrySchedule: { _ in .milliseconds(10) },
            onProtectionWarningChanged: { _, warning in
                warnings.withLock { $0.append(warning) }
                if warning == nil { restored.fulfill() }
            })
        fs.failNextListing.withLock { $0 = scene.documentID.uuidString }
        scene.revision = 4
        do {
            _ = try await manager.writeCheckpoint(for: scene)
            XCTFail("An incomplete scan cannot allocate a reliable sequence")
        } catch StorageError.ioError(let operation, _, _) {
            XCTAssertEqual(operation, "list")
        }
        await fulfillment(of: [restored], timeout: 10)
        let changes = warnings.withLock { $0 }
        XCTAssertEqual(changes.count, 2)
        XCTAssertNotNil(changes.first ?? nil)
        XCTAssertNil(changes.last ?? "missing")
        let choices = try await manager.discoverRecoverableDocuments()
        let latest = try XCTUnwrap(choices.first)
        XCTAssertEqual(latest.checkpointSequence, 4)
        let copy = try await manager.openRecoveredCopy(from: latest)
        XCTAssertEqual(copy.snapshot.revision, 4)
        let retained = try await manager.checkpointDirectories(for: scene.documentID)
        XCTAssertEqual(retained.count, 2)
    }

    func testRecoveryDoesNotReportSuccessAfterFailedPublishVerification() async throws {
        let fs = HookedFileSystem()
        let manager = RecoveryManager(baseDirectory: tempRoot, fileSystem: fs, retrySchedule: { _ in .seconds(60) })
        var scene = DocumentSnapshot.makeEmpty(name: "Check published data")
        _ = try await manager.writeCheckpoint(for: scene)
        scene.revision = 1
        fs.rejectPublishedManifest.withLock { $0 = true }
        do {
            _ = try await manager.writeCheckpoint(for: scene)
            XCTFail("A failed read-back must not acknowledge the checkpoint")
        } catch StorageError.ioError { }
        let warning = await manager.protectionWarning(for: scene.documentID)
        XCTAssertNotNil(warning)
        fs.rejectPublishedManifest.withLock { $0 = false }
        _ = try await manager.writeCheckpoint(for: scene)
        let latest = try await manager.discoverRecoverableDocuments()
        XCTAssertEqual(latest.first?.revision, 1)
        let cleared = await manager.protectionWarning(for: scene.documentID)
        XCTAssertNil(cleared)
    }

    func testRecoveryCoalescingHonorsUndoDuringASlowCheckpoint() async throws {
        let scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objectOrder.first)
        let history = TransactionHistory(initialSnapshot: scene)
        let fs = HookedFileSystem()
        let manager = RecoveryManager(baseDirectory: tempRoot, fileSystem: fs)
        let started = expectation(description: "first write reached disk")
        let release = DispatchSemaphore(value: 0)
        let first = LockedBox(true)
        fs.onWrite = { _ in
            guard first.withLock({ value in defer { value = false }; return value }) else { return }
            started.fulfill()
            _ = release.wait(timeout: .now() + 10)
        }
        func rename(_ name: String) {
            guard case .committed = history.commit(command: .renameObject(objectID: id, newName: name)) else {
                return XCTFail("Could not rename the object")
            }
        }
        rename("First")
        await manager.scheduleCheckpoint(for: history.committedSnapshot)
        await fulfillment(of: [started], timeout: 10)
        rename("Second")
        rename("Third")
        await manager.scheduleCheckpoint(for: history.committedSnapshot)
        _ = try history.undo().get()
        XCTAssertTrue(history.isDirty)
        await manager.scheduleCheckpoint(for: history.committedSnapshot)
        release.signal()
        await manager.waitForIdle(documentID: scene.documentID)
        let choices = try await manager.discoverRecoverableDocuments()
        let latest = try XCTUnwrap(choices.first)
        let recovered = try await manager.openRecoveredCopy(from: latest)
        XCTAssertEqual(recovered.snapshot.revision, history.committedSnapshot.revision)
        XCTAssertEqual(recovered.snapshot.objects[id]?.name, "Second")
        let writes = await manager.writeCount(for: scene.documentID)
        XCTAssertEqual(writes, 2)
    }

    func testRecoverySavingAPreUndoRevisionDoesNotCancelProtection() async throws {
        let fs = HookedFileSystem()
        let manager = RecoveryManager(baseDirectory: tempRoot, fileSystem: fs, retrySchedule: { _ in .seconds(60) })
        let started = expectation(description: "unsaved undo reached disk")
        let release = DispatchSemaphore(value: 0)
        fs.onWrite = { _ in
            started.fulfill()
            _ = release.wait(timeout: .now() + 10)
            throw StorageError.diskFull(requiredBytes: 1, availableBytes: 0)
        }
        var scene = DocumentSnapshot.makeEmpty(name: "Undo during save")
        scene.revision = 2
        await manager.scheduleCheckpoint(for: scene)
        await fulfillment(of: [started], timeout: 10)
        await manager.recordSave(of: scene.documentID, revision: 3)
        release.signal()
        await manager.waitForIdle(documentID: scene.documentID)
        var warning = await manager.protectionWarning(for: scene.documentID)
        XCTAssertNotNil(warning)
        await manager.recordSave(of: scene.documentID, revision: 3)
        warning = await manager.protectionWarning(for: scene.documentID)
        XCTAssertNotNil(warning)
        await manager.recordSave(of: scene.documentID, revision: 2)
        warning = await manager.protectionWarning(for: scene.documentID)
        XCTAssertNil(warning)
    }

    func testRecoveryCleanSaveSupersedesPendingEditsButKeepsAFollowingUndo() async throws {
        let fs = HookedFileSystem()
        let manager = RecoveryManager(baseDirectory: tempRoot, fileSystem: fs, retrySchedule: { _ in .seconds(60) })
        let started = expectation(description: "blocked write")
        let release = DispatchSemaphore(value: 0)
        let attempts = LockedBox(0)
        fs.onWrite = { _ in
            if attempts.withLock({ $0 += 1; return $0 }) == 1 {
                started.fulfill()
                _ = release.wait(timeout: .now() + 10)
            }
            throw StorageError.diskFull(requiredBytes: 1, availableBytes: 0)
        }
        var scene = DocumentSnapshot.makeEmpty(name: "Before save")
        scene.revision = 1
        await manager.scheduleCheckpoint(for: scene)
        await fulfillment(of: [started], timeout: 10)
        scene.revision = 3
        await manager.scheduleCheckpoint(for: scene)
        await manager.recordSave(of: scene.documentID, revision: 4, isCurrentRevision: true)
        scene.revision = 2
        scene.name = "After undo"
        await manager.scheduleCheckpoint(for: scene)
        release.signal()
        await manager.waitForIdle(documentID: scene.documentID)
        XCTAssertEqual(attempts.withLock { $0 }, 2)
        var warning = await manager.protectionWarning(for: scene.documentID)
        XCTAssertTrue(warning?.contains("After undo") == true)
        await manager.recordSave(of: scene.documentID, revision: 4, isCurrentRevision: true)
        warning = await manager.protectionWarning(for: scene.documentID)
        XCTAssertNil(warning)
    }

    func testRecoveryIncompleteScanReportsFailureAndKeepsOtherDocumentsAvailable() async throws {
        let fs = HookedFileSystem()
        let manager = RecoveryManager(baseDirectory: tempRoot, fileSystem: fs)
        let a = DocumentSnapshot.makeEmpty(name: "Hidden")
        let b = DocumentSnapshot.makeEmpty(name: "Available")
        _ = try await manager.writeCheckpoint(for: a)
        _ = try await manager.writeCheckpoint(for: b)
        fs.failNextListing.withLock { $0 = a.documentID.uuidString }
        do {
            _ = try await manager.discoverRecoverableDocuments()
            XCTFail("A failed directory read must not look like a complete scan")
        } catch StorageError.ioError(let operation, _, _) {
            XCTAssertEqual(operation, "list")
        }
        fs.denyAttributes.withLock { $0 = a.documentID.uuidString }
        let scan = try await manager.scanRecoverableDocuments()
        XCTAssertEqual(scan.documents.map(\.documentID), [b.documentID])
        XCTAssertEqual(scan.failures.count, 1)
        fs.denyAttributes.withLock { $0 = nil }
        let retry = try await manager.discoverRecoverableDocuments()
        XCTAssertEqual(Set(retry.map(\.documentID)), [a.documentID, b.documentID])
    }

    func testRecoveryUnreadableCheckpointFallsBackWithoutClaimingCorruption() async throws {
        let fs = HookedFileSystem()
        let manager = RecoveryManager(baseDirectory: tempRoot, fileSystem: fs)
        var scene = DocumentSnapshot.makeEmpty(name: "Temporarily inaccessible")
        scene.revision = 1
        _ = try await manager.writeCheckpoint(for: scene)
        scene.revision = 2
        let latest = try await manager.writeCheckpoint(for: scene)
        fs.inaccessiblePath.withLock { $0 = latest.checkpointURL.appendingPathComponent("manifest.json").standardizedFileURL.path }
        let choices = try await manager.discoverRecoverableDocuments()
        let older = try XCTUnwrap(choices.first)
        XCTAssertEqual(older.revision, 1)
        XCTAssertFalse(older.fellBackFromCorruptCheckpoint)
        XCTAssertNotNil(older.newerCheckpointUnavailable)
        let copy = try await manager.openRecoveredCopy(from: older)
        XCTAssertTrue(copy.diagnostics.contains { $0.code == "RECOVERY_NEWER_CHECKPOINT_UNAVAILABLE" })
        XCTAssertFalse(copy.diagnostics.contains { $0.code == "RECOVERY_FALLBACK_OLDER_CHECKPOINT" })
        fs.inaccessiblePath.withLock { $0 = nil }
        let retry = try await manager.discoverRecoverableDocuments()
        let newest = try XCTUnwrap(retry.first)
        XCTAssertNil(newest.newerCheckpointUnavailable)
        let complete = try await manager.openRecoveredCopy(from: newest)
        XCTAssertEqual(complete.snapshot.revision, 2)
    }

    func testT03RecoveryCoalescingAndProtectionWarning() async throws {
        let recoveryBase = tempRoot.appendingPathComponent("RecoveryCoalesce", isDirectory: true)
        let slowFS = FaultInjectingFileSystem(base: LocalFileSystem(), faults: [.delayWrite(milliseconds: 25)])
        let manager = RecoveryManager(baseDirectory: recoveryBase, fileSystem: slowFS)

        var snap = DocumentSnapshot.makeEmpty(name: "CoalescedDoc")
        for rev in UInt64(1)...UInt64(6) {
            snap.revision = rev
            await manager.scheduleCheckpoint(for: snap, isUntitled: false)
        }
        await manager.waitForIdle(documentID: snap.documentID)

        // Coalescing must execute strictly fewer writes than 6 while persisting the newest revision (6)
        let writes = await manager.writeCount(for: snap.documentID)
        XCTAssertLessThan(writes, 6)
        XCTAssertGreaterThanOrEqual(writes, 1)

        let discovered = try await manager.discoverRecoverableDocuments()
        XCTAssertEqual(discovered.first?.revision, 6)

        // Permission failure sets persistent protection warning & invokes callback; next success clears it
        let warningBox = LockedBox<[String?]>([])
        let failingFS = FaultInjectingFileSystem(base: LocalFileSystem(), faults: [.permissionDenied])
        let warnManager = RecoveryManager(
            baseDirectory: tempRoot.appendingPathComponent("RecoveryWarn", isDirectory: true),
            fileSystem: failingFS,
            onProtectionWarningChanged: { _, msg in
                warningBox.withLock { $0.append(msg) }
            }
        )

        do {
            _ = try await warnManager.writeCheckpoint(for: snap, isUntitled: true)
            XCTFail("Expected permissionDenied failure")
        } catch {
            // expected
        }
        let warnText = await warnManager.protectionWarning(for: snap.documentID)
        XCTAssertNotNil(warnText)

        failingFS.clearFaults()
        _ = try await warnManager.writeCheckpoint(for: snap, isUntitled: true)
        let clearedWarn = await warnManager.protectionWarning(for: snap.documentID)
        XCTAssertNil(clearedWarn)

        let events = warningBox.withLock { $0 }
        XCTAssertGreaterThanOrEqual(events.count, 2)
        XCTAssertNotNil(events.first ?? nil)
        XCTAssertNil(events.last ?? "non-nil")
    }

    /// A failed direct write must still flush the newer revision queued behind it. If it stays queued,
    /// a later checkpoint writes it last and recovery offers the older revision.
    func testRecoveryDrainsQueuedRevisionAfterFailedWrite() async throws {
        let hook = HookedFileSystem()
        let manager = RecoveryManager(
            baseDirectory: tempRoot.appendingPathComponent("RecoveryDrain", isDirectory: true), fileSystem: hook)
        let base = DocumentSnapshot.makeEmpty(name: "Drain")
        func at(_ revision: UInt64) -> DocumentSnapshot {
            var copy = base
            copy.revision = revision
            return copy
        }
        let started = expectation(description: "first write reached the disk")
        let release = DispatchSemaphore(value: 0)
        let first = LockedBox(true)
        hook.onWrite = { url in
            guard first.withLock({ value in defer { value = false }; return value }) else { return }
            started.fulfill()
            release.wait()
            throw StorageError.diskFull(requiredBytes: 1, availableBytes: 0)
        }
        let write = Task { try await manager.writeCheckpoint(for: at(1)) }
        await fulfillment(of: [started], timeout: 10)
        await manager.scheduleCheckpoint(for: at(2))
        release.signal()
        do {
            _ = try await write.value
            XCTFail("The first write must report its failure")
        } catch {}
        await manager.waitForIdle(documentID: base.documentID)
        let afterFailure = try await manager.discoverRecoverableDocuments().first?.revision
        XCTAssertEqual(afterFailure, 2)

        await manager.scheduleCheckpoint(for: at(3))
        await manager.waitForIdle(documentID: base.documentID)
        let newest = try await manager.discoverRecoverableDocuments().first?.revision
        XCTAssertEqual(newest, 3)
    }

    /// A document must become protected again as soon as the disk recovers, without waiting for another edit.
    func testFailedRecoveryCheckpointRetriesUntilItSucceeds() async throws {
        let hook = HookedFileSystem()
        let delays = LockedBox<[Int]>([])
        let warnings = LockedBox<[String?]>([])
        let recovered = expectation(description: "protection restored")
        let manager = RecoveryManager(
            baseDirectory: tempRoot.appendingPathComponent("RecoveryRetry", isDirectory: true), fileSystem: hook,
            retrySchedule: { attempt in
                delays.withLock { $0.append(attempt) }
                return .milliseconds(5)
            },
            onProtectionWarningChanged: { _, warning in
                warnings.withLock { $0.append(warning) }
                if warning == nil { recovered.fulfill() }
            })
        let attempts = LockedBox(0)
        hook.onWrite = { url in
            guard url.lastPathComponent == "manifest.json" else { return }
            let attempt = attempts.withLock { $0 += 1; return $0 }
            if attempt <= 3 { throw StorageError.diskFull(requiredBytes: 1, availableBytes: 0) }
        }
        var doc = DocumentSnapshot.makeEmpty(name: "Retry")
        doc.revision = 7
        await manager.scheduleCheckpoint(for: doc)
        await fulfillment(of: [recovered], timeout: 10)
        let revision = try await manager.discoverRecoverableDocuments().first?.revision
        XCTAssertEqual(revision, 7)
        XCTAssertEqual(delays.withLock { $0 }, [1, 2, 3])
        // The warning stays up through the repeated failures and is announced once.
        XCTAssertEqual(warnings.withLock { $0.count }, 2)
        let warning = await manager.protectionWarning(for: doc.documentID)
        XCTAssertNil(warning)
    }

    /// One document's success must not hide that another document is unprotected.
    func testRecoveryWarningsBelongToOneDocument() async throws {
        let hook = HookedFileSystem()
        let manager = RecoveryManager(
            baseDirectory: tempRoot.appendingPathComponent("RecoveryPerDocument", isDirectory: true), fileSystem: hook,
            retrySchedule: { _ in .seconds(600) })
        let broken = DocumentSnapshot.makeEmpty(name: "Broken"), healthy = DocumentSnapshot.makeEmpty(name: "Healthy")
        hook.onWrite = { url in
            if url.path.contains(broken.documentID.uuidString) { throw StorageError.permissionDenied(path: url.path) }
        }
        await manager.scheduleCheckpoint(for: broken)
        await manager.waitForIdle(documentID: broken.documentID)
        _ = try await manager.writeCheckpoint(for: healthy)
        let brokenWarning = await manager.protectionWarning(for: broken.documentID)
        let healthyWarning = await manager.protectionWarning(for: healthy.documentID)
        XCTAssertNotNil(brokenWarning)
        XCTAssertNil(healthyWarning)
    }

    /// Saving or closing a document ends its retries. A late retry would offer work the user already saved or closed.
    func testSaveAndCloseEndRecoveryRetries() async throws {
        for closes in [false, true] {
            let hook = HookedFileSystem()
            let manager = RecoveryManager(
                baseDirectory: tempRoot.appendingPathComponent("RecoveryEnd-\(closes)", isDirectory: true), fileSystem: hook,
                retrySchedule: { _ in .milliseconds(200) })
            hook.onWrite = { _ in throw StorageError.diskFull(requiredBytes: 1, availableBytes: 0) }
            var doc = DocumentSnapshot.makeEmpty(name: "End")
            doc.revision = 4
            await manager.scheduleCheckpoint(for: doc)
            await manager.waitForIdle(documentID: doc.documentID)
            // A save of an older revision leaves this one unprotected.
            await manager.recordSave(of: doc.documentID, revision: 3)
            var warning = await manager.protectionWarning(for: doc.documentID)
            XCTAssertNotNil(warning)
            hook.onWrite = nil
            if closes {
                try await manager.retireCheckpoints(for: doc.documentID)
            } else {
                await manager.recordSave(of: doc.documentID, revision: 4)
            }
            warning = await manager.protectionWarning(for: doc.documentID)
            XCTAssertNil(warning)
            try await Task.sleep(for: .milliseconds(500))
            let found = try await manager.discoverRecoverableDocuments()
            XCTAssertTrue(found.isEmpty)
        }
    }

    /// A save that lands while a checkpoint is being written covers that revision even if the checkpoint then fails.
    func testSaveDuringFailingCheckpointLeavesNoWarning() async throws {
        let hook = HookedFileSystem()
        let retries = LockedBox(0)
        let manager = RecoveryManager(
            baseDirectory: tempRoot.appendingPathComponent("RecoverySaveRace", isDirectory: true), fileSystem: hook,
            retrySchedule: { _ in retries.withLock { $0 += 1 }; return .seconds(600) })
        let started = expectation(description: "write reached the disk")
        let release = DispatchSemaphore(value: 0)
        hook.onWrite = { _ in
            started.fulfill()
            release.wait()
            throw StorageError.diskFull(requiredBytes: 1, availableBytes: 0)
        }
        var doc = DocumentSnapshot.makeEmpty(name: "SaveRace")
        doc.revision = 5
        await manager.scheduleCheckpoint(for: doc)
        await fulfillment(of: [started], timeout: 10)
        await manager.recordSave(of: doc.documentID, revision: 5)
        release.signal()
        await manager.waitForIdle(documentID: doc.documentID)
        let warning = await manager.protectionWarning(for: doc.documentID)
        XCTAssertNil(warning)
        XCTAssertEqual(retries.withLock { $0 }, 0)
    }

    /// Retrying cannot help a document that no checkpoint can represent.
    func testRecoveryDoesNotRetryContentFailures() async throws {
        let scheduled = LockedBox(0)
        let manager = RecoveryManager(
            baseDirectory: tempRoot.appendingPathComponent("RecoveryContent", isDirectory: true),
            retrySchedule: { _ in scheduled.withLock { $0 += 1 }; return .milliseconds(1) })
        var doc = DocumentSnapshot.makeEmpty(name: "ReadOnly")
        doc.isReadOnly = true
        await manager.scheduleCheckpoint(for: doc)
        await manager.waitForIdle(documentID: doc.documentID)
        let warning = await manager.protectionWarning(for: doc.documentID)
        XCTAssertNotNil(warning)
        XCTAssertEqual(scheduled.withLock { $0 }, 0)
    }

    func testRecoveryRetryDelayStaysWithinThirtySeconds() {
        XCTAssertEqual((1...7).map(RecoveryManager.defaultRetrySchedule),
                       [2, 4, 8, 16, 30, 30, 30].map { Duration.seconds($0) })
    }

    /// Several callers can be suspended behind one write. Only one of them may proceed at a time.
    func testRecoveryNeverWritesOneDocumentConcurrently() async throws {
        let hook = HookedFileSystem()
        let active = LockedBox((now: 0, peak: 0))
        hook.onWrite = { url in
            guard url.lastPathComponent == "scene.json" else { return }
            active.withLock { $0.now += 1; $0.peak = max($0.peak, $0.now) }
            Thread.sleep(forTimeInterval: 0.03)
            active.withLock { $0.now -= 1 }
        }
        let manager = RecoveryManager(
            baseDirectory: tempRoot.appendingPathComponent("RecoverySerial", isDirectory: true), fileSystem: hook)
        let base = DocumentSnapshot.makeEmpty(name: "Serial")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for revision in UInt64(1)...6 {
                var copy = base
                copy.revision = revision
                let snapshot = copy
                group.addTask { _ = try await manager.writeCheckpoint(for: snapshot) }
            }
            try await group.waitForAll()
        }
        XCTAssertEqual(active.withLock { $0.peak }, 1)
    }

    /// Closing one document collects unreferenced blobs. A blob another document has stored, but not yet
    /// named in a published checkpoint, must survive.
    func testClosingADocumentKeepsBlobsOfACheckpointInProgress() async throws {
        let hook = HookedFileSystem()
        let manager = RecoveryManager(
            baseDirectory: tempRoot.appendingPathComponent("RecoveryBlobs", isDirectory: true), fileSystem: hook)
        let closing = DocumentSnapshot.makeEmpty(name: "Closing")
        _ = try await manager.writeCheckpoint(for: closing)

        let textured = makeRichSnapshot(name: "Textured")
        let staged = expectation(description: "blobs stored, checkpoint not yet published")
        let release = DispatchSemaphore(value: 0)
        hook.onWrite = { url in
            guard url.lastPathComponent == "scene.json" else { return }
            staged.fulfill()
            _ = release.wait(timeout: .now() + 10)
        }
        let write = Task { try await manager.writeCheckpoint(for: textured) }
        await fulfillment(of: [staged], timeout: 10)
        let retire = Task { try await manager.retireCheckpoints(for: closing.documentID) }
        try await Task.sleep(for: .milliseconds(200))
        release.signal()
        _ = try await write.value
        try await retire.value

        let info = try await manager.discoverRecoverableDocuments().first { $0.documentID == textured.documentID }
        let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(info))
        XCTAssertFalse(recovered.requiresRepair)
    }

    // MARK: - V1.1 Extended PBR 2.0 & Radiance HDRI Round-Trip

    private func makeHDRFixture(
        magic: String = "#?RADIANCE",
        width: Int,
        height: Int,
        includePixelPayload: Bool = true
    ) -> Data {
        var header = "\(magic)\nFORMAT=32-bit_rle_rgbe\nEXPOSURE=1.0\n\n-Y \(height) +X \(width)\n"
        var data = Data(header.utf8)
        if includePixelPayload {
            // Uncompressed RGBE pixels (4 bytes per pixel)
            data.append(Data(repeating: 0x80, count: min(width * height * 4, 4096)))
        }
        header.removeAll()
        return data
    }

    func testExtendedPBRAndHDRIRoundTripPreservesV1Hashes() throws {
        // 1. Verify v1.0 scenes omit all optional v1.1 fields and preserve identical SHA-256 hashes
        let v1Snapshot = makeRichSnapshot(name: "V1Baseline")
        let v1URL = tempRoot.appendingPathComponent("V1Baseline.macpoly", isDirectory: true)
        let writer = PackageWriter()
        let reader = PackageReader()

        let v1Write = try writer.write(snapshot: v1Snapshot, to: v1URL)
        let v1SceneBytes = try Data(contentsOf: v1URL.appendingPathComponent("scene.json"))
        let v1SceneDict = try CanonicalJSONParser.parseObject(data: v1SceneBytes, memberName: "scene.json")
        let v1EnvObj = try XCTUnwrap(v1SceneDict["environment"]?.objectValue)
        XCTAssertNil(v1EnvObj["hdriImageID"])
        XCTAssertNil(v1EnvObj["hdriRotationDegrees"])
        XCTAssertNil(v1EnvObj["hdriBackgroundBlur"])
        XCTAssertNil(v1EnvObj["hdriVisibleInBackground"])

        let v1MatID = try XCTUnwrap(v1Snapshot.materials.keys.sorted().first)
        let v1MatPath = "materials/\(v1MatID.uuidString).json"
        let v1MatBytes = try Data(contentsOf: v1URL.appendingPathComponent(v1MatPath))
        let v1MatDict = try CanonicalJSONParser.parseObject(data: v1MatBytes, memberName: v1MatPath)
        XCTAssertNil(v1MatDict["clearcoatFactor"])
        XCTAssertNil(v1MatDict["clearcoatRoughness"])
        XCTAssertNil(v1MatDict["sheenColor"])
        XCTAssertNil(v1MatDict["sheenRoughness"])
        XCTAssertNil(v1MatDict["transmissionFactor"])
        XCTAssertNil(v1MatDict["ior"])

        // Reload v1.0 and verify deterministic re-encoding matches SHA-256 byte-for-byte
        let v1Loaded = try reader.read(at: v1URL)
        XCTAssertFalse(v1Loaded.requiresRepair)
        let reencodedV1Scene = try PackageCodec.encodeScene(from: v1Loaded.snapshot)
        XCTAssertEqual(PackageCodec.sha256Hex(reencodedV1Scene), PackageCodec.sha256Hex(v1SceneBytes))
        let reencodedV1Mat = try PackageCodec.encodeMaterial(
            try XCTUnwrap(v1Loaded.snapshot.materials[v1MatID]),
            images: v1Loaded.snapshot.images
        )
        XCTAssertEqual(PackageCodec.sha256Hex(reencodedV1Mat), PackageCodec.sha256Hex(v1MatBytes))
        XCTAssertEqual(v1Write.manifest.inventory.first(where: { $0.path == "scene.json" })?.sha256, PackageCodec.sha256Hex(v1SceneBytes))

        // 2. Verify ImageHeaderInspector handles Radiance .hdr headers & enforces axis + float-RGBA budget
        let hdrBytes = makeHDRFixture(magic: "#?RADIANCE", width: 32, height: 16)
        let hdrHeader = try ImageHeaderInspector.inspect(
            data: hdrBytes,
            expectedFormat: .hdr,
            memberName: "images/studio.hdr"
        )
        XCTAssertEqual(hdrHeader.format, .hdr)
        XCTAssertEqual(hdrHeader.width, 32)
        XCTAssertEqual(hdrHeader.height, 16)
        XCTAssertEqual(hdrHeader.decodedRGBA8Bytes, UInt64(32 * 16 * 16))

        let rgbeBytes = makeHDRFixture(magic: "#?RGBE", width: 64, height: 32)
        let rgbeHeader = try ImageHeaderInspector.inspect(
            data: rgbeBytes,
            expectedFormat: .hdr,
            memberName: "images/rgbe.hdr"
        )
        XCTAssertEqual(rgbeHeader.format, .hdr)
        XCTAssertEqual(rgbeHeader.width, 64)
        XCTAssertEqual(rgbeHeader.height, 32)

        let oversizedAxisHDR = makeHDRFixture(width: 9000, height: 16, includePixelPayload: false)
        XCTAssertThrowsError(try ImageHeaderInspector.inspect(
            data: oversizedAxisHDR,
            expectedFormat: .hdr,
            memberName: "images/huge.hdr"
        )) { err in
            guard case StorageError.limitExceeded(let kind, _, _, _) = err else {
                return XCTFail("Expected limitExceeded(textureAxis), got \(err)")
            }
            XCTAssertEqual(kind, "textureAxis")
        }

        let budgetExceedingHDR = makeHDRFixture(width: 4096, height: 4096, includePixelPayload: false)
        let tightLimits = StorageLimits(maxDecodedTextureBytes: 128 * 1024 * 1024) // 128 MiB < 256 MiB float-RGBA
        XCTAssertThrowsError(try ImageHeaderInspector.inspect(
            data: budgetExceedingHDR,
            expectedFormat: .hdr,
            memberName: "images/heavy.hdr",
            limits: tightLimits
        )) { err in
            guard case StorageError.limitExceeded(let kind, _, _, _) = err else {
                return XCTFail("Expected limitExceeded(decodedTextureBytes), got \(err)")
            }
            XCTAssertEqual(kind, "decodedTextureBytes")
        }

        // 3. Round-trip Extended PBR 2.0 + .hdr Environment package
        var v11Snapshot = makeRichSnapshot(name: "ExtendedPBRScene")
        let hdrImage = ImageResource(
            name: "StudioDome.hdr",
            format: .hdr,
            width: 32,
            height: 16,
            encodedBytes: hdrBytes
        )
        v11Snapshot.images[hdrImage.id] = hdrImage

        let extMatID = MaterialID()
        let extMaterial = MaterialResource(
            id: extMatID,
            name: "CarPaintGlass",
            baseColorFactor: SIMD4<Double>(0.15, 0.35, 0.85, 1.0),
            metallicFactor: 0.1,
            roughnessFactor: 0.25,
            clearcoatFactor: 0.85,
            clearcoatRoughness: 0.12,
            sheenColor: SIMD3<Double>(0.9, 0.75, 0.6),
            sheenRoughness: 0.3,
            transmissionFactor: 0.65,
            ior: 1.48
        )
        v11Snapshot.materials[extMatID] = extMaterial
        v11Snapshot.environment = EnvironmentSettings(
            preset: .studio,
            backgroundColor: SIMD3<Double>(0.1, 0.12, 0.15),
            exposureStops: 0.5,
            ambientIntensity: 0.6,
            studioPreviewOverride: false,
            hdriImageID: hdrImage.id,
            hdriRotationDegrees: 135.0,
            hdriBackgroundBlur: 0.4,
            hdriVisibleInBackground: true
        )

        let v11URL = tempRoot.appendingPathComponent("ExtendedPBR.macpoly", isDirectory: true)
        let v11Write = try writer.write(snapshot: v11Snapshot, to: v11URL)
        let expectedHDRMember = "images/\(hdrImage.sha256).hdr"
        XCTAssertTrue(v11Write.manifest.inventory.contains(where: { $0.path == expectedHDRMember }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: v11URL.appendingPathComponent(expectedHDRMember).path))

        let v11Loaded = try reader.read(at: v11URL)
        XCTAssertFalse(v11Loaded.requiresRepair)

        let reloadedMat = try XCTUnwrap(v11Loaded.snapshot.materials[extMatID])
        XCTAssertEqual(reloadedMat.clearcoatFactor, 0.85, accuracy: 1e-9)
        XCTAssertEqual(reloadedMat.clearcoatRoughness, 0.12, accuracy: 1e-9)
        XCTAssertEqual(reloadedMat.sheenColor.x, 0.9, accuracy: 1e-9)
        XCTAssertEqual(reloadedMat.sheenColor.y, 0.75, accuracy: 1e-9)
        XCTAssertEqual(reloadedMat.sheenColor.z, 0.6, accuracy: 1e-9)
        XCTAssertEqual(reloadedMat.sheenRoughness, 0.3, accuracy: 1e-9)
        XCTAssertEqual(reloadedMat.transmissionFactor, 0.65, accuracy: 1e-9)
        XCTAssertEqual(reloadedMat.ior, 1.48, accuracy: 1e-9)

        let reloadedEnv = v11Loaded.snapshot.environment
        XCTAssertEqual(reloadedEnv.hdriImageID, hdrImage.id)
        XCTAssertEqual(reloadedEnv.hdriRotationDegrees, 135.0, accuracy: 1e-9)
        XCTAssertEqual(reloadedEnv.hdriBackgroundBlur, 0.4, accuracy: 1e-9)
        XCTAssertTrue(reloadedEnv.hdriVisibleInBackground)

        let reloadedHDR = try XCTUnwrap(v11Loaded.snapshot.images[hdrImage.id])
        XCTAssertEqual(reloadedHDR.format, .hdr)
        XCTAssertEqual(reloadedHDR.width, 32)
        XCTAssertEqual(reloadedHDR.height, 16)
        XCTAssertEqual(reloadedHDR.sha256, hdrImage.sha256)
        XCTAssertEqual(reloadedHDR.encodedBytes, hdrBytes)
        XCTAssertFalse(reloadedHDR.isMissingOrCorrupt)
    }

    // MARK: - Test Helpers

    private func stagingDirectories(in directory: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.lastPathComponent.hasPrefix(".macpoly-staging-") }
    }

    private func updateManifestInventory(at packageURL: URL, updatedMember: String, newData: Data) throws {
        let manifestURL = packageURL.appendingPathComponent("manifest.json")
        var manObj = try CanonicalJSONParser.parseObject(data: Data(contentsOf: manifestURL), memberName: "manifest.json")
        guard case .array(let entries) = manObj["inventory"] else {
            XCTFail("Missing inventory array")
            return
        }
        let newEntries: [CanonicalJSONValue] = entries.map { item in
            guard var obj = item.objectValue, obj["path"]?.stringValue == updatedMember else { return item }
            obj["bytes"] = .uint64(UInt64(newData.count))
            obj["sha256"] = .string(PackageCodec.sha256Hex(newData))
            return .object(obj)
        }
        manObj["inventory"] = .array(newEntries)
        try CanonicalJSONEncoder.encode(.object(manObj)).write(to: manifestURL)
    }

    func testIncompleteRecoveryScanNeverSweepsLiveBlobs() async throws {
        let fs = HookedFileSystem()
        let manager = RecoveryManager(baseDirectory: tempRoot, fileSystem: fs)
        let doc = makeRichSnapshot(name: "Retained")
        let saved = try await manager.writeCheckpoint(for: doc, isUntitled: true)
        let dir = saved.checkpointURL.deletingLastPathComponent()
        let blobDir = tempRoot.appendingPathComponent("blobs")
        let blobs = try fs.contentsOfDirectory(at: blobDir)
        XCTAssertFalse(blobs.isEmpty)
        let orphan = blobDir.appendingPathComponent("orphan")
        try Data([42]).write(to: orphan)

        // Retiring an unrelated document triggers collection. A failed stat
        // must stop the whole sweep, even for files that look unreferenced.
        fs.denyAttributes.withLock { $0 = dir.lastPathComponent }
        do {
            try await manager.retireCheckpoints(for: DocumentID())
            XCTFail("An incomplete scan must report failure")
        } catch StorageError.permissionDenied { }
        fs.denyAttributes.withLock { $0 = nil }
        XCTAssertTrue(fs.itemExists(at: orphan))
        XCTAssertTrue(blobs.allSatisfy { fs.itemExists(at: $0) })

        let metadata = saved.checkpointURL.appendingPathComponent("checkpoint-meta.json")
        let bytes = try fs.readData(at: metadata)
        try fs.removeItem(at: metadata)
        do {
            try await manager.retireCheckpoints(for: DocumentID())
            XCTFail("An incomplete checkpoint cannot be ignored during collection")
        } catch StorageError.fileNotFound { }
        XCTAssertTrue(fs.itemExists(at: orphan))
        XCTAssertTrue(blobs.allSatisfy { fs.itemExists(at: $0) })

        try fs.writeData(bytes, to: metadata)
        try await manager.retireCheckpoints(for: DocumentID())
        XCTAssertFalse(fs.itemExists(at: orphan))
        XCTAssertTrue(blobs.allSatisfy { fs.itemExists(at: $0) })
    }

    func testBlobCollectionStopsOnMetadataReadErrorDespiteFalseExistenceCheck() async throws {
        try await checkIncompleteBlobCollection { fs, manager, retiring, metadata in
            fs.inaccessiblePath.withLock { $0 = metadata.standardizedFileURL.path }
            XCTAssertFalse(fs.itemExists(at: metadata))
            do {
                try await manager.retireCheckpoints(for: retiring)
                XCTFail("An unreadable checkpoint must abort collection")
            } catch StorageError.ioError(let operation, let path, _) {
                XCTAssertEqual(operation, "read")
                XCTAssertEqual(URL(fileURLWithPath: path).standardizedFileURL.path, metadata.standardizedFileURL.path)
            }
        }
    }

    func testBlobCollectionSkipsSweepWhenDocumentsRootAppearsMissing() async throws {
        let documents = tempRoot.appendingPathComponent("documents", isDirectory: true)
        try await checkIncompleteBlobCollection { fs, manager, retiring, _ in
            fs.inaccessiblePath.withLock { $0 = documents.standardizedFileURL.path }
            XCTAssertFalse(fs.itemExists(at: documents))
            // With no reliable directory listing, collection should return without sweeping.
            try await manager.retireCheckpoints(for: retiring)
        }
    }

    private func checkIncompleteBlobCollection(
        _ retire: (HookedFileSystem, RecoveryManager, DocumentID, URL) async throws -> Void
    ) async throws {
        let fs = HookedFileSystem()
        let manager = RecoveryManager(baseDirectory: tempRoot, fileSystem: fs)
        let retained = makeRichSnapshot(name: "Retained")
        let saved = try await manager.writeCheckpoint(for: retained, isUntitled: true)
        let retiring = DocumentSnapshot.makeDefault(name: "Retiring")
        let removed = try await manager.writeCheckpoint(for: retiring, isUntitled: true)
        let directory = tempRoot.appendingPathComponent("blobs", isDirectory: true)
        let live = try fs.contentsOfDirectory(at: directory)
        XCTAssertFalse(live.isEmpty)
        let orphan = directory.appendingPathComponent("orphan")
        try fs.writeData(Data([42]), to: orphan)
        let metadata = saved.checkpointURL.appendingPathComponent("checkpoint-meta.json")

        try await retire(fs, manager, retiring.documentID, metadata)
        fs.inaccessiblePath.withLock { $0 = nil }
        XCTAssertFalse(fs.itemExists(at: removed.checkpointURL))
        XCTAssertTrue(fs.itemExists(at: orphan))
        XCTAssertTrue(live.allSatisfy { fs.itemExists(at: $0) })

        try await manager.retireCheckpoints(for: retiring.documentID)
        XCTAssertFalse(fs.itemExists(at: orphan))
        XCTAssertTrue(live.allSatisfy { fs.itemExists(at: $0) })
    }

    func testRecoveryPrunePreservesFutureReaderAndUnknownFeatureCheckpointsAndBlobs() async throws {
        for scenario in ["futureReader", "unknownFeature"] {
            let baseDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("macpoly-prune-\(scenario)-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: baseDir) }

            let fs = LocalFileSystem()
            let manager = RecoveryManager(baseDirectory: baseDir, fileSystem: fs, limits: .default)
            let doc1 = DocumentSnapshot.makeDefault(name: "Base")
            let cp1 = try await manager.writeCheckpoint(for: doc1, isUntitled: false)

            // Sequence 2 adds a unique image blob not referenced by sequence 1.
            var doc2 = doc1
            doc2.revision += 1
            let uniquePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
                                  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
                                  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
                                  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89])
            let img = ImageResource(name: "FutureTex.png", format: .png, width: 1, height: 1, encodedBytes: uniquePNG)
            doc2.images[img.id] = img
            let cp2 = try await manager.writeCheckpoint(for: doc2, isUntitled: false)
            XCTAssertEqual(cp2.blobCount, 1)

            let blobsDir = baseDir.appendingPathComponent("blobs", isDirectory: true)
            let blobsBefore = try fs.contentsOfDirectory(at: blobsDir)
            XCTAssertEqual(blobsBefore.count, 1, "Expected one unique blob for sequence 2 (\(scenario))")

            // Mutate sequence 2's manifest to simulate a valid checkpoint written by a newer MacPoly version.
            let manifestURL = cp2.checkpointURL.appendingPathComponent("manifest.json")
            var manObj = try CanonicalJSONParser.parseObject(data: Data(contentsOf: manifestURL), memberName: "manifest.json")
            if scenario == "futureReader" {
                manObj["minimumReaderVersion"] = CanonicalJSONValue.string("99.0.0")
            } else {
                manObj["requiredFeatures"] = CanonicalJSONValue.array([CanonicalJSONValue.string("future.feature.v99")])
            }
            try CanonicalJSONEncoder.encode(.object(manObj)).write(to: manifestURL)

            // Discovery falls back to sequence 1 and opening it succeeds.
            let discovered = try await manager.discoverRecoverableDocuments()
            let info = try XCTUnwrap(discovered.first)
            XCTAssertEqual(info.checkpointSequence, 1)
            XCTAssertFalse(info.fellBackFromCorruptCheckpoint)
            XCTAssertNotNil(info.newerCheckpointUnavailable)
            let opened = try await manager.openRecoveredCopy(from: info)
            XCTAssertEqual(opened.snapshot.revision, doc1.revision)

            // Writing sequences 3 and 4 triggers pruning and blob GC across > maxRetainedCheckpointsPerDocument.
            var doc3 = doc1
            doc3.revision += 2
            _ = try await manager.writeCheckpoint(for: doc3, isUntitled: false)
            var doc4 = doc1
            doc4.revision += 3
            _ = try await manager.writeCheckpoint(for: doc4, isUntitled: false)

            XCTAssertTrue(fs.itemExists(at: cp2.checkpointURL), "Pruning must preserve \(scenario) sequence 2 checkpoint")
            XCTAssertFalse(fs.itemExists(at: cp1.checkpointURL), "Older readable sequence 1 checkpoint should prune once 3 and 4 exist")
            let blobsAfter = try fs.contentsOfDirectory(at: blobsDir)
            XCTAssertEqual(blobsAfter.count, 1, "Pruning must preserve unique blob of \(scenario) sequence 2 checkpoint")
        }
    }
}

/// Allows tests to pause writes or inject failures at a specific recovery path.
private final class HookedFileSystem: StorageFileSystem, @unchecked Sendable {
    private let base = LocalFileSystem()
    private let hook = LockedBox<(@Sendable (URL) throws -> Void)?>(nil)
    var onWrite: (@Sendable (URL) throws -> Void)? {
        get { hook.withLock { $0 } }
        set { hook.withLock { $0 = newValue } }
    }
    func writeData(_ data: Data, to url: URL) throws {
        try onWrite?(url)
        try base.writeData(data, to: url)
    }
    let inaccessiblePath = LockedBox<String?>(nil)
    private func isInaccessible(_ url: URL) -> Bool {
        guard let path = inaccessiblePath.withLock({ $0 }) else { return false }
        return path == url.standardizedFileURL.path
    }
    let rejectPublishedManifest = LockedBox(false)
    func readData(at url: URL) throws -> Data {
        let publishedManifest = url.lastPathComponent == "manifest.json"
            && url.deletingLastPathComponent().lastPathComponent.hasPrefix("checkpoint-")
        if isInaccessible(url) || (publishedManifest && rejectPublishedManifest.withLock { $0 }) {
            throw StorageError.ioError(operation: "read", path: url.path, underlying: "Injected EIO")
        }
        return try base.readData(at: url)
    }
    func createDirectory(at url: URL, withIntermediateDirectories: Bool) throws {
        try base.createDirectory(at: url, withIntermediateDirectories: withIntermediateDirectories)
    }
    func removeItem(at url: URL) throws { try base.removeItem(at: url) }
    func replaceItem(at destinationURL: URL, withItemAt sourceURL: URL) throws {
        try base.replaceItem(at: destinationURL, withItemAt: sourceURL)
    }
    func itemExists(at url: URL) -> Bool {
        !isInaccessible(url) && base.itemExists(at: url)
    }
    let denyAttributes = LockedBox<String?>(nil)
    func attributes(at url: URL) throws -> FileAttributes {
        if denyAttributes.withLock({ $0 == url.lastPathComponent }) {
            throw StorageError.permissionDenied(path: url.path)
        }
        return try base.attributes(at: url)
    }
    func fileIdentity(at url: URL) throws -> FileIdentity { try base.fileIdentity(at: url) }
    func fsync(at url: URL) throws { try base.fsync(at: url) }
    func isSymlink(at url: URL) throws -> Bool { try base.isSymlink(at: url) }
    let failNextListing = LockedBox<String?>(nil)
    func contentsOfDirectory(at url: URL) throws -> [URL] {
        if failNextListing.withLock({ name in
            guard name == url.lastPathComponent else { return false }
            name = nil
            return true
        }) {
            throw StorageError.ioError(operation: "list", path: url.path, underlying: "Injected EIO")
        }
        if isInaccessible(url) { throw StorageError.permissionDenied(path: url.path) }
        return try base.contentsOfDirectory(at: url)
    }
    func availableSpaceBytes(at url: URL) throws -> UInt64 { try base.availableSpaceBytes(at: url) }
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}
