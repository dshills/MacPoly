import Foundation
import Metal
import simd
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

/// Light groups in final pictures: together they are the picture, and each one is the light of its own lamps.
final class LightGroupRenderTests: XCTestCase {
    private struct Lamp {
        var name: String, group: String?, kind: LightKind, place: SIMD3<Double>, strength: Double, color: SIMD3<Double>
    }

    private let lamps = [
        Lamp(name: "Key", group: "Warm", kind: .point, place: [-1, 1.6, 0.6], strength: 6, color: [1, 0.7, 0.4]),
        Lamp(name: "Panel", group: "Cool", kind: .area(width: 1.2, height: 0.8), place: [0.8, 1.8, 0], strength: 12, color: [0.4, 0.6, 1]),
        Lamp(name: "Spot", group: "Warm", kind: .spot(innerConeDegrees: 25, outerConeDegrees: 40), place: [0.2, 2, -0.8], strength: 8, color: [1, 0.9, 0.8]),
        Lamp(name: "Loose", group: nil, kind: .point, place: [1.4, 1, 1], strength: 2, color: [0.3, 1, 0.3])
    ]

    /// A shiny floor with a glass ball and a chalk ball. `only` leaves the lamps of one group.
    private func packet(only: String? = nil, groups: Bool = true) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeDefault()
        for id in scene.objectOrder {
            if scene.objects[id]?.kind.cameraData == nil { scene.objects[id]?.renderVisible = false } else {
                scene.objects[id]?.transform = CameraMath.cameraWorldTransform(eye: [0, 1.5, 3], target: [0, 0.3, 0])
            }
        }
        scene.environment.ambientIntensity = 0.3
        let shiny = MaterialResource(name: "Shiny", baseColorFactor: [0.8, 0.8, 0.8, 1], metallicFactor: 1, roughnessFactor: 0.2)
        let chalk = MaterialResource(name: "Chalk", baseColorFactor: [0.7, 0.7, 0.7, 1], roughnessFactor: 1)
        let glass = MaterialResource(name: "Glass", baseColorFactor: [1, 1, 1, 1], roughnessFactor: 0.05, transmissionFactor: 1)
        var commands: [DocumentCommand] = [shiny, chalk, glass].map { .createMaterial(material: $0) }
        let floor = MeshHandle.plane(width: 8, depth: 8), ball = MeshHandle.uvSphere(radius: 0.4, segments: 32, rings: 16)
        for (name, mesh, material, place) in [("Floor", floor, shiny, SIMD3<Double>(0, 0, 0)), ("Chalk Ball", ball, chalk, [-0.6, 0.4, 0]), ("Glass Ball", ball, glass, [0.6, 0.45, 0])] {
            commands.append(.addObject(object: SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                                                           kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id]))), mesh: mesh))
        }
        for lamp in lamps where only == nil || lamp.group == only {
            var data = LightData(kind: lamp.kind, color: lamp.color, intensity: lamp.strength)
            data.shaping.group = groups ? lamp.group : nil
            commands.append(.addObject(object: SceneObject(name: lamp.name, collectionID: scene.rootCollectionID,
                transform: Transform(translation: lamp.place, rotation: Quatd(axis: [1, 0, 0], angleRadians: -.pi / 2)), kind: .light(data)), mesh: nil))
        }
        scene = try DocumentReducer.apply(command: .batch(commands: commands, label: "Lamps"), to: scene, selection: SelectionState()).get().snapshot
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    private func render(_ packet: RenderPacket, onChip: Bool, calibrated: Bool, samples: Int, side: Int = 64) throws -> PathTraceTile {
        let settings = PathTracerSettings(samplesPerPixel: samples, maxBounces: 4, enableDenoiser: false, enableAOVExport: true)
        let plan = PathTraceTilePlan(width: side, height: side, tileSize: side, calibrated: calibrated, indirectClamp: calibrated ? 4 : nil)
        var result: PathTraceTile?
        if onChip {
            guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
            _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: settings, plan: plan) { result = $0 }
        } else { _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { result = $0 } }
        return try XCTUnwrap(result)
    }

    private func mean(_ plane: [SIMD4<Float>]) -> SIMD3<Double> {
        plane.reduce(SIMD3<Double>.zero) { $0 + SIMD3(Double($1.x), Double($1.y), Double($1.z)) } / Double(plane.count)
    }

    private func check(onChip: Bool, calibrated: Bool, samples: Int) throws {
        let name = "\(onChip ? "chip" : "processor"), \(calibrated ? "physical units" : "plain")"
        let full = try render(packet(), onChip: onChip, calibrated: calibrated, samples: samples)
        let names = ["Combined_Cool", "Combined_Warm", "Combined_Other Light"]
        XCTAssertEqual(Set(full.passes.keys.filter { $0.hasPrefix(LightGroupPasses.prefix) }), Set(names), name)
        let parts = try names.map { try XCTUnwrap(full.passes[$0]) }
        var worst: Float = 0
        for i in full.beauty.indices {
            let sum = parts.reduce(SIMD4<Float>.zero) { $0 + $1[i] }, whole = full.beauty[i]
            for c in 0..<3 { worst = max(worst, abs(sum[c] - whole[c]) / max(1, abs(whole[c]))) }
        }
        XCTAssertLessThan(worst, 1e-3, "The groups add up to the picture: \(name)")

        let without = try render(packet(groups: false), onChip: onChip, calibrated: calibrated, samples: samples)
        XCTAssertNil(without.passes.keys.first { $0.hasPrefix(LightGroupPasses.prefix) }, name)
        let change = zip(full.beauty, without.beauty).map { simd_reduce_max(simd_abs($0 - $1)) }.max() ?? 1
        XCTAssertLessThan(change, 1e-3, "Recording groups does not change the picture: \(name)")

        // What the lamps of one group add to a picture without lamps.
        let dark = mean(try render(packet(only: "Nobody"), onChip: onChip, calibrated: calibrated, samples: samples).beauty)
        for (group, part) in zip(["Cool", "Warm"], parts) {
            let alone = mean(try render(packet(only: group), onChip: onChip, calibrated: calibrated, samples: samples).beauty) - dark, found = mean(part)
            for c in 0..<3 { XCTAssertEqual(found[c], alone[c], accuracy: 0.04 * alone[c] + 0.002, "\(group), \(name)") }
        }
    }

    func testGroupsOnTheChip() throws { try check(onChip: true, calibrated: false, samples: 256) }
    func testGroupsOnTheChipInPhysicalUnits() throws { try check(onChip: true, calibrated: true, samples: 256) }
    func testGroupsOnTheProcessor() throws { try check(onChip: false, calibrated: false, samples: 96) }
    func testGroupsOnTheProcessorInPhysicalUnits() throws { try check(onChip: false, calibrated: true, samples: 96) }

    /// An untouched mix is the rendered picture. A changed one is what brighter lamps would have given.
    func testMixingAfterRendering() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let tracer = try MetalPathTracer(device: device), settings = PathTracerSettings(samplesPerPixel: 128, maxBounces: 4, enableDenoiser: true)
        let scene = try packet(), side = 300 // More than one tile
        let picture = try LightMixPicture.trace(scene, width: side, height: side, settings: settings, with: tracer)
        XCTAssertEqual(picture.names, ["Cool", "Warm", "Other Light"])
        XCTAssertEqual(try picture.mixed([:]), picture.beauty)

        let shown = try tracer.finished(picture, mixes: [:], look: scene, denoise: true)
        let rendered = try tracer.renderFrame(packet: scene, width: side, height: side, settings: settings).rgba8SRGBBytes
        let far = zip(shown, rendered).filter { abs(Int($0) - Int($1)) > 6 }.count
        XCTAssertLessThan(Double(far) / Double(shown.count), 0.02, "An untouched mix looks like the rendered picture")

        // The filter must not add or take light, also when the groups change.
        for mixes in [[:], ["Warm": LightMix(stops: 1), "Cool": LightMix(isOn: false)]] as [[String: LightMix]] {
            let halves = try picture.mixedHalves(mixes)
            XCTAssertEqual(halves.count, 2)
            let raw = mean(try picture.mixed(mixes))
            let clean = mean(try FilmDenoiser(device: device).denoise(halves[0], halves[1], width: side, height: side))
            for c in 0..<3 { XCTAssertEqual(clean[c], raw[c], accuracy: max(1e-3, raw[c] * 0.02)) }
        }
        var plain = settings
        plain.enableDenoiser = false
        let unfiltered = try LightMixPicture.trace(scene, width: 64, height: 64, settings: plain, with: tracer)
        XCTAssertEqual(try unfiltered.mixedHalves([:]).count, 1)

        let off = try picture.mixed(["Warm": LightMix(isOn: false), "Cool": LightMix(isOn: false)])
        let dark = mean(off), cool = mean(picture.beauty) - mean(try picture.mixed(["Cool": LightMix(isOn: false)]))
        let doubled = mean(try picture.mixed(["Warm": LightMix(isOn: false), "Cool": LightMix(stops: 1, tint: [1, 0.5, 0])]))
        let expected = dark + cool * SIMD3(2, 1, 0)
        for c in 0..<3 { XCTAssertEqual(doubled[c], expected[c], accuracy: 1e-3) }

        XCTAssertThrowsError(try picture.mixed(["Nobody": LightMix()]))
        XCTAssertThrowsError(try picture.mixed(["Warm": LightMix(stops: 40)]))
        let film = try picture.film(["Warm": LightMix(stops: 1)])
        XCTAssertTrue(film.channels.keys.contains("ViewLayer.Combined_Warm.R"))
        XCTAssertThrowsError(try LightMixPicture.trace(packet(groups: false), width: 32, height: 32, settings: settings, with: tracer))
    }
}
