import XCTest
@testable import PolyCore

final class TransformFieldsTests: XCTestCase {
    private func scene(_ transform: Transform) throws -> (DocumentSnapshot, ObjectID) {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.objectOrder.first)
        doc.objects[id]?.transform = transform
        return (doc, id)
    }

    func testTypingAfterADragKeepsTheDrag() throws {
        // The fields were filled at the first step of a drag along X that ended at 1.29.
        let (early, id) = try scene(Transform(translation: [0.0149, 0, 0]))
        var late = early
        let end = Transform(translation: [1.2904321, 0, 0.5], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 30), scale: [2, 1, 1])
        late.objects[id]?.transform = end
        for world in [false, true] {
            var fields = try TransformFields(snapshot: early, object: early.objects[id]!, world: world)
            XCTAssertNil(try fields.onto(late)?.editedTransform(), "Untouched fields change nothing.")
            fields.position.y = "1"
            let typed = try XCTUnwrap(try fields.onto(late)?.editedTransform())
            XCTAssertEqual(typed.translation, [1.2904321, 1, 0.5])
            XCTAssertEqual(typed.rotation, end.rotation)
            XCTAssertEqual(typed.scale, end.scale)
        }
    }

    func testAnEditThatMatchesTheNewPlaceOrAnotherUnitChangesNothing() throws {
        let (early, id) = try scene(.identity)
        var late = early
        late.objects[id]?.transform.translation = [3, 0, 0]
        var fields = try TransformFields(snapshot: early, object: early.objects[id]!, world: false)
        fields.position.x = try TransformFields(snapshot: late, object: late.objects[id]!, world: false).position.x
        XCTAssertNil(try fields.onto(late)?.editedTransform())
        late.objects[id] = nil
        XCTAssertNil(try fields.onto(late), "The object is gone.")
    }

    func testTracesOfZeroShowAsZeroAndStayUntouched() throws {
        let (doc, id) = try scene(Transform(translation: [4.2629743758966364e-17, -1e-16, 0.00002]))
        var fields = try TransformFields(snapshot: doc, object: doc.objects[id]!, world: true)
        XCTAssertEqual([fields.position.x, fields.position.y], ["0", "0"])
        XCTAssertNotEqual(fields.position.z, "0", "A small value that someone chose stays readable.")
        fields.position.y = "1"
        XCTAssertEqual(try fields.onto(doc)?.editedTransform()?.translation, [4.2629743758966364e-17, 1, 0.00002])
    }
}
