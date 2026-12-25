import PolyCore
import XCTest

final class FaceSliderLayoutTests: XCTestCase {
    private typealias Box = FaceSliderLayout.Box

    private func box(_ x: Double, _ y: Double, _ wide: Double, _ high: Double) -> Box { Box(center: [x + wide / 2, y + high / 2], size: [wide, high]) }

    /// The canvas of a window of 1024 x 700 with the timeline open, as measured in its picture.
    private var small: (canvas: SIMD2<Double>, panels: [Box]) {
        ([498, 332], [box(320, 10, 82, 32), box(410, 10, 78, 164), box(10, 74, 42, 184), box(116, 286, 266, 36)])
    }
    private var large: (canvas: SIMD2<Double>, panels: [Box]) {
        ([1130, 560], [box(860, 10, 124, 34), box(992, 10, 128, 246), box(10, 60, 92, 330), box(330, 512, 470, 38)])
    }

    private func check(_ sliders: [Box], _ window: (canvas: SIMD2<Double>, panels: [Box]), _ name: String, line: UInt = #line) {
        let places = FaceSliderLayout(canvas: window.canvas, panels: window.panels).places(sliders)
        let placed = zip(sliders, places).map { Box(center: $1, size: $0.size) }
        for (i, a) in placed.enumerated() {
            XCTAssertFalse(window.panels.contains(where: a.meets), "\(name): slider \(i) is under a panel at \(a)", line: line)
            XCTAssertTrue(a.low.x >= 0 && a.low.y >= 0 && a.high.x <= window.canvas.x && a.high.y <= window.canvas.y, "\(name): slider \(i) is cut off at \(a)", line: line)
            for b in placed[(i + 1)...] { XCTAssertFalse(a.meets(b), "\(name): \(a) touches \(b)", line: line) }
        }
    }

    func testSlidersStayClearOfPanelsAndOfEachOther() {
        // Three sliders of a head, and the four of a hero: brows, blink, smile and open mouth.
        let head = [SIMD2(82.0, 70.0), [76, 70], [76, 70]], hero = [SIMD2(57.0, 102.0), [82, 70], [82, 70], [88, 102]]
        for (name, window) in [("small", small), ("large", large)] {
            for sizes in [head, hero] {
                for x in stride(from: window.canvas.x * 0.05, through: window.canvas.x + 40, by: 23) {
                    for top in stride(from: -40.0, through: window.canvas.y, by: 37) {
                        for step in [2.0, 25, 90] {
                            // In a column, and arranged by hand to both sides of the face.
                            for aside in [0.0, 35, 110] {
                                let sliders = sizes.enumerated().map { Box(center: [x + ($0 % 2 == 0 ? 0 : aside), top + step * Double($0)], size: $1) }
                                check(sliders, window, "\(name) \(sizes.count) at \(x), \(top), \(step), \(aside)")
                            }
                        }
                    }
                }
            }
        }
    }

    func testSlidersWithRoomStayWhereTheyAre() {
        let sliders = [100.0, 200, 300].map { Box(center: [600, $0], size: [82, 70]) }
        XCTAssertEqual(FaceSliderLayout(canvas: large.canvas, panels: large.panels).places(sliders), sliders.map(\.center))
    }

    func testCloseSlidersMakeRoomEvenly() {
        let sliders = [240.0, 250].map { Box(center: [600, $0], size: [82, 70]) }, places = FaceSliderLayout(canvas: large.canvas, panels: large.panels).places(sliders)
        XCTAssertEqual(places[0].y, 207, accuracy: 1e-9)
        XCTAssertEqual(places[1].y, 283, accuracy: 1e-9)
    }

    /// By hand they go where the pointer is, also over each other.
    func testArrangingKeepsEachUnderThePointer() {
        let sliders = [240.0, 250].map { Box(center: [600, $0], size: [82, 70]) }
        XCTAssertEqual(FaceSliderLayout(canvas: large.canvas, panels: large.panels).places(sliders, arranging: true), sliders.map(\.center))
    }
}
