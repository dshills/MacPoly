import Foundation
import PolyStorage
import XCTest

/// `Schemas/manifest.schema.json` tells other programs which reader every feature needs. It is written by hand, so it is held against the code here.
final class ManifestSchemaTests: XCTestCase {
    private typealias Object = [String: Any]

    private func number(_ version: String) throws -> Int {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 3, parts[2] == 0 else { throw CocoaError(.formatting) }
        return parts[0] * 1000 + parts[1]
    }

    /// The reader versions that the schema accepts for each feature. A feature that several rules name needs all of them.
    private func rules() throws -> [String: Set<String>] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let schema = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Schemas/manifest.schema.json"))) as? Object)
        func names(_ side: Any?) -> [String] {
            let features = ((side as? Object)?["properties"] as? Object)?["requiredFeatures"] as? Object, contains = features?["contains"] as? Object
            return contains?["enum"] as? [String] ?? (contains?["const"] as? String).map { [$0] } ?? []
        }
        var result = [String: Set<String>]()
        for rule in try XCTUnwrap(schema["allOf"] as? [Object]) {
            guard let then = rule["then"] as? Object, let versions = ((then["properties"] as? Object)?["minimumReaderVersion"] as? Object)?["enum"] as? [String] else { continue }
            // Linked images come with a source inventory, whose rule names the feature on its other side.
            for name in names(rule["if"]) + names(then) { result[name] = result[name].map { $0.intersection(versions) } ?? Set(versions) }
        }
        return result
    }

    func testEveryFeatureAsksForItsReader() throws {
        let rules = try rules(), versions = Set(PackageFeature.allCases.map(\.minimumReader))
        XCTAssertGreaterThan(rules.count, 30, "The rules moved, so this test no longer reads them.")
        for feature in PackageFeature.allCases {
            guard let allowed = rules[feature.rawValue] else {
                XCTFail("Schemas/manifest.schema.json has no rule for \(feature.rawValue). Add it to the rule that starts with \(feature.minimumReader).")
                continue
            }
            // A project may also hold newer features, which raise the version.
            let least = try number(feature.minimumReader), wanted = try Set(versions.filter { try number($0) >= least }.flatMap { [$0, String($0.dropLast(2))] })
            let missing = wanted.subtracting(allowed).sorted(), extra = allowed.subtracting(wanted).sorted()
            XCTAssertTrue(missing.isEmpty, "The rule for \(feature.rawValue) in Schemas/manifest.schema.json must also allow \(missing.joined(separator: ", ")).")
            XCTAssertTrue(extra.isEmpty, "The rule for \(feature.rawValue) in Schemas/manifest.schema.json must not allow \(extra.joined(separator: ", ")).")
        }
        let unknown = Set(rules.keys).subtracting(PackageFeature.allCases.map(\.rawValue)).sorted()
        XCTAssertTrue(unknown.isEmpty, "Schemas/manifest.schema.json names features that do not exist: \(unknown.joined(separator: ", ")).")
    }

    func testThisAppReadsEveryFeature() throws {
        let current = try number(PolyStorageModule.currentReaderVersion)
        for feature in PackageFeature.allCases { XCTAssertLessThanOrEqual(try number(feature.minimumReader), current, feature.rawValue) }
    }
}
