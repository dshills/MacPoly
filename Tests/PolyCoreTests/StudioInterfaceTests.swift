import SwiftUI
import XCTest
import PolyCore

/// The parts of the interface that can be checked without opening a window.
final class StudioInterfaceTests: XCTestCase {
    private func guide(_ change: (inout StudioGuide.Situation) -> Void) -> [String] {
        var now = StudioGuide.Situation()
        change(&now)
        return StudioGuide(now).steps.map(\.text)
    }

    func testForcesAndBreakingPointsSayWhatToDo() {
        XCTAssertEqual(guide { $0.subject = .force(turns: true) }.first, "Drag the arrows to move the force")
        XCTAssertEqual(guide { $0.subject = .force(turns: true); $0.tool = "Rotate" }.first, "Drag the rings to aim the force")
        XCTAssertEqual(guide { $0.subject = .force(turns: false); $0.tool = "Rotate" }.first, "Choose Move on the left to place the force")
        XCTAssertEqual(guide { $0.subject = .mesh; $0.breaking = "Vase" }, ["Click Vase where it should break the most", "Cancel"])
    }

    func testEverySituationHasSomethingToDoNext() {
        for workspace in WorkspaceKind.allCases {
            for mode in InteractionMode.allCases {
                for empty in [true, false] {
                    let steps = guide { $0.workspace = workspace; $0.mode = mode; $0.sceneIsEmpty = empty }
                    XCTAssertFalse(steps.isEmpty, "\(workspace) \(mode)")
                    XCTAssertFalse(steps.contains(""), "\(workspace) \(mode)")
                }
            }
        }
    }

    /// Somebody who never worked with bones is told the next step in every state.
    func testGuideLeadsAnObjectOntoABone() {
        XCTAssertTrue(guide { $0.subject = .mesh; $0.canAttach = true }.contains("Attach to Bone"))
        XCTAssertTrue(guide { $0.workspace = .animate; $0.subject = .mesh; $0.canAttach = true }.contains("Attach to Bone"))
        XCTAssertFalse(guide { $0.subject = .mesh }.contains("Attach to Bone"), "Without a character there is nothing to attach to.")
        XCTAssertEqual(guide { $0.subject = .mesh; $0.boneFor = "“Sword”" }, ["Click the bone that should hold “Sword”", "Cancel"])
        XCTAssertEqual(guide { $0.subject = .mesh; $0.followerNames = "“Piston”" }, ["Click what “Piston” should follow", "Cancel"])
        XCTAssertEqual(guide { $0.workspace = .animate; $0.subject = .mesh; $0.isHeld = true; $0.frame = 24 }.last, "Let Go at Frame 24")
        XCTAssertEqual(guide { $0.workspace = .animate; $0.subject = .mesh; $0.isHeld = false; $0.frame = 6 }.last, "Pick Up at Frame 6")
    }

    func testGuideFollowsTheArtist() {
        XCTAssertTrue(guide { $0.sceneIsEmpty = true }[0].contains("Choose Add"))
        XCTAssertTrue(guide { $0.subject = .mesh; $0.tool = "Rotate" }[0].contains("rings"))
        XCTAssertTrue(guide { $0.mode = .edit; $0.domain = .edge }[0].contains("an edge"))
        XCTAssertTrue(guide { $0.subject = .picture; $0.sceneIsEmpty = true }[0].contains("real size"))
        XCTAssertTrue(guide { $0.subject = .lockedPicture }[0].contains("Unlock"))
        XCTAssertTrue(guide { $0.subject = .joint; $0.tool = "Move" }[0].contains("move the joint"))
        XCTAssertTrue(guide { $0.subject = .joint; $0.tool = "Scale" }.contains("Remove Joint"))
        XCTAssertTrue(guide { $0.subject = .spring; $0.tool = "Move" }[0].contains("other end"))
        XCTAssertTrue(guide { $0.subject = .spring; $0.tool = "Rotate" }[0].contains("Choose Move"))
        XCTAssertTrue(guide { $0.mode = .edit; $0.domain = .face; $0.componentCount = 1 }.contains("Extrude"))
        XCTAssertTrue(guide { $0.workspace = .uvMaterials; $0.isPainting = true; $0.subject = .mesh }[0].contains("paint"))
        XCTAssertTrue(guide { $0.workspace = .uvMaterials; $0.isUnwrapping = true; $0.subject = .mesh }[0].contains("flat"))
    }

    /// A running tool is the most urgent thing, whatever else is going on.
    func testRunningToolComesFirst() {
        let steps = guide { $0.workspace = .animate; $0.isPainting = true; $0.toolPreview = "Bevel" }
        XCTAssertTrue(steps[0].contains("Bevel"))
        XCTAssertEqual(steps.suffix(2), ["Apply", "Cancel"])
    }

    func testKnifeSaysWhatEachKeyDoes() {
        XCTAssertEqual(guide { $0.mode = .edit; $0.knifePoints = 0 }.suffix(1), ["Cancel"])
        let one = guide { $0.mode = .edit; $0.knifePoints = 1 }
        XCTAssertTrue(one.contains("Remove Last") && !one.contains("Apply"))
        let three = guide { $0.mode = .edit; $0.knifePoints = 3 }
        XCTAssertTrue(three[0].contains("close the loop"))
        XCTAssertEqual(three.suffix(3), ["Apply", "Remove Last", "Cancel"])
        // The pointer sets a running preview, so that still comes first.
        XCTAssertTrue(guide { $0.knifePoints = 3; $0.toolPreview = "Bevel" }[0].contains("Bevel"))
    }

    func testSculptOutlineSaysWhatItDoes() {
        let steps = guide { $0.mode = .sculpt; $0.sculptOutline = "cut it away" }
        XCTAssertTrue(steps[0].contains("cut it away"))
        XCTAssertEqual(steps.last, "Done")
        XCTAssertTrue(guide { $0.mode = .sculpt }[0].contains("Drag on the surface"))
    }

    func testDrawLocksKeepsItsStepsWhileItIsOn() {
        let steps = guide { $0.subject = .mesh; $0.tool = "Move"; $0.drawsLocks = true }
        XCTAssertTrue(steps[0].contains("Undo takes the last one back"))
        XCTAssertEqual(steps.last, "Done")
    }

    func testShapeLocksOffersToRemoveOnlyAChosenLock() {
        XCTAssertEqual(guide { $0.subject = .mesh; $0.shapesLocks = false }, ["Drag a point to bend its lock", "Done"])
        XCTAssertEqual(guide { $0.subject = .mesh; $0.shapesLocks = true }, ["Drag a point to bend its lock", "Remove Lock", "Done"])
    }

    func testAToolWithoutANumberDoesNotAskForOne() {
        let intersect = guide { $0.toolPreview = "Intersect"; $0.toolTakesValue = false; $0.toolHasChoices = true }
        XCTAssertEqual(intersect, ["Choose what Intersect does in the panel", "Apply", "Cancel"])
        let collapse = guide { $0.toolPreview = "Collapse"; $0.toolTakesValue = false }
        XCTAssertEqual(collapse.first, "This is what Collapse does")
    }

    func testCountsReadAsSentences() {
        XCTAssertEqual(StudioGuide.count(1, "edge"), "1 edge")
        XCTAssertEqual(StudioGuide.count(6, "edge"), "6 edges")
        XCTAssertTrue(StudioGuide.countText(objects: 1, faces: 1).hasSuffix("1 face"))
        XCTAssertTrue(StudioGuide.countText(objects: 2, faces: 0).hasPrefix("2 objects"))
        XCTAssertFalse(StudioGuide.countText(objects: 2, faces: 131, edited: 131).contains("modifiers"))
        XCTAssertTrue(StudioGuide.countText(objects: 2, faces: 400, edited: 131).hasSuffix("400 faces (131 before modifiers)"))
    }

    /// Chosen buttons are filled with the accent color, so its label has to be readable in every appearance.
    func testChosenControlsAreReadableInEveryAppearance() {
        for appearance in StudioAppearance.allCases {
            for scheme in [ColorScheme.light, .dark] {
                let colors = appearance.palette(scheme: scheme)
                XCTAssertGreaterThanOrEqual(colors.accentContrast, 4.5, "\(appearance) \(scheme)")
                XCTAssertGreaterThanOrEqual(colors.accentAgainstPanel, 3, "\(appearance) \(scheme)")
            }
        }
    }
}
