import Foundation
import PolyCore
import simd

/// Restricted SVG numeric grammar. Advance on every successful scalar, including
/// repeated commands and adjacent signed coordinates such as 10-3.
struct DrawingSVGPath {
    typealias V = SIMD2<Double>
    private let bytes: [UInt8]
    private var index = 0
    private var canSeparate = false
    private var points = [V]()
    private var maximum = 0
    private var tolerance = 0.2

    init(_ text: String) { bytes = Array(text.utf8) }

    private var peek: UInt8 { index < bytes.count ? bytes[index] : 0 }
    private var digit: Bool { (48...57).contains(peek) }
    private mutating func space() {
        while peek == 32 || peek == 9 || peek == 10 || peek == 13 { index += 1 }
    }
    private mutating func number() throws -> Double {
        space()
        if canSeparate && peek == 44 {
            index += 1
            space()
        }
        let start = index
        if peek == 43 || peek == 45 { index += 1 }
        let integer = index
        while digit { index += 1 }
        var valid = index > integer
        if peek == 46 {
            index += 1
            if digit { valid = true }
            while digit { index += 1 }
        }
        if peek == 69 || peek == 101 {
            index += 1
            if peek == 43 || peek == 45 { index += 1 }
            if !digit { valid = false }
            while digit { index += 1 }
        }
        guard valid, index-start <= 64,
              let value = Double(String(decoding: bytes[start..<index], as: UTF8.self)), abs(value) <= 1e9 else {
            throw DrawingError("Invalid SVG number at byte \(start).")
        }
        canSeparate = true
        return value
    }

    mutating func numbers(limit: Int) throws -> [Double] {
        var values = [Double]()
        space()
        while index < bytes.count {
            guard values.count < limit else { throw DrawingError("Too many SVG numbers.") }
            values.append(try number())
            space()
        }
        return values
    }

    private mutating func pair(_ origin: V) throws -> V { try V(number(),number()) + origin }

    private mutating func append(_ point: V) throws {
        guard points.count < maximum, abs(point.x) <= 1e9, abs(point.y) <= 1e9 else {
            throw DrawingError("SVG point count or coordinates exceed the drawing profile.")
        }
        points.append(point)
    }

    private mutating func cubic(_ a: V, _ b: V, _ c: V, _ d: V, depth: Int = 0) throws {
        let ab = (a+b)*0.5, bc = (b+c)*0.5, cd = (c+d)*0.5
        let x = (ab+bc)*0.5, y = (bc+cd)*0.5, m = (x+y)*0.5
        let chord = d-a
        func deviation(_ p: V) -> Double {
            let t = simd_dot(p-a,chord) / max(1e-24,simd_length_squared(chord))
            return simd_length(p-a-chord*max(0,min(1,t)))
        }
        if max(deviation(b),deviation(c)) <= tolerance {
            try append(d)
            return
        }
        guard depth < 16 else { throw DrawingError("SVG curve requires too many subdivisions.") }
        try cubic(a,ab,x,m,depth: depth+1)
        try cubic(m,y,cd,d,depth: depth+1)
    }

    mutating func contour(scale: Double, limit: Int) throws -> (points: [V], closed: Bool) {
        maximum = limit
        tolerance = 0.2/scale
        var command: UInt8 = 0
        var last = V.zero, closed = false
        space()
        while index < bytes.count {
            guard !closed else { throw DrawingError("Split compound SVG contours into individual elements.") }
            if (65...90).contains(peek) || (97...122).contains(peek) {
                command = peek
                index += 1
                canSeparate = false
            }
            let origin = command >= 97 ? last : V.zero
            let op = command | 32
            guard !points.isEmpty || op == 109 else { throw DrawingError("SVG path must start with moveto.") }
            switch op {
            case 109: // M
                guard points.isEmpty else { throw DrawingError("Compound SVG paths are unsupported.") }
                try append(pair(origin))
                command = command == 109 ? 108 : 76
            case 108: try append(pair(origin)) // L
            case 104: try append(V(try number()+origin.x,last.y)) // H
            case 118: try append(V(last.x,try number()+origin.y)) // V
            case 99: // C
                let a = try pair(origin), b = try pair(origin), end = try pair(origin)
                try cubic(last,a,b,end)
            case 113: // Q
                let a = try pair(origin), end = try pair(origin)
                try cubic(last,last+(a-last)*(2.0/3),end+(a-end)*(2.0/3),end)
            case 122: closed = true // Z
            default: throw DrawingError("Unsupported SVG path command. Use M L H V C Q Z.")
            }
            last = points.last!
            space()
        }
        if closed && points.count > 1 && points.first == points.last { points.removeLast() }
        guard points.count >= (closed ? 3 : 2) else { throw DrawingError("Incomplete SVG contour.") }
        return (points,closed)
    }
}
