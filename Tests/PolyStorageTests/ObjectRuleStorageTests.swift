import XCTest
import simd
import PolyCore
@testable import PolyStorage

final class ObjectRuleStorageTests: XCTestCase {
    private struct Scene {
        var doc = DocumentSnapshot.makeDefault()
        let owner: ObjectID, other: ObjectID, bone: BoneLink

        init() throws {
            owner = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
            let first = owner
            other = try XCTUnwrap(doc.objectOrder.first { $0 != first })
            var rig = SkeletonResource(joints: [JointNode(name: "Hand", restLocalTransform: Transform(translation: [0, 1, 0]))])
            rig.recomputeInverseBindMatrices()
            doc.skeletons[rig.id] = rig
            bone = BoneLink(skeletonID: rig.id, jointID: rig.joints[0].id, characterID: other)
        }

        func rules() throws -> [ObjectConstraint] {
            let offset = try ChildOfInverse(targetWorld: Transform(translation: [1, 2, 3], rotation: .fromEulerXYZDegrees([23, 35, 77]), scale: [1, 2, 0.75]).matrix)
            let link = LinkedMovement(source: .init(.turn, .x, from: -10, to: 40), result: .init(.move, .z, from: 0.01, to: 0.04), goesOn: true)
            let rules: [(ObjectRule, BoneLink?)] = [
                (.distance(.init(way: .rope, length: 2.5, slide: .y), to: other), nil), (.distance(.init(length: 0), to: nil), bone),
                (.surface(.init(way: .ride, gap: 0.1, level: -2, leans: true, width: 0.3, headroom: 1.8), on: other), nil), (.surface(.init(way: .neverThrough), on: nil), nil),
                (.match(other), nil), (.match(nil), bone), (.limitScale(smallest: [0.5, 1, 1], largest: nil), nil), (.limitScale(smallest: [1, 1, 1], largest: [2, 3, 4]), nil),
                (.mix([MixMember(other, share: 0.25, offset: offset), MixMember(bone, share: 3)]), nil), (.move(link, with: other), nil), (.move(link, with: nil), bone)]
            return rules.enumerated().map { ObjectConstraint(name: "Rule \($0)", enabled: $0 != 3, influence: Double($0) / 10, kind: .rule($1.0), targetBone: $1.1) }
                + [ObjectConstraint(kind: .orbitAround(targetObjectID: nil, radius: 1, speedDegreesPerSecond: 20, axis: .z, phaseDegrees: 5), targetBone: bone)]
        }
    }

    private func write(_ scene: DocumentSnapshot, _ body: (URL, PackageManifest) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        try body(url, PackageWriter().write(snapshot: scene, to: url).manifest)
    }

    func testEveryRuleComesBack() throws {
        var s = try Scene()
        let plain = try PackageCodec.encodeScene(from: s.doc), features = try PackageFeature.requirements(for: s.doc, limits: .default).features
        XCTAssertFalse(features.contains("object-rules.v1"))
        let rules = try s.rules()
        s.doc.objects[s.owner]?.constraints = rules
        try write(s.doc) { url, manifest in
            XCTAssertTrue(manifest.requiredFeatures.contains("object-rules.v1"))
            XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
            let back = try PackageReader().read(at: url).snapshot
            XCTAssertEqual(back.objects[s.owner]?.constraints, s.doc.objects[s.owner]?.constraints)
            XCTAssertEqual(back.semanticHash(), s.doc.semanticHash())
            var less = manifest
            less.requiredFeatures.removeAll { $0 == "object-rules.v1" }
            XCTAssertThrowsError(try PackageFeature.validate(manifest: less, snapshot: s.doc, limits: .default))
        }
        // One rule alone is enough to ask for the feature, and so is circling a bone.
        for rule in rules {
            s.doc.objects[s.owner]?.constraints = [rule]
            XCTAssertTrue(try PackageFeature.requirements(for: s.doc, limits: .default).features.contains("object-rules.v1"), rule.kind.displayName)
        }
        s.doc.objects[s.owner]?.constraints = []
        XCTAssertEqual(try PackageCodec.encodeScene(from: s.doc), plain, "Projects without rules are written as before.")
        XCTAssertEqual(try PackageFeature.requirements(for: s.doc, limits: .default).features, features)
    }

    /// A version that reads 1.17.0 and does not know a feature must not open the project without what it stands for.
    /// This one knows `object-rules.v1`, so the name is changed to one that it has never heard of.
    func testAVersionWithoutTheFeatureRefusesTheProjectInPlainWords() throws {
        var s = try Scene()
        let rules = try s.rules()
        s.doc.objects[s.owner]?.constraints = rules
        try write(s.doc) { url, manifest in
            let file = url.appendingPathComponent("manifest.json"), text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertTrue(text.contains("\"object-rules.v1\""))
            let unknown = Data(text.replacingOccurrences(of: "\"object-rules.v1\"", with: "\"object-rules.v9\"").utf8)
            try unknown.write(to: file)
            XCTAssertEqual(manifest.minimumReaderVersion, PolyStorageModule.currentReaderVersion, "The number alone would let it in.")
            XCTAssertThrowsError(try PackageReader().read(at: url)) { error in
                XCTAssertEqual(error as? StorageError, .unsupportedRequiredFeatures(["object-rules.v9"]))
                XCTAssertEqual(error.localizedDescription, "This project uses something this version of MacPoly doesn't know yet. Open it with a newer MacPoly.")
            }
            XCTAssertEqual(try Data(contentsOf: file), unknown, "The project stays as it was.")
        }
    }

    func testDamagedRulesAreRefused() throws {
        var s = try Scene()
        XCTAssertEqual(Set(try s.rules().compactMap(\.kind.rule?.schemaName)), ObjectRuleStorage.kinds)
        for rule in try s.rules() where rule.kind.rule != nil {
            s.doc.objects[s.owner]?.constraints = [rule]
            var json = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeScene(from: s.doc)), unknown = [String: Data]()
            var objects = try XCTUnwrap(json["objects"]?.arrayValue)
            let index = try XCTUnwrap(objects.firstIndex { $0.objectValue?["id"]?.stringValue == s.owner.uuidString })
            var row = try XCTUnwrap(objects[index].objectValue)
            let good = try XCTUnwrap(row["constraints"]?.arrayValue?.first?.objectValue)
            for key in good.keys {
                var record = good
                record[key] = .null
                row["constraints"] = .array([.object(record)])
                objects[index] = .object(row)
                json["objects"] = .array(objects)
                if key == "kind", rule.targetBone == nil {
                    // Without its kind nobody can tell that it was a rule. The project then opens as one that was not read completely.
                    XCTAssertFalse(try PackageCodec.decodeScene(from: json, unknownOptionalJSON: &unknown).losslessUnknowns, rule.kind.displayName)
                } else {
                    XCTAssertThrowsError(try PackageCodec.decodeScene(from: json, unknownOptionalJSON: &unknown), "\(rule.kind.displayName): \(key)")
                }
            }
        }
    }
}
