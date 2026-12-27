@testable import PolyCore
import PolyAutomation
import XCTest

final class VolumeGuideTests: XCTestCase {
    private func steps(_ change: (inout StudioGuide.Situation) -> Void) -> [String] {
        var now = StudioGuide.Situation()
        change(&now)
        return StudioGuide(now).steps.map(\.text)
    }

    func testTheGuideOffersTheNextStep() {
        XCTAssertEqual(steps { $0.subject = .smoke; $0.volumeRun = "Bake" }, ["Drag the dots to resize the box, then bake it to see it move", "Bake", "Frame"])
        XCTAssertEqual(steps { $0.subject = .smoke; $0.volumeRun = "Update" }, ["The bake is out of date", "Update", "Frame"])
        XCTAssertEqual(steps { $0.subject = .smoke }, ["Press Play, or drag the dots to resize the box", "Play", "Frame"])
        XCTAssertEqual(steps { $0.subject = .smoke; $0.volumeRun = "Bake"; $0.hasVolumeOffer = true },
                       ["A finished bake is waiting. Keep it or throw it away in the Object tab", "Frame"])
        XCTAssertFalse(steps { $0.subject = .fog }.contains("Bake"))
    }

    func testCommandsAreInThePalette() {
        let registry = CommandRegistry.makeStandard(), keymap = Keymap.makeDefault(from: registry)
        for kind in SceneVolume.Kind.allCases {
            XCTAssertTrue(registry.paletteResults(query: "add \(kind.rawValue)", keymap: keymap).contains { $0.id == "volume.\(kind.rawValue)" })
        }
        for name in ["bake", "mesh", "fromMesh", "clear"] { XCTAssertNotNil(registry.descriptor(for: "volume.\(name)")) }
    }
}
