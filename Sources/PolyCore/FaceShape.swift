import Foundation
import simd

/// How the face of a made figure is shaped: a style to begin with, and settings that lead away from it.
public struct FaceShape: Sendable, Hashable, Codable {
    public enum Style: String, Sendable, CaseIterable, Codable, Identifiable {
        case natural, anime
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    /// Every setting goes from -1 to 1, and 0 is how the style looks by itself.
    public enum Setting: String, Sendable, CaseIterable, Codable, Identifiable {
        case faceLength, faceWidth, jaw, chin, cheeks
        case eyeWidth, eyeHeight, eyeTilt, eyeSpacing, eyeLevel, upperLid, lashes, iris, highlight
        case browHeight, browTilt, browThickness
        case noseSize, noseLevel
        case mouthWidth, mouthLevel, lips
        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .faceLength: "Length"
            case .faceWidth: "Width"
            case .eyeWidth: "Width"
            case .eyeHeight: "Opening"
            case .eyeTilt: "Tilt"
            case .eyeSpacing: "Spacing"
            case .eyeLevel, .noseLevel, .mouthLevel, .browHeight: "Height"
            case .upperLid: "Heavy Lid"
            case .iris: "Iris"
            case .highlight: "Highlights"
            case .browTilt: "Tilt"
            case .browThickness: "Thickness"
            case .noseSize: "Size"
            case .mouthWidth: "Width"
            default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
            }
        }

        /// What the two ends do.
        public var help: String {
            switch self {
            case .faceLength: "Shorter and younger, or longer and more grown-up"
            case .faceWidth: "Narrower or wider at the cheekbones"
            case .jaw: "A slim jaw, or a broad, strong one"
            case .chin: "A chin that steps back, or one that comes forward"
            case .cheeks: "Flatter or fuller cheeks"
            case .eyeWidth: "Narrower or wider eyes"
            case .eyeHeight: "Eyes nearly closed, or wide open"
            case .eyeTilt: "Outer corners lower and gentle, or higher and sharp"
            case .eyeSpacing: "Eyes closer together, or farther apart"
            case .eyeLevel: "Eyes lower or higher in the face"
            case .upperLid: "A light, round upper lid, or a heavy, flat one"
            case .lashes: "No lashes, or long and thick ones"
            case .iris: "A smaller or larger iris"
            case .highlight: "No lights in the eyes, or large ones"
            case .browHeight: "Brows closer to the eyes, or higher"
            case .browTilt: "Inner ends up and worried, or down and stern"
            case .browThickness: "Thinner or stronger brows"
            case .noseSize: "A smaller or larger nose"
            case .noseLevel: "The nose lower or higher"
            case .mouthWidth: "A smaller or wider mouth"
            case .mouthLevel: "The mouth lower or higher"
            case .lips: "A thin line, or full lips"
            }
        }
    }

    /// Faces to start from. Each is only a set of the settings, so everything can be changed afterwards.
    public enum Preset: String, Sendable, CaseIterable, Codable, Identifiable {
        case classic, fighter, gentle
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        public var help: String {
            switch self {
            case .classic: "Calm and grown-up, with narrow eyes"
            case .fighter: "Bold lids that swing outward, strong brows and a confident look"
            case .gentle: "Open, soft eyes, thin brows and a slim jaw"
            }
        }
        public var face: FaceShape {
            switch self {
            case .classic: FaceShape(.anime)
            case .fighter: FaceShape(.anime, [.eyeTilt: 0.60, .eyeWidth: 0.40, .eyeHeight: 0.40, .upperLid: 0.55, .lashes: 0.45, .iris: 0.35, .highlight: 0.2, .browTilt: 0.70, .browThickness: 0.45, .browHeight: -0.25,
                                              .lips: 0.40, .mouthWidth: 0.10, .noseSize: -0.2, .jaw: 0.15])
            case .gentle: FaceShape(.anime, [.eyeTilt: -0.5, .eyeHeight: 0.55, .upperLid: -0.4, .iris: 0.45, .highlight: 0.5, .browTilt: -0.35, .browThickness: -0.35, .browHeight: 0.35, .jaw: -0.35, .noseSize: -0.4, .mouthWidth: -0.2])
            }
        }
    }

    /// The settings as somebody looks for them.
    public static let groups: [(title: String, settings: [Setting])] = [
        ("Face", [.faceLength, .faceWidth, .jaw, .chin, .cheeks]),
        ("Eyes", [.eyeHeight, .eyeWidth, .eyeTilt, .eyeSpacing, .eyeLevel, .upperLid, .lashes, .iris, .highlight]),
        ("Brows", [.browHeight, .browTilt, .browThickness]), ("Nose", [.noseSize, .noseLevel]), ("Mouth", [.mouthWidth, .mouthLevel, .lips])
    ]

    private enum CodingKeys: String, CodingKey { case style, settings }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), named = try c.decode([String: Double].self, forKey: .settings)
        self.init(try c.decode(Style.self, forKey: .style))
        for (name, value) in named {
            guard let setting = Setting(rawValue: name) else { throw DecodingError.dataCorruptedError(forKey: .settings, in: c, debugDescription: "Unknown face setting \(name).") }
            self[setting] = value
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(style, forKey: .style)
        try c.encode(Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) }), forKey: .settings)
    }

    public var style: Style
    private var values: [Setting: Double]

    public init(_ style: Style = .natural, _ values: [Setting: Double] = [:]) {
        self.style = style
        self.values = values.filter { $0.value != 0 }
    }

    public subscript(_ setting: Setting) -> Double {
        get { values[setting] ?? 0 }
        set { values[setting] = newValue == 0 ? nil : newValue }
    }

    public var problem: String? {
        for setting in Setting.allCases where !(-1...1).contains(self[setting]) { return "The setting \(setting.rawValue) of the face goes from -1 to 1." }
        return nil
    }
}

extension DetailedBody {
    /// The measures of a face in head units: x and z in shares of the head's height, y from the chin (0) to the crown (1).
    struct FaceForm: Sendable {
        /// The left eye. The right one mirrors it.
        struct Eye: Sendable {
            var x, y: Double
            var ball: V, radius: Double
            /// Half the width, and how far the lids are from the line between the corners.
            var wide, high, low: Double
            /// How much higher the outer corner is than the middle.
            var tilt: Double
            /// Where along the lids they are farthest from that line, from -1 at the nose to 1.
            var topPeak, lowPeak: Double

            private func arch(_ s: Double, _ peak: Double, _ round: Double, _ full: Double) -> Double {
                let t = min(1, max(-1, (s - peak) / (1 - peak * s)))
                return pow(max(0, 1 - pow(abs(t), full)), round)
            }
            func top(_ s: Double) -> Double { tilt * s + high * arch(s, topPeak, 0.72, 2.3) }
            func bottom(_ s: Double) -> Double { tilt * s - low * arch(s, lowPeak, 0.85, 2.2) }
            /// Where the lids meet: a line that hangs a little, like the eye of somebody who is content.
            func meet(_ s: Double) -> Double { tilt * s - low * 0.80 * arch(s, lowPeak, 0.85, 2.2) }

            func onBall(_ dx: Double, _ dy: Double, _ grow: Double) -> V {
                let r = radius * grow, px = x + dx - ball.x, py = y + dy - ball.y
                return V(x + dx, y + dy, ball.z + max(r * r - px * px - py * py, r * r * 0.02).squareRoot())
            }

            /// A point on the lids. `around` is a direction seen from the middle of the eye, and `ring` leads from the skin (0) over the edge (1, 2) to behind it (3).
            func lid(_ around: SIMD2<Double>, _ ring: Double) -> V {
                let n = simd_normalize(around), away = ring < 1 ? mixd(0.020, 0.0045, ring) : ring < 2 ? mixd(0.0045, 0, ring - 1) : mixd(0, 0.006, ring - 2)
                let grow = ring < 1 ? mixd(1.075, 1.050, ring) : ring < 2 ? mixd(1.050, 1.028, ring - 1) : mixd(1.028, 0.97, ring - 2)
                return onBall(n.x * (wide + away), (n.y >= 0 ? top(n.x) : bottom(n.x)) + n.y * away, grow)
            }
        }

        var isAnime = false
        var eye = Eye(x: 0.142, y: 0.5, ball: [0.142, 0.5, 0.262], radius: 0.070, wide: 0.0545, high: 0.0275, low: 0.0235, tilt: 0, topPeak: 0, lowPeak: 0)
        /// Half the size of the iris, and how much taller than wide it is.
        var iris = 0.036, irisTall = 1.0
        var lash = 0.0, glint = 0.0
        /// The line between the lips, and how far the mouth reaches to each side.
        var mouth = SIMD2(0.086, 0.2215)
        /// How far the lips go above and below that line.
        var lipHigh = 0.028, lipLow = 0.027
        /// The heights of the loops across the face, from the chin to the hair.
        var rows = (chin: 0.075, m0: 0.150, m1: 0.222, m2: 0.300, nose: 0.365, e0: 0.425, e1: 0.500, e2: 0.575)
        /// The middle line of the brows from the nose outward, and half their thickness.
        var brow = (inner: SIMD2(0.055, 0.604), peak: 0.017, outer: SIMD2(0.225, 0.598), thick: 0.0155)

        var jaw = 0.0, chin = 0.0, cheeks = 0.0, wide = 0.0, noseSize = 0.0, noseY = 0.0

        init(_ shape: FaceShape) {
            guard shape.style == .anime else { return }
            isAnime = true
            func go(_ setting: FaceShape.Setting, _ low: Double, _ usual: Double, _ high: Double) -> Double {
                let v = min(1, max(-1, shape[setting]))
                return v < 0 ? mixd(usual, low, -v) : mixd(usual, high, v)
            }
            // A longer face carries its eyes, nose and mouth higher over the chin.
            let long = go(.faceLength, -0.045, 0, 0.040)
            wide = go(.faceWidth, -0.030, 0, 0.030)
            jaw = go(.jaw, -1, 0, 1)
            chin = go(.chin, -1, 0, 1)
            cheeks = go(.cheeks, -1, 0, 1)
            let y = 0.408 + long * 0.8 + go(.eyeLevel, -0.030, 0, 0.030), x = go(.eyeSpacing, 0.130, 0.139, 0.156) + wide * 0.4
            eye = Eye(x: x, y: y, ball: [x - 0.040, y, 0.143], radius: 0.166, wide: go(.eyeWidth, 0.080, 0.101, 0.112), high: go(.eyeHeight, 0.024, 0.054, 0.080) * go(.upperLid, 1.18, 1, 0.68),
                      low: go(.eyeHeight, 0.016, 0.0310, 0.048), tilt: go(.eyeTilt, -0.008, 0.012, 0.036), topPeak: go(.upperLid, -0.05, -0.12, -0.30), lowPeak: 0.22)
            iris = go(.iris, 0.040, 0.053, 0.066)
            irisTall = 1.28
            // The parts stay there at the lowest setting, too small to see, so that a face keeps its points while it is shaped.
            lash = go(.lashes, 0.05, 1, 2.1)
            glint = go(.highlight, 0.05, 1, 1.7)
            let my = 0.150 + long * 0.35 + go(.mouthLevel, -0.018, 0, 0.018)
            mouth = [go(.mouthWidth, 0.036, 0.052, 0.066), my]
            lipHigh = go(.lips, 0.0032, 0.0052, 0.016)
            lipLow = go(.lips, 0.0036, 0.0085, 0.021)
            noseSize = go(.noseSize, -1, 0, 1)
            noseY = 0.248 + long * 0.55 + go(.noseLevel, -0.020, 0, 0.020)
            // The loops leave room for full lips and for eyes that are wide open.
            let under = my - 0.050 - max(0, lipLow - 0.0085) * 1.3
            rows = (min(0.046, under - 0.036), under, my, my + 0.052, noseY + 0.012, y - max(0.080, eye.low + 0.048), y, y + max(0.098, eye.high + 0.048))
            let by = y + eye.high + 0.050 + go(.browHeight, -0.022, 0, 0.028), lean = go(.browTilt, -0.022, 0.004, 0.046)
            brow = ([0.050, by - lean], 0.010 + max(0, lean - 0.004) * 0.45, [0.232, by + lean * 0.6 - 0.006], go(.browThickness, 0.0060, 0.0135, 0.0200))
        }

        /// The outline at rest: height, half the width, front and back.
        private static let outline: [(Double, Double, Double, Double)] = [(0, 0.050, 0.272, 0.188), (0.03, 0.088, 0.285, 0.132), (0.07, 0.133, 0.290, 0.068), (0.12, 0.176, 0.291, 0.005), (0.18, 0.215, 0.294, -0.060),
                                                                          (0.25, 0.243, 0.303, -0.100), (0.33, 0.266, 0.316, -0.140), (0.42, 0.279, 0.326, -0.160), (0.52, 0.288, 0.338, -0.180), (0.72, 0.270, 0.335, -0.180)]
        /// A smooth curve through one column of the outline.
        private static func along(_ y: Double, _ column: Int) -> Double {
            let o = outline, last = o.count - 1, i = min(max((o.lastIndex { $0.0 <= y } ?? 0), 0), last - 1)
            func v(_ i: Int) -> Double { column == 1 ? o[i].1 : column == 2 ? o[i].2 : o[i].3 }
            func slope(_ i: Int) -> Double { let a = max(i - 1, 0), b = min(i + 1, last); return (v(b) - v(a)) / (o[b].0 - o[a].0) }
            let h = o[i + 1].0 - o[i].0, t = min(1, max(0, (y - o[i].0) / h)), t2 = t * t, t3 = t2 * t
            return v(i) * (2 * t3 - 3 * t2 + 1) + slope(i) * h * (t3 - 2 * t2 + t) + v(i + 1) * (3 * t2 - 2 * t3) + slope(i + 1) * h * (t3 - t2)
        }

        /// The head of an anime figure: a round skull, flat cheeks, a small nose and a slim chin. Hardly any relief, so that shading stays calm.
        func head(_ p: V) -> Double {
            let e = eye
            var d = Egg(c: [0, 0.615, -0.045], r: [0.335, 0.385, 0.415]).d(p)
            // The face hangs from the skull as one body, whose outline runs in a single curve from the temple over the cheek to the chin.
            let y = max(p.y, 0.004), low = 1 - ease(0, 0.12, y), side = Self.along(y, 1) * (1 + wide / 0.29) + jaw * 0.042 * exp(-pow((y - 0.13) / 0.085, 2)) + cheeks * 0.022 * exp(-pow((y - 0.29) / 0.07, 2))
            let front = Self.along(y, 2) + chin * 0.026 * low, rear = Self.along(y, 3), middle = (front + rear) / 2, deep = (front - rear) / 2
            let n = 2.25, k = pow(pow(abs(p.x) / side, n) + pow(abs(p.z - middle) / deep, n), 1 / n)
            var face = (k - 1) * min(side, deep) * mixd(0.92, 0.66, low)
            face = smax(face, 0.006 - 0.012 * chin - p.y, 0.045)
            face = smax(face, p.y - 0.70, 0.10)
            d = smin(d, face, 0.07)
            d = smin(d, Egg(c: [0.138 + 0.010 * cheeks, mixd(noseY, e.y, 0.36), 0.186], r: [0.088, 0.085, 0.112 + 0.012 * cheeks]).d(p), 0.105)
            // Room around the eyes, and a soft surface that carries the lids.
            d = smax(d, -Egg(c: [e.x + 0.005, e.y + 0.012, 0.425], r: [0.112, 0.074, 0.112]).d(p), 0.07)
            d = smin(d, simd_length(p - e.ball) - e.radius * 1.045, 0.028)
            // The bridge starts softly between the eyes and ends in a small tip.
            let big = 1 + 0.45 * noseSize
            d = smin(d, Limb(a: [0, noseY + 0.095, 0.292], b: [0, noseY + 0.020, 0.328 + 0.012 * noseSize], ra: 0.012, rb: 0.012 * big).d(p), 0.065)
            d = smin(d, Egg(c: [0, noseY, 0.343 + 0.016 * noseSize], r: V(0.012, 0.012, 0.022) * big).d(p), 0.044)
            d = smin(d, Egg(c: [0, mouth.y + 0.005, 0.236], r: [0.105, 0.080, 0.055]).d(p), 0.15)
            if lipLow > 0.006 {
                let full = (lipLow - 0.005) / 0.015
                d = smin(d, Limb(a: [0, mouth.y - lipLow * 0.5, 0.292], b: [mouth.x * 0.7, mouth.y - lipLow * 0.3, 0.278], ra: 0.010 * full, rb: 0.004 * full).d(p), 0.02)
            }
            return d
        }
    }

    // MARK: Drawn parts of an anime face

    /// A ribbon through pairs of points, closed at the back so that it has a thickness. Triangles, because a quad that turns with the lid could cross itself.
    private static func ribbon(_ piece: inout Piece, _ rows: [(low: V, high: V)], _ part: Part, from inside: V, thick: Double) {
        let first = piece.points.count
        for row in rows { for p in [row.low, row.high, row.high - simd_normalize(row.high - inside) * thick, row.low - simd_normalize(row.low - inside) * thick] { piece.points.append(p) } }
        for i in 0..<(rows.count - 1) { for k in 0..<4 { let a = first + i * 4 + k, b = first + i * 4 + (k + 1) % 4; piece.faces += [[a, a + 4, b + 4], [a, b + 4, b]]; piece.parts += [part, part] } }
        for end in [first, first + (rows.count - 1) * 4] { piece.faces += [[end, end + 1, end + 2], [end, end + 2, end + 3]]; piece.parts += [part, part] }
    }

    /// The parts of an anime eye, each closed on its own. Iris and pupil turn with the look, and the lights stay where they are.
    struct EyeParts { var white = Piece(), iris = Piece(), glint = Piece(), upperLash = Piece(), lowerLash = Piece() }

    /// The small line under the tip of the nose, which is all that a drawing shows of it.
    static func noseLine(_ shape: Shape, _ levels: Int) -> Piece {
        let u = shape.s.hh, f = shape.face, steps = [4, 6, 10, 16][levels]
        var piece = Piece()
        ribbon(&piece, (0...steps).map { i in
            let t = Double(i) / Double(steps), x = (t - 0.5) * 0.026, y = f.noseY - 0.018 + 0.004 * pow(2 * t - 1, 2), half = 0.0020 * pow(sin(.pi * min(max(t, 0.03), 0.97)), 0.7)
            let on = hit(shape.head, [x * u, shape.s.chin + y * u, 0], [0, 0, 1], u)
            return (on + V(0, -half * u, 0.0022 * u), on + V(0, half * u, 0.0022 * u))
        }, .lines, from: [0, shape.s.chin + f.noseY * u, 0], thick: u * 0.004)
        return piece
    }

    static func animeEye(_ shape: Shape, _ sign: Double, _ levels: Int) -> EyeParts {
        let u = shape.s.hh, f = shape.face, e = f.eye, around = [12, 24, 36, 56][levels], steps = [8, 14, 24, 36][levels]
        func world(_ q: V) -> V { V(sign * q.x * u, shape.s.chin + q.y * u, q.z * u) }
        var parts = EyeParts()
        /// A disc on the ball, from rings of points around a middle.
        func disc(_ piece: inout Piece, _ middle: SIMD2<Double>, _ rings: [(size: SIMD2<Double>, part: Part)], _ grow: Double, shade: (Int, Int) -> Part? = { _, _ in nil }) {
            let first = piece.points.count
            piece.points.append(world(e.onBall(middle.x, middle.y, grow)))
            for ring in rings { for i in 0..<around { let t = Double(i) / Double(around) * 2 * .pi; piece.points.append(world(e.onBall(middle.x + ring.size.x * cos(t), middle.y + ring.size.y * sin(t), grow))) } }
            let rim = rings.last!
            // A back, so that the disc is closed.
            for i in 0..<around { let t = Double(i) / Double(around) * 2 * .pi; piece.points.append(world(e.onBall(middle.x + rim.size.x * cos(t), middle.y + rim.size.y * sin(t), grow - 0.004))) }
            piece.points.append(world(e.onBall(middle.x, middle.y, grow - 0.004)))
            func at(_ j: Int, _ i: Int) -> Int { first + 1 + j * around + i % around }
            for i in 0..<around {
                piece.faces.append([first, at(0, i), at(0, i + 1)]); piece.parts.append(rings[0].part)
                for j in 1...rings.count { piece.faces.append([at(j - 1, i), at(j, i), at(j, i + 1), at(j - 1, i + 1)]); piece.parts.append(shade(j, i) ?? rings[min(j, rings.count - 1)].part) }
                piece.faces.append([first + 1 + (rings.count + 1) * around, at(rings.count, i + 1), at(rings.count, i)]); piece.parts.append(rim.part)
            }
        }
        disc(&parts.white, .zero, [0.4, 0.8, 1.12].map { ([e.wide * $0, (max(e.high, e.low) + abs(e.tilt)) * 1.25 * $0], .eyeWhites) }, 1)
        let iris = SIMD2(f.iris, f.iris * f.irisTall), at = SIMD2(0.002, (e.high - e.low) * 0.30)
        disc(&parts.iris, at, [(iris * 0.45, .eyes), (iris * 0.86, .eyes), (iris, .irisRims)], 1.004)
        // The lid throws a shadow on the upper part, and the pupil lies over it.
        let middle = world(e.ball)
        ribbon(&parts.iris, (0...steps).map { i in
            let x = mixd(-0.915, 0.915, Double(i) / Double(steps)), low = 0.36 + 0.10 * x * x
            return (world(e.onBall(at.x + iris.x * x, at.y + iris.y * min(low, (1 - x * x).squareRoot() * 0.98), 1.015)), world(e.onBall(at.x + iris.x * x, at.y + iris.y * (1 - x * x).squareRoot() * 0.99, 1.015)))
        }, .irisRims, from: middle, thick: u * 0.001)
        disc(&parts.iris, at, [(iris * 0.20, .pupils), (iris * 0.40, .pupils)], 1.019)
        do {
            // Seen from the front, the lights lie on the same side in both eyes.
            let g = f.iris * f.glint
            disc(&parts.glint, at + SIMD2(-sign * f.iris * 0.40, iris.y * 0.42), [([g * 0.13, g * 0.17], .glints), ([g * 0.26, g * 0.34], .glints)], 1.024)
            disc(&parts.glint, at + SIMD2(sign * f.iris * 0.42, -iris.y * 0.46), [([g * 0.12, g * 0.14], .glints)], 1.024)
        }
        /// On the ball, or on the skin where the ball has already sunk into the head.
        func skin(_ x: Double, _ y: Double, _ grow: Double) -> V {
            var q = e.onBall(x, y, grow)
            if x > e.wide * 0.7 || grow > 1.06 {
                let on = hit(shape.head, [(e.x + x) * u, shape.s.chin + (e.y + y) * u, 0], [0, 0, 1], u).z / u + (grow - 1.03) * 0.16
                q.z = mixd(q.z, max(q.z, on), grow > 1.06 ? 1 : ease(0.7, 0.95, x / e.wide))
            }
            return world(q)
        }
        // Above: a line that grows toward the outer corner and runs out in a wing.
        let above = (0...steps * 2).map { i -> (low: V, high: V) in
            let s = mixd(-0.98, 1.28, Double(i) / Double(steps * 2)), on = min(s, 1), out = max(0, s - 1)
            let base = SIMD2(s * e.wide, e.top(on) + out * e.wide * (0.50 + 0.12 * f.lash))
            let thick = f.lash * (mixd(0.0060, 0.0180, ease(-0.95, 0.62, s)) * (1 - ease(0.55, 1.30, s)) + 0.0002)
            return (skin(base.x, base.y - 0.0012, 1.056), skin(base.x + thick * 0.25 * ease(0.2, 1, s), base.y + thick, 1.090))
        }
        ribbon(&parts.upperLash, above, .lashes, from: middle, thick: u * 0.004)
        // A few single lashes at the outside, the last one the longest. The usual face has only the line, and longer lashes come out of it.
        let single = min(1, max(0.12, f.lash - 1))
        for (s, long, lean) in [(0.62, 0.015, 0.90), (0.80, 0.020, 1.08), (0.94, 0.023, 1.26)] {
            let root = SIMD2(s * e.wide, e.top(s) + f.lash * 0.010), way = SIMD2(sin(lean), cos(lean)), across = SIMD2(way.y, -way.x)
            ribbon(&parts.upperLash, (0...4).map { i in
                let t = Double(i) / 4, on = root + way * (long * 1.6 * single * t) + across * (-0.006 * single * t * t), half = across * (0.0040 * single * (1 - t) + 0.0002)
                return (skin(on.x + half.x, on.y + half.y, 1.062 + 0.02 * t), skin(on.x - half.x, on.y - half.y, 1.063 + 0.02 * t))
            }, .lashes, from: middle, thick: u * 0.003)
        }
        // The fold of the lid runs along above it.
        let fold = (0...steps).map { i -> (low: V, high: V) in
            let t = Double(i) / Double(steps), s = mixd(-0.62, 0.90, t), y = e.top(s) + 0.0070 + max(0.010, f.lash * mixd(0.0060, 0.0180, ease(-0.95, 0.62, s)) * (1 - ease(0.55, 1.30, s))) + 0.0040 * ease(-0.6, 0.9, s), half = 0.0014 * pow(sin(.pi * min(max(t, 0.02), 0.98)), 0.6)
            return (skin(s * e.wide, y - half, 1.076), skin(s * e.wide, y + half, 1.077))
        }
        ribbon(&parts.upperLash, fold, .lines, from: middle, thick: u * 0.004)
        // Below: a thin line at the outer half.
        let below = (0...steps).map { i -> (low: V, high: V) in
            let t = Double(i) / Double(steps), s = mixd(-0.45, 0.99, t), y = e.bottom(s), thick = f.lash * (0.0042 * ease(0, 0.85, t) + 0.0002)
            return (world(e.onBall(s * e.wide, y - thick, 1.054)), world(e.onBall(s * e.wide, y + 0.0004, 1.046)))
        }
        ribbon(&parts.lowerLash, below, .lashes, from: middle, thick: u * 0.004)
        return parts
    }
}
