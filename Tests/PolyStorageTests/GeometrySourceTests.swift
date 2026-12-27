import Foundation
import XCTest
import simd
import PolyCore
@testable import PolyStorage

final class GeometrySourceTests: XCTestCase {
    func testMissingVisibleOutlineRefusesCreationAndEditWithoutLosingSavedGeometry() throws {
        let scene = DocumentSnapshot.makeEmpty(), id = MeshID()
        let obj = SceneObject(name: "Label", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: id)))
        var label = TextSource(text: "HI\n\nTX", fontName: "HelveticaNeue-Bold", bevelSize: 0)
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: .addGeometry(object: obj, source: .text(label))).isCommitted)
        let before = history.committedSnapshot.semanticHash()
        label.text = "HI\n😀\nTX"
        XCTAssertThrowsError(try label.generateMesh()) { error in
            XCTAssertTrue(error.localizedDescription.contains("😀"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("line 2"), error.localizedDescription)
        }
        XCTAssertFalse(history.commit(command: .reviseGeometry(objectID: obj.id, source: .text(label))).isCommitted)
        XCTAssertEqual(history.committedSnapshot.semanticHash(), before)
        XCTAssertEqual(history.undoCount, 1)
        // Older projects may contain a partial mesh alongside the unabridged source.
        var legacy = history.committedSnapshot
        legacy.geometrySources[id] = .text(label)
        let url = try package()
        _ = try PackageWriter().write(snapshot: legacy, to: url)
        let read = try PackageReader().read(at: url)
        XCTAssertEqual(read.snapshot.geometrySources[id], .text(label))
        XCTAssertEqual(read.snapshot.meshes[id]?.contentHashHex, legacy.meshes[id]?.contentHashHex)
    }

    func testShapedTextAllowsSpacingMarksAndOutlinedFallbacks() throws {
        func contours(_ text: String) throws -> [[SIMD2<Float>]] {
            try Text3DGenerator.extractPolygons(text: text, fontName: "HelveticaNeue-Bold").get()
        }
        XCTAssertEqual(try contours("Café"), try contours("Cafe\u{301}"))
        XCTAssertGreaterThan(try contours("a\u{323}\u{303}").count, try contours("a").count)
        XCTAssertGreaterThan(try contours("A中B").count, try contours("AB").count)
        XCTAssertEqual(try contours("A \t\u{a0}B\n\nC\u{200D}D").count, try contours("ABCD").count)
        XCTAssertThrowsError(try contours("😀"))
        XCTAssertThrowsError(try contours("A👩‍💻B")) { error in
            XCTAssertTrue(error.localizedDescription.contains("👩‍💻"), error.localizedDescription)
        }
    }

    func testQ12ClampedRationalArcAndCyclicBezierFrames() throws {
        let quarter = CurveSource(points: [
            CurvePoint(SIMD3(1, 0, 0)), CurvePoint(SIMD3(1, 1, 0), weight: sqrt(0.5)),
            CurvePoint(SIMD3(0, 1, 0))
        ], basis: .nurbs, degree: 2, resolution: 16)
        let frames = try quarter.frames()
        XCTAssertEqual(frames.first?.position, SIMD3(1, 0, 0))
        XCTAssertEqual(frames.last?.position, SIMD3(0, 1, 0))
        XCTAssertEqual(frames[8].position.x, sqrt(0.5), accuracy: 1e-10)
        XCTAssertEqual(frames[8].position.y, sqrt(0.5), accuracy: 1e-10)
        XCTAssertEqual(frames[0].tangent.y, 1, accuracy: 1e-8)
        XCTAssertEqual(frames[16].tangent.x, -1, accuracy: 1e-8)
        XCTAssertTrue(try quarter.generateMesh().validate().isValid)
        let loop = CurveSource.circle()
        let ring = try loop.frames()
        let a = try XCTUnwrap(ring.first)
        let b = try XCTUnwrap(ring.last)
        XCTAssertEqual(simd_distance(a.position, b.position), 0, accuracy: 1e-9)
        XCTAssertEqual(simd_distance(a.tangent, b.tangent), 0, accuracy: 1e-7)
        XCTAssertEqual(simd_distance(a.normal, b.normal), 0, accuracy: 1e-7)
        XCTAssertEqual(b.distance, 4 * .pi, accuracy: 0.01)
        XCTAssertGreaterThan(try loop.generateMesh().signedVolume, 0)
    }

    func testQ12CurvedTextKeepsCountersAndVolumeAndDiagnosesMissingFont() throws {
        var source = TextSource(text: "BOB", heightMeters: 0.3, depth: 0.05, bevelSize: 0)
        let flat = try source.generateMesh()
        source.baseline = .circle()
        let curved = try source.generateMesh()
        XCTAssertTrue(curved.validate().isValid)
        XCTAssertEqual(flat.faceCount, curved.faceCount)
        XCTAssertEqual(flat.vertexCount, curved.vertexCount)
        // B, O and B contribute five handles in three closed components.
        XCTAssertEqual(curved.vertexCount - curved.edgeCount + curved.faceCount, 2 * (3 - 5))
        XCTAssertEqual(flat.signedVolume, curved.signedVolume, accuracy: 1e-7)
        source.fontName = "MacPoly-Missing-Font-8B0802"
        XCTAssertEqual(source.fontDiagnostic?.code, "GEOMETRY_FONT_SUBSTITUTION")
    }

    private func package() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testQ12PersistentTextLinkedEditConversionAndUndo() throws {
        let initial = DocumentSnapshot.makeEmpty()
        let history = TransactionHistory(initialSnapshot: initial)
        let id = MeshID()
        let obj = SceneObject(name: "Lettering", collectionID: initial.rootCollectionID, kind: .mesh(MeshObjectData(meshID: id)))
        var text = TextSource(text: "BOB", heightMeters: 0.3, depth: 0.05, bevelSize: 0, baseline: .circle())
        XCTAssertTrue(history.commit(command: .addGeometry(object: obj, source: .text(text))).isCommitted)
        XCTAssertTrue(history.commit(command: .duplicateObjects(objectIDs: [obj.id], linked: true)).isCommitted)
        let linked = try XCTUnwrap(history.currentSelection.activeObjectID)
        let url = try package()
        let saved = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.3.0")
        XCTAssertEqual(saved.manifest.requiredFeatures, ["geometry-sources.v1"])
        for feature in [PackageFeature.geometrySources, .sceneLayout, .surfaceModifiers] {
            XCTAssertEqual(feature.minimumReader, "1.3.0")
            XCTAssertTrue(PolyStorageModule.supportedRequiredFeatures.contains(feature.rawValue))
        }
        var tampered = saved.manifest
        tampered.minimumReaderVersion = "1.2.0"
        XCTAssertThrowsError(try PackageFeature.validate(manifest: tampered, snapshot: history.currentSnapshot, limits: .default))
        tampered.minimumReaderVersion = "1.3.0"
        tampered.requiredFeatures = []
        XCTAssertThrowsError(try PackageFeature.validate(manifest: tampered, snapshot: history.currentSnapshot, limits: .default))
        let read = try PackageReader().read(at: url)
        XCTAssertFalse(read.snapshot.isReadOnly)
        XCTAssertEqual(read.snapshot.geometrySources[id], .text(text))
        XCTAssertEqual(read.snapshot.semanticHash(), history.currentSnapshot.semanticHash())

        let edit = TransactionHistory(initialSnapshot: read.snapshot)
        let old = try XCTUnwrap(read.snapshot.meshes[id])
        XCTAssertFalse(edit.commit(command: .replaceMesh(meshID: id, newMesh: old, label: "Unsupported")).isCommitted)
        text.depth *= 2
        XCTAssertTrue(edit.commit(command: .reviseGeometry(objectID: linked, source: .text(text))).isCommitted)
        let revised = edit.currentSnapshot
        XCTAssertEqual(revised.meshInstanceCount(meshID: id), 2)
        XCTAssertEqual(revised.geometrySources[id], .text(text))
        XCTAssertEqual(try XCTUnwrap(revised.meshes[id]).signedVolume, old.signedVolume * 2, accuracy: 1e-7)
        XCTAssertTrue(edit.commit(command: .convertGeometry(objectID: obj.id)).isCommitted)
        let converted = try XCTUnwrap(edit.currentSelection.activeObjectID)
        XCTAssertNotEqual(converted, obj.id)
        let copyID = try XCTUnwrap(edit.currentSnapshot.objects[converted]?.kind.meshData?.meshID)
        XCTAssertNil(edit.currentSnapshot.geometrySources[copyID])
        XCTAssertEqual(edit.currentSnapshot.geometrySources[id], .text(text))
        _ = try edit.undo().get()
        XCTAssertEqual(edit.currentSnapshot.semanticHash(), revised.semanticHash())
        XCTAssertTrue(edit.commit(command: .convertGeometry(objectID: linked, duplicate: false)).isCommitted)
        let madeUnique = try XCTUnwrap(edit.currentSnapshot.objects[linked]?.kind.meshData?.meshID)
        XCTAssertNotEqual(madeUnique, id)
        XCTAssertNil(edit.currentSnapshot.geometrySources[madeUnique])
        XCTAssertEqual(edit.currentSnapshot.geometrySources[id], .text(text))
        _ = try edit.undo().get()
        _ = try edit.undo().get()
        XCTAssertEqual(edit.currentSnapshot.semanticHash(), read.snapshot.semanticHash())
        _ = try edit.redo().get()
        XCTAssertEqual(edit.currentSnapshot.semanticHash(), revised.semanticHash())
    }

    func testQ12CurveRoundTripAndInvalidSourcePreservation() throws {
        let initial = DocumentSnapshot.makeEmpty()
        let history = TransactionHistory(initialSnapshot: initial)
        let id = MeshID()
        let obj = SceneObject(name: "Loop", collectionID: initial.rootCollectionID, kind: .mesh(MeshObjectData(meshID: id)))
        var curve = CurveSource.circle()
        curve.points[1].tilt = .pi / 3
        curve.points[2].radius = 1.5
        XCTAssertTrue(history.commit(command: .addGeometry(object: obj, source: .curve(curve))).isCommitted)
        let url = try package()
        _ = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
        let opened = try PackageReader().read(at: url)
        XCTAssertEqual(opened.snapshot.geometrySources[id], .curve(curve))
        XCTAssertFalse(opened.snapshot.isReadOnly)
        curve.trimEnd = 0.5
        XCTAssertTrue(history.commit(command: .reviseGeometry(objectID: obj.id, source: .curve(curve))).isCommitted)
        let trimmed = try XCTUnwrap(history.currentSnapshot.meshes[id])
        XCTAssertLessThan(trimmed.vertexCount, try XCTUnwrap(opened.snapshot.meshes[id]).vertexCount)
        let hash = history.currentSnapshot.semanticHash()
        curve.points[0].weight = 0
        XCTAssertFalse(history.commit(command: .reviseGeometry(objectID: obj.id, source: .curve(curve))).isCommitted)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), hash)
        var scene = try CanonicalJSONParser.parseObject(data: Data(contentsOf: url.appendingPathComponent("scene.json")))
        var entries = try XCTUnwrap(scene["geometrySources"]?.objectValue)
        var payload = try XCTUnwrap(entries[id.uuidString]?.objectValue)
        payload["futureTool"] = .bool(true)
        entries[id.uuidString] = .object(payload)
        scene["geometrySources"] = .object(entries)
        var unknown: [String: Data] = [:]
        let decoded = try PackageCodec.decodeScene(from: scene, unknownOptionalJSON: &unknown)
        XCTAssertFalse(decoded.losslessUnknowns)
        entries["invalid"] = entries[id.uuidString]
        scene["geometrySources"] = .object(entries)
        XCTAssertThrowsError(try PackageCodec.decodeScene(from: scene, unknownOptionalJSON: &unknown))
    }

    func testQ12LoftPreservesCapsSeamAndRevisableDimensions() throws {
        let lower = CurveSource.circle(radius: 1)
        let upper = CurveSource.circle(radius: 0.5).translated(by: SIMD3(0, 0, 2))
        var loft = LoftSource(sections: [lower, upper], intervals: 48, capEnds: true)
        let id = MeshID()
        let mesh = try loft.generateMesh(id: id)
        XCTAssertEqual(mesh.meshID, id)
        XCTAssertTrue(mesh.validate().isValid)
        XCTAssertEqual(mesh.vertexCount, 96)
        XCTAssertEqual(mesh.faceCount, 50)
        XCTAssertEqual(mesh.vertexCount - mesh.edgeCount + mesh.faceCount, 2)
        XCTAssertEqual(mesh.signedVolume, 3.5 * .pi / 3, accuracy: 0.015)
        let history = TransactionHistory(initialSnapshot: .makeEmpty())
        let object = SceneObject(name: "Sign", collectionID: history.currentSnapshot.rootCollectionID,
                                 kind: .mesh(MeshObjectData(meshID: id)))
        XCTAssertTrue(history.commit(command: .addGeometry(object: object, source: .loft(loft))).isCommitted)
        let url = try package()
        _ = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
        let opened = try PackageReader().read(at: url)
        XCTAssertEqual(opened.snapshot.geometrySources[id], .loft(loft))
        let revised = TransactionHistory(initialSnapshot: opened.snapshot)
        loft.sections[1] = upper.translated(by: SIMD3(0, 0, 2))
        XCTAssertTrue(revised.commit(command: .reviseGeometry(objectID: object.id, source: .loft(loft))).isCommitted)
        XCTAssertEqual(try XCTUnwrap(revised.currentSnapshot.meshes[id]).signedVolume, 2 * mesh.signedVolume, accuracy: 1e-7)
        let line = CurveSource(points: [CurvePoint(.zero), CurvePoint(SIMD3(1, 0, 0))])
        let sheet = LoftSource(sections: [line, line.translated(by: SIMD3(0, 1, 0))], intervals: 10)
        let open = try sheet.generateMesh()
        XCTAssertEqual(open.faceCount, 10)
        XCTAssertEqual(open.vertexCount, 22)
        XCTAssertThrowsError(try LoftSource(sections: [line, lower]).validate())
    }

    func testQ12FieldIsosurfacesRoundTripAndRegenerate() throws {
        var volume = VolumeSource.sphere()
        let sphere = try volume.generateMesh()
        XCTAssertTrue(sphere.validate().isValid)
        XCTAssertEqual(sphere.vertexCount - sphere.edgeCount + sphere.faceCount, 2)
        XCTAssertEqual(sphere.signedVolume, 4 * .pi * pow(2.0 / 3, 3) / 3, accuracy: 0.03)
        volume.threshold = 0.75
        XCTAssertLessThan(try volume.generateMesh().signedVolume, sphere.signedVolume)
        var field = MetaballSource(elements: [.init(center: .zero)], resolution: 24)
        let iso = try field.generateMesh()
        XCTAssertTrue(iso.validate().isValid)
        XCTAssertEqual(iso.signedVolume, 4 * .pi * pow(0.5, 1.5) / 3, accuracy: 0.05)
        field.elements.append(.init(center: SIMD3(1, 0, 0)))
        let fused = try field.generateMesh()
        XCTAssertEqual(fused.vertexCount - fused.edgeCount + fused.faceCount, 2)
        XCTAssertGreaterThan(fused.signedVolume, iso.signedVolume)
        field.elements.append(.init(center: SIMD3(0.5, 0, 0), radius: 0.4, strength: -2))
        XCTAssertLessThan(try field.generateMesh().signedVolume, fused.signedVolume)
        let history = TransactionHistory(initialSnapshot: .makeEmpty())
        let sources: [GeometrySource] = [.volume(volume), .metaballs(field),
                                       .text(TextSource(text: "Hi", fontName: "MacPoly-Missing-Font-8B0802", bevelSize: 0))]
        for (index, source) in sources.enumerated() {
            let object = SceneObject(name: "Object \(index)", collectionID: history.currentSnapshot.rootCollectionID,
                                     kind: .mesh(MeshObjectData(meshID: MeshID())))
            XCTAssertTrue(history.commit(command: .addGeometry(object: object, source: source)).isCommitted)
        }
        let url = try package()
        _ = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
        let read = try PackageReader().read(at: url)
        XCTAssertFalse(read.snapshot.isReadOnly)
        XCTAssertTrue(read.diagnostics.contains(where: { $0.code == "GEOMETRY_FONT_SUBSTITUTION" }))
        XCTAssertEqual(read.snapshot.geometrySources, history.currentSnapshot.geometrySources)
        XCTAssertEqual(read.snapshot.semanticHash(), history.currentSnapshot.semanticHash())
        volume.dimensions.x = Int.max
        XCTAssertThrowsError(try volume.generateMesh())
        field.threshold = 200
        XCTAssertThrowsError(try field.generateMesh())
    }

    func testQ12FilledPathAndLiveTargetValidation() throws {
        let history = TransactionHistory(initialSnapshot: .makeEmpty())
        let root = history.currentSnapshot.rootCollectionID
        let id = MeshID()
        var filled = CurveSource.circle()
        filled.fill = true
        let path = SceneObject(name: "Orbit", collectionID: root, kind: .mesh(MeshObjectData(meshID: id)))
        let driver = ObjectConstraint(kind: .followCurve(targetObjectID: path.id, speed: 0.25, phase: 0.125, alignToTangent: true))
        let child = SceneObject(name: "Marker", collectionID: root, kind: .empty, constraints: [driver])
        XCTAssertTrue(history.commit(command: .addGeometry(object: path, source: .curve(filled))).isCommitted)
        XCTAssertEqual(history.currentSnapshot.meshes[id]?.faceCount, 1)
        XCTAssertTrue(history.commit(command: .addObject(object: child)).isCommitted)
        let url = try package()
        _ = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
        let read = try PackageReader().read(at: url)
        XCTAssertEqual(read.snapshot.objects[child.id]?.constraints, [driver])
        XCTAssertFalse(read.snapshot.isReadOnly)
        XCTAssertFalse(history.commit(command: .deleteObjects(objectIDs: [path.id], keepChildren: true)).isCommitted)
        XCTAssertFalse(history.commit(command: .convertGeometry(objectID: path.id, duplicate: false)).isCommitted)
        XCTAssertTrue(history.commit(command: .convertGeometry(objectID: path.id)).isCommitted)
        XCTAssertTrue(history.commit(command: .duplicateObjects(objectIDs: [path.id, child.id], linked: false)).isCommitted)
        let copies = history.currentSelection.selectedObjectIDs
        let copied = try XCTUnwrap(history.currentSnapshot.objects[copies[1]]?.constraints.first)
        guard case .followCurve(let target, _, _, _) = copied.kind else { return XCTFail("Missing copied constraint.") }
        XCTAssertEqual(target, copies[0])
        filled.points[0].position.z += 1
        XCTAssertThrowsError(try filled.generateMesh())
    }
}

extension GeometrySourceTests {
    func testSPZRoundTripReaderGateAndUndoableProxyConversion() throws {
        let packed = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAA//NzDw5gZmBgYARiBh4GBGj4ICGxoCEPyDoAAGIu1CIkAAAA"))
        let source = GeometrySource.splats(try SPZSource(packed: packed))
        let doc = DocumentSnapshot.makeEmpty(), mesh = MeshID()
        let object = SceneObject(name: "Splat", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh)))
        let history = TransactionHistory(initialSnapshot: doc)
        XCTAssertTrue(history.commit(command: .addGeometry(object: object, source: source)).isCommitted)
        let url = try package()
        let saved = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.12.0")
        XCTAssertEqual(Set(saved.manifest.requiredFeatures), ["geometry-sources.v1", "spz-cloud.v1"])
        var altered = saved.manifest
        altered.requiredFeatures = ["geometry-sources.v1"]
        XCTAssertThrowsError(try PackageFeature.validate(manifest: altered, snapshot: history.currentSnapshot, limits: .default))
        let read = try PackageReader().read(at: url)
        XCTAssertEqual(read.snapshot.geometrySources[mesh], source)
        XCTAssertFalse(read.snapshot.isReadOnly)
        XCTAssertEqual(read.snapshot.semanticHash(), history.currentSnapshot.semanticHash())
        let edit = TransactionHistory(initialSnapshot: read.snapshot)
        XCTAssertTrue(edit.commit(command: .convertGeometry(objectID: object.id, duplicate: false)).isCommitted)
        XCTAssertNil(edit.currentSnapshot.geometrySources[mesh])
        _ = try edit.undo().get()
        XCTAssertEqual(edit.currentSnapshot.geometrySources[mesh], source)
        _ = try edit.redo().get()
        XCTAssertNil(edit.currentSnapshot.geometrySources[mesh])
    }
}
