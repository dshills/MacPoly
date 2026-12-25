import Foundation
import simd

/// Finds room on the canvas for the sliders beside a face. Sliders keep their size when a face is far away or the window is small,
/// so they make room for each other and for the panels on the canvas. Points count from the top left corner.
public struct FaceSliderLayout {
    public struct Box: Sendable, Equatable {
        public var center: SIMD2<Double>
        /// With its name below.
        public var size: SIMD2<Double>
        public init(center: SIMD2<Double>, size: SIMD2<Double>) { self.center = center; self.size = size }

        public var low: SIMD2<Double> { center - size / 2 }
        public var high: SIMD2<Double> { center + size / 2 }
        public func meets(_ other: Box) -> Bool { low.x < other.high.x && other.low.x < high.x && low.y < other.high.y && other.low.y < high.y }
    }

    public static let gap = 6.0
    /// The bars above and below take room in height, and the tall panels at the sides take room in width.
    private let above: [Box], below: [Box], left: Double, leftPanels: [Box], right: [Box], canvas: SIMD2<Double>

    public init(canvas: SIMD2<Double>, panels: [Box]) {
        self.canvas = canvas
        let tall = panels.filter { $0.size.y > $0.size.x }, flat = panels.filter { $0.size.y <= $0.size.x }
        above = flat.filter { $0.center.y < canvas.y / 2 }
        below = flat.filter { $0.center.y >= canvas.y / 2 }
        right = tall.filter { $0.center.x >= canvas.x / 2 }
        leftPanels = tall.filter { $0.center.x < canvas.x / 2 }
        left = (leftPanels.map(\.high.x).max() ?? 0) + Self.gap
    }

    /// Where the sliders go. While they are arranged by hand they only step aside together, so that each stays under the pointer.
    public func places(_ sliders: [Box], arranging: Bool = false) -> [SIMD2<Double>] {
        guard !sliders.isEmpty, sliders.count <= 48 else { return sliders.map(\.center) }
        var shift = 0.0, placed = sliders
        // Making room upward and downward can bring a slider beside a panel, so look again after that.
        for _ in 0..<4 {
            let moved = sliders.map { Box(center: [$0.center.x - shift, $0.center.y], size: $0.size) }
            placed = arranging ? moved : spread(moved)
            let over = placed.reduce(0.0) { most, box in
                right.reduce(max(most, arranging ? 0 : box.high.x + Self.gap - canvas.x)) { most, panel in
                    let near = Box(center: panel.center, size: panel.size + 2 * Self.gap)
                    return near.meets(box) ? max(most, box.high.x - near.low.x) : most
                }
            }
            if over < 0.5 { break }
            shift += over
        }
        return placed.map(\.center)
    }

    /// What the sliders should leave in sight. `face` counts most, and `parts` are the boxes around all parts of the figure.
    public struct Figure: Sendable, Equatable {
        public var face: Box, parts: [Box]
        public init(face: Box, parts: [Box]) { self.face = face; self.parts = parts }

        public func moved(by way: SIMD2<Double>) -> Figure {
            func moved(_ box: Box) -> Box { Box(center: box.center + way, size: box.size) }
            return Figure(face: moved(face), parts: parts.map(moved))
        }
    }

    /// Beside a figure that is far away the sliders would lie on it. Then they stand together at the nearest place where they hide the least,
    /// in one column or in two.
    public func places(_ sliders: [Box], beside figure: Figure) -> [SIMD2<Double>] {
        let usual = places(sliders)
        guard !sliders.isEmpty, sliders.count <= 12 else { return usual }
        let crowded = sliders.indices.contains { i in sliders.indices.contains { $0 > i && sliders[i].meets(sliders[$0]) } }
        let now = zip(sliders, usual).map { Box(center: $1, size: $0.size) }
        guard crowded || hidden(now, [figure.face]) > hidden(sliders, [figure.face]) + 1 else { return usual }

        let order = sliders.indices.sorted { (sliders[$0].center.y, $0) < (sliders[$1].center.y, $1) }, wish = sliders.reduce(SIMD2.zero) { $0 + $1.center } / Double(sliders.count)
        let things = figure.parts + [figure.face], panels = above + below + right + leftPanels
        func cost(_ boxes: [Box], _ way: Double) -> Double { 2 * way + hidden(boxes, figure.parts) + 4 * hidden(boxes, [figure.face]) }
        var best = usual, least = cost(now, simd_distance(now.reduce(SIMD2.zero) { $0 + $1.center } / Double(now.count), wish))
        for count in 1...min(2, sliders.count) {
            let long = (order.count + count - 1) / count, columns = stride(from: 0, to: order.count, by: long).map { Array(order[$0..<min($0 + long, order.count)]) }
            let widths = columns.map { $0.map { sliders[$0].size.x }.max()! }, wide = widths.reduce(-Self.gap) { $0 + $1 + Self.gap }
            let high = columns.map { $0.reduce(-Self.gap) { $0 + sliders[$1].size.y + Self.gap } }.max()!, size = SIMD2(wide, high), start = wish - size / 2
            // The corners that touch something are enough: every best place lies against the figure, a panel, an edge, or where the sliders want to be.
            var xs = [start.x, Self.gap, canvas.x - Self.gap - wide], ys = [start.y, Self.gap, canvas.y - Self.gap - high]
            for box in things + panels {
                xs += [box.high.x + Self.gap, box.low.x - Self.gap - wide]
                ys += [box.high.y + Self.gap, box.low.y - Self.gap - high]
            }
            xs = Set(xs).filter { $0 >= 0 && $0 + wide <= canvas.x }.sorted()
            ys = Set(ys).filter { $0 >= 0 && $0 + high <= canvas.y }.sorted()
            for x in xs {
                for y in ys {
                    let way = simd_distance(SIMD2(x, y), start)
                    guard 2 * way < least else { continue }
                    var boxes = sliders, left = x
                    for (column, width) in zip(columns, widths) {
                        var top = y
                        for i in column {
                            boxes[i].center = [left + width / 2, top + sliders[i].size.y / 2]
                            top += sliders[i].size.y + Self.gap
                        }
                        left += width + Self.gap
                    }
                    guard !boxes.contains(where: { box in panels.contains(where: box.meets) }) else { continue }
                    let price = cost(boxes, way)
                    if price < least { least = price; best = boxes.map(\.center) }
                }
            }
        }
        return best
    }

    /// How much of the figure lies under the sliders, in square points.
    private func hidden(_ sliders: [Box], _ parts: [Box]) -> Double {
        sliders.reduce(0) { sum, slider in
            parts.reduce(sum) { sum, part in
                let size = simd_min(slider.high, part.high) - simd_max(slider.low, part.low)
                return size.x > 0 && size.y > 0 ? sum + size.x * size.y : sum
            }
        }
    }

    private func spread(_ boxes: [Box]) -> [Box] {
        var result = boxes, left = Set(boxes.indices)
        while let first = left.min(by: { (boxes[$0].center.x, $0) < (boxes[$1].center.x, $1) }) {
            // Everything that shares some width with the others has to stand above or below them.
            var group = [first], end = boxes[first].high.x
            left.remove(first)
            while let next = left.filter({ boxes[$0].low.x < end + Self.gap }).min() { group.append(next); left.remove(next); end = max(end, boxes[next].high.x) }
            stack(group, &result)
        }
        // A group that needed more columns can reach another one. Then all of them share the columns.
        let touching = result.indices.contains { i in result.indices.contains { $0 > i && result[i].meets(result[$0]) } }
        if touching {
            let middle = boxes.reduce(0) { $0 + $1.center.x } / Double(boxes.count)
            result = boxes.map { Box(center: [middle, $0.center.y], size: $0.size) }
            stack(Array(boxes.indices), &result)
        }
        return result
    }

    /// One column when it fits, or more of them toward the left. Where the tools at the left end that, all columns move to the right.
    private func stack(_ group: [Int], _ boxes: inout [Box]) {
        let start = boxes, order = group.sorted { (start[$0].center.y, $0) < (start[$1].center.y, $1) }
        var aside = 0.0
        for _ in 0..<6 {
            boxes = start
            for i in order { boxes[i].center.x += aside }
            columns(order, &boxes)
            let over = left - order.map { boxes[$0].low.x }.min()!
            if over < 0.5 { return }
            aside += over
        }
    }

    private func columns(_ order: [Int], _ boxes: inout [Box]) {
        var rest = order[...], shift = 0.0
        while !rest.isEmpty {
            var column = rest, range = room(column, boxes, shift)
            while column.count > 1, height(column, boxes) > range.upperBound - range.lowerBound {
                column = column.dropLast()
                range = room(column, boxes, shift)
            }
            for i in column { boxes[i].center.x -= shift }
            settle(Array(column), range, &boxes)
            rest = rest.dropFirst(column.count)
            guard !rest.isEmpty else { return }
            let edge = column.map { boxes[$0].low.x }.min()! - Self.gap
            shift = max(shift, rest.map { boxes[$0].high.x }.max()! - edge)
        }
    }

    private func height(_ column: ArraySlice<Int>, _ boxes: [Box]) -> Double { column.reduce(-Self.gap) { $0 + boxes[$1].size.y + Self.gap } }

    /// The height that is free between the bars.
    private func room(_ column: ArraySlice<Int>, _ boxes: [Box], _ shift: Double) -> ClosedRange<Double> {
        let low = column.map { boxes[$0].low.x }.min()! - shift - Self.gap, high = column.map { boxes[$0].high.x }.max()! - shift + Self.gap
        func over(_ panel: Box) -> Bool { panel.low.x < high && panel.high.x > low }
        let top = above.filter(over).map(\.high.y).max() ?? 0, bottom = below.filter(over).map(\.low.y).min() ?? canvas.y
        return (top + Self.gap)...max(top + Self.gap, bottom - Self.gap)
    }

    /// Moves the sliders of a column as little as possible.
    private func settle(_ order: [Int], _ range: ClosedRange<Double>, _ boxes: inout [Box]) {
        // Without their own heights, sliders that are too close share one place. Each group takes the middle of what it wants.
        var offsets = [Double](), sum = 0.0
        for (n, i) in order.enumerated() {
            if n > 0 { sum += (boxes[order[n - 1]].size.y + boxes[i].size.y) / 2 + Self.gap }
            offsets.append(sum)
        }
        var groups = [(total: Double, count: Int)]()
        for (n, i) in order.enumerated() {
            groups.append((boxes[i].center.y - offsets[n], 1))
            while groups.count > 1, let last = groups.last, case let before = groups[groups.count - 2], before.total / Double(before.count) > last.total / Double(last.count) {
                groups.removeLast(2)
                groups.append((before.total + last.total, before.count + last.count))
            }
        }
        let low = range.lowerBound + boxes[order[0]].size.y / 2, high = range.upperBound - boxes[order[order.count - 1]].size.y / 2 - sum
        var n = 0
        for group in groups {
            // The top slider stays in sight when there is not enough room for all.
            let place = max(low, min(high, group.total / Double(group.count)))
            for _ in 0..<group.count { boxes[order[n]].center.y = place + offsets[n]; n += 1 }
        }
    }
}
