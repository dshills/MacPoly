import PolyCore
import XCTest

final class RealisticPresetTests: XCTestCase {
    /// A level of your own can hold the same settings as a built-in one. The one you chose stays chosen.
    func testTheChosenLevelStaysWhileItFits() {
        let draft = RealisticPreset.builtIn[0], good = RealisticPreset.builtIn[1]
        let settings = draft.applied(to: PathTracerSettings())
        let mini = RealisticPreset(name: "Mini", from: settings)
        let levels = RealisticPreset.builtIn + [mini]
        func shown(_ settings: PathTracerSettings, _ chosen: String) -> String? {
            RealisticPreset.shown(for: settings, in: levels, chosen: chosen)?.name
        }
        XCTAssertEqual(shown(settings, "Mini"), "Mini")
        XCTAssertEqual(shown(settings, "Draft"), "Draft")
        XCTAssertEqual(shown(settings, "Deleted"), "Draft")
        XCTAssertEqual(shown(good.applied(to: settings), "Mini"), "Good")
        var custom = settings
        custom.samplesPerPixel = 77
        XCTAssertNil(shown(custom, "Mini"))
    }
}
