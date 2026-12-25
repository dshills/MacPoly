import PolyCore
import PolyEvaluation
import simd
import XCTest

final class LightHandleTests: XCTestCase {
    private func layout(_ light: LightData, turn: Quatd = Quatd(axis: [1, 0, 0], angleRadians: -0.9)) throws -> LightHandleLayout {
        var doc = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Lamp", collectionID: doc.rootCollectionID, transform: Transform(translation: [0.4, 1.5, -0.3], rotation: turn), kind: .light(light))
        doc = try DocumentReducer.apply(command: .addObject(object: object), to: doc, selection: SelectionState()).get().snapshot
        let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0)
        return try XCTUnwrap(LightHandleLayout(light: light, world: XCTUnwrap(packet.worldMatrices[object.id]), camera: packet.activeCamera, viewport: [900, 600]))
    }

    private let lights: [(LightHandleLayout.Part, LightData)] = [
        (.size, LightData(kind: .directional, shaping: .init(sunAngleDegrees: 4))), (.size, LightData(kind: .point, shaping: .init(sourceRadius: 0.25))),
        (.reach, LightData(kind: .point, range: 2)), (.cone, LightData(kind: .spot(innerConeDegrees: 18, outerConeDegrees: 36), range: 2)),
        (.fade, LightData(kind: .spot(innerConeDegrees: 18, outerConeDegrees: 36), range: 2)), (.reach, LightData(kind: .spot(innerConeDegrees: 18, outerConeDegrees: 36), range: 2)),
        (.width, LightData(kind: .area(width: 1.2, height: 0.8))), (.height, LightData(kind: .area(width: 1.2, height: 0.8)))
    ]

    func testHandlesStayUnderThePointer() throws {
        for (part, light) in lights {
            let before = try layout(light), place = try XCTUnwrap(before.position(part), "\(part)")
            let still = try XCTUnwrap(before.dragging(part, to: place), "\(part)")
            XCTAssertLessThan(simd_distance(try XCTUnwrap(layout(still).position(part)), place), 1, "\(part) moved by itself")
            for step in [SIMD2(14.0, -6), SIMD2(-9, 11)] {
                // Follows the pointer as far as its own line allows: it never ends up farther away than it started.
                let after = try XCTUnwrap(before.dragging(part, to: place + step)), now = try XCTUnwrap(layout(after).position(part))
                XCTAssertLessThan(simd_distance(now, place + step), simd_length(step) + 1, "\(part)")
            }
        }
    }

    func testPullingOutwardMakesItBigger() throws {
        for (part, light) in lights where part == .size {
            let before = try layout(light), place = try XCTUnwrap(before.position(part))
            let bigger = try XCTUnwrap(before.dragging(part, to: place + SIMD2(-20, 20))), hard = try XCTUnwrap(before.dragging(part, to: before.center))
            XCTAssertGreaterThan(bigger.shaping.sourceRadius + bigger.shaping.sunAngleDegrees, light.shaping.sourceRadius + light.shaping.sunAngleDegrees)
            XCTAssertEqual(hard.shaping, .standard)
        }
    }

    func testDraggedLightsAreAlwaysValid() throws {
        for (part, light) in lights {
            let before = try layout(light)
            for x in stride(from: -200.0, through: 1100, by: 100) {
                for y in stride(from: -200.0, through: 800, by: 100) {
                    guard let next = before.dragging(part, to: [x, y]) else { continue }
                    var doc = DocumentSnapshot.makeEmpty()
                    let object = SceneObject(name: "Lamp", collectionID: doc.rootCollectionID, kind: .light(light))
                    doc = try DocumentReducer.apply(command: .addObject(object: object), to: doc, selection: SelectionState()).get().snapshot
                    XCTAssertNoThrow(try DocumentReducer.apply(command: .updateLight(objectID: object.id, light: next), to: doc, selection: SelectionState()).get(), "\(part) \(x) \(y)")
                }
            }
        }
    }
}
