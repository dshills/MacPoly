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
        case faceLength, faceWidth, jaw, chin, cheeks, definition
        case eyeWidth, eyeHeight, eyeTilt, eyeSpacing, eyeLevel, upperLid, lashes, lashTips, lowerLashes, iris, highlight
        case browHeight, browTilt, browArch, browThickness
        case noseSize, noseLevel, noseShade
        case mouthWidth, mouthLevel, lips, lipColor
        case blush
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
            case .lashTips: "Lash Tips"
            case .lowerLashes: "Lower Line"
            case .noseShade: "Shading"
            case .lipColor: "Lip Color"
            case .iris: "Iris"
            case .highlight: "Highlights"
            case .browTilt: "Tilt"
            case .browArch: "Arch"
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
            case .definition: "Soften the face or bring out the cheekbones, eyelids, irises, nose and lip contours"
            case .eyeWidth: "Narrower or wider eyes"
            case .eyeHeight: "Eyes nearly closed, or wide open"
            case .eyeTilt: "Outer corners lower and gentle, or higher and sharp"
            case .eyeSpacing: "Eyes closer together, or farther apart"
            case .eyeLevel: "Eyes lower or higher in the face"
            case .upperLid: "A light, round upper lid, or a heavy, flat one"
            case .lashes: "No lashes, or long and thick ones"
            case .lashTips: "One clean line, or single pointed lashes at its end"
            case .lowerLashes: "Nothing under the eye, or a strong line with small lashes"
            case .iris: "A smaller or larger iris"
            case .highlight: "No lights in the eyes, or large ones and a shining iris"
            case .browHeight: "Brows closer to the eyes, or higher"
            case .browTilt: "Inner ends up and worried, or down and stern"
            case .browArch: "Straight strokes, or brows with a high arch"
            case .browThickness: "Thinner or stronger brows"
            case .noseSize: "A smaller or larger nose"
            case .noseLevel: "The nose lower or higher"
            case .noseShade: "Only a small mark, or a whole shaded side"
            case .lipColor: "Lips in the color of the skin, or painted ones"
            case .blush: "No blush, or strong, warm cheeks"
            case .mouthWidth: "A smaller or wider mouth"
            case .mouthLevel: "The mouth lower or higher"
            case .lips: "A thin line, or full lips"
            }
        }
    }

    /// Faces to start from. Each is only a set of the settings, so everything can be changed afterwards.
    public enum Preset: String, Sendable, CaseIterable, Codable, Identifiable {
        case classic, fighter, gentle, resolute, defiant, atelier
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
        public var help: String {
            switch self {
            case .classic: "Calm and grown-up, with narrow eyes"
            case .fighter: "Bold lids that swing outward, strong brows and a confident look"
            case .gentle: "Open, soft eyes, thin brows and a slim jaw"
            case .resolute: "Focused eyes, defined brows and a full red lip"
            case .atelier: "Sculpted cheekbones, low brows, a shaded bridge and shaped red lips"
            case .defiant: "Low angled brows, narrow eyes and a wide red lip"
            }
        }
        public var face: FaceShape {
            switch self {
            case .classic: FaceShape(.anime)
            case .fighter: FaceShape(.anime, [.faceLength: 0.25, .faceWidth: -0.5, .jaw: -0.5, .cheeks: -0.4, .chin: 0.4, .blush: -0.3, .eyeTilt: 0.9, .eyeWidth: 0.7, .eyeLevel: -0.5, .upperLid: 1, .lashes: 0.5, .lashTips: 0.9, .iris: 0.65, .highlight: 0.25, .browTilt: 0.6, .browArch: 1, .browThickness: -0.35, .browHeight: 0.2, .noseSize: -0.2, .noseLevel: -0.2, .noseShade: 0.1, .mouthWidth: 0.05, .mouthLevel: -0.25, .lips: 0.75, .lipColor: 0.8])
            case .resolute:
                FaceShape(.anime, [.faceLength: 0.25, .faceWidth: -0.26, .jaw: -0.18, .cheeks: -0.4, .chin: 0.4, .blush: -0.3,
                                   .eyeTilt: 0.44, .eyeWidth: 0.23, .eyeHeight: 0.09, .eyeLevel: -0.5, .upperLid: 0.65,
                                   .lashes: 0.45, .lashTips: 0.58, .iris: 0.35, .highlight: 0.25, .browTilt: 0.36,
                                   .browArch: 0.42, .browThickness: 0.03, .browHeight: 0.1, .noseSize: -0.2, .noseLevel: -0.2,
                                   .noseShade: 0.1, .mouthWidth: 0.05, .mouthLevel: -0.25, .lips: 0.76, .lipColor: 0.95])
            case .atelier:
                FaceShape(.anime, [.faceLength: 0.45, .faceWidth: -0.32, .jaw: -0.37, .cheeks: -0.08, .chin: 0.65, .blush: 0.59, .definition: 0.93,
                                   .eyeTilt: 0.06, .eyeWidth: -1, .eyeHeight: -0.41, .eyeLevel: -0.38, .eyeSpacing: -0.43,
                                   .upperLid: 0.55, .lashes: 0.74, .lashTips: 0.76, .lowerLashes: 0.93, .iris: -0.42, .highlight: -0.25,
                                   .browTilt: 0.92, .browArch: -0.4, .browThickness: 1, .browHeight: -0.33,
                                   .noseSize: 0.61, .noseLevel: -0.19, .noseShade: 1,
                                   .mouthWidth: 0.84, .mouthLevel: -0.58, .lips: 0.94, .lipColor: 1])
            case .defiant:
                FaceShape(.anime, [.faceLength: 0.62, .faceWidth: -0.23, .jaw: -0.16, .cheeks: -0.21, .chin: 0.28, .blush: 0.21,
                                   .eyeTilt: 0.35, .eyeWidth: -0.68, .eyeHeight: -0.25, .eyeLevel: -0.35, .eyeSpacing: -0.23,
                                   .upperLid: 0.65, .lashes: 0.65, .lashTips: 0.86, .lowerLashes: 0.54, .iris: -0.1, .highlight: -0.58,
                                   .browTilt: 0.85, .browArch: 0.23, .browThickness: 0.67, .browHeight: -0.42,
                                   .noseSize: 0.63, .noseLevel: -0.14, .noseShade: 0.79,
                                   .mouthWidth: 0.76, .mouthLevel: -0.24, .lips: 0.93, .lipColor: 1])
            case .gentle: FaceShape(.anime, [.eyeTilt: -0.5, .eyeHeight: 0.55, .upperLid: -0.4, .iris: 0.45, .highlight: 0.5, .browTilt: -0.35, .browThickness: -0.35, .browHeight: 0.35, .jaw: -0.35, .noseSize: -0.4, .mouthWidth: -0.2])
            }
        }
    }

    /// The settings as somebody looks for them.
    public static let groups: [(title: String, settings: [Setting])] = [
        ("Face", [.faceLength, .faceWidth, .jaw, .chin, .cheeks, .definition, .blush]),
        ("Eyes", [.eyeHeight, .eyeWidth, .eyeTilt, .eyeSpacing, .eyeLevel, .upperLid, .lashes, .lashTips, .lowerLashes, .iris, .highlight]),
        ("Brows", [.browHeight, .browTilt, .browArch, .browThickness]), ("Nose", [.noseSize, .noseLevel, .noseShade]), ("Mouth", [.mouthWidth, .mouthLevel, .lips, .lipColor])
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
    /// Natural faces use the landmark deformation. The remaining controls
    /// are implemented by the illustrated eye, brow and shading geometry.
    public var supportedSettings: [Setting] {
        switch style {
        case .anime: Setting.allCases
        case .natural: [.faceLength, .faceWidth, .jaw, .chin, .cheeks, .eyeWidth, .eyeHeight, .eyeTilt,
                        .eyeSpacing, .eyeLevel, .noseSize, .noseLevel, .mouthWidth, .mouthLevel, .lips]
        }
    }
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
            /// How pointed the corner at the nose is.
            var corner = 0.0

            private func arch(_ s: Double, _ peak: Double, _ round: Double, _ full: Double) -> Double {
                let t = min(1, max(-1, (s - peak) / (1 - peak * s)))
                // The corner at the nose runs into a point, the outer one stays rounder.
                return pow(max(0, 1 - pow(abs(t), full)), t < 0 ? max(round, corner) : round)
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
                let n = simd_normalize(around)
                // At a pointed corner the lid rises to the skin of the nose and ends close to the lash line, or a small fold would show there.
                let flat = corner > 0 ? ease(0.2, 0.7, -n.x) : 0, edge = mixd(0.0045, 0.0008, flat)
                let away = ring < 1 ? mixd(0.020, edge, ring) : ring < 2 ? mixd(edge, 0, ring - 1) : mixd(0, 0.006, ring - 2)
                let rim = mixd(1.050, 1.058, flat), grow = ring < 1 ? mixd(mixd(1.075, 1.080, flat), rim, ring) : ring < 2 ? mixd(rim, 1.028, ring - 1) : mixd(1.028, 0.97, ring - 2)
                return onBall(n.x * (wide + away), (n.y >= 0 ? top(n.x) : bottom(n.x)) + n.y * away, grow)
            }
        }

        var isAnime = false
        var eye = Eye(x: 0.142, y: 0.5, ball: [0.142, 0.5, 0.262], radius: 0.070, wide: 0.0545, high: 0.0275, low: 0.0235, tilt: 0, topPeak: 0, lowPeak: 0)
        /// Half the size of the iris, and how much taller than wide it is.
        var iris = 0.036, irisTall = 1.0
        /// How much the lower half of the iris shines.
        var glow = 0.0
        var lash = 0.0, glint = 0.0, definition = 0.0
        /// Shares of single lashes, of the line under the eye, and of what is painted on nose, lips and cheeks.
        var tips = 0.0, lower = 0.0, noseShade = 0.0, lipColor = 0.0, blush = 0.0
        /// The line between the lips, and how far the mouth reaches to each side.
        var mouth = SIMD2(0.086, 0.2215)
        /// How far the lips go above and below that line.
        var lipHigh = 0.028, lipLow = 0.027
        /// The heights of the loops across the face, from the chin to the hair.
        var rows = (chin: 0.075, m0: 0.150, m1: 0.222, m2: 0.300, nose: 0.365, e0: 0.425, e1: 0.500, e2: 0.575)
        /// The middle line of the brows from the nose outward, and half their thickness.
        var brow = (inner: SIMD2(0.055, 0.604), peak: 0.017, outer: SIMD2(0.225, 0.598), thick: 0.0155)

        /// How far the chin rises toward the eyes. Everything under the eyes goes along, so that nothing gets crowded.
        var short = 0.0
        var jaw = 0.0, chin = 0.0, cheeks = 0.0, wide = 0.0, noseSize = 0.0, noseY = 0.0

        init(_ shape: FaceShape) {
            guard shape.style == .anime else { return }
            isAnime = true
            func go(_ setting: FaceShape.Setting, _ low: Double, _ usual: Double, _ high: Double) -> Double {
                let v = min(1, max(-1, shape[setting]))
                return v < 0 ? mixd(usual, low, -v) : mixd(usual, high, v)
            }
            short = go(.faceLength, 0.095, 0.035, -0.035)
            wide = go(.faceWidth, -0.030, 0, 0.030)
            jaw = go(.jaw, -1, 0, 1)
            chin = go(.chin, -1, 0, 1)
            cheeks = go(.cheeks, -1, 0, 1)
            definition = go(.definition, -1, 0, 1)
            let y = 0.405 + go(.eyeLevel, -0.030, 0, 0.030), x = go(.eyeSpacing, 0.138, 0.150, 0.164) + wide * 0.4
            eye = Eye(x: x, y: y, ball: [x - 0.040, y, 0.143], radius: 0.166, wide: go(.eyeWidth, 0.080, 0.099, 0.111), high: go(.eyeHeight, 0.024, 0.054, 0.080) * go(.upperLid, 1.18, 0.90, 0.50),
                      low: go(.eyeHeight, 0.016, 0.0345, 0.050) * go(.upperLid, 0.92, 1, 1.15), tilt: go(.eyeTilt, -0.008, 0.012, 0.036), topPeak: go(.upperLid, -0.05, -0.12, -0.30), lowPeak: 0.22, corner: 1.25)
            iris = go(.iris, 0.040, 0.053, 0.066)
            irisTall = 1.28 - 0.22 * definition
            // The parts stay there at the lowest setting, too small to see, so that a face keeps its points while it is shaped.
            lash = go(.lashes, 0.05, 1, 2.1)
            tips = go(.lashTips, 0.08, 0.12, 1)
            lower = go(.lowerLashes, 0.03, 0.55, 1.1)
            noseShade = go(.noseShade, 0.03, 0.45, 1)
            lipColor = go(.lipColor, 0, 0.35, 1)
            blush = go(.blush, 0, 0.55, 1)
            glint = go(.highlight, 0.05, 1, 1.7)
            glow = ease(0, 0.35, shape[.highlight])
            let my = 0.164 + go(.mouthLevel, -0.018, 0, 0.036)
            mouth = [go(.mouthWidth, 0.038, 0.055, 0.074), my]
            lipHigh = go(.lips, 0.0032, 0.0052, 0.016)
            lipLow = go(.lips, 0.0036, 0.0085, 0.021)
            noseSize = go(.noseSize, -1, 0, 1)
            noseY = 0.260 + go(.noseLevel, -0.024, 0, 0.055)
            // The loops leave room for full lips and for eyes that are wide open.
            let under = my - 0.050 - max(0, lipLow - 0.0085) * 1.3
            rows = (min(0.046, under - 0.036), under, my, my + 0.052, noseY + 0.012, y - max(0.080, eye.low + 0.048), y, y + max(0.098, eye.high + 0.048))
            let by = y + eye.high + 0.050 + go(.browHeight, -0.022, 0, 0.028), lean = go(.browTilt, -0.022, 0.004, 0.046)
            brow = ([0.050, by - lean], go(.browArch, 0.001, 0.010 + max(0, lean - 0.004) * 0.45, 0.034), [0.232, by + lean * 0.6 - 0.006], go(.browThickness, 0.0060, 0.0135, 0.0200))
        }

        /// Where a place in head units goes when the face is shorter or longer. The neck takes up the difference.
        func lengthened(_ q: V) -> V {
            let top = eye.y - eye.low - 0.015
            guard short != 0, q.y < top, q.y > -0.26 else { return q }
            let t = min(1, (top - q.y) / top), share = q.y >= 0 ? t * t * (3 - t) / 2 : ease(-0.26, 0, q.y)
            return q + V(0, short * share * ease(-0.30, -0.05, q.z), 0)
        }

        /// The outline at rest: height, half the width, front and back.
        private static let outline: [(Double, Double, Double, Double)] = [
            (0, 0.032, 0.274, 0.188), (0.03, 0.068, 0.285, 0.132), (0.07, 0.121, 0.286, 0.068), (0.12, 0.176, 0.288, 0.005), (0.18, 0.223, 0.291, -0.060),
            (0.25, 0.259, 0.298, -0.100), (0.33, 0.286, 0.306, -0.140), (0.42, 0.303, 0.312, -0.160), (0.52, 0.308, 0.330, -0.180), (0.72, 0.270, 0.335, -0.180)]
        /// A smooth curve through one column of the outline.
        private static func along(_ y: Double, _ column: Int) -> Double {
            let o = outline, last = o.count - 1, i = min(max((o.lastIndex { $0.0 <= y } ?? 0), 0), last - 1)
            func v(_ i: Int) -> Double { column == 1 ? o[i].1 : column == 2 ? o[i].2 : o[i].3 }
            func slope(_ i: Int) -> Double { let a = max(i - 1, 0), b = min(i + 1, last); return (v(b) - v(a)) / (o[b].0 - o[a].0) }
            let h = o[i + 1].0 - o[i].0, t = min(1, max(0, (y - o[i].0) / h)), t2 = t * t, t3 = t2 * t
            return v(i) * (2 * t3 - 3 * t2 + 1) + slope(i) * h * (t3 - 2 * t2 + t) + v(i + 1) * (3 * t2 - 2 * t3) + slope(i + 1) * h * (t3 - t2)
        }

        func outlineWidth(at y: Double) -> Double {
            Self.along(y, 1) * (1 + wide / 0.29) + jaw * (jaw < 0 ? 0.050 * exp(-pow((y - 0.185) / 0.130, 2)) : 0.042 * exp(-pow((y - 0.13) / 0.085, 2)) + 0.012 * exp(-pow(y / 0.05, 2))) + cheeks * 0.022 * exp(-pow((y - 0.29) / 0.07, 2))
        }

        /// The head of an anime figure: a round skull, flat cheeks, a small nose and a slim chin. Hardly any relief, so that shading stays calm.
        func head(_ p: V) -> Double {
            let e = eye
            var d = Egg(c: [0, 0.615, -0.045], r: [0.335, 0.385, 0.415]).d(p)
            // The face hangs from the skull as one body, whose outline runs in a single curve from the temple over the cheek to the chin.
            let y = max(p.y, 0.004), low = 1 - ease(0, 0.12, y), side = outlineWidth(at: y)
            let front = Self.along(y, 2) + chin * 0.026 * low, rear = Self.along(y, 3), middle = (front + rear) / 2, deep = (front - rear) / 2
            let n = 2.25, k = pow(pow(abs(p.x) / side, n) + pow(abs(p.z - middle) / deep, n), 1 / n)
            var face = (k - 1) * min(side, deep) * mixd(0.92, 0.66, low)
            face = smax(face, 0.006 - 0.012 * chin - p.y, 0.045)
            face = smax(face, p.y - 0.70, 0.10)
            d = smin(d, face, 0.07)
            // A slim jaw takes the cheek along, or the outline would turn a corner there.
            d = smin(d, Egg(c: [0.173 + 0.012 * cheeks + 0.5 * wide + 0.050 * min(0, jaw), mixd(noseY, e.y, 0.16) - 0.045 * min(0, jaw), 0.180], r: [0.088, 0.108, 0.112 + 0.012 * cheeks]).d(p), 0.105)
            // Shape the front planes before fitting the lids. Keep the ear,
            // jaw outline and closed mouth pocket out of the relief field.
            if definition != 0, p.z > 0.14, p.y > 0.13, p.y < 0.57 {
                let cheek = exp(-pow((p.x - 0.173) / 0.083, 2) - pow((p.y - e.y + 0.076) / 0.054, 2))
                let hollow = exp(-pow((p.x - 0.194) / 0.064, 2) - pow((p.y - 0.221) / 0.056, 2))
                let arch = exp(-pow((p.x - e.x) / 0.13, 2) - pow((p.y - e.y - 0.075) / 0.046, 2))
                d -= definition * ease(0.14, 0.25, p.z) * (0.012 * cheek - 0.008 * hollow + 0.009 * arch)
            }
            // Room around the eyes, and a soft surface that carries the lids.
            d = smax(d, -Egg(c: [e.x, e.y + 0.012, 0.425], r: [0.124, 0.078, 0.122]).d(p), 0.07)
            d = smin(d, simd_length(p - e.ball) - e.radius * 1.045, 0.028)
            // The bridge starts softly between the eyes and ends in a small tip.
            let big = 1 + 0.45 * noseSize
            d = smin(d, Limb(a: [0, noseY + 0.095, 0.292], b: [0, noseY + 0.020, 0.328 + 0.012 * noseSize], ra: 0.012, rb: 0.012 * big).d(p), 0.065)
            d = smin(d, Egg(c: [0, noseY, 0.343 + 0.016 * noseSize], r: V(0.012, 0.012, 0.022) * big).d(p), 0.044)
            if definition > 0 {
                let wing = Egg(c: [0.023 * big, noseY - 0.008, 0.32], r: [0.019, 0.015, 0.026]).d(p)
                d = mixd(d, smin(d, wing, 0.026), definition)
            }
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

    /// What a drawing shows of nose and mouth: a shaded side and a touch of light on the nose, a line under its tip, the line between the lips, and a light on the lower one.
    static func faceMarks(_ shape: Shape, _ levels: Int) -> Piece {
        let u = shape.s.hh, f = shape.face, steps = [4, 8, 14, 22][levels], inside = V(0, shape.s.chin + f.noseY * u, 0)
        var piece = Piece()
        func on(_ x: Double, _ y: Double, _ lift: Double) -> V { hit(shape.head, [x * u, shape.s.chin + y * u, 0], [0, 0, 1], u) + V(0, 0, lift * u) }
        func mark(_ part: Part, _ lift: Double, tone: V? = nil, _ row: (Double) -> (SIMD2<Double>, SIMD2<Double>)) {
            let first = piece.points.count
            ribbon(&piece, (0...steps).map { let (a, b) = row(Double($0) / Double(steps)); return (on(a.x, a.y, lift), on(b.x, b.y, lift)) }, part, from: inside, thick: u * 0.003)
            if let tone { for i in first..<piece.points.count { piece.tones[i] = tone } }
        }
        func lens(_ t: Double) -> Double { max(0.04, (1 - pow(2 * t - 1, 2)).squareRoot()) }
        let big = 1 + 0.35 * f.noseSize, tip = f.noseY
        // The side of the nose away from the light, from the bridge down to the wing.
        mark(.lines, f.noseShade < 0.1 ? -0.006 : 0.0012, tone: [0.93, 0.84, 0.82]) { t in
            // The strip begins where it has a width, or a line as fine as a hair would run up to the eye.
            let from = 0.9 * (1 - f.noseShade), t = mixd(min(from, 0.85), 1, t), y = mixd(f.eye.y - 0.010, tip - 0.010, t), x = mixd(0.013, 0.005, ease(0, 1, t)), wide = (0.0125 + 0.008 * t * t) * big * ease(from, from + 0.45, t) * (1 - 0.75 * ease(0.86, 1, t)) * ease(0, 0.3, f.noseShade) + 0.0002
            return (SIMD2(x, y), SIMD2(x + wide, y))
        }
        // Without shading it is one short stroke that runs back from the tip.
        let bare = 1 - ease(0.05, 0.35, f.noseShade)
        let definition = ease(0.9, 1, f.noseShade)
        mark(.lines, 0.0022 + 0.0008 * definition, tone: [0.30, 0.25, 0.23]) { t in
            let x = mixd(mixd(-0.007, 0.001, bare), mixd(0.021, 0.015, bare), t) * big, y = tip - 0.019 + mixd(0.012 * pow(t, 3), 0.015 * t, bare), half = (0.0017 + definition * 0.0015) * lens(t)
            return (SIMD2(x, y - half), SIMD2(x, y + half))
        }
        // Muting the eye highlights should also soften the white marks on
        // skin and lipstick, while retaining their distinct warm hues.
        let soft = 1 - ease(0.05, 1, f.glint)
        let glint = V.one - V(0.16, 0.54, 0.68) * soft
        let highlight = glint + (V(0.96, 0.48, 0.29) - glint) * max(0, f.definition)
        mark(.glints, bare > 0.95 ? -0.004 : 0.0022, tone: highlight) { t in
            let y = tip + mixd(0.004, 0.022, t), half = (0.0040 - 0.0020 * f.definition) * lens(t) * big * (1 - bare) + 0.0001
            return (SIMD2(-0.004 - half, y), SIMD2(-0.004 + half, y))
        }
        // On painted lips the line is a deep rose that swings up at its ends.
        mark(.mouth, 0.0030, tone: V(0.50, 1, 0.80) + V(0.50, 0, 0) * f.lipColor) { t in
            let s = 2 * t - 1, y = f.mouth.y + 0.0012 + (0.0035 + 0.0030 * f.lipColor) * pow(abs(s), 2.2) - 0.0022 * exp(-pow(s / 0.24, 2)), half = 0.0025 * (0.30 + 0.70 * lens(t)) * (1 - 0.30 * f.lipColor) * (1 + 0.8 * f.lipColor * exp(-pow(s / 0.30, 2))) + 0.0017 * exp(-pow((abs(s) - 0.94) / 0.05, 2))
            return (SIMD2(s * f.mouth.x * 1.08, y - half), SIMD2(s * f.mouth.x * 1.08, y + half))
        }
        mark(.glints, f.lipColor > 0.25 && f.lipLow > 0.011 ? 0.0034 : -0.006, tone: V.one - V(0.41, 0.90, 0.88) * soft) { t in
            let x = mixd(-0.34, 0.16, t) * f.mouth.x, half = f.lipLow * 0.13 * f.lipColor * lens(t) + 0.0001
            return (SIMD2(x, f.mouth.y - f.lipLow * 0.52 - half), SIMD2(x, f.mouth.y - f.lipLow * 0.52 + half))
        }
        return piece
    }

    static func animeEye(_ shape: Shape, _ sign: Double, _ levels: Int) -> EyeParts {
        let u = shape.s.hh, f = shape.face, e = f.eye, around = [12, 24, 36, 56][levels], steps = [8, 14, 24, 36][levels]
        func world(_ q: V) -> V { V(sign * q.x * u, shape.s.chin + q.y * u, q.z * u) }
        var parts = EyeParts()
        /// A disc on the ball, from rings of points around a middle. `tone` goes by the place in shares of the disc.
        func disc(_ piece: inout Piece, _ middle: SIMD2<Double>, _ size: SIMD2<Double>, _ rings: [(share: Double, part: Part)], _ grow: Double, around: Int = around, tone: ((SIMD2<Double>) -> V)? = nil) {
            let first = piece.points.count
            func add(_ share: Double, _ i: Int, _ grow: Double) {
                let t = Double(i) / Double(around) * 2 * .pi, at = SIMD2(cos(t), sin(t)) * share
                if let tone { piece.tones[piece.points.count] = tone(at) }
                piece.points.append(world(e.onBall(middle.x + size.x * at.x, middle.y + size.y * at.y, grow)))
            }
            add(0, 0, grow)
            for ring in rings { for i in 0..<around { add(ring.share, i, grow) } }
            // A back, so that the disc is closed.
            for i in 0..<around { add(rings.last!.share, i, grow - 0.004) }
            add(0, 0, grow - 0.004)
            func at(_ j: Int, _ i: Int) -> Int { first + 1 + j * around + i % around }
            for i in 0..<around {
                piece.faces.append([first, at(0, i), at(0, i + 1)]); piece.parts.append(rings[0].part)
                for j in 1...rings.count { piece.faces.append([at(j - 1, i), at(j, i), at(j, i + 1), at(j - 1, i + 1)]); piece.parts.append(rings[min(j, rings.count - 1)].part) }
                piece.faces.append([first + 1 + (rings.count + 1) * around, at(rings.count, i + 1), at(rings.count, i)]); piece.parts.append(rings.last!.part)
            }
        }
        // The lid throws a cool shadow on the white.
        let tall = (max(e.high, e.low) + abs(e.tilt)) * 1.25, whites = [3, 6, 12, 16][levels]
        disc(&parts.white, .zero, [e.wide, tall], (1...whites).map { (1.12 * Double($0) / Double(whites), .eyeWhites) }, 1) { q in
            let s = min(1, max(-1, q.x)), up = e.top(s), low = e.bottom(s), t = up > low ? (q.y * tall - low) / (up - low) : 1
            let cool = V(1, 1, 1) + (V(0.47, 0.42, 0.66) - 1) * ease(0.64, 0.74, t)
            let edge = ease(0.48, 1, abs(s))
            let shaded = V(0.96, 0.83, 0.80) * (1 - 0.38 * edge) * (1 - 0.61 * ease(0.24, 0.88, t))
            return cool + (shaded - cool) * max(0, f.definition)
        }
        // The iris is deep above and glows below, with fine rays. Its color is the glow, and the tones make the rest from it.
        let iris = SIMD2(f.iris, f.iris * f.irisTall), at = SIMD2(0.002, (e.high - e.low) * 0.30), fan = [12, 28, 60, 84][levels], inner = [2, 5, 12, 18][levels]
        disc(&parts.iris, at, iris, (1...inner).map { (0.92 * Double($0) / Double(inner), .eyes) } + [(1, .irisRims)], 1.004, around: fan) { q in
            let d = simd_length(q), h = q.y, sky = V(0.42, 0.66, 0.90) + V(0.40, 0.26, 0.10) * f.glow, blue = V(0.17, 0.31, 0.62) + V(0.05, 0.17, 0.28) * f.glow, deep = V(0.050, 0.070, 0.22)
            if d > 0.96 { return .one }
            var c = sky + (blue - sky) * ease(-0.50, 0.12, h)
            c += (deep - c) * ease(0.05, 0.55, h)
            c += (V.one - c) * (0.95 * ease(0.40, 0.56, d) * (1 - ease(0.76, 0.90, d)) * ease(0.15, 0.42, -h))
            if fan >= 60 { c += (blue - c) * (0.45 * ease(0.1, 0.9, sin(atan2(q.y, q.x) * Double(fan / 4))) * ease(0.40, 0.55, d) * (1 - ease(0.80, 0.95, d))) }
            if f.definition > 0 {
                // Warm radial fibers under the lid shadow, with a darker outer ring.
                let a = atan2(q.y, q.x)
                let fibers = 0.11 * sin(19 * a + 3 * d) + 0.07 * sin(9 * a - 6 * d)
                let light = (1 - ease(-0.25, 0.47, h)) * (0.52 + fibers)
                let ink = V(0.08, 0.08, 0.14) + V(0.95, 0.79, 0.88) * light
                c += (ink - c) * f.definition
            }
            return c + (V(0.05, 0.07, 0.22) - c) * (ease(0.84, 0.93, d) * (0.65 + 0.35 * ease(-0.6, 0.3, h)))
        }
        let middle = world(e.ball)
        disc(&parts.iris, at, iris, [(0.18, .pupils), (0.36, .pupils)], 1.012)
        do {
            // Seen from the front, the lights lie on the same side in both eyes.
            let g = f.iris * f.glint
            disc(&parts.glint, at + SIMD2(-sign * f.iris * 0.38, iris.y * 0.20), [g * 0.25, g * 0.28], [(0.5, .glints), (1, .glints)], 1.018)
            disc(&parts.glint, at + SIMD2(sign * f.iris * 0.40, -iris.y * 0.38), [g * 0.12, g * 0.14], [(1, .glints)], 1.018)
        }
        /// On the ball, or on the skin where the ball has already sunk into the head.
        func skin(_ x: Double, _ y: Double, _ grow: Double) -> V {
            var q = e.onBall(x, y, grow)
            if abs(x) > e.wide * 0.7 || grow > 1.06 {
                let on = hit(shape.head, [(e.x + x) * u, shape.s.chin + (e.y + y) * u, 0], [0, 0, 1], u).z / u + (grow - 1.03) * 0.16
                q.z = mixd(q.z, max(q.z, on), grow > 1.06 ? 1 : ease(0.7, 0.95, abs(x) / e.wide))
            }
            return world(q)
        }
        // Above: a line that grows toward the outer corner and runs out in a wing, which reaches further and higher with strong lash tips.
        let sweep = ease(0.12, 1, f.tips)
        let above = (0...steps * 2).map { i -> (low: V, high: V) in
            let s = mixd(-0.99, 1.22 + 0.14 * sweep, Double(i) / Double(steps * 2)), on = min(s, 1), out = max(0, s - 1)
            let base = SIMD2(s * e.wide, e.top(on) + out * e.wide * (0.50 + 0.12 * f.lash + 0.25 * sweep))
            let thick = f.lash * (mixd(0.0055, 0.0200, ease(-0.80, 0.70, s)) * ease(-1.10, -0.72, s) * (1 - ease(0.78, 1.24 + 0.14 * sweep, s)) + 0.0002) + min(1, f.lash) * 0.0036 * exp(-pow((s + 0.85) / 0.07, 2))
            return (skin(base.x, base.y - 0.0012, 1.056), skin(base.x + thick * 0.25 * ease(0.2, 1, s), base.y + thick, mixd(1.061, 1.090, ease(-0.98, -0.60, s))))
        }
        ribbon(&parts.upperLash, above, .lashes, from: middle, thick: u * 0.004)
        // A few single lashes at the outside, the last one the longest. At their lowest they hide in the line.
        let single = f.tips
        for (s, long, lean) in [(0.62, 0.015 + 0.007 * sweep, 0.90), (0.80, 0.020 + 0.012 * sweep, 1.08 - 0.06 * sweep), (0.94, 0.023 + 0.017 * sweep, 1.26 - 0.10 * sweep)] {
            let root = SIMD2(s * e.wide, e.top(s) + f.lash * 0.010), way = SIMD2(sin(lean), cos(lean)), across = SIMD2(way.y, -way.x)
            ribbon(&parts.upperLash, (0...4).map { i in
                let t = Double(i) / 4, on = root + way * (long * 1.25 * single * t) + across * (-0.006 * single * t * t), half = across * (0.0085 * single * pow(1 - t, 0.8) + 0.0002)
                return (skin(on.x + half.x, on.y + half.y, 1.062 + 0.02 * t), skin(on.x - half.x, on.y - half.y, 1.063 + 0.02 * t))
            }, .lashes, from: middle, thick: u * 0.003)
        }
        // The fold of the lid runs along above it.
        let fold = (0...steps).map { i -> (low: V, high: V) in
            let t = Double(i) / Double(steps), s = mixd(-0.62, 0.90, t), y = e.top(s) + 0.0070 + max(0.010, f.lash * mixd(0.0055, 0.0200, ease(-0.80, 0.70, s)) * (1 - ease(0.55, 1.30, s))) + 0.0040 * ease(-0.6, 0.9, s), half = 0.0014 * pow(sin(.pi * min(max(t, 0.02), 0.98)), 0.6)
            return (skin(s * e.wide, y - half, 1.076), skin(s * e.wide, y + half, 1.077))
        }
        let creased = parts.upperLash.points.count
        ribbon(&parts.upperLash, fold, .lines, from: middle, thick: u * 0.004)
        for i in creased..<parts.upperLash.points.count { parts.upperLash.tones[i] = [0.46, 0.33, 0.28] }
        // Below: a thin line at the outer half.
        let below = (0...steps).map { i -> (low: V, high: V) in
            let t = Double(i) / Double(steps), s = mixd(-0.45, 0.99, t), y = e.bottom(s), thick = f.lower * (0.0044 * ease(0, 0.85, t)) + 0.0002
            return (world(e.onBall(s * e.wide, y - thick, 1.054)), world(e.onBall(s * e.wide, y + 0.0004, 1.046)))
        }
        ribbon(&parts.lowerLash, below, .lashes, from: middle, thick: u * 0.004)
        // Too small to see, they hide under the skin.
        let lift = 1.0 + 0.074 * ease(0.35, 0.52, f.lower)
        for (s, way) in [(0.60, SIMD2(0.009, -0.014)), (0.82, SIMD2(0.015, -0.012))] {
            let root = SIMD2(s * e.wide, e.bottom(s) - 0.001), across = simd_normalize(SIMD2(-way.y, way.x))
            ribbon(&parts.lowerLash, (0...3).map { i in
                let t = Double(i) / 3, on = root + way * (t * max(0.05, f.lower - 0.1)), half = across * (0.0024 * max(0.05, f.lower - 0.1) * (1 - t) + 0.0002)
                return (skin(on.x - half.x, on.y - half.y, lift), skin(on.x + half.x, on.y + half.y, lift + 0.001))
            }, .lashes, from: middle, thick: u * 0.003)
        }
        return parts
    }
}
