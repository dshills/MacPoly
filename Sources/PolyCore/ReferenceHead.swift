import Foundation
import simd

public extension HairHead {
    /// Two places on the face that are easy to find in a picture, whatever the hair does: between the brows, and the chin. In the measure of the head.
    var faceMarks: (brows: SIMD3<Double>, chin: SIMD3<Double>) {
        func skin(_ tilt: Double) -> SIMD3<Double> { let way = Self.way(0, tilt * .pi / 180); return way * radius(way) }
        // The brow line lies at the upper edge of the brows.
        let brows = skin(asin(max(-0.3, min(0.3, (brow - 0.03) / 0.4))) * 180 / .pi)
        // The chin is the first place down the face that is about as low as the head goes.
        let face = stride(from: -20.0, through: -80, by: -1).map(skin), low = face.map(\.y).min() ?? -0.55
        return (brows, face.first { $0.y < low + 0.025 } ?? [0, -0.55, 0.3])
    }
}

public extension ReferencePicture {
    /// The picture moved, resized and turned in its own plane, so that two marked points lie on two places. `right` and `up` say how the viewer looks at it.
    func laid(_ a: SIMD2<Double>, _ b: SIMD2<Double>, onto p: SIMD3<Double>, _ q: SIMD3<Double>, right: SIMD3<Double>, up: SIMD3<Double>) throws -> Self {
        guard [a.x, a.y, b.x, b.y].allSatisfy({ (0...1).contains($0) }) else { throw PolyCoreError.invalidOperation("Mark both points on the picture.") }
        let mine = (b - a) * [size.x, -size.y], goal = SIMD2(simd_dot(q - p, right), simd_dot(q - p, up))
        guard simd_length(mine) > simd_length(size) * 1e-3 else { throw PolyCoreError.invalidOperation("Mark two points that are farther apart.") }
        guard simd_length(goal) > 1e-6 else { throw PolyCoreError.invalidOperation("Turn the view so that the face shows, then try again.") }
        var result = self
        result.size *= simd_length(goal) / simd_length(mine)
        let back = simd_cross(right, up), lean = atan2(goal.y, goal.x) - atan2(mine.y, mine.x)
        guard let flat = Quatd.fromRotationMatrix(simd_double3x3(columns: (right, up, back))).normalized(), let turned = (Quatd(axis: back, angleRadians: lean) * flat).normalized() else { return self }
        result.rotation = turned
        result.position += p - result.worldPoint(a)
        try result.validate()
        return result
    }
}
