import PolyCore
import simd
import XCTest

final class SkyLightTests: XCTestCase {
    private func lamp(_ scene: DocumentSnapshot) throws -> (light: LightData, toSun: SIMD3<Double>) {
        for object in scene.objects.values {
            if case .light(let light) = object.kind {
                let back = object.transform.matrix.columns.2
                return (light, simd_normalize(SIMD3(back.x, back.y, back.z)))
            }
        }
        throw CocoaError(.coderValueNotFound)
    }

    private func choosing(_ preset: EnvironmentPreset, in scene: DocumentSnapshot, _ change: (inout EnvironmentSettings) -> Void = { _ in }) throws -> DocumentSnapshot {
        var next = scene.environment
        next.choose(preset)
        change(&next)
        return try DocumentReducer.apply(command: scene.settingEnvironment(next), to: scene, selection: SelectionState()).get().snapshot
    }

    func testEverySkyCanBeSeenAndShinesFromTheSide() throws {
        let start = DocumentSnapshot.makeDefault()
        for preset in EnvironmentPreset.allCases {
            let scene = try choosing(preset, in: start), key = try lamp(scene)
            XCTAssertEqual(scene.environment.preset, preset)
            XCTAssertEqual(scene.environment.hdriVisibleInBackground, preset.light != nil, "\(preset)")
            guard let light = preset.light else { XCTAssertEqual(key.light, try lamp(start).light); continue }
            let toSun = light.direction(rotation: scene.environment.hdriRotationDegrees)
            XCTAssertLessThan(simd_distance(key.toSun, toSun), 1e-6, "\(preset): the light shines from where the sun is")
            XCTAssertEqual(key.light.color, light.color)
            XCTAssertEqual(atan2(toSun.z, toSun.x), atan2(0.30, -0.80), accuracy: 0.01, "\(preset)")
            XCTAssertGreaterThan(toSun.y, 0.25)
        }
    }

    func testStudioBringsTheKeyLightBack() throws {
        let start = DocumentSnapshot.makeDefault()
        let back = try choosing(.studio, in: choosing(.daylight, in: choosing(.sunset, in: start)))
        XCTAssertEqual(back.environment, start.environment)
        XCTAssertEqual(try lamp(back).light, try lamp(start).light)
        XCTAssertLessThan(simd_distance(try lamp(back).toSun, try lamp(start).toSun), 1e-9)
    }

    func testAChangedLightAndAChosenRotationStay() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { if case .light = $0.kind { true } else { false } }?.id)
        let own = LightData(kind: .directional, color: SIMD3(0, 1, 0), intensity: 9)
        scene.objects[id]?.kind = .light(own)
        XCTAssertEqual(try lamp(choosing(.sunset, in: scene)).light, own)

        let turned = try choosing(.sunset, in: .makeDefault()) { $0.hdriRotationDegrees = 45 }
        XCTAssertEqual(turned.environment.hdriRotationDegrees, 45)
        XCTAssertLessThan(simd_distance(try lamp(turned).toSun, try XCTUnwrap(EnvironmentPreset.sunset.light).direction(rotation: 45)), 1e-6)
        XCTAssertEqual(try choosing(.daylight, in: turned).environment.hdriRotationDegrees, 45)
    }
}
