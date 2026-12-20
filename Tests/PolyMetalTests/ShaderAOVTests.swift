import Foundation
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest

final class ShaderAOVTests: XCTestCase {
    private typealias Fixture = ShaderPassFixture

    private func render(_ doc: DocumentSnapshot, plan: PathTraceTilePlan = Fixture.plan,
                        checkpoint: URL? = nil, settings: PathTracerSettings = Fixture.settings)
    throws -> (PathTraceTile,PathTraceTileMetrics) {
        var result: PathTraceTile?
        let metrics = try CPUPathTracer().renderTiles(packet: Fixture.packet(doc),settings: settings,plan: plan,
                                                       checkpointDirectory: checkpoint) { result = $0 }
        XCTAssertEqual(metrics.totalTiles,1)
        return (try XCTUnwrap(result),metrics)
    }

    private func samples(_ key: String, _ film: LinearFilm) throws -> [Float] {
        guard case .float(let values) = film.channels[key] else { throw EXRFilmError("Missing " + key) }
        return values
    }

    func testCyclesReferenceCoverageEXRAndPassInputs() throws {
        struct Probe: Decodable { let center: [String:Float]; let partial: Int }
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let file = base.appendingPathComponent("Fixtures/Parity/ShaderAOV/reference.json")
        let probe = try JSONDecoder().decode(Probe.self, from: Data(contentsOf: file))
        XCTAssertGreaterThan(probe.partial, 0)
        let doc = try Fixture.scene()
        let tile = try render(doc).0
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".exr")
        defer { try? FileManager.default.removeItem(at: url) }
        let film = tile.film()
        try EXRFilmWriter.write(film, to: url)
        let read = try CompositeIO.read(from: url)
        let alpha = try samples("ViewLayer.Tint.A",read)
        let center = 16*32 + 16
        XCTAssertEqual(alpha,try samples("ViewLayer.Combined.A",read))
        XCTAssertTrue(alpha.contains { $0 > 0 && $0 < 1 })
        for (name,value) in probe.center {
            let field = try samples(name,read)
            XCTAssertEqual(field[center],value)
            XCTAssertEqual(field,alpha.map { $0 * value })
        }
        XCTAssertNil(read.channels["ViewLayer.Mask.R"])
        let ink = try samples("ViewLayer.Ink.R",read)
        XCTAssertTrue(ink.contains(1)); XCTAssertTrue(ink.contains(0.25))
        let across = try samples("ViewLayer.Across.X",read)
        XCTAssertLessThan(across[16*32+8],across[16*32+24])
        let tint = CompositeNode(.input(.init("Shot",pass:"Tint")))
        let mask = CompositeNode(.input(.init("Shot",pass:"Mask",socket:.mask)))
        let matte = CompositeNode(.mask)
        let graph = CompositeGraph(canvas: .init(width:32,height:32),nodes:[tint,mask,matte],
            links:[tint.link(to:matte),mask.link(to:matte,port:"Mask")],outputs:[.init("Out",node:matte.id)])
        let outputs = try CompositeProcessor().render(graph: graph,frame:0,inputs:[CompositeInput("Shot"):read])
        let combined = try XCTUnwrap(outputs["Out"])
        XCTAssertEqual(try samples("ViewLayer.Combined.B",combined)[center],0.75 * 0.375)
        XCTAssertEqual(try samples("ViewLayer.Combined.A",combined)[center],0.375)
        print("Q21/Q22 Cycles partial \(probe.partial), CPU partial \(alpha.filter { $0 > 0 && $0 < 1 }.count)")
    }

    func testMixedMaterialsCropResumeAndShaderInvalidation() throws {
        var scene = try Fixture.scene(background: true)
        let full = try render(scene).0
        let front = try XCTUnwrap(full.passes["Tint"]), back = try XCTUnwrap(full.passes["Back"])
        XCTAssertTrue(front.indices.contains { front[$0].w > 0 && back[$0].w > 0 })
        XCTAssertTrue(front.indices.allSatisfy { front[$0].w + back[$0].w == 1 })
        XCTAssertTrue(back.allSatisfy { $0.x == 0.5*$0.w })
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let crop = PathTraceTilePlan(width:32,height:32,tileSize:16,cropX:3,cropY:5,cropWidth:16,cropHeight:15,
                                     transparentBackground:true,sourceIdentity:"stable-source")
        let first = try render(scene,plan:crop,checkpoint:dir)
        XCTAssertEqual(first.1.resumedTiles,0)
        for pass in scene.shaderAOVs {
            let all = try XCTUnwrap(full.passes[pass.name])
            let part = try XCTUnwrap(first.0.passes[pass.name])
            XCTAssertTrue(part.indices.allSatisfy { part[$0] == all[($0/16+5)*32+3+$0%16] })
        }
        let resumed = try render(scene,plan:crop,checkpoint:dir)
        XCTAssertEqual(resumed.1.resumedTiles,1)
        XCTAssertEqual(resumed.0.film(),first.0.film())
        let id = try XCTUnwrap(scene.shaderAOVs.first?.materialID)
        scene.materials[id]?.shaderGraph?.program?.nodes[1].value = .float(1)
        let changed = try render(scene,plan:crop,checkpoint:dir)
        XCTAssertEqual(changed.1.resumedTiles,0)
        XCTAssertNotEqual(changed.0.passes["Mask"],first.0.passes["Mask"])
        scene.shaderAOVs[0].name = "Changed"
        XCTAssertEqual(try render(scene,plan:crop,checkpoint:dir).1.resumedTiles,0)
        var off = Fixture.settings
        off.enableAOVExport = false
        let disabled = try render(scene,settings:off).0
        XCTAssertTrue(disabled.passes.isEmpty)
        XCTAssertTrue(disabled.shaderAOVs.isEmpty)
    }

    func testTemporalAccumulationPreservesChannels() throws {
        let doc = try Fixture.scene()
        let expected = try render(doc).0
        var settings = Fixture.settings
        settings.motionBlurShutter = 0.25
        var result: PathTraceTile?
        _ = try TemporalTransport.render(snapshot:doc,frame:0,settings:settings,plan:Fixture.plan,
            backend:"cpu",strata:2,consume:{ result = $0 }) { packet,batch,crop,send in
            _ = try CPUPathTracer().renderTiles(packet:packet,settings:batch,plan:crop,consume:send)
        }
        let sample = try XCTUnwrap(result)
        XCTAssertEqual(sample.shaderAOVs,expected.shaderAOVs)
        XCTAssertEqual(try samples("ViewLayer.Mask.X",sample.film()),try samples("ViewLayer.Mask.X",expected.film()))
        XCTAssertEqual(sample.passes["Tint"],expected.passes["Tint"])
    }
}
