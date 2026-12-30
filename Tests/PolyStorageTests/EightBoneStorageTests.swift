import Foundation
import PolyCore
@testable import PolyStorage
import XCTest

final class EightBoneStorageTests: XCTestCase {
    private func scene(_ point: VertexSkinInfluence) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Face")
        let mesh = MeshHandle.cube()
        var rig = SkeletonResource(name: "Face", joints: (0..<9).map { JointNode(name: "Bone \($0)", restLocalTransform: Transform(translation: [0.1 * Double($0), 0, 0], rotation: .identity, scale: [1, 1, 1])) })
        rig.recomputeInverseBindMatrices()
        let id = ObjectID()
        doc.skeletons[rig.id] = rig
        doc.meshes[mesh.meshID] = mesh
        doc.objects[id] = SceneObject(id: id, name: "Skin", collectionID: doc.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID, skinBinding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, point) })))))
        doc.objectOrder = [id]
        return doc
    }

    /// Projects without such points are written as before. The text of a point is compared with what MacPoly has always written.
    func testOnlyPointsWithMoreThanFourBonesNeedTheNewReader() throws {
        let four = VertexSkinInfluence(jointIndices: [2, 1, 0, 0], weights: [0.5, 0.25, 0.25, 0])
        let eight = try XCTUnwrap(VertexSkinInfluence(shares: (0..<8).map { (UInt16($0), Float($0) * 0.37 + 0.1) }, limit: 8))
        let folder = FileManager.default.temporaryDirectory.appending(path: "eight-bones-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let plain = scene(four), old = try PackageWriter().write(snapshot: plain, to: folder.appending(path: "four.macpoly")).manifest
        XCTAssertFalse(old.requiredFeatures.contains("eight-weights.v1"))
        XCTAssertNotEqual(old.minimumReaderVersion, "1.17.0")
        let text = try XCTUnwrap(String(data: PackageCodec.encodeScene(from: plain), encoding: .utf8)).filter { !$0.isWhitespace }
        XCTAssertTrue(text.contains(#"{"jointIndices":[2,1,0,0],"weights":[0.5,0.25,0.25,0"#), "The same text as before.")

        let file = folder.appending(path: "eight.macpoly"), doc = scene(eight), written = try PackageWriter().write(snapshot: doc, to: file).manifest
        XCTAssertTrue(written.requiredFeatures.contains("eight-weights.v1"))
        XCTAssertEqual(written.minimumReaderVersion, "1.17.0")
        let back = try PackageReader().read(at: file).snapshot
        XCTAssertEqual(back.objects.values.first?.kind.meshData?.skinBinding, doc.objects.values.first?.kind.meshData?.skinBinding, "Every share comes back to the last bit.")
        XCTAssertEqual(back.semanticHash(), doc.semanticHash())

        var silent = written
        silent.requiredFeatures.removeAll { $0 == "eight-weights.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: silent, snapshot: doc, limits: .default), "A file that does not name the feature is refused.")
    }
}

extension EightBoneStorageTests {
    func testCompactRigidWeightsRespectTheFeatureGateAndPreserveMixedBindings() async throws {
        let single = VertexSkinInfluence(jointIndices: [4, 0, 0, 0])
        let spare = VertexSkinInfluence(jointIndices: [4, 2, 0, 0])
        let mixed = VertexSkinInfluence(jointIndices: [2, 1, 0, 0], weights: [0.7, 0.3, 0, 0])
        let eight = try XCTUnwrap(VertexSkinInfluence(shares: (0..<8).map { (UInt16($0), Float($0 + 1)) }, limit: 8))
        XCTAssertNil(spare.rigidJointForStorage)
        XCTAssertNil(mixed.rigidJointForStorage)
        XCTAssertNil(eight.rigidJointForStorage)
        var doc = scene(single)
        let id = try XCTUnwrap(doc.objectOrder.first)
        var body = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        var binding = try XCTUnwrap(body.skinBinding)
        let mesh = MeshHandle.plane(id: body.meshID, width: 2, depth: 2, segX: 255, segZ: 255)
        let ids = mesh.vertices.map(\.id)
        XCTAssertEqual(ids.count, 65_536)
        binding.vertexWeights = Dictionary(uniqueKeysWithValues: ids.dropLast().map { ($0, single) })
        XCTAssertFalse(binding.usesCompactWeights)
        binding.vertexWeights[ids[0]] = spare
        binding.vertexWeights[ids[1]] = mixed
        binding.vertexWeights[ids[2]] = eight
        binding.vertexWeights[ids[65_535]] = single
        XCTAssertTrue(binding.usesCompactWeights)
        body.skinBinding = binding
        doc.objects[id]?.kind = .mesh(body)
        doc.meshes[body.meshID] = mesh
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("rigid-weights.v1"))
        XCTAssertTrue(manifest.requiredFeatures.contains("eight-weights.v1"))
        let read = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(read.objects[id]?.kind.meshData?.skinBinding, binding)
        XCTAssertEqual(read.semanticHash(), doc.semanticHash())
        let recoveryURL = url.deletingPathExtension().appendingPathExtension("recovery")
        defer { try? FileManager.default.removeItem(at: recoveryURL) }
        let manager = RecoveryManager(baseDirectory: recoveryURL)
        _ = try await manager.writeCheckpoint(for: doc, isUntitled: true)
        let candidates = try await manager.discoverRecoverableDocuments()
        let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(candidates.first))
        XCTAssertFalse(recovered.requiresRepair)
        XCTAssertEqual(recovered.snapshot.objects[id]?.kind.meshData?.skinBinding, binding)
        let json = try Data(contentsOf: url.appending(path: "scene.json"))
        XCTAssertLessThan(json.count, 1_000_000)
        let dict = try CanonicalJSONParser.parseObject(data: json)
        var unknown: [String: Data] = [:]
        XCTAssertThrowsError(try PackageCodec.decodeScene(from: dict, unknownOptionalJSON: &unknown))
        let text = String(decoding: json, as: UTF8.self)
        let token = "\"\(ids[135])\":4"
        XCTAssertTrue(text.contains(token))
        for bad in ["-1", "65536", "1.75", "null"] {
            let edited = text.replacingOccurrences(of: token, with: "\"\(ids[135])\":\(bad)")
            let invalid = try CanonicalJSONParser.parseObject(data: Data(edited.utf8))
            XCTAssertThrowsError(try PackageCodec.decodeScene(from: invalid, unknownOptionalJSON: &unknown, rigidWeightsDeclared: true))
        }
    }
}

extension EightBoneStorageTests {
    func testIndexedShapeDeltasPreserveBitsAndRejectDamagedRecords() throws {
        // Four distinct bit patterns, including both signs of zero and two adjacent doubles.
        let v = SIMD3<Double>(0.0, -0.0, Double.pi)
        var values = Dictionary(uniqueKeysWithValues: (1...16_383).map { (UInt64($0), v) })
        XCTAssertNil(IndexedShapeDeltas.pack(values))
        let last = SIMD3<Double>(Double.pi.nextUp, -0.0, 0.0)
        values[UInt64.max] = last
        let text = try XCTUnwrap(IndexedShapeDeltas.pack(values))
        let decoded = try IndexedShapeDeltas.unpack(text, member: "scene.json")
        XCTAssertEqual(decoded, values)
        XCTAssertEqual(decoded[1]?.y.bitPattern, (-0.0 as Double).bitPattern)
        XCTAssertEqual(decoded[UInt64.max]?.x.bitPattern, last.x.bitPattern)
        values[1] = [.nan, 0, 0]
        XCTAssertNil(IndexedShapeDeltas.pack(values))
        let bytes = try XCTUnwrap(Data(base64Encoded: text))
        let first = 4 + 4 * 8
        XCTAssertEqual(bytes.count, first + 14 * values.count)
        XCTAssertEqual(Array(bytes.prefix(4)), [4, 0, 0, 0])
        XCTAssertEqual(Array(bytes[first..<(first + 14)]), [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 2, 0])
        var duplicate = bytes, invalid = bytes, infinite = bytes
        duplicate[first + 14] = 1 // second vertex now repeats the first
        invalid[bytes.count - 2] = 4 // final component is past the palette
        var repeatedScalar = bytes, shuffled = bytes
        repeatedScalar[19] = 0 // second palette entry becomes positive zero too
        shuffled[first + 8] = 1 // index zero must appear first
        infinite[10] = 0xf0
        infinite[11] = 0x7f
        XCTAssertThrowsError(try IndexedShapeDeltas.unpack("%%%", member: "scene.json"))
        for bad in [Data(bytes.dropLast()), duplicate, invalid, repeatedScalar, shuffled, infinite] {
            XCTAssertThrowsError(try IndexedShapeDeltas.unpack(bad.base64EncodedString(), member: "scene.json"))
        }
    }

    func testIndexedShapeDeltasLimitPaletteSizeAndFallBackForSparseReuse() throws {
        for count in [8_192, 65_536] {
            var values = [UInt64: SIMD3<Double>]()
            for i in 0..<(count * 2) {
                values[UInt64(i + 1)] = [Double(i % count), 0, 0]
            }
            let text = try XCTUnwrap(IndexedShapeDeltas.pack(values))
            let back = try IndexedShapeDeltas.unpack(text, member: "scene.json")
            XCTAssertEqual(back[UInt64(count)]?.x, Double(count - 1))
            // The large case still has enough repetition, but needs a 17th index bit.
            if count == 65_536 {
                values[131_073] = .zero
                values[131_074] = .zero
            }
            values[1] = [Double(count), 0, 0]
            XCTAssertNil(IndexedShapeDeltas.pack(values))
        }
    }

    func testIndexedShapesUseOnlyTheOriginalFeatureForBoundMeshes() async throws {
        let single = VertexSkinInfluence(jointIndices: [4, 0, 0, 0])
        var doc = scene(single)
        let id = try XCTUnwrap(doc.objectOrder.first)
        var body = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let mesh = MeshHandle.plane(id: body.meshID, width: 2, depth: 2, segX: 127, segZ: 127)
        let ids = mesh.vertices.map(\.id)
        let deltas = Dictionary(uniqueKeysWithValues: ids.map { ($0, SIMD3<Double>(0.001.nextUp, 0, -0.002)) })
        body.skinBinding?.vertexWeights = Dictionary(uniqueKeysWithValues: ids.map { ($0, single) })
        body.shapeKeys = [ShapeKey(name: "Smile", weight: 0.5, vertexDeltas: deltas),
                          ShapeKey(name: "Corner", vertexDeltas: [ids[0]: [0, 0.01, 0]])]
        doc.meshes[mesh.meshID] = mesh
        let feature = "indexed-shape-deltas.v1"
        for skinned in [true, false] {
            if !skinned { body.skinBinding = nil }
            doc.objects[id]?.kind = .mesh(body)
            let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).macpoly")
            defer { try? FileManager.default.removeItem(at: url) }
            let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
            XCTAssertEqual(manifest.requiredFeatures.contains(feature), skinned)
            let back = try PackageReader().read(at: url).snapshot
            XCTAssertEqual(back.objects[id]?.kind.meshData?.shapeKeys, body.shapeKeys)
            XCTAssertEqual(back.semanticHash(), doc.semanticHash())
            if skinned {
                let directory = url.deletingPathExtension().appendingPathExtension("recovery")
                defer { try? FileManager.default.removeItem(at: directory) }
                let manager = RecoveryManager(baseDirectory: directory)
                _ = try await manager.writeCheckpoint(for: doc, isUntitled: true)
                let candidates = try await manager.discoverRecoverableDocuments()
                let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(candidates.first))
                XCTAssertFalse(recovered.requiresRepair)
                XCTAssertEqual(recovered.snapshot.objects[id]?.kind.meshData?.shapeKeys, body.shapeKeys)
            }
            let dict = try CanonicalJSONParser.parseObject(data: Data(contentsOf: url.appending(path: "scene.json")))
            var unknown: [String: Data] = [:]
            XCTAssertThrowsError(try PackageCodec.decodeScene(from: dict, unknownOptionalJSON: &unknown,
                indexedShapesDeclared: !skinned))
            XCTAssertThrowsError(try PackageCodec.decodeScene(from: dict, unknownOptionalJSON: &unknown,
                indexedShapesDeclared: skinned, standaloneIndexedShapesDeclared: true))
        }
    }
}

extension EightBoneStorageTests {
    func testStandalonePortraitOnlyIndexesOnOverflowAndRecoversWithoutLoss() async throws {
        var doc = scene(VertexSkinInfluence(jointIndices: [4, 0, 0, 0]))
        let id = try XCTUnwrap(doc.objectOrder.first)
        var head = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        head.skinBinding = nil
        let mesh = MeshHandle.plane(id: head.meshID, width: 2, depth: 2, segX: 127, segZ: 127)
        let ids = mesh.vertices.map(\.id)
        let deltas = Dictionary(uniqueKeysWithValues: ids.map { ($0, SIMD3<Double>(0.001.nextUp, 0, -0.002)) })
        head.shapeKeys = [ShapeKey(name: "Depth", weight: 0.25, vertexDeltas: deltas),
                          ShapeKey(name: "Corner", vertexDeltas: [ids[0]: [0, 0.01, 0]])]
        doc.meshes[mesh.meshID] = mesh
        doc.objects[id]?.kind = .mesh(head)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let explicit = try PackageCodec.encodeScene(from: doc)
        let indexed = "indexed-shape-deltas.v1", standalone = "standalone-indexed-shapes.v1"
        let normal = folder.appending(path: "normal.macpoly")
        var limits = StorageLimits(maxJSONMemberBytes: explicit.count)
        let plain = try PackageWriter().write(snapshot: doc, to: normal, options: .init(limits: limits)).manifest
        XCTAssertFalse(plain.requiredFeatures.contains(indexed))
        XCTAssertFalse(plain.requiredFeatures.contains(standalone))
        XCTAssertEqual(try Data(contentsOf: normal.appending(path: "scene.json")), explicit)

        limits.maxJSONMemberBytes -= 1
        let compact = folder.appending(path: "compact.macpoly")
        let manifest = try PackageWriter().write(snapshot: doc, to: compact, options: .init(limits: limits)).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains(indexed))
        XCTAssertTrue(manifest.requiredFeatures.contains(standalone))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let packed = try Data(contentsOf: compact.appending(path: "scene.json"))
        XCTAssertLessThan(packed.count, explicit.count)
        let back = try PackageReader().read(at: compact).snapshot
        XCTAssertEqual(back.objects[id]?.kind.meshData?.shapeKeys, head.shapeKeys)
        XCTAssertEqual(back.semanticHash(), doc.semanticHash())
        XCTAssertEqual(try PackageCodec.encodeScene(from: back, limits: limits), packed)
        XCTAssertEqual(try PackageCodec.encodeScene(from: back), explicit)

        let dict = try CanonicalJSONParser.parseObject(data: packed)
        var unknown: [String: Data] = [:]
        for (base, extra) in [(false, false), (true, false), (false, true)] {
            XCTAssertThrowsError(try PackageCodec.decodeScene(from: dict, unknownOptionalJSON: &unknown,
                indexedShapesDeclared: base, standaloneIndexedShapesDeclared: extra))
        }
        XCTAssertThrowsError(try PackageCodec.decodeScene(from: CanonicalJSONParser.parseObject(data: explicit),
            unknownOptionalJSON: &unknown, indexedShapesDeclared: true, standaloneIndexedShapesDeclared: true))

        let manager = RecoveryManager(baseDirectory: folder.appending(path: "recovery"), limits: limits)
        _ = try await manager.writeCheckpoint(for: doc, isUntitled: true)
        let candidates = try await manager.discoverRecoverableDocuments()
        let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(candidates.first))
        XCTAssertFalse(recovered.requiresRepair)
        XCTAssertEqual(recovered.snapshot.objects[id]?.kind.meshData?.shapeKeys, head.shapeKeys)

        limits.maxJSONMemberBytes = packed.count - 1
        XCTAssertThrowsError(try PackageWriter().write(snapshot: back, to: compact, options: .init(limits: limits))) {
            guard case StorageError.limitExceeded("jsonMemberBytes", let measured, _, "scene.json") = $0 else {
                return XCTFail("Unexpected refusal: \($0)")
            }
            XCTAssertEqual(measured, UInt64(packed.count))
        }
        XCTAssertEqual(try Data(contentsOf: compact.appending(path: "scene.json")), packed)
    }
}

extension EightBoneStorageTests {
    func testBoundShapeIDsShortenOnlyOnOverflowAndRecoverExactly() async throws {
        let single = VertexSkinInfluence(jointIndices: [4, 0, 0, 0])
        var doc = scene(single)
        let id = try XCTUnwrap(doc.objectOrder.first)
        var head = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let mesh = MeshHandle.plane(id: head.meshID, width: 2, depth: 2, segX: 127, segZ: 127)
        let ids = mesh.vertices.map(\.id)
        let delta = SIMD3<Double>(0.001.nextUp, -0.0, -0.002)
        let deltas = Dictionary(uniqueKeysWithValues: ids.map { ($0, delta) })
        head.skinBinding?.vertexWeights = Dictionary(uniqueKeysWithValues: ids.map { ($0, single) })
        head.shapeKeys = [ShapeKey(name: "Blink", weight: 0.5, vertexDeltas: deltas)]
        doc.meshes[mesh.meshID] = mesh
        doc.objects[id]?.kind = .mesh(head)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let normal = try PackageCodec.encodeScene(from: doc)
        let legacyURL = folder.appending(path: "legacy.macpoly")
        let feature = "compact-shape-ids.v1"
        var limits = StorageLimits(maxJSONMemberBytes: normal.count)
        let legacy = try PackageWriter().write(snapshot: doc, to: legacyURL, options: .init(limits: limits)).manifest
        XCTAssertFalse(legacy.requiredFeatures.contains(feature))
        XCTAssertEqual(try Data(contentsOf: legacyURL.appending(path: "scene.json")), normal)
        let url = folder.appending(path: "face.macpoly")
        let path = url.appending(path: "scene.json")
        limits.maxJSONMemberBytes -= 1
        let compact = try PackageWriter().write(snapshot: doc, to: url, options: .init(limits: limits)).manifest
        XCTAssertTrue(compact.requiredFeatures.contains(feature))
        XCTAssertTrue(compact.requiredFeatures.contains("indexed-shape-deltas.v1"))
        XCTAssertFalse(compact.requiredFeatures.contains("standalone-indexed-shapes.v1"))
        let bytes = try Data(contentsOf: path)
        XCTAssertLessThan(bytes.count, normal.count)
        let back = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(back.semanticHash(), doc.semanticHash())
        XCTAssertEqual(back.objects[id]?.kind.meshData?.shapeKeys, head.shapeKeys)
        XCTAssertEqual(try PackageCodec.encodeScene(from: back), normal)
        limits.maxJSONMemberBytes = bytes.count
        XCTAssertEqual(try PackageCodec.encodeScene(from: back, limits: limits), bytes)
        var unknown: [String: Data] = [:]
        let rigid = compact.requiredFeatures.contains(PackageFeature.rigidWeights.rawValue)
        for (data, declared) in [(normal, true), (bytes, false)] {
            let dict = try CanonicalJSONParser.parseObject(data: data)
            XCTAssertThrowsError(try PackageCodec.decodeScene(from: dict, unknownOptionalJSON: &unknown,
                rigidWeightsDeclared: rigid, indexedShapesDeclared: true, compactShapeIDsDeclared: declared))
        }
        let manager = RecoveryManager(baseDirectory: folder.appending(path: "recovery"), limits: limits)
        _ = try await manager.writeCheckpoint(for: doc, isUntitled: true)
        let candidates = try await manager.discoverRecoverableDocuments()
        let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(candidates.first))
        XCTAssertFalse(recovered.requiresRepair)
        XCTAssertEqual(recovered.snapshot.objects[id]?.kind.meshData?.shapeKeys, head.shapeKeys)

        limits.maxJSONMemberBytes -= 1
        XCTAssertThrowsError(try PackageWriter().write(snapshot: back, to: url, options: .init(limits: limits))) {
            guard case StorageError.limitExceeded("jsonMemberBytes", let measured, _, "scene.json") = $0 else {
                return XCTFail("Unexpected refusal: \($0)")
            }
            XCTAssertEqual(measured, UInt64(bytes.count))
        }
        XCTAssertEqual(try Data(contentsOf: path), bytes)
    }

    func testCompactShapeIDBoundaryAndDamagedRecords() throws {
        let maximum = UInt64(UInt32.max)
        let delta = SIMD3<Double>(0.2.nextUp, -0.0, 0.0)
        var field = Dictionary(uniqueKeysWithValues: (1...16_383).map { (UInt64($0), delta) })
        field[maximum] = delta
        let packed = try XCTUnwrap(IndexedShapeDeltas.pack(field, shortenIDs: true))
        let prefix = IndexedShapeDeltas.shortPrefix
        XCTAssertTrue(packed.hasPrefix(prefix))
        let restored = try IndexedShapeDeltas.unpack(packed, member: "test")
        XCTAssertEqual(restored, field)
        XCTAssertEqual(restored[maximum]?.y.bitPattern, delta.y.bitPattern)
        let bytes = try XCTUnwrap(Data(base64Encoded: String(packed.dropFirst(prefix.count))))
        let start = 4 + 3 * 8
        var duplicate = bytes
        duplicate[start+10] = duplicate[start]
        var badIndex = bytes
        badIndex[start+4] = 3
        for bad in [duplicate, badIndex, Data(bytes.dropLast())] {
            XCTAssertThrowsError(try IndexedShapeDeltas.unpack(prefix + bad.base64EncodedString(), member: "test"))
        }
        field[maximum + 1] = delta
        let wide = try XCTUnwrap(IndexedShapeDeltas.pack(field, shortenIDs: true))
        XCTAssertFalse(wide.hasPrefix(prefix))
        XCTAssertEqual(try IndexedShapeDeltas.unpack(wide, member: "test"), field)
    }
}
