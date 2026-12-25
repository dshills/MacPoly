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
    private let above: [Box], below: [Box], left: Double, right: [Box], canvas: SIMD2<Double>

    public init(canvas: SIMD2<Double>, panels: [Box]) {
        self.canvas = canvas
        let tall = panels.filter { $0.size.y > $0.size.x }, flat = panels.filter { $0.size.y <= $0.size.x }
        above = flat.filter { $0.center.y < canvas.y / 2 }
        below = flat.filter { $0.center.y >= canvas.y / 2 }
        right = tall.filter { $0.center.x >= canvas.x / 2 }
        left = (tall.filter { $0.center.x < canvas.x / 2 }.map(\.high.x).max() ?? 0) + Self.gap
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
