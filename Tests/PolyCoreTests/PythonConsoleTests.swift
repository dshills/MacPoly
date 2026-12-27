import XCTest
import Foundation
@testable import PolyCore
import PolyAutomation

final class PythonConsoleTests: XCTestCase {
    let panel = """
        import bpy
        # Blank lines and parenthesized continuation are allowed.
        step = 1 + 3 * 0.5
        for i in range(3):
            bpy.ops.mesh.primitive_cube_add(
                location=(i * step, -1, 2),
            )
            block = bpy.context.object
            block.scale = (1, .5, 1e-1)
            block.name = 'Panel ' + str(i)
            block.location.y += i

        first = bpy.data.objects['Panel 0']
        first.scale[1] *= 2
        print(first.name, len(bpy.data.objects))
        print(bpy.context.active_object.name, len(bpy.context.selected_objects))
        """

    func testReviewMultilineAndCommitAsOneUndo() throws {
        let source = DocumentSnapshot.makeEmpty()
        let history = TransactionHistory(initialSnapshot: source)
        let review = try PythonConsole.prepare(panel, snapshot: source)
        XCTAssertEqual(review.output, "Panel 0 3\nPanel 2 1\n")
        XCTAssertEqual(review.edits.count, 16)
        XCTAssertEqual(history.undoCount, 0)
        XCTAssertTrue(history.currentSnapshot.objects.isEmpty)
        try review.validate(source: panel, snapshot: history.currentSnapshot, selection: .init())
        XCTAssertTrue(history.commit(command: try XCTUnwrap(review.automation.command)).isCommitted)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.undoLabel, "Console")
        let result = history.currentSnapshot
        let ids = result.objectOrder
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(result.objects[ids[0]]?.transform.scale, SIMD3(1, 0.1, 1))
        XCTAssertEqual(result.objects[ids[2]]?.transform.translation, SIMD3(5, 2, -1))
        XCTAssertEqual(history.effectiveSelection.activeObjectID, ids[2])
        let next = try PythonConsole.prepare("first.name\nprint(step)\nblock.location.y",
            snapshot: result, selection: history.effectiveSelection, bindings: review.nextBindings)
        XCTAssertNil(next.automation.command)
        XCTAssertEqual(next.output, "Panel 0\n2.5\n1\n")
        _ = try history.undo().get()
        XCTAssertTrue(history.currentSnapshot.objects.isEmpty)
        XCTAssertThrowsError(try PythonConsole.prepare("block", snapshot: history.currentSnapshot,
                                                        bindings: review.nextBindings))
        _ = try history.redo().get()
        XCTAssertEqual(result.semanticHash(), history.currentSnapshot.semanticHash())
    }

    func testSelectionAndRevisionGuards() throws {
        let history = TransactionHistory(initialSnapshot: .makeEmpty())
        let first = try PythonConsole.prepare(panel, snapshot: history.currentSnapshot)
        XCTAssertTrue(history.commit(command: try XCTUnwrap(first.automation.command)).isCommitted)
        let scene = history.currentSnapshot
        let selection = SelectionState(selectedObjectIDs: scene.objectOrder, activeObjectID: scene.objectOrder.last)
        let script = "for obj in bpy.context.selected_objects:\n    obj.location.z += 2"
        let review = try PythonConsole.prepare(script, snapshot: scene, selection: selection)
        XCTAssertEqual(review.edits.count, 3)
        XCTAssertThrowsError(try review.validate(source: script + " ", snapshot: scene, selection: selection))
        XCTAssertThrowsError(try review.validate(source: script, snapshot: scene, selection: history.effectiveSelection))
        XCTAssertThrowsError(try review.validate(source: script, snapshot: .makeEmpty(), selection: selection))
        XCTAssertThrowsError(try PythonConsole.prepare("block", snapshot: .makeEmpty(), bindings: first.nextBindings))
        XCTAssertTrue(history.commit(command: try XCTUnwrap(review.automation.command)).isCommitted)
        XCTAssertTrue(history.currentSnapshot.objects.values.allSatisfy { $0.transform.translation.y == 4 })
        XCTAssertThrowsError(try review.validate(source: script, snapshot: history.currentSnapshot, selection: selection))
        XCTAssertFalse(history.commit(command: try XCTUnwrap(review.automation.command)).isCommitted)
    }

    func testRestrictedInputAndInvalidEditsFailAtomically() throws {
        let scene = DocumentSnapshot.makeEmpty()
        let source = "bpy.ops.mesh.primitive_plane_add()\n"
        let invalid = [
            "import os", "from bpy import data", "open('a')", "exec('x=1')", "__import__('socket')",
            "bpy.ops.wm.open_mainfile(filepath='a')", "bpy.data.objects.remove(bpy.context.object)",
            "bpy.ops.mesh.primitive_cube_add(scale=(1,1,1))",
            "bpy.context.object.__class__", "bpy.context.object.name = 'Hello'; print(1)",
            "print(1 / 0)", "while True:", "bpy.context.object.scale = (1,0,1)",
            "bpy.ops.mesh.primitive_cube_add(location=(0,0,0), location=(2,0,0))",
            "bpy.context.object.location.x = 1e1000", "bpy.context.object.location = (0,0)",
            "bpy.data.objects[99]", "print(1, 2", "print('oops)", "range(-1)",
            "for i in range(65):\n    print(i)", "for i in range(1):\n    for j in range(2):\n        print(j)",
            "bpy.data.objects['not here']", "print(" + String(repeating: "-", count: 64) + "1)"
        ]
        for script in invalid {
            XCTAssertThrowsError(try PythonConsole.prepare(source + script, snapshot: scene), script) { error in
                XCTAssertGreaterThanOrEqual((error as? PythonConsoleError)?.line ?? 0, 2)
            }
        }
        XCTAssertThrowsError(try PythonConsole.prepare(String(repeating: "x", count: 32769), snapshot: scene))
        XCTAssertThrowsError(try PythonConsole.prepare(source, snapshot: scene, selection: .init(mode: .edit)))
        XCTAssertTrue(scene.objects.isEmpty)
    }

    @MainActor
    func testReviewDetachedLikeTheEditor() async throws {
        let code = panel
        let review = try await Task.detached {
            try PythonConsole.prepare(code, snapshot: .makeEmpty())
        }.value
        XCTAssertEqual(review.edits.count, 16)
    }

    func testLimitsCancellationAndHistory() throws {
        let scene = DocumentSnapshot.makeEmpty()
        var calls = 0
        XCTAssertThrowsError(try PythonConsole.prepare(panel, snapshot: scene, cancelled: {
            calls += 1
            return calls > 16
        })) { XCTAssertTrue($0 is CancellationError) }
        let flooding = "for i in range(64):\n    print('" + String(repeating: "a", count: 256) + "')"
        XCTAssertThrowsError(try PythonConsole.prepare(flooding, snapshot: scene))
        var history = ConsoleHistory()
        for i in 0...40 { history.record("print(\(i))") }
        history.record("print(40)")
        XCTAssertEqual(history.entries.count, 32)
        XCTAssertEqual(history.previous(from: "unfinished"), "print(40)")
        XCTAssertEqual(history.previous(from: ""), "print(39)")
        XCTAssertEqual(history.next(from: ""), "print(40)")
        XCTAssertEqual(history.next(from: ""), "unfinished")
        XCTAssertFalse(history.canRecallNext)
    }
}
