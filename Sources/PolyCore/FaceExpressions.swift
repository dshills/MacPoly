import Foundation
import simd

/// Looks that a face takes with one click. Each is a slider beside the face, so that it blends with everything else and can be animated.
public enum FaceLook: String, Sendable, CaseIterable, Codable, Identifiable {
    case calm, smirk, fierce
    public var id: String { rawValue }
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// How far each expression goes. Left and right are the character's own.
    var amounts: [(FaceExpression, Double)] {
        switch self {
        case .calm: []
        case .smirk: [(.mouthSmileLeft, 0.80), (.eyeSquintLeft, 0.45), (.eyeSquintRight, 0.55), (.browOuterUpLeft, 0.80), (.browDownRight, 0.15)]
        case .fierce: [(.browDownLeft, 1), (.browDownRight, 1), (.eyeSquintLeft, 0.9), (.eyeSquintRight, 0.9), (.mouthFrownLeft, 0.9), (.mouthFrownRight, 0.9)]
        }
    }
}

/// The expressions a new figure can make at once. The names are those that ARKit gave the parts of a face, which game engines,
/// face trackers and agents look for. Left and right are those of the figure.
public enum FaceExpression: String, Sendable, CaseIterable, Codable {
    case eyeBlinkLeft, eyeBlinkRight, jawOpen, mouthSmileLeft, mouthSmileRight, browInnerUp, browOuterUpLeft, browOuterUpRight, browDownLeft, browDownRight
    case mouthFrownLeft, mouthFrownRight, eyeSquintLeft, eyeSquintRight
    case eyeLookUpLeft, eyeLookUpRight, eyeLookDownLeft, eyeLookDownRight, eyeLookInLeft, eyeLookInRight, eyeLookOutLeft, eyeLookOutRight

    /// Those that every made figure has. A face that can be shaped has all.
    public static let basic: [FaceExpression] = [.eyeBlinkLeft, .eyeBlinkRight, .jawOpen, .mouthSmileLeft, .mouthSmileRight, .browInnerUp, .browOuterUpLeft, .browOuterUpRight, .browDownLeft, .browDownRight]

    /// The side that moves: 1 for the figure's left at +X, -1 for its right, nil for both.
    var side: Double? { rawValue.hasSuffix("Left") ? 1 : rawValue.hasSuffix("Right") ? -1 : nil }
}

/// Works out where the points of a face go. Places are in head units: x and z in shares of the head's height, y from the chin (0) to the crown (1).
struct FaceExpressions {
    typealias V = SIMD3<Double>
    enum Region { case skin, brow, eye, mouth, iris, upperLash, lowerLash }
    let u: Double, chin: Double
    /// How far the face reaches forward at a place, in head units.
    let front: (Double, Double) -> Double
    let isLowPoly: Bool
    var face = DetailedBody.FaceForm(.init())

    /// The change of every point that moves, by the place of the point in `points`.
    func shifts(_ expression: FaceExpression, _ points: [V], _ region: (Int) -> Region?) -> [Int: V] {
        var result = [Int: V]()
        for (i, p) in points.enumerated() {
            guard let region = region(i) else { continue }
            let q = V(p.x / u, (p.y - chin) / u, p.z / u), d = isLowPoly ? simple(expression, q, region) : face.isAnime ? drawn(expression, q, region) : fine(expression, q, region)
            // What the face already shows at rest is not left to do.
            if simd_length(d) > 3e-4 { result[i] = d * u * (1 - atRest(expression)) }
        }
        return result
    }

    /// A detailed face starts out friendly: with a hint of a smile and with lids that are not wide open.
    private func atRest(_ expression: FaceExpression) -> Double {
        switch expression {
        case _ where isLowPoly: 0
        case _ where face.isAnime: expression == .mouthSmileLeft || expression == .mouthSmileRight ? 0.18 : 0
        case .mouthSmileLeft, .mouthSmileRight: 0.22
        case .eyeBlinkLeft, .eyeBlinkRight: 0.10
        default: 0
        }
    }

    /// The points of the face at rest. The changes of `shifts` belong to the points from before and lead on from here.
    func resting(_ points: [V], _ region: (Int) -> Region?) -> [V] {
        var result = points
        for expression in FaceExpression.allCases where atRest(expression) > 0 {
            let share = atRest(expression)
            for (i, d) in shifts(expression, points, region) { result[i] += d * share / (1 - share) }
        }
        return result
    }

    private func ease(_ a: Double, _ b: Double, _ x: Double) -> Double { DetailedBody.ease(a, b, x) }
    private func bump(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Double { exp(-(x * x / (width * width) + y * y / (height * height))) }

    /// Moves a point along the face by `d`, so that it neither sinks in nor floats.
    private func along(_ q: V, _ d: SIMD2<Double>) -> V {
        d == .zero ? .zero : V(d.x, d.y, front(q.x + d.x, q.y + d.y) - front(q.x, q.y))
    }

    private func brow(_ expression: FaceExpression, _ q: V, inner: Double, outer: Double, lift: Double) -> V {
        let side = q.x < 0 ? -1.0 : 1.0, far = ease(inner, outer, abs(q.x))
        if let own = expression.side, own != side { return .zero }
        switch expression {
        case .browInnerUp: return along(q, [0, lift * (1 - far)])
        case .browOuterUpLeft, .browOuterUpRight: return along(q, [0, lift * far])
        case .browDownLeft, .browDownRight: return along(q, [-side * lift * 0.25 * (1 - far), -lift * (0.72 - 0.47 * far)])
        default: return .zero
        }
    }

    // MARK: Detailed faces

    static let lipLine = 0.2215, corner = 0.086

    private func fine(_ expression: FaceExpression, _ q: V, _ region: Region) -> V {
        switch expression {
        case .eyeBlinkLeft, .eyeBlinkRight: region == .skin ? lid(q, expression.side!) : .zero
        case .jawOpen: region == .skin ? jaw(q) : .zero
        case .mouthSmileLeft, .mouthSmileRight: region == .skin ? smile(q, expression.side!) : .zero
        default:
            if region == .brow { brow(expression, q, inner: 0.075, outer: 0.190, lift: 0.034) }
            else if region == .skin, q.z > 0.1 {
                // The skin follows a little and rests before it reaches the hair, which hangs on the bones alone.
                brow(expression, q, inner: 0.075, outer: 0.190, lift: 0.034) * 0.45 * bump(0, q.y - 0.60, 1, 0.035) * (1 - ease(0.19, 0.245, abs(q.x))) * (1 - ease(0.64, 0.69, q.y))
            } else { .zero }
        }
    }

    private static func ball(_ side: Double) -> V { V(side * 0.142, 0.5, 0.262) }

    /// The upper lid slides over the ball and meets the lower one.
    private func lid(_ q: V, _ side: Double) -> V {
        let d = q - Self.ball(side), wide = 0.0545, across = d.x / wide
        guard abs(across) < 1.6, abs(d.y) < 0.12, d.z > 0 else { return .zero }
        let open = max(0, 1 - across * across).squareRoot(), top = 0.0275 * open + 0.002, bottom = -0.0235 * open - 0.002, meet = -0.013 * open
        // The upper lid laps over the lower one a little, so that no line of the eye is left between their points.
        let over = meet - 0.0035
        let y: Double
        if d.y >= meet {
            y = d.y <= top ? over + (d.y - top) * 0.04 : d.y + (over - top) * (1 - ease(0, 0.068, d.y - top))
        } else {
            y = d.y >= bottom ? meet + (d.y - bottom) * 0.04 : d.y + (meet - bottom) * (1 - ease(0, 0.03, bottom - d.y))
        }
        guard abs(y - d.y) > 1e-5 else { return .zero }
        // Around the middle of the ball, with a little room for the bend of the lid.
        let around = (d.y * d.y + d.z * d.z).squareRoot(), room = min(1, abs(y - d.y) / 0.02) * 0.0035
        return V(0, y - d.y, max(0, (around + room) * (around + room) - y * y).squareRoot() - d.z)
    }

    /// Everything below the lip line turns about the joint in front of the ears.
    private func jaw(_ q: V) -> V {
        let x = abs(q.x) / Self.corner, off = q.y - Self.lipLine, soft = 0.0003 + 0.055 * ease(0.85, 1.3, x)
        // The lips part less and less toward the corners, which gives a round opening.
        let round = exp(-off * off / (0.03 * 0.03)) * pow(min(1, x), 3.5)
        let low = 0.5 + (0.5 - ease(-soft, soft, off)) * (1 - round), neck = ease(-0.09, 0.03, q.y) * ease(-0.02, 0.16, q.z)
        let share = low * neck * (1 - ease(0.17, 0.30, abs(q.x)))
        guard share > 0 else { return .zero }
        let hinge = SIMD2(0.40, -0.02), turn = 11.5 * Double.pi / 180, y = q.y - hinge.x, z = q.z - hinge.y
        // Forward goes down.
        return V(-q.x * 0.06, y * cos(turn) - z * sin(turn) - y, z * cos(turn) + y * sin(turn) - z) * share
    }

    /// The corner of the mouth goes up and out, the cheek rises, and the lower lid follows it. Without the eyes a smile looks cold.
    private func smile(_ q: V, _ side: Double) -> V {
        guard q.z > 0.08 else { return .zero }
        let x = q.x * side, own = ease(-0.035, 0.035, x)
        let lips = bump(x - 0.092, q.y - 0.222, 0.050, 0.060), cheek = bump(x - 0.160, q.y - 0.352, 0.068, 0.058)
        return (V(side * 0.028, 0.038, -0.012) * lips + V(side * 0.008, 0.024, 0.017) * cheek) * own + lowerLid(q, side)
    }

    /// Slides the lower lid up along the ball, most in the middle.
    private func lowerLid(_ q: V, _ side: Double) -> V {
        let d = q - Self.ball(side)
        guard d.y < 0, d.y > -0.09, abs(d.x) < 0.09, d.z > 0 else { return .zero }
        let lift = 0.0095 * bump(d.x + side * 0.004, 0, 0.040, 1) * ease(0, -0.016, d.y) * (1 - ease(-0.034, -0.08, d.y))
        let y = d.y + lift, around = d.y * d.y + d.z * d.z
        return V(0, lift, max(0, around - y * y).squareRoot() - d.z)
    }

    // MARK: Drawn faces

    private func drawn(_ expression: FaceExpression, _ q: V, _ region: Region) -> V {
        let side = expression.side ?? (q.x < 0 ? -1 : 1)
        switch expression {
        case .eyeBlinkLeft, .eyeBlinkRight: return drawnLids(q, side, region, 1, 1)
        case .eyeSquintLeft, .eyeSquintRight: return drawnLids(q, side, region, 0.36, 0.50)
        case .eyeLookUpLeft, .eyeLookUpRight: return look(q, side, region, [0, 0.10])
        case .eyeLookDownLeft, .eyeLookDownRight: return look(q, side, region, [0, -0.13])
        case .eyeLookInLeft, .eyeLookInRight: return look(q, side, region, [-0.26, 0])
        case .eyeLookOutLeft, .eyeLookOutRight: return look(q, side, region, [0.26, 0])
        case .jawOpen: return region == .skin ? drawnJaw(q) : .zero
        case .mouthSmileLeft, .mouthSmileRight, .mouthFrownLeft, .mouthFrownRight:
            guard region == .skin, q.z > 0.08 else { return .zero }
            let smiles = expression == .mouthSmileLeft || expression == .mouthSmileRight, own = ease(-0.004, max(0.030, face.mouth.x * 0.8), q.x * side)
            // The line bends in one curve from its middle to the corner.
            let r = max(0, q.x * side / face.mouth.x), dy = (q.y - face.mouth.y) / 0.040, corner = pow(min(1, r), 1.45) * (1 - ease(1.05, 1.9, r)) * exp(-dy * dy), cheek = bump(q.x * side - 0.125, q.y - (face.mouth.y + face.eye.y) / 2, 0.055, 0.050)
            let way = smiles ? V(side * 0.016, 0.031, -0.008) * corner + V(0, 0.007, 0.005) * cheek : V(side * 0.004, -0.019, 0) * corner
            return way * own
        default:
            // The skin of the lid stays with its lashes.
            let e = face.eye, clear = ease(0.012, 0.034, q.y - e.y - e.top(min(1, max(-1, (abs(q.x) - e.x) / e.wide))))
            let share = region == .brow ? 1 : region == .skin && q.z > 0.1 ? 0.4 * bump(0, q.y - face.brow.inner.y, 1, 0.035) * (1 - ease(0.19, 0.245, abs(q.x))) * clear : 0
            guard share > 0 else { return .zero }
            let inner = face.brow.inner.x, outer = face.brow.outer.x, up = expression == .browOuterUpLeft || expression == .browOuterUpRight, down = expression == .browDownLeft || expression == .browDownRight
            let bow = q.x * (expression == .browOuterUpLeft || expression == .browDownLeft ? 1 : -1) > 0 ? sin(.pi * min(1, max(0, (abs(q.x) - inner) / (outer - inner)))) : 0
            // A raised brow becomes a round arch, and a lowered one a straight stroke.
            return (brow(expression, q, inner: inner + 0.02, outer: outer - 0.02, lift: down ? 0.054 : 0.036) + V(0, up ? 0.018 * bow : down ? -0.007 * bow : 0, up && region == .brow ? 0.009 * max(bow, ease(inner, inner + 0.03, abs(q.x))) : 0)) * share
        }
    }

    /// Brings the lids together, the upper one by `upper` and the lower one by `lower` of the way. Lashes go along with their lid.
    private func drawnLids(_ q: V, _ side: Double, _ region: Region, _ upper: Double, _ lower: Double) -> V {
        let e = face.eye, x = q.x * side - e.x, y = q.y - e.y, s = min(1, max(-1, x / e.wide))
        guard q.x * side > 0, region != .eye, region != .iris, region != .brow, abs(x) < e.wide * 1.6, abs(y) < 0.17, q.z > e.ball.z else { return .zero }
        let top = e.top(s), bottom = e.bottom(s), meet = e.meet(s), closes = upper == 1
        // The upper lid laps over the lower one a little, so that no line of the eye is left between their points.
        let down = (meet - (closes ? 0.003 * (1 - s * s) : 0) - top) * upper, up = (meet - bottom) * lower
        let move: Double
        switch region {
        case .upperLash: move = down * (1 - ease(0.06, 0.13, y - top))
        case .lowerLash: move = up
        default: move = y >= (top + bottom) / 2 ? down * (1 - ease(0.004, min(0.075, max(0.024, face.brow.inner.y - e.y - top - 0.014)), y - top)) : up * (1 - ease(0.004, 0.045, bottom - y))
        }
        guard abs(move) > 1e-6 else { return .zero }
        // Around the middle of the ball, with a little room for the bend of the lid.
        let dy = q.y - e.ball.y, dz = q.z - e.ball.z, around = (dy * dy + dz * dz).squareRoot() + min(1, abs(move) / 0.02) * (closes ? 0.0025 : 0.001)
            + (region == .upperLash ? 0.008 * min(1, abs(move) / 0.04) : 0)
        return V(0, move, max(0, around * around - (dy + move) * (dy + move)).squareRoot() - dz)
    }

    /// Turns iris and pupil. The lights stay, because they belong to the lamp and not to the eye.
    private func look(_ q: V, _ side: Double, _ region: Region, _ turn: SIMD2<Double>) -> V {
        guard region == .iris, q.x * side > 0 else { return .zero }
        let ball = V(side * face.eye.ball.x, face.eye.ball.y, face.eye.ball.z), d = q - ball
        let way = simd_quatd(angle: turn.x * side, axis: [0, 1, 0]) * simd_quatd(angle: -turn.y, axis: [1, 0, 0])
        return way.act(d) - d
    }

    private func drawnJaw(_ q: V) -> V {
        let x = abs(q.x) / face.mouth.x, off = q.y - face.mouth.y, soft = 0.0003 + 0.045 * ease(0.85, 1.4, x)
        let round = exp(-off * off / (0.022 * 0.022)) * pow(min(1, x), 3.5)
        let low = 0.5 + (0.5 - ease(-soft, soft, off)) * (1 - round), neck = ease(-0.07, 0.02, q.y) * ease(0.02, 0.17, q.z)
        let share = low * neck * (1 - ease(0.13, 0.25, abs(q.x)))
        guard share > 0 else { return .zero }
        let hinge = SIMD2(0.36, -0.02), turn = 9 * Double.pi / 180, y = q.y - hinge.x, z = q.z - hinge.y
        return V(-q.x * 0.05, y * cos(turn) - z * sin(turn) - y, z * cos(turn) + y * sin(turn) - z) * share
    }

    // MARK: Faces with few triangles

    /// Halfway between the lips of the low-poly mouth, and how far it reaches to each side.
    static let simpleMouth = SIMD2(0.170, 0.078)
    static let simpleEye = SIMD2(0.160, 0.385)
    /// How high the brows sit. Raised all the way they still stay clear of the hair, which begins at 0.55.
    static let simpleBrow = (inner: 0.490, outer: 0.483)

    private func simple(_ expression: FaceExpression, _ q: V, _ region: Region) -> V {
        switch (expression, region) {
        case (.eyeBlinkLeft, .eye), (.eyeBlinkRight, .eye):
            // The eye closes to a line.
            guard q.x * expression.side! > 0 else { return .zero }
            return V(0, (Self.simpleEye.y - 0.018 - q.y) * 0.86, 0)
        case (.jawOpen, .mouth):
            let y = q.y - Self.simpleMouth.x, x = q.x / Self.simpleMouth.y, open = max(0, 1 - x * x)
            return y < 0 ? along(q, [-q.x * 0.12, -0.085 * open.squareRoot()]) : along(q, [-q.x * 0.12, 0.006 * open])
        case (.jawOpen, .skin): return q.y < 0.1 && q.z > 0.2 ? V(0, -0.030, -0.006) : .zero
        case (.mouthSmileLeft, .mouth), (.mouthSmileRight, .mouth):
            let side = expression.side!, x = q.x * side / Self.simpleMouth.y, own = ease(-0.3, 0.3, x)
            return along(q, SIMD2(side * 0.022 * max(0, x), 0.040 * x * x - 0.010 * (1 - x * x)) * own)
        case (_, .brow): return brow(expression, q, inner: 0.09, outer: 0.21, lift: expression == .browDownLeft || expression == .browDownRight ? 0.052 : 0.026)
        default: return .zero
        }
    }
}

extension CharacterBody {
    /// The expressions of a made figure as shape keys, and the sliders beside its face that move them. A drawn face also has sliders for the look of the eyes and for ready looks.
    func face(_ made: Made) -> (keys: [ShapeKey], sliders: [FaceControl]) {
        let keys = made.expressions.map { ShapeKey(name: $0.expression.rawValue, vertexDeltas: $0.deltas) }
        let ids = Dictionary(uniqueKeysWithValues: zip(made.expressions.map(\.expression), keys.map(\.id))), u = height * head
        func link(_ expression: FaceExpression, _ direction: FaceControl.Direction) -> FaceControl.Link { .init(ids[expression]!, direction) }
        /// Up moves both sides, sideways only the half on that side as somebody sees it who looks at the face.
        func pad(_ left: FaceExpression, _ right: FaceExpression) -> [FaceControl.Link] { [link(right, .up), link(left, .up), link(right, .left), link(left, .right)] }
        var sliders: [(String, [FaceControl.Link])] = [
            ("Brows", [.browInnerUp, .browOuterUpLeft, .browOuterUpRight].map { link($0, .up) } + [.browDownLeft, .browDownRight].map { link($0, .down) }),
            ("Blink", pad(.eyeBlinkLeft, .eyeBlinkRight)), ("Smile", pad(.mouthSmileLeft, .mouthSmileRight)), ("Open Mouth", [link(.jawOpen, .down)])
        ]
        if ids[.eyeSquintLeft] != nil {
            sliders[2] = ("Smile", pad(.mouthSmileLeft, .mouthSmileRight) + [link(.mouthFrownLeft, .down), link(.mouthFrownRight, .down)])
            let ways: [(FaceExpression, FaceControl.Direction)] = [(.eyeLookUpLeft, .up), (.eyeLookUpRight, .up), (.eyeLookDownLeft, .down), (.eyeLookDownRight, .down),
                                                                   (.eyeLookOutLeft, .right), (.eyeLookInRight, .right), (.eyeLookInLeft, .left), (.eyeLookOutRight, .left)]
            sliders += [("Look", ways.map { link($0.0, $0.1) }), ("Squint", pad(.eyeSquintLeft, .eyeSquintRight))]
            sliders += FaceLook.allCases.dropFirst().map { look in (look.title, look.amounts.map { .init(ids[$0.0]!, .up, amount: $0.1) }) }
        }
        return (keys, sliders.enumerated().map { i, slider in
            FaceControl(name: slider.0, position: [u * (0.85 + 0.32 * Double(i / 4)), height - u * (0.12 + 0.28 * Double(i % 4)), u * 0.2], links: slider.1)
        })
    }
}
