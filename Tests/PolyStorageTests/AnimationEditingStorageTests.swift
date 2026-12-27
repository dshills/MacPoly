import Foundation
import PolyCore
import PolyStorage
import XCTest

final class AnimationEditingStorageTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func scene() throws -> (doc: DocumentSnapshot, clip: ClipID, box: ObjectID, camera: ObjectID) {
        var doc = DocumentSnapshot.makeDefault()
        let box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let camera = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil }).id
        let clip = AnimationClip(name: "Shot", tracks: [
            .init(target: .objectTranslation(box), keyframes: [.init(tick: 0, value: .vec3(.zero)), .init(tick: TimeClock.ticksPerSecond, value: .vec3(.one))]),
            .init(target: .objectRotation(box), keyframes: [.init(tick: 0, value: .quat(.identity))])])
        doc.clips[clip.id] = clip
        return (doc, clip.id, box, camera)
    }

    private func write(_ doc: DocumentSnapshot) throws -> (PackageWriteResult, URL) {
        let url = folder.appendingPathComponent(UUID().uuidString + ".macpoly")
        return (try PackageWriter().write(snapshot: doc, to: url), url)
    }

    func testEverySettingRoundTripsAndAsksForTheNewReader() throws {
        let (start, clip, box, camera) = try scene()
        func check(_ name: String, _ change: (inout DocumentSnapshot) throws -> Void) throws {
            var doc = start
            try change(&doc)
            let (result, url) = try write(doc)
            XCTAssertTrue(result.manifest.requiredFeatures.contains("animation-editing.v1"), name)
            XCTAssertEqual(result.manifest.minimumReaderVersion, "1.16.0", name)
            let loaded = try PackageReader().read(at: url).snapshot
            XCTAssertFalse(loaded.isReadOnly, name)
            XCTAssertEqual(loaded.clips, doc.clips, name)
            XCTAssertEqual(loaded.propertyAnimation, doc.propertyAnimation, name)
            XCTAssertEqual(loaded.semanticHash(), doc.semanticHash(), name)
            XCTAssertNotEqual(loaded.semanticHash(), start.semanticHash(), name)
        }
        let track = try XCTUnwrap(start.clips[clip]?.tracks[0]), ref = KeyRef(curve: .track(track.id), key: track.keyframes[0].id)
        try check("ease") { $0 = try $0.applying(.ease([ref], .init(.elastic, .easeOut)), clipID: clip) }
        for seed in [Int64.min, -1, .max] {
            try check("noise \(seed)") { $0 = try $0.applying(.modifiers(ref.curve, [.noise(amplitude: 1, hertz: 2, seed: seed), .stepped(ticks: 9_007_199_254_740_993)]), clipID: clip) }
        }
        try check("continue") { $0 = try $0.applying(.extrapolation(ref.curve, .continueSlope), clipID: clip) }
        try check("offset") { $0 = try $0.applying(.extrapolation(ref.curve, .cycleOffset), clipID: clip) }
        try check("camera") { $0 = try $0.settingMarkers([.init(name: "Close", tick: 4, camera: camera)], clipID: clip) }
        try check("property") {
            let keys = [Keyframe(tick: 0, value: .scalar(1)), Keyframe(tick: 99, value: .scalar(2))]
            var curve = PropertyCurve(clipID: clip, target: .init(box.rawValue, .locationX), keys: keys)
            curve.channel = .init(trackID: curve.id, eases: [.init(keyID: keys[0].id, curve: .init(.sine))])
            $0.propertyAnimation = PropertyAnimation(curves: [curve])
        }
    }

    func testOlderAnimationKeepsItsReader() throws {
        let (start, clip, _, _) = try scene()
        let plain = try write(start).0.manifest
        XCTAssertFalse(plain.requiredFeatures.contains { $0.hasPrefix("animation-editing") || $0.hasPrefix("layered-actions") })
        XCTAssertNotEqual(plain.minimumReaderVersion, "1.16.0")
        var doc = start
        doc.clips[clip]?.tracks[0].extrapolation = .cycle
        XCTAssertEqual(try write(doc).0.manifest.minimumReaderVersion, plain.minimumReaderVersion)
        doc = try start.settingMarkers([.init(name: "Beat", tick: 4)], clipID: clip)
        let marked = try write(doc).0.manifest
        XCTAssertTrue(marked.requiredFeatures.contains("layered-actions.v1"))
        XCTAssertFalse(marked.requiredFeatures.contains("animation-editing.v1"))
        // Settings taken away again leave the file as it was.
        let track = CurveID.track(try XCTUnwrap(start.clips[clip]?.tracks[0].id))
        let back = try start.applying(.extrapolation(track, .cycleOffset), clipID: clip).applying(.extrapolation(track, .constant), clipID: clip)
        XCTAssertEqual(back.clips, start.clips)
        XCTAssertEqual(try write(back).0.manifest.requiredFeatures, plain.requiredFeatures)
        let json = String(decoding: try JSONEncoder().encode(ActionSettings(channels: [.init(trackID: TrackID())], markers: [.init(name: "A", tick: 0)])), as: UTF8.self)
        XCTAssertFalse(json.contains("eases") || json.contains("camera"), json)
    }

    // Change a valid member and its inventory entry so the reader reaches the clip decoder.
    private func checkClipFields(_ doc: DocumentSnapshot, _ id: ClipID, readOnly: Bool,
                                 edit: (inout [String: CanonicalJSONValue]) throws -> Void) throws {
        let (saved, url) = try write(doc)
        var manifest = saved.manifest
        let path = "clips/\(id.uuidString).json"
        let index = try XCTUnwrap(manifest.inventory.firstIndex { $0.path == path })
        let member = url.appendingPathComponent(path)
        var fields = try CanonicalJSONParser.parseObject(data: Data(contentsOf: member))
        fields["futureClipField"] = .string("keep")
        try edit(&fields)
        let bytes = try CanonicalJSONEncoder.encode(.object(fields))
        try bytes.write(to: member)
        manifest.inventory[index] = InventoryEntry(path: path, bytes: UInt64(bytes.count), sha256: PackageCodec.sha256Hex(bytes))
        try PackageCodec.encodeManifest(manifest).write(to: url.appendingPathComponent("manifest.json"))

        let opened = try PackageReader().read(at: url)
        XCTAssertEqual(opened.snapshot.clips[id], doc.clips[id])
        XCTAssertEqual(opened.snapshot.isReadOnly, readOnly)
        XCTAssertEqual(opened.diagnostics.contains { $0.code == "STORAGE_READ_ONLY_UNKNOWN_FIELDS" }, readOnly)
        let copy = folder.appendingPathComponent(UUID().uuidString + ".macpoly")
        let options = PackageWriteOptions(isSaveCopy: true)
        if readOnly {
            XCTAssertThrowsError(try PackageWriter().write(snapshot: opened.snapshot, to: copy, options: options))
            XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        } else {
            _ = try PackageWriter().write(snapshot: opened.snapshot, to: copy, options: options)
            let again = try PackageReader().read(at: copy)
            XCTAssertFalse(again.snapshot.isReadOnly)
            XCTAssertEqual(again.snapshot.clips[id], doc.clips[id])
            let written = try CanonicalJSONParser.parseObject(data: Data(contentsOf: copy.appendingPathComponent(path)))
            XCTAssertEqual(written["futureClipField"], .string("keep"))
        }
        XCTAssertEqual(try Data(contentsOf: member), bytes)
    }

    func testUnknownChannelAndKeyFieldsPreventLossySave() throws {
        let (start, id, _, _) = try scene()
        for action in [false, true] {
            var doc = start
            if action { doc.clips[id]?.action = ActionSettings() }
            for level in ["known", "channel", "key"] {
                try checkClipFields(doc, id, readOnly: level != "known") { fields in
                    var channels = try XCTUnwrap(fields["channels"]?.arrayValue)
                    var channel = try XCTUnwrap(channels.first?.objectValue)
                    var keys = try XCTUnwrap(channel["keys"]?.arrayValue)
                    var key = try XCTUnwrap(keys.last?.objectValue)
                    channel["extrapolation"] = .string("constant")
                    key["inTangent"] = .null
                    if level == "channel" { channel["futureChannel"] = .object(["v": .bool(true)]) }
                    if level == "key" { key["futureKey"] = .null }
                    keys[keys.count - 1] = .object(key)
                    channel["keys"] = .array(keys)
                    channels[0] = .object(channel)
                    fields["channels"] = .array(channels)
                }
            }
        }
    }

    func testRotationTangentsSurviveOrRejectMalformedMembersInEitherClip() throws {
        let (start, first, box, _) = try scene()
        var doc = start
        let rig = SkeletonResource.makeTwoBoneRig()
        doc.skeletons[rig.id] = rig
        let second = AnimationClip(name: "Other shot")
        doc.clips[second.id] = second
        let ids = [first, second.id].sorted()
        for id in ids {
            doc.clips[id]?.tracks = [TrackTarget.objectRotation(box), .jointRotation(rig.id, rig.joints[1].id)].map { target in
                AnimationTrack(target: target, keyframes: [
                    .init(tick: 0, value: .quat(.identity)),
                    .init(tick: 13579, value: .quat(.identity), inTangent: [1, 2, 3, 4], outTangent: [0, -2, 3, 0]),
                    .init(tick: 27158, value: .quat(.identity))
                ])
            }
        }
        func reject(_ value: CanonicalJSONValue, _ field: String, _ property: String, in id: ClipID) {
            XCTAssertThrowsError(try checkClipFields(doc, id, readOnly: false) { fields in
                var channels = try XCTUnwrap(fields["channels"]?.arrayValue)
                let index = try XCTUnwrap(channels.firstIndex { $0.objectValue?["property"] == .string(property) })
                var channel = try XCTUnwrap(channels[index].objectValue)
                var keys = try XCTUnwrap(channel["keys"]?.arrayValue)
                var key = try XCTUnwrap(keys[1].objectValue)
                XCTAssertEqual(key["tick"], .string("13579"))
                key[field] = value
                keys[1] = .object(key)
                channel["keys"] = .array(keys)
                channels[index] = .object(channel)
                fields["channels"] = .array(channels)
            }) { error in
                guard case StorageError.schemaValidationFailed(let member, let detail) = error else {
                    return XCTFail("Unexpected error \(error)")
                }
                XCTAssertEqual(member, "clips/\(id.uuidString).json")
                XCTAssertTrue(detail.contains("keys[1].\(field)"), detail)
            }
        }
        for id in ids {
            try checkClipFields(doc, id, readOnly: false) { _ in }
            for property in ["rotation", "jointRotation"] {
                for field in ["inTangent", "outTangent"] {
                    reject(.object(["future": .bool(true)]), field, property, in: id)
                    reject(.double(0.375), field, property, in: id)
                }
            }
        }
    }

    func testUnknownExtrapolationIsRefused() throws {
        let (start, clip, _, _) = try scene()
        let data = try PackageCodec.encodeClip(try XCTUnwrap(start.clips[clip]))
        func read(_ mode: String) throws -> AnimationClip {
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            var channels = try XCTUnwrap(json["channels"] as? [[String: Any]])
            XCTAssertEqual(channels.count, 2)
            for i in channels.indices { channels[i]["extrapolation"] = mode }
            json["channels"] = channels
            let object = try CanonicalJSONParser.parseObject(data: JSONSerialization.data(withJSONObject: json), memberName: "clip")
            var unknown = [String: Data]()
            return try PackageCodec.decodeClip(from: object, expectedID: clip, unknownOptionalJSON: &unknown).clip
        }
        XCTAssertEqual(try read("pingPong").tracks.map(\.extrapolation), [.pingPong, .pingPong])
        XCTAssertThrowsError(try read("sideways"))
        XCTAssertThrowsError(try read("cycleOffset"), "Rotation cannot use it.")
    }

    func testTheManifestSchemaAsksForTheNewReader() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("Schemas/manifest.schema.json"), encoding: .utf8)
        let schema = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let rules = try XCTUnwrap(schema["allOf"] as? [[String: Any]])
        XCTAssertTrue(rules.contains { rule in
            let text = String(describing: rule)
            return text.contains("animation-editing.v1") && text.contains("1.16.0") && !text.contains("1.15")
        })
        XCTAssertEqual(PackageFeature.animationEditing.minimumReader, "1.16.0")
        XCTAssertNotEqual(PolyStorageModule.currentReaderVersion.compare(PackageFeature.animationEditing.minimumReader, options: .numeric), .orderedAscending,
                          "This version reads the files it writes.")
    }
}
