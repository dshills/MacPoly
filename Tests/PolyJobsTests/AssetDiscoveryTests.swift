import Foundation
import NaturalLanguage
import XCTest
@testable import PolyJobs

final class AssetDiscoveryTests: XCTestCase {
    private let prompt = "Create a Scandinavian living room with oak flooring, a cream sofa, two plants, a reading lamp and soft afternoon lighting."

    // No connected provider or local account can change the fixture.
    private static let providers: [any OnlineAssetProvider] = [
        PolyHavenProvider(), SimReadyProvider(), AmbientCGProvider(), KenneyProvider(), QuaterniusProvider()
    ]
    private static let offline = AssetDiscovery(providers: providers, useEmbeddings: false)

    func testCrossProviderSearchAndLicenseScope() throws {
        let engine = Self.offline
        XCTAssertFalse(engine.usesEmbeddings)
        XCTAssertEqual(engine.search("minimalist Nordic couch").first?.asset.name, "Sofa 02")
        XCTAssertEqual(engine.search("red crates").first?.asset.name, "Red plastic crate")
        XCTAssertEqual(engine.search("low poly vehicles").first?.providerID, "kenney")
        XCTAssertEqual(engine.search("running animation").first?.providerID, "quaternius")
        XCTAssertEqual(engine.search("oak flooring").first?.asset.name, "Oak Wood Planks")
        XCTAssertEqual(engine.search("wooden floor", providerID: "ambientcg", limit: 1).first?.providerID, "ambientcg")
        XCTAssertEqual(engine.search("afternoon sky", kind: .environment).first?.asset.kind, .environment)
        XCTAssertTrue(engine.search("crate", providerID: "simready", license: .cc0).isEmpty)
        let attributed = engine.search("crate", license: .attribution, limit: 3)
        XCTAssertEqual(attributed.count, 3)
        XCTAssertTrue(attributed.allSatisfy { $0.providerID == "simready" && !$0.reason.isEmpty })
        XCTAssertTrue(engine.search("", limit: 1).isEmpty)
        XCTAssertTrue(engine.search("chair", limit: -1).isEmpty)
        XCTAssertEqual(engine.search("red crates"), engine.search("red crates"))
    }

    func testLivingRoomWithLocalLanguageModelOrFallback() throws {
        for engine in [Self.offline, AssetDiscovery(providers: Self.providers)] {
            let plan = engine.plan(prompt)
            XCTAssertTrue(plan.omissions.isEmpty)
            XCTAssertEqual(plan.floor?.asset.name, "Oak Wood Planks")
            let light = try XCTUnwrap(plan.environment)
            XCTAssertTrue(light.asset.tags.contains("low contrast"))
            XCTAssertTrue(light.asset.tags.contains("morning-afternoon"))
            XCTAssertTrue(light.asset.tags.contains("indoor"))
            let plants = plan.placements.filter { $0.request.contains("plant") }
            XCTAssertEqual(plants.count, 2)
            XCTAssertTrue(plants.allSatisfy { $0.match.asset.name.contains("Potted Plant") })
            XCTAssertEqual(Set(plants.map(\.position)).count, 2)
            XCTAssertTrue(plan.placements.contains { $0.match.asset.name == "Sofa 02" })
            XCTAssertTrue(plan.notes.contains { $0.contains("cream") })
            let lamp = try XCTUnwrap(plan.placements.first { $0.request.contains("lamp") })
            let table = try XCTUnwrap(plan.placements.first { $0.request.contains("table") })
            XCTAssertEqual(lamp.position, table.position + SIMD3(0, table.match.asset.dimensions[1], 0))
            XCTAssertNotEqual(lamp.match.asset.id, "lighting_lamp_table_a01", "This wooden end table is not a light.")
            XCTAssertTrue(["industrial_pipe_lamp", "lighting_tableLamp_old_a01"].contains(lamp.match.asset.id))
            let sofa = try XCTUnwrap(plan.placements.first(where: { $0.request.contains("sofa") }))
            XCTAssertEqual(AssetDiscovery.finish(for: sofa.request, model: sofa.match.asset)?.name, "cream")
            XCTAssertNil(AssetDiscovery.finish(for: "plant", model: plants[0].match.asset))
            XCTAssertTrue(plan.placements.allSatisfy { abs($0.position.x) < plan.floorSize.x / 2 && abs($0.position.z) < plan.floorSize.y / 2 })
            let free = engine.plan(prompt, license: .cc0)
            XCTAssertTrue(free.placements.allSatisfy { OnlineLicenseFilter.cc0.allows($0.match.asset) })
            XCTAssertEqual(free.floor?.providerID, "polyhaven")
            XCTAssertEqual(free.environment?.providerID, "polyhaven")
        }
    }

    func testLocalSceneSuggestion() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACPOLY_SCENE_SUGGESTIONS"] == "1" && SceneBrief.available,
                          "Requires an available on-device language model.")
        let result = try await SceneBrief.suggest("A living room with a sofa, a plant and daylight")
        XCTAssertFalse(result.isEmpty)
        XCTAssertLessThanOrEqual(result.count, 1600)
        XCTAssertFalse(Self.offline.plan(result).placements.isEmpty)
    }

    func testAssemblyCountsAndUnknownRequests() {
        let engine = Self.offline
        let scene = engine.plan("An industrial warehouse with a pallet, three red crates, 2 barrels and a flux capacitor")
        XCTAssertEqual(scene.placements.filter { $0.match.asset.name == "Red plastic crate" }.count, 3)
        XCTAssertEqual(scene.placements.filter { $0.request == "barrels" }.count, 2)
        XCTAssertEqual(scene.omissions, ["flux capacitor"])
        XCTAssertEqual(Set(scene.placements.map(\.position)).count, 6)
        XCTAssertEqual(scene.floor?.asset.kind, .material)
        XCTAssertEqual(scene.environment?.asset.kind, .environment)
        let dining = engine.plan("Create a dining room without lighting and no floor")
        XCTAssertNil(dining.environment)
        XCTAssertNil(dining.floor)
        XCTAssertEqual(dining.floorSize, .zero)
        XCTAssertEqual(dining.placements.filter { $0.request.contains("chair") }.count, 4)
        XCTAssertEqual(engine.plan("99 crates and 10 pallets").placements.count, 16)
        XCTAssertFalse(engine.plan("99 crates and 10 pallets").omissions.isEmpty)
        XCTAssertTrue(engine.plan("a flux capacitor").placements.isEmpty)
        XCTAssertTrue(engine.plan("no chairs").placements.isEmpty)
    }

    func testWordEmbeddingFindsUnlistedSynonymWhenPresent() throws {
        // Model revisions vary. This test requires a local word pair with
        // a sufficiently close vector, and never requests installation.
        guard let model = NLEmbedding.wordEmbedding(for: .english),
              model.distance(between: "canine", and: "dog") < 0.89 else {
            throw XCTSkip("A matching local English word embedding is unavailable.")
        }
        let source = try XCTUnwrap(SimReadyProvider().catalog.first)
        let dog = OnlineAsset(id: "dog", name: "Dog", category: "Figurines", dimensions: [1, 1, 1], bytes: 0,
                              thumbnail: nil, source: source.source, author: source.author, license: source.license,
                              licenseURL: source.licenseURL, revision: "fixture")
        let fixture = Fixture(catalog: [dog])
        XCTAssertTrue(AssetDiscovery(providers: [fixture], useEmbeddings: false).search("canine").isEmpty)
        let available = AssetDiscovery(providers: [fixture])
        XCTAssertTrue(available.usesEmbeddings)
        XCTAssertEqual(available.search("canine").first?.asset, dog)
    }

    func testProviderSnapshotDoesNotDownloadOrReuseOtherCatalogs() throws {
        let source = try XCTUnwrap(SimReadyProvider().catalog.first)
        let one = AssetDiscovery(providers: [Fixture(catalog: [source])], useEmbeddings: false)
        XCTAssertEqual(one.search(source.name).first?.providerID, "local")
        let empty = AssetDiscovery(providers: [Fixture(catalog: [])])
        XCTAssertTrue(empty.search(source.name).isEmpty)
        XCTAssertFalse(empty.plan(prompt).omissions.isEmpty)
        XCTAssertEqual(one.search(source.name).first?.asset.id, source.id)
    }

    private struct Fixture: OnlineAssetProvider {
        let id = "local", name = "Local"
        let catalog: [OnlineAsset]
        func download(_ asset: OnlineAsset, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
            XCTFail("Discovery must not download assets")
            throw CancellationError()
        }
    }
}
