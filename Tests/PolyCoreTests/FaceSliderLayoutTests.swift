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

    // MARK: Beside a whole figure

    /// A hero with stretched arms that is `height` points high, with the middle of the crown at `crown`.
    private func hero(_ height: Double, crown: SIMD2<Double>) -> (figure: FaceSliderLayout.Figure, sliders: [Box]) {
        let u = height * 0.144
        func part(_ x: Double, _ y: Double, _ wide: Double, _ high: Double) -> Box { box(crown.x + x * u, crown.y + y * u, wide * u, high * u) }
        let face = part(-0.41, 0, 0.82, 1)
        let parts = [face, part(-0.45, 1.05, 0.9, 1.8), part(-2.4, 1.15, 1.9, 0.3), part(0.5, 1.15, 1.9, 0.3), part(-0.5, 2.8, 0.45, 4.1), part(0.05, 2.8, 0.45, 4.1)]
        let sizes = [SIMD2(57.0, 102.0), [82, 70], [82, 70], [88, 70]]
        return (.init(face: face, parts: parts), sizes.enumerated().map { Box(center: crown + [u * 0.85, u * (0.12 + 0.28 * Double($0))], size: $1) })
    }

    private func hidden(_ sliders: [Box], _ parts: [Box]) -> Double {
        sliders.reduce(0) { sum, a in parts.reduce(sum) { $0 + max(0, min(a.high.x, $1.high.x) - max(a.low.x, $1.low.x)) * max(0, min(a.high.y, $1.high.y) - max(a.low.y, $1.low.y)) } }
    }

    /// The canvas of the smallest and of a large window in Model, as measured in their pictures.
    private var whole: [(name: String, window: (canvas: SIMD2<Double>, panels: [Box]), height: Double, crown: SIMD2<Double>)] {
        [("small", ([498, 612], [box(10, 10, 146, 30), box(320, 10, 82, 32), box(410, 10, 78, 164), box(10, 213, 42, 184), box(116, 566, 266, 36)]), 310, [249, 156]),
         ("large", ([1202, 992], [box(10, 10, 230, 31), box(540, 10, 515, 31), box(1064, 10, 128, 240), box(10, 396, 62, 245), box(284, 946, 634, 36)]), 632, [601, 190])]
    }

    func testSlidersLeaveASmallHeroInSight() {
        for (name, window, height, crown) in whole {
            let (figure, sliders) = hero(height, crown: crown), layout = FaceSliderLayout(canvas: window.canvas, panels: window.panels)
            let placed = zip(sliders, layout.places(sliders, beside: figure)).map { Box(center: $1, size: $0.size) }
            XCTAssertEqual(hidden(placed, [figure.face]), 0, "\(name): the face is covered by \(placed)")
            XCTAssertLessThan(hidden(placed, figure.parts), 300, "\(name): the figure is covered by \(placed)")
        }
    }

    func testSlidersBesideAFigureStayClearOfPanelsAndOfEachOther() {
        for (name, window, height, _) in whole {
            for size in [0.3, 0.7, 1, 1.6, 3] {
                for x in stride(from: 0.1, through: 0.9, by: 0.16) {
                    for y in stride(from: 0.0, through: 0.9, by: 0.15) {
                        let (figure, sliders) = hero(height * size, crown: window.canvas * [x, y]), layout = FaceSliderLayout(canvas: window.canvas, panels: window.panels)
                        let placed = zip(sliders, layout.places(sliders, beside: figure)).map { Box(center: $1, size: $0.size) }, note = "\(name) \(size) at \(x), \(y)"
                        for (i, a) in placed.enumerated() {
                            XCTAssertFalse(window.panels.contains(where: a.meets), "\(note): slider \(i) is under a panel")
                            XCTAssertTrue(a.low.x >= 0 && a.low.y >= 0 && a.high.x <= window.canvas.x && a.high.y <= window.canvas.y, "\(note): slider \(i) is cut off")
                            for b in placed[(i + 1)...] { XCTAssertFalse(a.meets(b), "\(note): sliders touch") }
                        }
                        let usual = zip(sliders, layout.places(sliders)).map { Box(center: $1, size: $0.size) }
                        XCTAssertLessThanOrEqual(hidden(placed, [figure.face]), max(hidden(usual, [figure.face]), hidden(sliders, [figure.face])) + 1, note)
                    }
                }
            }
        }
    }

    /// Close to the face the sliders have room and stay where they were put, also on the face itself.
    func testSlidersWithRoomIgnoreTheFigure() {
        let (figure, _) = hero(3000, crown: [500, 100]), sliders = [100.0, 200, 300].map { Box(center: [520, $0], size: [82, 70]) }
        XCTAssertEqual(FaceSliderLayout(canvas: large.canvas, panels: large.panels).places(sliders, beside: figure), sliders.map(\.center))
    }
}
