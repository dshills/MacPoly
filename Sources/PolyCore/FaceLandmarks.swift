import Foundation
import simd

/// Frontal portrait measurements in square pixels, increasing down the picture.
/// Left and right here are the viewer's. Optional single-side marks go on screen right.
public struct FaceLandmarks: Sendable, Hashable {
    public typealias Point = SIMD2<Double>
    public var leftEye, rightEye, chin, nose, mouthLeft, mouthRight: Point
    public var cheek, jaw, innerEye, outerEye, upperLid, lowerLid, upperLip, lowerLip: Point?

    public init(leftEye: Point, rightEye: Point, chin: Point, nose: Point, mouthLeft: Point, mouthRight: Point,
                cheek: Point? = nil, jaw: Point? = nil, innerEye: Point? = nil, outerEye: Point? = nil,
                upperLid: Point? = nil, lowerLid: Point? = nil, upperLip: Point? = nil, lowerLip: Point? = nil) {
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.chin = chin
        self.nose = nose
        self.mouthLeft = mouthLeft
        self.mouthRight = mouthRight
        self.cheek = cheek
        self.jaw = jaw
        self.innerEye = innerEye
        self.outerEye = outerEye
        self.upperLid = upperLid
        self.lowerLid = lowerLid
        self.upperLip = upperLip
        self.lowerLip = lowerLip
    }

    /// Corresponding landmarks on the parametric head. The top left of a square
    /// portrait is (0, 0). For consistency the scale is the original head height.
    public static func project(_ face: FaceShape, height: Double) -> Self {
        let form = DetailedBody.FaceForm(face), e = form.eye, m = form.mouth
        func pin(_ x: Double, _ y: Double) -> Point {
            let p = form.isAnime ? form.lengthened([x, y, 0.25]) : face.shapedPoint([x, y, 0.25])
            return Point(0.5 + p.x, 1 - p.y) * height
        }
        let cheek = form.isAnime ? form.outlineWidth(at: 0.31) : 0.282
        let jaw = form.isAnime ? form.outlineWidth(at: 0.16) : 0.218
        return Self(leftEye: pin(-e.x, e.y), rightEye: pin(e.x, e.y), chin: pin(0, 0),
                    nose: pin(0, form.isAnime ? form.noseY : 0.375),
                    mouthLeft: pin(-m.x, m.y), mouthRight: pin(m.x, m.y),
                    cheek: pin(cheek, 0.31), jaw: pin(jaw, 0.16),
                    innerEye: pin(e.x - e.wide, e.y - e.tilt), outerEye: pin(e.x + e.wide, e.y + e.tilt),
                    upperLid: pin(e.x, e.y + e.top(0)), lowerLid: pin(e.x, e.y + e.bottom(0)),
                    upperLip: pin(0, m.y + form.lipHigh), lowerLip: pin(0, m.y - form.lipLow))
    }

    /// Remove crop, scale and camera roll. The eye line sets the horizontal
    /// axis. A shared scale avoids fixing either eye spacing or face length.
    private struct Measures {
        var eye, depth, tip, width, mouth: Double
        var cheek, jaw, eyeWidth, tilt, opening, lips: Double?
        init(_ p: FaceLandmarks) {
            let center = (p.leftEye + p.rightEye) / 2
            let span = simd_distance(p.rightEye, p.leftEye)
            let right = (p.rightEye - p.leftEye) / span
            let down = Point(-right.y, right.x)
            let length = simd_dot(p.chin - center, down)
            let scale = hypot(span, length)
            func x(_ q: Point) -> Double { simd_dot(q - center, right) / scale }
            func y(_ q: Point) -> Double { simd_dot(q - center, down) / scale }
            eye = span / scale
            depth = length / scale
            tip = y(p.nose)
            width = x(p.mouthRight) - x(p.mouthLeft)
            mouth = y((p.mouthLeft + p.mouthRight) / 2)
            cheek = p.cheek.map(x)
            jaw = p.jaw.map(x)
            if let a = p.innerEye, let b = p.outerEye {
                eyeWidth = x(b) - x(a)
                tilt = y(a) - y(b)
            }
            if let a = p.upperLid, let b = p.lowerLid { opening = y(b) - y(a) }
            if let a = p.upperLip, let b = p.lowerLip { lips = y(b) - y(a) }
        }

        func error(_ other: Measures) -> Double {
            func square(_ x: Double) -> Double { x * x }
            func delta(_ a: Double?, _ b: Double?) -> Double {
                guard let a, let b else { return 0 }
                return square(a - b)
            }
            let frame = square(eye - other.eye) + square(depth - other.depth)
            let lower = square(width - other.width) + square(mouth - other.mouth) + square(tip - other.tip)
            let eyes = delta(eyeWidth, other.eyeWidth) + delta(tilt, other.tilt) + delta(opening, other.opening)
            return frame + lower + eyes + delta(cheek, other.cheek) + delta(jaw, other.jaw) + delta(lips, other.lips)
        }
    }

    public func fitted(to base: FaceShape) throws -> FaceShape {
        let points: [Point?] = [leftEye, rightEye, chin, nose, mouthLeft, mouthRight, cheek, jaw,
                                innerEye, outerEye, upperLid, lowerLid, upperLip, lowerLip]
        let target = Measures(self)
        guard base.problem == nil, points.compactMap({ $0 }).allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
              leftEye.x < rightEye.x, target.eye.isFinite, target.width.isFinite, (0.25...0.90).contains(target.eye), target.depth > target.mouth,
              target.mouth > target.tip, target.tip > 0, target.width > 0,
              (target.opening ?? 1) > 0, (target.eyeWidth ?? 1) > 0, (target.lips ?? 1) > 0 else {
            throw PolyCoreError.invalidOperation("Use a front view. Check the order of both eyes, lids, nose, lips and chin.")
        }
        var settings: [FaceShape.Setting] = [.faceLength, .eyeSpacing, .eyeLevel, .noseLevel, .mouthLevel, .mouthWidth]
        if target.cheek != nil { settings += [.faceWidth, .cheeks] }
        if target.jaw != nil { settings.append(.jaw) }
        if target.eyeWidth != nil { settings += [.eyeWidth, .eyeTilt] }
        if target.opening != nil { settings.append(.eyeHeight) }
        if target.lips != nil { settings.append(.lips) }

        // Bounded coordinate descent on the same form used by the mesh builder.
        // Regularize toward the chosen preset where projected features are ambiguous.
        func loss(_ candidate: FaceShape) -> Double {
            let residual = target.error(Measures(Self.project(candidate, height: 1)))
            let prior = settings.reduce(0.0) { sum, key in
                let d = candidate[key] - base[key]
                return sum + d * d
            }
            return residual + 0.000015 * prior
        }
        var best = base, cost = loss(base)
        for step in [0.5, 0.25, 0.125, 0.0625, 0.03125, 0.015625] {
            for _ in 0..<3 {
                for key in settings {
                    let initial = best[key]
                    for d in [-step, step] {
                        var trial = best
                        trial[key] = min(1, max(-1, initial + d))
                        let next = loss(trial)
                        if next < cost { cost = next; best = trial }
                    }
                }
            }
        }
        return best
    }
}

extension FaceShape {
    /// Warp in canonical head space. Both endpoints of each expression delta
    /// take the same route, keeping blink contacts and the neutral pose aligned.
    func shapedPoint(_ p: SIMD3<Double>) -> SIMD3<Double> {
        let x = abs(p.x), y = p.y, z = p.z
        guard x < 0.4, y > -0.14, y < 0.76, z > -0.04 else { return p }
        let sign = p.x < 0 ? -1.0 : 1.0
        let fade = DetailedBody.ease(-0.04, 0.14, z) * DetailedBody.ease(-0.14, 0, y) *
            (1 - DetailedBody.ease(0.57, 0.76, y)) * (1 - DetailedBody.ease(0.30, 0.40, x))
        func bump(_ cx: Double, _ cy: Double, _ w: Double, _ h: Double) -> Double {
            let a = (x - cx) / w, b = (y - cy) / h
            return exp(-a*a - b*b)
        }
        let side = DetailedBody.ease(0.07, 0.25, x)
        let jaw = bump(0.216, 0.16, 0.135, 0.11), cheek = bump(0.25, 0.32, 0.12, 0.08)
        let chin = bump(0, 0.05, 0.125, 0.094)
        let nose = bump(0, 0.375, 0.069, 0.085), mouth = bump(0, 0.22, 0.138, 0.083)
        let eye = bump(0.142, 0.5, 0.095, 0.09) * DetailedBody.ease(0, 0.066, x)
        var dx = 0.019 * self[.faceWidth] * side + 0.025 * self[.jaw] * jaw * side
        dx += 0.013 * self[.cheeks] * cheek * side + 0.22 * x * self[.mouthWidth] * mouth
        dx += (0.014 * self[.eyeSpacing] + 0.22 * (x - 0.142) * self[.eyeWidth]) * eye
        var dy = -0.032 * self[.faceLength] * (1 - DetailedBody.ease(0, 0.48, y))
        dy += 0.022 * self[.noseLevel] * nose
        dy += (0.019 * self[.mouthLevel] + 0.28 * self[.lips] * (y - 0.22)) * mouth
        dy += (0.015 * self[.eyeLevel] + 0.27 * (y - 0.5) * self[.eyeHeight] + 0.14 * (x - 0.142) * self[.eyeTilt]) * eye
        let dz = 0.019 * self[.chin] * chin + 0.015 * self[.cheeks] * cheek + 0.017 * self[.noseSize] * nose + 0.007 * self[.lips] * mouth
        return p + SIMD3(sign * dx, dy, dz) * fade
    }
}
