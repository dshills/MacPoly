@testable import PolyCore
import simd
import XCTest

final class SunSkyTests: XCTestCase {
    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    func testSunStandsWhereAstronomersPutIt() {
        // The worked example of NREL's solar position report. It includes 0.016 degrees of bending by the air.
        let boulder = SunMoment(latitude: 39.742476, longitude: -105.1786, utcOffsetHours: -7, year: 2003, month: 10, day: 17, hour: 12 + 30.5 / 60).sunAngles
        XCTAssertEqual(boulder.elevation, 90 - 50.11162 - 0.016, accuracy: 0.02)
        XCTAssertEqual(boulder.azimuth, 194.34024, accuracy: 0.02)
        // Midsummer noon on the Tropic of Cancer is overhead. Sydney has its noon sun in the north.
        XCTAssertGreaterThan(SunMoment(latitude: 23.44, longitude: 0, utcOffsetHours: 0, year: 2026, month: 6, day: 21, hour: 12.03).sunAngles.elevation, 89.5)
        let sydney = SunMoment(latitude: -33.87, longitude: 151.21, utcOffsetHours: 10, year: 2026, month: 6, day: 21, hour: 12).sunAngles
        XCTAssertLessThan(min(sydney.azimuth, 360 - sydney.azimuth), 5)
        XCTAssertEqual(sydney.elevation, 90 - 33.87 - 23.44, accuracy: 0.1)
    }

    func testDirections() {
        func direction(_ elevation: Double, _ azimuth: Double, _ north: Double = 0) -> SIMD3<Double> {
            SunSky(placement: .angles(elevation: elevation, azimuth: azimuth), northDegrees: north).directionToSun
        }
        let cases: [(SIMD3<Double>, SIMD3<Double>)] = [(direction(90, 0), [0, 1, 0]), (direction(0, 0), [0, 0, -1]),
                                                       (direction(0, 90), [1, 0, 0]), (direction(0, 0, 90), [1, 0, 0])]
        for (made, wanted) in cases {
            XCTAssertLessThan(simd_distance(made, wanted), 1e-12)
        }
    }

    func testSkyIsBrightestAtTheSunWarmAtSunsetAndNeverBroken() {
        for haze in [0.0, 0.5, 1] {
            for elevation in stride(from: -90.0, through: 90, by: 7.5) {
                let light = ScatteredSky(SunSky(placement: .angles(elevation: elevation, azimuth: 30), haze: haze))
                for i in 0..<400 {
                    let y = 1 - 2 * (Double(i) + 0.5) / 400, r = (1 - y * y).squareRoot(), a = Double(i) * 2.399963
                    let color = light.colorWithSun([r * cos(a), y, r * sin(a)])
                    XCTAssertTrue(color.isFinite && color.min() >= 0 && color.max() < 60, "\(haze) \(elevation) \(color)")
                }
                XCTAssertEqual(light.sunlight == .zero, elevation < -0.85)
            }
        }
        let sunset = ScatteredSky(SunSky(placement: .angles(elevation: 2, azimuth: 0)))
        XCTAssertGreaterThan(sunset.sunlight.x, sunset.sunlight.z * 4)
        let toward = sunset.color(simd_normalize([0, 0.05, -1])), away = sunset.color(simd_normalize([0, 0.05, 1]))
        XCTAssertGreaterThan(toward.x, away.x)
        // No seam at the horizon.
        XCTAssertLessThan(simd_distance(sunset.color(simd_normalize([0.3, 1e-6, -1])), sunset.color(simd_normalize([0.3, -1e-6, -1]))), 0.01)
    }

    func testSkyBringsASunAndLetsItGo() throws {
        let empty = DocumentSnapshot.makeEmpty()
        let lit = try run(empty, empty.commandToUse(SunSky()))
        let sun = try XCTUnwrap(lit.environment.sunSky?.sunLightID)
        XCTAssertEqual(lit.objects[sun]?.kind.lightData?.kind, .directional)
        XCTAssertTrue(lit.environment.hdriVisibleInBackground)
        let moved = try run(lit, lit.commandToUse(SunSky(placement: .angles(elevation: 3, azimuth: 0), sunLightID: sun)))
        XCTAssertEqual(moved.objects.count, lit.objects.count)
        XCTAssertNotEqual(moved.semanticHash(), lit.semanticHash())
        XCTAssertNil(try run(moved, .deleteObjects(objectIDs: [sun], keepChildren: false)).environment.sunSky?.sunLightID)

        // A preset puts the sky away. Other settings keep it.
        var next = moved.environment
        next.exposureStops = 1
        XCTAssertNotNil(try run(moved, .updateEnvironment(next)).environment.sunSky)
        next.preset = .courtyard
        XCTAssertNil(try run(moved, .updateEnvironment(next)).environment.sunSky)
        next = moved.environment
        next.sunSky?.haze = 2
        XCTAssertThrowsError(try run(moved, .updateEnvironment(next)))
    }

    /// The app and the look tool both use this.
    func testEveryLookPutsTheCalculatedSkyAway() {
        for look in StudioLook.allCases {
            var before = EnvironmentSettings()
            before.preset = before.with(look).preset
            before.sunSky = SunSky()
            let after = before.with(look)
            XCTAssertNil(after.sunSky, look.rawValue)
            XCTAssertEqual(after.forRendering, after, look.rawValue)
        }
    }

    func testALightMoodPutsTheCalculatedSkyAway() throws {
        var scene = DocumentSnapshot.makeDefault()
        for mood in CinemaLightingMood.allCases {
            scene.environment.sunSky = SunSky()
            for command in CinemaAutoLightRig.buildRigCommands(for: scene, mood: mood).commands {
                guard case .updateEnvironment(let next) = command else { continue }
                XCTAssertNil(next.sunSky, mood.rawValue)
                scene.environment.preset = next.preset
            }
        }
    }

    /// Editing code keeps many copies of objects on background threads with small stacks.
    func testLightSettingsDoNotMakeEveryObjectLarger() {
        XCTAssertLessThanOrEqual(MemoryLayout<LightData>.size, MemoryLayout<MeshObjectData>.size)
        var light = LightData(kind: .point), copy = light
        copy.shaping.sourceRadius = 0.2
        XCTAssertEqual(light.shaping, .standard)
        light.shaping.sourceRadius = 0.2
        XCTAssertEqual(light, copy)
        copy.shaping = .standard
        XCTAssertEqual(copy, LightData(kind: .point))
    }
}
