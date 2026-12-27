import Foundation
import simd

/// Cloth that is gathered into folds along an edge, from a few settings: a layered skirt, a frilled collar, cuffs.
/// It is measured on whoever wears it, so one recipe fits every body.
public struct Ruffle: Sendable, Hashable, Codable {
    public enum Place: String, Sendable, CaseIterable, Codable, Identifiable {
        case waist, neck, sleeves, wrists
        public var id: String { rawValue }
        public var title: String { switch self { case .waist: "Skirt"; case .neck: "Collar"; case .sleeves: "Sleeves"; case .wrists: "Cuffs" } }
    }
    public enum Edge: String, Sendable, CaseIterable, Codable, Identifiable {
        case plain, folded, lace
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    public var place: Place
    /// How many strips hang over each other.
    public var layers: Int
    /// 1 is usual for the place: a skirt over the knee, a collar up to the chin, cuffs to the knuckles.
    public var length: Double
    /// How much longer the cloth is than the edge it is gathered to.
    public var fullness: Double
    /// 0 makes many shallow folds, 1 few deep ones.
    public var depth: Double
    /// 1 makes all folds alike.
    public var evenness: Double
    /// 0 falls straight, 1 stands far out.
    public var flare: Double
    /// How much shorter it is in front than behind.
    public var rise: Double
    /// How much of the way around stays open in front, for an overskirt.
    public var opening: Double
    /// How far the cloth runs out into points at its open ends and behind.
    public var points: Double
    /// Which way the short or open side faces, in degrees: 0 is in front, and positive goes to the left of the wearer.
    public var facing: Double
    /// How much of the way around the short part reaches.
    public var spread: Double
    /// How far down a narrow opening begins, as a share of the length.
    public var slit: Double
    /// How much of the length the smooth top layer covers.
    public var top: Double
    /// How far up it starts, from its usual place at 0. 1 is one more length up an arm, or at the ribs for a skirt.
    public var start: Double
    /// Hems that fly up, as in a turn, and how far they lag behind it. Positive goes to the left of the wearer.
    public var lift: Double, swirl: Double
    /// Fine folds that run down from the seam of a skirt, and large uneven waves in the hems, also when nothing flies.
    public var gathers: Double, waves: Double
    /// How much of a puffed sleeve is one smooth shape with a few slanted folds, instead of many that run along the arm.
    public var creases = 0.0
    /// How far up a single layer is split behind, as a share of its length. Its two halves are tails, like those of a coat.
    public var tails = 0.0
    /// How wide a border in the second color runs along every edge.
    public var border = 0.0
    /// How far down the thighs the bloomers reach, where 1 is usual.
    public var bloomersLength = 1.0
    /// How deep the lace hangs below the hem, where 1 is usual.
    public var laceDepth = 1.0
    /// Of two ruffles at one place, the one with the higher number lies over the other. With equal numbers it is the newer one.
    public var over = 0.0
    /// How far a skirt swings behind the motion of the hips, from 0 to 1, and how springy it is.
    public var swing = 0.0, stiffness = 0.35
    /// How large the hearts and clubs of a print are, and how far they alternate between a higher and a lower row.
    public var symbolSize = 1.0, symbolRows = 0.0
    /// Symbols with places of their own. When there are any, the even ones go.
    public var symbols: [Symbol] = []
    public var print: ClothPrint
    public var edge: Edge
    /// A line of stitches above the edge.
    public var isStitched: Bool
    /// Short bloomers under a skirt, so that hips and upper thighs are covered in every pose.
    public var hasBloomers = true
    /// Linear colors of the cloth, and of lace and stitches.
    public var color: SIMD3<Double>, trim: SIMD3<Double>
    public var seed: UInt64
    /// The most triangles it may have. Nil takes as many as suit the body.
    public var triangles: Int?

    public init(_ place: Place, layers: Int? = nil, length: Double = 1, fullness: Double = 2.2, depth: Double? = nil, evenness: Double = 0.6, flare: Double? = nil, rise: Double? = nil, opening: Double = 0, points: Double = 0, facing: Double = 0, spread: Double = 0.72, slit: Double = 0.45, top: Double = 0.4, start: Double = 0, lift: Double = 0, swirl: Double = 0,
                gathers: Double? = nil, waves: Double = 0, print: ClothPrint = .none, edge: Edge? = nil, isStitched: Bool? = nil, color: SIMD3<Double> = [0.80, 0.74, 0.64], trim: SIMD3<Double> = [0.90, 0.83, 0.71], seed: UInt64 = 1, triangles: Int? = nil) {
        self.place = place
        self.layers = layers ?? (place == .waist ? 4 : place == .wrists ? 2 : 1)
        self.length = length
        self.fullness = fullness
        self.depth = depth ?? (place == .waist ? 0.5 : 0.35)
        self.evenness = evenness
        // Collars and cuffs sit close.
        self.flare = flare ?? (place == .waist ? 0.22 : place == .neck ? 0.2 : place == .sleeves ? 0.3 : 0.12)
        self.rise = rise ?? (place == .neck ? 0.2 : 0)
        self.opening = opening
        self.points = points
        (self.facing, self.spread, self.slit, self.top, self.start) = (facing, spread, slit, top, start)
        (self.lift, self.swirl, self.print) = (lift, swirl, print)
        // Swing is asked for by name, so that a script keeps its look.
        (self.gathers, self.waves) = (gathers ?? (place == .waist ? 0.5 : 0), waves)
        self.edge = edge ?? (place == .sleeves ? .plain : .lace)
        self.isStitched = isStitched ?? (place != .sleeves)
        self.color = color
        self.trim = trim
        self.seed = seed
        self.triangles = triangles
    }

    private enum CodingKeys: String, CodingKey {
        case place, layers, length, fullness, depth, evenness, flare, rise, opening, points, facing, spread, slit, top, start, lift, swirl, gathers, waves, creases, laceDepth, bloomersLength, tails, border, over, swing, stiffness, symbolSize, symbolRows, symbols, print, edge, isStitched, hasBloomers, color, trim, seed, triangles
    }
    /// Settings that came later may be missing in a project. They are off there, so that its cloth stays as it was.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(Place.self, forKey: .place), layers: try c.decode(Int.self, forKey: .layers), length: try c.decode(Double.self, forKey: .length), fullness: try c.decode(Double.self, forKey: .fullness),
                  depth: try c.decode(Double.self, forKey: .depth), evenness: try c.decode(Double.self, forKey: .evenness), flare: try c.decode(Double.self, forKey: .flare), rise: try c.decode(Double.self, forKey: .rise),
                  opening: try c.decode(Double.self, forKey: .opening), points: try c.decode(Double.self, forKey: .points), facing: try c.decodeIfPresent(Double.self, forKey: .facing) ?? 0, spread: try c.decodeIfPresent(Double.self, forKey: .spread) ?? 0.72,
                  slit: try c.decodeIfPresent(Double.self, forKey: .slit) ?? 0.45, top: try c.decodeIfPresent(Double.self, forKey: .top) ?? 0.4, start: try c.decodeIfPresent(Double.self, forKey: .start) ?? 0, lift: try c.decodeIfPresent(Double.self, forKey: .lift) ?? 0,
                  swirl: try c.decodeIfPresent(Double.self, forKey: .swirl) ?? 0, gathers: try c.decodeIfPresent(Double.self, forKey: .gathers) ?? 0, waves: try c.decodeIfPresent(Double.self, forKey: .waves) ?? 0,
                  print: try c.decodeIfPresent(ClothPrint.self, forKey: .print) ?? .none, edge: try c.decode(Edge.self, forKey: .edge), isStitched: try c.decode(Bool.self, forKey: .isStitched), color: try c.decode(SIMD3<Double>.self, forKey: .color),
                  trim: try c.decode(SIMD3<Double>.self, forKey: .trim), seed: try c.decode(UInt64.self, forKey: .seed), triangles: try c.decodeIfPresent(Int.self, forKey: .triangles))
        over = try c.decodeIfPresent(Double.self, forKey: .over) ?? 0
        (creases, laceDepth) = (try c.decodeIfPresent(Double.self, forKey: .creases) ?? 0, try c.decodeIfPresent(Double.self, forKey: .laceDepth) ?? 1)
        (bloomersLength, tails) = (try c.decodeIfPresent(Double.self, forKey: .bloomersLength) ?? 1, try c.decodeIfPresent(Double.self, forKey: .tails) ?? 0)
        border = try c.decodeIfPresent(Double.self, forKey: .border) ?? 0
        (swing, stiffness) = (try c.decodeIfPresent(Double.self, forKey: .swing) ?? 0, try c.decodeIfPresent(Double.self, forKey: .stiffness) ?? 0.35)
        (symbolSize, symbolRows) = (try c.decodeIfPresent(Double.self, forKey: .symbolSize) ?? 1, try c.decodeIfPresent(Double.self, forKey: .symbolRows) ?? 0)
        symbols = try c.decodeIfPresent([Symbol].self, forKey: .symbols) ?? []
        // Before there were any, a lining did the same.
        hasBloomers = try c.decodeIfPresent(Bool.self, forKey: .hasBloomers) ?? true
    }

    /// The settings that are numbers, with their limits, for scripts, agents and the panel alike.
    public static let numbers: [(key: String, title: String, path: WritableKeyPath<Ruffle, Double> & Sendable, range: ClosedRange<Double>, help: String)] = [
        ("length", "Length", \.length, 0.3...2, "How long it is, where 1 is usual for the place."),
        ("fullness", "Fullness", \.fullness, 1.1...4, "How many times longer the cloth is than the edge it is gathered to. More gives more folds."),
        ("depth", "Fold Depth", \.depth, 0...1, "How deep each fold is. Deeper folds are also wider and fewer."),
        ("evenness", "Evenness", \.evenness, 0...1, "0 lets folds differ in width, depth and height. 1 makes them all alike."),
        ("flare", "Flare", \.flare, 0...1, "0 hangs straight down, 1 stands far out."),
        ("rise", "Shorter in Front", \.rise, 0...0.8, "How much shorter it is in front than behind."),
        ("opening", "Open in Front", \.opening, 0...0.92, "How much of the way around stays open in front, for an overskirt. Near the end only a ribbon is left, opposite to the open side."),
        ("points", "Points", \.points, 0...1, "How far the cloth runs out into points at its open ends and behind."),
        ("facing", "Short Side Faces", \.facing, -180...180, "Which way the short or open side faces, in degrees. 0 is in front, positive goes to the left of the wearer."),
        ("slit", "Slit Starts", \.slit, 0...0.9, "Where a narrow opening begins on its way down, as a share of the length. Layers above it are closed. An opening from 0.3 on is open from the top."),
        ("spread", "Width of Short Side", \.spread, 0.15...1, "How much of the way around the short part reaches. Small values make a slit."),
        ("top", "Smooth Top", \.top, 0.15...0.8, "How much of the length the smooth top layer covers, when there are several layers."),
        ("start", "Starts Higher", \.start, -0.5...3, "How far up it starts, in lengths of a cuff for cuffs. 0 is the usual place. Below 0 a collar sits lower, on the collar of the blouse."),
        ("lift", "Lift", \.lift, 0...1, "Lets the hems fly up, as in a turn."),
        ("swirl", "Swirl", \.swirl, -1...1, "How far the hems lag behind in a turn. Positive goes to the left of the wearer."),
        ("gathers", "Gathers", \.gathers, 0...1, "Fine folds that run down from the seam of a skirt or overskirt, and into a puffed sleeve from both its seams. 0 leaves the cloth smooth there."),
        ("creases", "Diagonal Folds", \.creases, 0...1, "Turns a puffed sleeve into one smooth puff with a few slanted folds that start at the shoulder and the elbow. 0 lets all folds run along the arm."),
        ("waves", "Waves", \.waves, 0...1, "Large, uneven waves in the hems of a skirt or overskirt, with edges that curl up and show the inside."),
        ("laceDepth", "Lace Depth", \.laceDepth, 0.2...1.5, "How deep the lace hangs below the hem, where 1 is usual. Its pattern gets finer or coarser with it. For no lace, choose another edge."),
        ("bloomersLength", "Bloomers Length", \.bloomersLength, 0.8...1.9, "How far down the thighs the bloomers under a skirt reach, where 1 is usual. Longer ones cover more when a skirt flies up."),
        ("tails", "Split Behind", \.tails, 0...0.9, "Splits a single layer behind into two tails, like those of a coat: how far up the split goes. Points then gives each tail one tip."),
        ("border", "Border", \.border, 0...1, "How wide a border in the second color runs along the hem, and along the open edges of a coat or an overskirt. 0 leaves it out."),
        ("over", "Lies Over", \.over, 0...9, "Of two ruffles at one place, the one with the higher number lies over the other. With equal numbers the newer one does."),
        ("swing", "Swing", \.swing, 0...1, "For skirts: how far they swing behind the hips in moves and settle afterwards. The front stays down. What lies over a skirt goes with it. At 0 they only follow the legs."),
        ("stiffness", "Stiffness", \.stiffness, 0...1, "For skirts that swing: from loose and slow to springy and quick."),
        ("symbolSize", "Symbol Size", \.symbolSize, 0.5...1.4, "How large printed hearts, clubs and diamonds are. 1 is the usual size."),
        ("symbolRows", "Symbol Rows", \.symbolRows, 0...1, "0 prints hearts, clubs and diamonds at one height. Higher values alternate them between two rows and set them closer together.")
    ]

    /// What has to change before it can be made, in words.
    public var problem: String? {
        guard (1...8).contains(layers) else { return "A ruffle has 1 to 8 layers." }
        for setting in Self.numbers where !setting.range.contains(self[keyPath: setting.path]) {
            return "\(setting.title) goes from \(setting.range.lowerBound.formatted()) to \(setting.range.upperBound.formatted())."
        }
        guard symbols.count <= 60, symbols.allSatisfy(\.isValid) else { return "There can be up to 60 symbols, with angles from -180 to 180, heights from 0 to 1 and sizes from 0.3 to 2." }
        let tiers = place == .sleeves ? 1 : layers
        if let symbol = symbols.first(where: { $0.tier > tiers }) { return "There is a symbol on tier \(symbol.tier), but only \(tiers == 1 ? "1 tier" : "\(tiers) tiers")." }
        guard triangles ?? 1 > 0 else { return "The limit has to be at least 1 triangle." }
        guard color.isFinite, trim.isFinite, min(color.min(), trim.min()) >= 0, max(color.max(), trim.max()) <= 1 else { return "Color values go from 0 to 1." }
        return nil
    }
}

/// The edge that cloth is gathered to, as a ring around an axis, and the shape it hangs over.
struct RuffleRing {
    typealias V = SIMD3<Double>
    static let bins = 72
    /// Where it starts, where the cloth goes from there, and two directions square to that. `front` is where angles start.
    var center: V, way: V, front: V, side: V
    /// How far out the cloth has to lie at each step down and each angle, and how far apart the steps are.
    var levels: [[Double]], step: Double

    func direction(_ angle: Double) -> V { front * cos(angle) + side * sin(angle) }

    func radius(_ angle: Double, _ down: Double) -> Double {
        let a = (angle / (2 * .pi) - (angle / (2 * .pi)).rounded(.down)) * Double(Self.bins), i = Int(a) % Self.bins, j = (i + 1) % Self.bins, t = a - a.rounded(.down)
        let d = max(0, min(Double(levels.count - 1), down / step)), k = min(Int(d), max(0, levels.count - 2)), s = levels.count > 1 ? d - Double(k) : 0
        func at(_ k: Int) -> Double { levels[k][i] * (1 - t) + levels[k][j] * t }
        return at(k) * (1 - s) + (s > 0 ? at(k + 1) * s : 0)
    }

    /// The outline of surfaces where a plane cuts them, as the farthest distance at each angle.
    static func outline(_ parts: [(points: [V], faces: [[Int]])], at center: V, way: V, front: V, side: V, within limit: Double) -> [Double]? {
        var far = [Double](repeating: 0, count: bins)
        for part in parts {
            let high = part.points.map { simd_dot($0 - center, way) }
            for face in part.faces {
                var cut = [V]()
                for k in face.indices {
                    let i = face[k], j = face[(k + 1) % face.count]
                    guard high[i] * high[j] < 0 || high[i] == 0 else { continue }
                    cut.append(part.points[i] + (high[i] == 0 ? .zero : (part.points[j] - part.points[i]) * (high[i] / (high[i] - high[j]))) - center)
                }
                guard cut.count > 1 else { continue }
                for n in 0...8 {
                    let p = cut[0] + (cut[1] - cut[0]) * (Double(n) / 8), x = simd_dot(p, front), y = simd_dot(p, side), size = (x * x + y * y).squareRoot()
                    guard size < limit else { continue }
                    let bin = Int(((atan2(y, x) / (2 * .pi) + 1) * Double(bins)).rounded()) % bins
                    far[bin] = max(far[bin], size)
                }
            }
        }
        let known = far.indices.filter { far[$0] > 0 }
        guard known.count > 5 else { return nil }
        // Angles that no edge crossed lie between their neighbors.
        for i in far.indices where far[i] == 0 {
            let after = (1...bins).first { known.contains((i + $0) % bins) }!, before = (1...bins).first { known.contains((i - $0 + bins * 2) % bins) }!
            let a = far[(i - before + bins * 2) % bins], b = far[(i + after) % bins]
            far[i] = -(a + (b - a) * Double(before) / Double(before + after))
        }
        return far.map(abs)
    }

    /// The farthest of each place and its neighbors.
    static func wide(_ ring: [Double], _ reach: Int) -> [Double] { ring.indices.map { i in (-reach...reach).map { ring[(i + $0 + bins) % bins] }.max()! } }

    static func soft(_ ring: [Double], _ rounds: Int) -> [Double] {
        var ring = ring
        for _ in 0..<rounds {
            let old = ring
            for i in ring.indices { ring[i] = max(old[i], (old[(i + bins - 1) % bins] + old[i] * 2 + old[(i + 1) % bins]) / 4) }
        }
        return ring
    }
}

extension Ruffle {


    typealias V = SIMD3<Double>

    /// Cloth with marks for its picture: how far along and how far down each corner lies, in widths of the lace.
    struct Cloth { var garment = FittedGarment(), marks = [[SIMD2<Float>]](), shades = [[Float]]()
        /// Where the points of the bloomers begin.
        var lining = Int.max
        /// Visible points near the waist and how freely they follow the skirt underneath.
        fileprivate var waistband = [(index: Int, free: Double)]()
        /// The points of the body that lie below the bloomers, with every face around them.
        var covered = Set<UInt64>()
    }

    /// How finely the cloth is made: corners in one fold, rows in the ruffled part, and whether hems and stitches are shaped.
    struct Detail {
        var sides: Int, rows: [Double], isFine: Bool
        /// From fine to coarse. The fourth and fifth are for detailed bodies in games: they save rows before they save the points that keep a hem round.
        static let all = [Detail(sides: 12, rows: [0.24, 0.50, 0.76], isFine: true), Detail(sides: 8, rows: [0.24, 0.50, 0.76], isFine: true), Detail(sides: 6, rows: [0.35, 0.70], isFine: true),
                          Detail(sides: 6, rows: [0.5], isFine: false), Detail(sides: 6, rows: [], isFine: false),
                          Detail(sides: 4, rows: [0.35, 0.70], isFine: false), Detail(sides: 4, rows: [0.5], isFine: false), Detail(sides: 3, rows: [], isFine: false)]
    }

    /// The strips of one ring. `height` is how tall the figure is, and `pull` tells which bones move a place.
    func strips(on ring: RuffleRing, drop: Double, height: Double, detail: Detail, facing: Double = 0, salt: UInt64 = 0, close: RuffleRing? = nil, pull: (_ place: V, _ angle: Double, _ down: Double) -> VertexSkinInfluence) -> Cloth {
        var made = FittedGarment(), marks = [[SIMD2<Float>]](), shades = [[Float]](), state = (seed &+ salt &* 7919) &* 0x9E37_79B9_7F4A_7C15 | 1
        var waistband = [(index: Int, free: Double)]()
        let band = height * 0.03
        func next() -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(state >> 11) / Double(1 << 53) * 2 - 1
        }
        func ease(_ t: Double) -> Double { let t = max(0, min(1, t)); return t * t * (3 - 2 * t) }
        let puffs = place == .sleeves ? self.layers : 1, layers = place == .sleeves ? 1 : self.layers
        let loose = 1 - evenness, isOpen = opening > 0.001, isFine = detail.isFine, sides = place == .sleeves && isFine && gathers > 0.01 ? (detail.sides >= 12 ? 20 : detail.sides >= 8 ? 15 : 10) : detail.sides, reach = (1 - opening) * 2 * .pi, from = facing + opening * .pi, isPuff = place == .sleeves
        let isTailed = tails > 0.001 && place == .waist && self.layers == 1
        /// How far down a place is, when the front is shorter or the cloth ends in points.
        func scale(_ angle: Double) -> Double {
            let away = abs(atan2(sin(angle - facing), cos(angle - facing))) / .pi
            var share = 1 - rise * ease(1 - away / spread)
            if points > 0, isTailed {
                // One tip on each tail, a little beside the split.
                share *= 1 - points * (away > 0.84 ? 0.6 * (away - 0.84) / 0.16 : 0.45 * (0.84 - away) / 0.84)
            } else if points > 0 {
                // One point at each open end, and one on each side behind.
                let along = isOpen ? max(0, (away - opening) / max(1 - opening, 1e-6)) : away, wave = abs((along * 1.5).truncatingRemainder(dividingBy: 1) - 0.5) * 2
                share *= 1 - points * 0.42 * (1 - pow(wave, 1.4))
            }
            return share
        }
        // The first layer is the longest and hangs smoothly. The others look out under it.
        // Through a slit the inside of the back can be seen. There each layer reaches up far enough to hide the hem above it.
        let first = layers == 1 ? drop : drop * top, step = layers == 1 ? drop : (drop - first) / Double(layers - 1)
        let isSplit = isOpen, (all0, from0) = (reach, from)
        for layer in 0..<layers {
            let end = first + Double(layer) * step, start = layer == 0 ? 0 : max(0, end - step * (1.55 + 0.6 * waves + (isSplit && layers > 1 ? 0.75 : 0))), long = end - start, ruffled = isPuff ? long : min(long, layer == 0 && layers > 1 ? max(step * 1.4, long * 0.6) : step * 1.5)
            let isOverskirt = place == .waist && layers == 1
            // Layers that end above a slit are closed.
            let isOpen = isSplit && (opening >= 0.3 || end > drop * (slit + 0.02) || layers == 1), reach = isOpen ? all0 : 2 * .pi, from = isOpen ? from0 : facing
            // The folds get as deep as asked for, and as many as it takes to use up the cloth.
            let half = min(ruffled, drop * (isPuff ? 0.24 : isOverskirt ? 0.17 : place == .waist ? 0.24 : 1)) * (0.13 + 0.34 * depth), steep = Self.steepness(for: fullness)
            // Large folds need more corners than small ones to stay round.
            let isLarge = place == .waist && layers > 1 && depth > 0.6 && detail.sides >= 8, sides = isLarge ? Int((Double(sides) * (0.13 + 0.34 * depth) / 0.30 * max(1, (fullness / 3).squareRoot()) / 2).rounded()) * 2 : isTailed && detail.sides >= 8 ? sides * 2 : sides
            // The faces look away from the axis, whichever way the cloth goes.
            let isTurned = simd_dot(simd_cross(ring.front, ring.side), ring.way) > 0
            var around = 0.0
            for k in 0..<72 {
                let a = from + Double(k) / 72 * reach, b = from + Double(k + 1) / 72 * reach
                around += simd_distance(ring.direction(a) * ring.radius(a, end * scale(a)), ring.direction(b) * ring.radius(b, end * scale(b)))
            }
            let slanted = isPuff ? creases : 0, folds = slanted > 0.3 ? 7 : max(isOpen ? 3 : 7, min(90, Int((around * steep / (2 * .pi * half)).rounded()))), columns = folds * sides + (isOpen ? 1 : 0)
            func each(_ size: Double, _ middle: Double = 0) -> [Double] { (0..<folds).map { _ in middle + next() * size } }
            // Folds differ in width, in depth, in how far up they reach, in which way they lean and in how low they hang.
            let widths = each(0.62 * loose, 1), all = widths.reduce(0, +), sizes = widths.map { $0 * (1 + next() * 0.25 * loose) }
            let ups = each(isOverskirt || layer > 0 ? 0.08 * loose : 0.24 * loose, isOverskirt || layer > 0 ? 0.06 : 0.22), leans = each(0.22 * loose), lows = each(loose)
            var starts = [0.0]
            for width in widths { starts.append(starts.last! + width / all) }
            let turn = isOpen ? 0 : next() * .pi
            func between(_ list: [Double], _ x: Double) -> Double {
                // Folds meet in the hollows, so the values change there.
                let i = Int(x) % folds, t = x - x.rounded(.down), near = t < 0.5 ? (i + folds - 1) % folds : (i + 1) % folds, far = abs(t - 0.5)
                return list[i] * (1 - ease(far * 2) * 0.5) + list[near] * ease(far * 2) * 0.5
            }
            // Fine gathers run down from the seam and end at different heights, and into a puff from both of its seams. They need corners of their own.
            let ripple = (place == .waist && layer == 0 || isPuff) && isFine && sides >= 6 ? gathers : 0, ripples = isPuff ? 5 : 2
            let reaches = (0..<(folds * ripples)).map { _ in 0.55 + abs(next()) * 0.9 }
            /// How much of a gather is left at a place: its strength, and where it lies between two hollows.
            func gather(_ x: Double, _ t: Double) -> (size: Double, wave: Double) {
                guard ripple > 0 else { return (0, 0) }
                let along = x * Double(ripples), i = Int(along) % reaches.count
                if isPuff {
                    // Those that come from below lie elsewhere than those from above.
                    let place = pow(max(0, min(1, t)), puffs > 1 ? 1.25 : 1) * Double(puffs), f = min(place - place.rounded(.down), 1), isLow = f > 0.5, near = (isLow ? 1 - f : f) * long / Double(puffs), own = reaches[isLow ? (i * 7 + 3) % reaches.count : i]
                    let left = max(0, 1 - near / max(1e-9, long / Double(puffs) * 0.5 * own * (0.6 + 0.5 * ripple)))
                    return (ripple * 0.55 * ease(near / (drop * 0.03)) * pow(left, 0.7 + 2.3 * slanted), (along - along.rounded(.down)) * 2 * .pi)
                }
                let far = t * long / max(1e-9, min(long, drop * 0.5) * reaches[i] * (0.75 + 0.5 * ripple))
                return (ripple * ease(t * long / (drop * 0.03)) * pow(max(0, 1 - far), 0.55), (along - along.rounded(.down)) * 2 * .pi)
            }
            /// Slanted folds of a smooth puff. Each starts at one of its two seams, and gets shallower on its way around the arm.
            struct Crease { var puff: Int, isLow: Bool, from: Double, turn: Double, run: Double, wide: Double, deep: Double }
            var creased = [Crease]()
            if slanted > 0 {
                for puff in 0..<puffs { for isLow in [false, true] {
                    let count = puff == 0 ? 7 : 5, first = next() * .pi, way: Double = isLow ? -1 : 1
                    for n in 0..<count {
                        creased.append(Crease(puff: puff, isLow: isLow, from: first + (Double(n) + next() * 0.28) / Double(count) * 2 * .pi, turn: way * (0.95 + next() * 0.35) * (n % 4 == 3 ? -0.7 : 1),
                                              run: n % 2 == 0 ? 0.78 + next() * 0.14 : 0.42 + next() * 0.12, wide: 0.44 + next() * 0.10, deep: n % 2 == 0 ? 1.1 + next() * 0.2 : 0.7 + next() * 0.2))
                    }
                } }
            }
            /// How far a slanted fold moves the cloth in or out at a place, where 1 is the deepest, and how dark its hollow is.
            func crease(_ angle: Double, _ t: Double) -> (out: Double, dark: Double) {
                guard !creased.isEmpty else { return (0, 0) }
                let place = pow(max(0, min(1, t)), puffs > 1 ? 1.25 : 1) * Double(puffs), now = min(Int(place), puffs - 1), f = place - Double(now)
                var out = 0.0, dark = 0.0
                for one in creased where one.puff == now {
                    let q = (one.isLow ? 1 - f : f) / one.run
                    guard q > 0, q < 1 else { continue }
                    let off = angle - one.from - one.turn * q, d = atan2(sin(off), cos(off)) / (one.wide * (1 - 0.72 * q)) * (one.turn > 0 ? 1 : -1), size = one.deep * ease(q / 0.07) * pow(1 - q, 0.5)
                    // Wide at the seam and running out to a point: a sharp hollow, with a round lip on the side that hangs over it.
                    let hollow = exp(-abs(d) * (d > 0 ? 3.4 : 1.6))
                    out += size * (0.7 * exp(-pow((d - 0.95) / 0.6, 2)) - hollow)
                    // Its shadow has one crisp edge, at the lip.
                    dark = max(dark, min(1, size * 1.5) * (d > 0 ? exp(-d * 5) : exp(d * 2.4)))
                }
                return (out * slanted, min(1, dark) * slanted)
            }
            let turnedLeft = simd_dot(ring.front, simd_cross(ring.side, ring.way)) > 0 ? -1.0 : 1
            /// Around a symbol that was placed, narrow folds join into a broad one, on which it lies whole.
            struct Calm { var k: Int, t: Double, left: Double, right: Double, tall: Double }
            var calms = [Calm]()
            func calm(_ k: Int, _ t: Double) -> (here: Double, column: Double) {
                var here = 0.0, column = 0.0
                for calm in calms {
                    var d = Double(k - calm.k)
                    if !isOpen { d -= (d / Double(columns)).rounded() * Double(columns) }
                    let aside = 1 - ease((abs(d) / max(1, d < 0 ? calm.left : calm.right) - 1) / 0.45)
                    guard aside > 0 else { continue }
                    let along = (t - calm.t) / calm.tall
                    column = max(column, aside)
                    here = max(here, aside * max(1 - ease((abs(along) - 1) / 0.6), along > 0 ? 0.3 : 0))
                }
                return (here, column)
            }
            /// Above a symbol on the next layer, the hem swings up to show it.
            let shown = print.hasFigures ? symbols.filter { $0.tier == layer + 2 } : []
            func arch(_ angle: Double) -> Double {
                shown.map { symbol in
                    let d = angle - symbol.angle / 180 * .pi * turnedLeft, radius = 0.066 * drop * symbol.size, wide = radius * 2.2 / max(ring.radius(angle, end), 1e-9)
                    return min(step * 0.5, radius * 1.9) * (1 - ease(abs(atan2(sin(d), cos(d))) / wide))
                }.max() ?? 0
            }
            /// Cloth that flies lies almost flat, and its folds stand up from it wherever it goes. Pushed outward as on cloth that hangs, they would run along it and cut its edge into teeth.
            func spot(_ k: Int, _ t: Double, lift rise: Double = 0, more: Double = 0) -> (V, Double, Double) {
                let place = laid(k, t, lift: rise, more: more)
                guard lift > 0 || swirl != 0 || waves > 0, !isPuff else { return place }
                let line = laid(k, t, more: more, isSmooth: true).0, before = laid(k, t - 0.03, more: more, isSmooth: true).0, way = line - before
                let x = Double(k) / Double(sides), t0 = min(t, 1), out = simd_normalize(line - ring.center - ring.way * simd_dot(line - ring.center, ring.way)), along = SIMD2(simd_dot(way, out), simd_dot(way, ring.way)), long = simd_length(along)
                guard long > 1e-9 else { return place }
                let fold = folded(k, t), fine = gather(min(x, Double(folds) - 1e-9), t0), still = calm(k, t0).here, tall = fold.size * ((1 - cos(fold.wave)) * (1 - still) + 1.7 * still) + rise + fine.size * height * 0.0055 * (1 - cos(fine.wave)) * (1 - still), dip = fold.size * 0.40 * cos(fold.wave) * scale(place.1) * (1 - still)
                // They go below the cloth as well where it flies, or gaps would open between the layers. At the seam it hangs, and coarse cloth stands up less, because it has few points to stay closed with.
                let normal = SIMD2(along.y, -along.x) / long, move = normal * 0.7 * (tall - fold.size * 0.3 * max(0, along.x / long)) - along / long * dip, free = ease((place.2 - drop * 0.12) / (drop * 0.25)) * (isFine ? 1 : 0.5)
                return (place.0 + (line + out * move.x + ring.way * move.y - place.0) * free, place.1, place.2)
            }
            func folded(_ k: Int, _ t: Double) -> (size: Double, wave: Double, grown: Double) {
                let x = Double(k) / Double(sides), i = min(Int(x), folds - 1), wave = (x - Double(i)) * 2 * .pi, t0 = max(0, min(t, 1)), at = isOpen ? min(x, Double(folds) - 1e-9) : x
                let soft = layer == 0 && place == .waist ? 0.34 : 0.06
                let up = 1 - ruffled / long + between(ups, at) * ruffled / long, grown = isPuff ? { let s = Self.puff(t0, puffs); return pow(s, 0.5) * (1 - 0.62 * pow(s, 3)) * (1 - 0.94 * slanted) }() : pow(ease((t0 - up) / (1 - up)), 0.85) * (1 - soft) + soft * t0
                // Folds of a single layer that flies get flatter toward its end, which is what makes a ribbon of it.
                let flat = place == .waist && layers == 1 ? 1 - (0.6 + 0.3 * waves) * min(1, lift * 1.6) * ease((t0 - 0.45) / 0.55) : 1
                return (half * between(sizes, at) * grown * flat, wave, grown * flat)
            }
            /// The column at the middle behind, where a split runs down beside it.
            let halved: Int? = isTailed ? (0..<(isOpen ? columns - 1 : columns)).min { a, b in
                func far(_ k: Int) -> Double { let x = (Double(k) + 0.5) / Double(sides), i = min(Int(x), folds - 1), d = from + (starts[i] + (starts[i + 1] - starts[i]) * (x - Double(i))) * reach + turn - facing - .pi; return abs(atan2(sin(d), cos(d))) }
                return far(a) < far(b)
            } : nil
            /// How far the tails are apart at a place, from the start of the split.
            func parted(_ t: Double) -> Double { isTailed ? ease((t - 1 + tails) / 0.7) * 0.16 : 0 }
            func laid(_ k: Int, _ t: Double, lift rise: Double = 0, more: Double = 0, isSmooth: Bool = false) -> (V, Double, Double) {
                let x = Double(k) / Double(sides), i = min(Int(x), folds - 1), t0 = max(0, min(t, 1))
                let plain = from + (starts[i] + (starts[i + 1] - starts[i]) * (x - Double(i))) * reach + turn, at = isOpen ? min(x, Double(folds) - 1e-9) : x
                // A narrow opening is closed at the top and widens on its way down, so that the hips stay covered.
                // The front edges of a coat begin near each other at the waist and sweep to the sides.
                let middle = facing + .pi, depth0 = (layer == 0 ? long * t0 : end - step * 0.5) / drop, apart = isTailed ? 0.2 + 0.8 * pow(sin(min(1, t0 * 1.1) * .pi / 2), 1.2) : max(ease((depth0 - slit) / 0.35), min(1, (opening - 0.15) / 0.15))
                let plain0 = isOpen ? middle + (plain - middle) * (1 - opening * apart) / (1 - opening) : plain, split = halved.map { half -> Double in let d = atan2(sin(plain0 - middle), cos(plain0 - middle)); return (k > half && d > -1 || d > 1 ? 1.0 : -1) * parted(t0) * (1 - abs(d) / .pi) } ?? 0, base = plain0 + split
                // They run out toward the seam. On the first layer soft folds go all the way up.
                let (size, wave, grown) = folded(k, t), push = isSmooth ? 0 : size, still = calm(k, t0)
                // The corners at an opening are round.
                let end = isOpen ? max(0, 1 - min(x, Double(folds) - x) / 1.1) : 0
                // The top of a layer rises along below the one above, but never past the seam.
                let raised = isOverskirt ? 0 : step * 0.55 * end * end + arch(base)
                let far = scale(base), down = (start + long * t - raised * t - min(raised, start) * (1 - t) + between(lows, at) * ruffled * 0.09 * t0 - push * 0.40 * cos(wave) * (1 - still.here)) * far + more
                // Upper strips lie on lower ones, and the inside of a fold rests on what is below it.
                let fine = gather(min(x, Double(folds) - 1e-9), t0)
                let flat = ring.radius(base, max(0, down)) + height * 0.003 + push * ((1 - cos(wave)) * (1 - still.here) + 1.7 * still.here) + (isPuff ? 0 : half * (layer < layers - 1 ? 0.6 : 0.3) * ease(t0 * 1.5)) + rise + (isSmooth ? 0 : fine.size * height * 0.0055 * (1 - cos(fine.wave)) * (1 - still.here)) + (slanted > 0 ? max(-0.75 * height * 0.062 * flare * pow(Self.puff(t0, puffs), 0.6), crease(base, t0).out * height * 0.017) : 0)
                // Open ends curl outward and back.
                let curl = end * end * t0 * t0 * half * 0.5, back = (x < Double(folds) / 2 ? 1.0 : -1) * curl * 0.4
                let out = flat + curl
                // The crest is wider than its foot, so that the hem swings in curves and shows the inside.
                let aside = size * grown * (0.75 + 0.5 * t0 * t0) * (Self.bulge * sin(2 * wave) + between(leans, at) * (1 - cos(wave))) * (1 - still.here) + back
                /// However far it flares and flies, a layer swings out only so far, the first one least of all, and stays outside of the body.
                func held(_ flown: Double, _ low: Double, _ turned: Double, rolled: Double = 0) -> (V, Double, Double) {
                    guard let close else { return (ring.center + ring.way * low + ring.direction(turned) * flown, base, down) }
                    let seam = close.radius(base, 0), far = hypot(flown - seam, low), now = atan2(flown - seam, low), most = isOverskirt ? 1.3 : 0.5 + 0.5 * Double(layer) / Double(max(1, layers - 1)), free = most * 0.7
                    let kept = now > free ? free + (most - free) * tanh((now - free) / (most - free)) : now, angle = now + (kept - now) * ease(down / (drop * 0.12)), y = far * cos(angle)
                    return (ring.center + ring.way * y + ring.direction(turned) * (max(seam + far * sin(angle), min(flown, close.radius(base, max(0, y)) + height * 0.002)) + rolled), base, down)
                }
                guard lift > 0 || swirl != 0 || waves > 0 else { return held(out, down, base + aside / max(out, 1e-9)) }
                // In a turn each hem flies out on a bow, rolls up and down, and lags behind the hips.
                let far1 = max(0, down) / drop, bow = lift * 1.05 * ease(far1 * 1.1), seam = ring.radius(base, 0), wide = out - seam
                let wavy = max(lift, waves * (isOverskirt ? 1 : 0.35)), roll = wavy * drop * 0.11 * ease(far1) * (sin(base * 3 + Double(layer) * 1.7 + Double(seed)) + 0.8 * sin(base * 6 + Double(layer) * 2.9))
                // The last part of each layer curls up in some places and dips in others.
                let c = isOverskirt ? 0 : pow(ease((t0 - 0.4) / 0.6), 1.5) * (1 - 0.8 * still.column), bend = 0.45 + 0.75 * sin(base * 5 + Double(layer) * 2.3 + Double(seed)) + 0.45 * waves * sin(base * 8 + Double(layer) * 1.1 + Double(seed) * 2), tip = wavy * min(long, drop * 0.4) * c * bend * (layer == 0 && layers > 1 ? 1 - 0.7 * waves : 1)
                // A single layer flies as a ribbon: it gets narrow and runs in waves.
                let ribbon = isOverskirt ? wavy * ease(far1 * 1.2) : 0, narrow = isOverskirt ? lift * ease(far1 * 1.2) : 0, wave1 = far1 * 7.5 + Double(seed) * 1.3 + (base - middle) * 0.6, sway = drop * 0.17 * ribbon * pow(far1, 0.8)
                let flown = seam + wide * cos(bow) + down * sin(bow) * 0.82 + tip * 0.45 + sway * 0.6 * cos(wave1), low = down * cos(bow) - wide * sin(bow) * 0.35 + roll - tip + sway * 1.3 * sin(wave1)
                // Its end rolls up in a long, soft curl, here more and there less.
                let rolled = isOverskirt ? min(1, lift * 1.6) * 1.8 * max(0.12, 0.55 + 0.6 * sin(base * 2 + Double(seed) * 0.7)) : 0
                let turned = middle + (base - middle) * (1 - 0.2 * narrow) + aside / max(out, 1e-9) + swirl * 0.9 * pow(far1, 1.4)
                // Where a hem curls, it turns out and shows the inside.
                var rest = held(flown, low, turned, rolled: isOverskirt ? 0 : waves * min(long, drop * 0.4) * 0.5 * c * max(0, bend))
                if isOverskirt, waves > 0 {
                    // Toward its hem an overskirt runs in a few long folds that lean over like an S, so that its inside shows again and again. They only rise from the cloth, because there is more of it below.
                    let round: Double = x / Double(folds), begin = Double(seed)
                    let count: Double = max(2, (reach * ring.radius(base, drop * 0.5) / (drop * 0.62)).rounded())
                    let swell: Double = drop * 0.18 * waves * pow(ease((far1 - 0.15) / 0.85), 1.2)
                    let uneven: Double = 0.5 * sin(round * 9 + begin), fold: Double = round * count * 2 * .pi + far1 * 1.4 + begin * 0.9 + uneven
                    let up: V = ring.direction(turned) * cos(bow) - ring.way * sin(bow), side: V = ring.direction(turned + .pi / 2)
                    let rise: Double = swell * (1 - cos(fold)), over: Double = swell * 0.75 * sin(2 * fold) + rise * 0.55
                    rest.0 += up * rise + side * over
                }
                guard rolled > 0, t0 > 0.5 else { return rest }
                // The last half bends along a circle that closes toward the end.
                let past = (t0 - 0.5) * long, turn = rolled * pow((t0 - 0.5) * 2, 1.3), size1 = past / max(1e-6, turn), lean = min(1.35, bow + 0.45), ahead = ring.way * cos(lean) + ring.direction(turned) * sin(lean), above = ring.direction(turned) * cos(lean) - ring.way * sin(lean)
                return (rest.0 + ahead * (size1 * sin(turn) - past) + above * size1 * (1 - cos(turn)), rest.1, rest.2)
            }
            struct Row { var t: Double, lift = 0.0, more = 0.0, slot: UInt32 = 0, isDashed = false }
            let smooth = 1 - ruffled / long, thick = height * 0.0016, lace = min(height * 0.015, ruffled * 0.2) * laceDepth, hem = 1 - min(0.10, height * 0.008 / long)
            var rows = [Row(t: 0)]
            if ripple > 0 { rows += [0.03, 0.1, 0.2, 0.32].map { Row(t: $0 * drop / long) }.filter { $0.t < 0.6 } }
            if smooth > 0.2 { rows.append(Row(t: smooth * 0.55)) }
            rows += (isPuff ? Self.puffRows(puffs, isFine: isFine, isLight: detail.sides < 8, isSlanted: slanted > 0) : isOverskirt && isFine ? (max(lift, waves) > 0.05 ? (1..<16).map { Double($0) / 16 } : [0.12, 0.25, 0.38, 0.51, 0.64, 0.76, 0.88]) : isLarge ? [0.18, 0.36, 0.54, 0.70, 0.85] : detail.rows).map { Row(t: smooth + (1 - smooth) * $0) }
            // A border is as wide along the hem as along the open edges.
            let bordered = border > 0 ? height * (0.004 + 0.012 * border) : 0, borderColumns = bordered > 0 ? max(1, Int((bordered / max(1e-9, around / Double(columns))).rounded())) : 0
            if bordered > 0 { rows.append(Row(t: 1 - min(0.3, bordered / long))) }
            if isStitched, isFine, border <= 0 { rows += [Row(t: hem - 0.012), Row(t: hem, slot: 1, isDashed: true)] }
            if isTailed { rows += [0, 0.12, 0.28].map { Row(t: min(0.97, 1 - tails + tails * $0)) } }
            // The trim begins at a line of its own, below the figures.
            if print.hasFigures { rows.append(Row(t: ClothPrint.zone)) }
            rows.sort { $0.t < $1.t }
            rows = rows.enumerated().filter { $0 == 0 || $1.slot != 0 || rows[$0 - 1].slot != 0 || $1.t - rows[$0 - 1].t > 0.004 }.map(\.element)
            rows.append(Row(t: 1))
            if edge != .plain, isFine { rows.append(Row(t: 1.0, lift: -thick, more: -height * 0.0015)) }
            if edge == .lace { rows.append(Row(t: 1.0, lift: -thick * 0.5, more: lace, slot: 2)) } else if edge == .folded, isFine { rows.append(Row(t: hem, lift: -thick * 1.5)) }
            var before = [Int]()
            // A picture lies on the cloth as it was before it was gathered: it is as high as the layer, and whole pieces go around.
            // Our own prints are measured where their figures are, so that a heart still looks like one.
            let spans = isOpen ? columns - 1 : columns
            func pieces(_ wide: Double, at height: Double = 1) -> [Double] {
                let edgeLine = (0..<columns).map { spot($0, height).0 }
                var along = [0.0]
                for k in 0..<spans { along.append(along[k] + simd_distance(edgeLine[k], edgeLine[(k + 1) % columns])) }
                let whole = max(1, (along[spans] / wide).rounded())
                return along.map { $0 / along[spans] * whole }
            }
            let lowest = ClothPrint.zone - 0.012
            /// A symbol on cloth that turns to the side, or flies almost flat, would look squashed from in front, so it is drawn a little wider or longer, as far as there is room.
            func stretch(_ symbol: Symbol, _ k: Int, _ radius: Double) -> (across: Double, down: Double) {
                let turn = abs(symbol.angle), over = laid(k, 0.75, isSmooth: true).0 - laid(k, 0.45, isSmooth: true).0, lean = max(0.1, simd_dot(over, ring.way) / max(1e-9, simd_length(over)))
                let across = 1 + (min(1.35, 1 / max(0.1, cos(turn / 180 * .pi))) - 1) * (1 - ease((turn - 55) / 30)), wanted = max(1, min(1.35, 1 / lean)), down = max(1, min(wanted, (lowest - visible) / 2 / radius))
                // Without room to get longer it gets narrower instead, and keeps its shape that way.
                return (across * max(0.74, down / wanted) * symbol.width, down)
            }
            /// The column that is nearest to the angle of a symbol.
            func column(of symbol: Symbol) -> Int {
                let wanted = symbol.angle / 180 * .pi * turnedLeft, all = isOpen ? columns - 1 : columns
                return (0..<all).min { a, b in func far(_ k: Int) -> Double { let d = laid(k, ClothPrint.figures, isSmooth: true).1 - wanted; return abs(atan2(sin(d), cos(d))) }; return far(a) < far(b) }!
            }
            let visible = layer == 0 ? 0.015 : max(0.04, (end - step - start) / long + 0.06 - (symbols.contains { $0.tier == layer + 1 } ? 0.4 * step / long : 0))
            if print.hasFigures {
                calms = symbols.filter { $0.tier == layer + 1 }.map { symbol in
                    let k = column(of: symbol), middle = laid(k, ClothPrint.figures, isSmooth: true), far = max(0.2, scale(middle.1)), radius = min(0.066 * drop / long * symbol.size / far, max(0.01, (lowest - visible) / 2))
                    let more = stretch(symbol, k, radius), tall = radius * more.down, low = visible + tall, t = low + (lowest - tall - low) * symbol.height, here = laid(k, t, isSmooth: true), away = here.0 - ring.center, round = simd_length(away - ring.way * simd_dot(away, ring.way)), wide = 0.85 * radius * more.across * long * far / max(round, 1e-9)
                    func reach(_ way: Int) -> Double {
                        for n in 1...max(1, columns / 4) { let d = laid(isOpen ? max(0, min(columns - 1, k + n * way)) : (k + n * way + columns) % columns, t, isSmooth: true).1 - here.1; if abs(atan2(sin(d), cos(d))) >= wide { return Double(n) } }
                        return Double(max(1, columns / 4))
                    }
                    return Calm(k: k, t: t, left: reach(-1), right: reach(1), tall: tall)
                }
            }
            let printed = print == .none ? pieces(long) : pieces(long * ClothPrint.shape, at: ClothPrint.zone)
            // Figures stand upright and are always whole: between the hem above and the trim, and away from an open side.
            var figures = [Figure]()
            if print.hasFigures {
                let seen = visible
                /// Puts one at the column that is nearest to an angle. `radius` is a share of the length of the layer, and `height` goes from 0 to 1 or, for the even ones, is a place on the layer.
                func put(_ kind: Int, at k: Int, _ place: Double, isShare: Bool, radius wanted: Double, for symbol: Symbol? = nil) {
                    let angle0 = spot(k, ClothPrint.figures).1, far = max(0.2, scale(angle0)), radius = min(wanted / far, max(0.01, (lowest - seen) / 2)), more = symbol.map { stretch($0, k, radius) } ?? (across: 1, down: 1), low = seen + radius * more.down, high = lowest - radius * more.down
                    let t = isShare ? low + (high - low) * place : max(low, min(high, place))
                    var k = k
                    if isOpen {
                        // It moves away from an open side until it fits.
                        let room = radius * more.across * long * far * 1.1
                        func free(_ k: Int) -> Double { let p = spot(k, t).0; return min(simd_distance(p, spot(0, t).0), simd_distance(p, spot(spans, t).0)) }
                        if free(k) < room { k = (0...spans).filter { free($0) >= room }.min { abs($0 - k) < abs($1 - k) } ?? spans / 2 }
                    }
                    let (p, angle, _) = spot(k, t)
                    // It is drawn along the cloth, which may fly.
                    let side = ring.direction(angle + .pi / 2), slope = spot(k, min(1, t + radius * 0.7)).0 - spot(k, max(0, t - radius * 0.7)).0, flat = slope - side * simd_dot(slope, side), down = simd_length(flat) > 1e-9 ? simd_normalize(flat) : ring.way
                    figures.append(Figure(middle: p, side: side, down: down, out: simd_normalize(simd_cross(side, down)), scale: SIMD2(more.across, more.down) * (radius * long * far / ClothPrint.radius), kind: kind))
                }
                if symbols.isEmpty {
                    // A group of folds shares one, on the front of a fold. The lowest layers stay plain.
                    let cell = (layer == 0 ? 0.5 : 1) * long, group = max(1, Int((Double(folds) * cell / max(1e-9, printed[spans] * long * ClothPrint.shape) * (layer == 0 ? 1.7 : 2.4) / (1 + symbolRows * 0.7)).rounded(.up)))
                    if layer == 0 || layer <= layers / 2 {
                        for (n, first) in stride(from: 0, to: folds, by: group).enumerated() {
                            let chosen = min(first + (group / 2 + layer) % group, folds - 1)
                            put(layer == 0 ? 0 : n % 2 + 1, at: chosen * sides + sides / 2, ClothPrint.figures + symbolRows * (n % 2 == 0 ? -0.24 : 0.06), isShare: false, radius: (layer == 0 ? 0.15 : 0.19) * symbolSize)
                        }
                    }
                } else {
                    for symbol in symbols where symbol.tier == layer + 1 {
                        put(Symbol.Kind.allCases.firstIndex(of: symbol.kind)!, at: column(of: symbol), symbol.height, isShare: true, radius: 0.066 * drop / long * symbol.size, for: symbol)
                    }
                }
            }
            let blank: SIMD2<Float> = [0, Float(ClothPrint.down(0.02, isTop: layer == 0))]
            let scallops = pieces(max(lace, height * 0.004) * LacePicture.shape)
            /// The layer above keeps the light away: 0 is dark, 1 is free.
            func light(_ t: Double) -> Float { layer == 0 ? 1 : Float(ease((start + long * t - (end - step)) / (step * 0.55))) }
            /// Hollows between the folds lie in their own shadow, the more the deeper they are.
            func hollow(_ k: Int, _ t: Double) -> Float {
                let wave = Double(k % sides) / Double(sides) * 2 * .pi, deep = isPuff ? 1 - 0.55 * Self.puff(t, puffs) : max(layer == 0 && place == .waist ? 0.72 * ease(t * 3.5) : 0, ease((t - 1 + ruffled / long) / (ruffled / long)))
                let fine = gather(min(Double(k) / Double(sides), Double(folds) - 1e-9), t), still = calm(k, t).here
                if slanted > 0 { return Float((1 - 0.92 * crease(laid(k, t).1, t).dark) * (1 - 0.62 * min(1, fine.size * 2.2) * (1 + cos(fine.wave)) / 2)) }
                return Float(1 - (1 - still) * (1 - (1 - 0.85 * pow((1 + cos(wave)) / 2, 1.6) * deep * min(1, 0.5 + depth)) * (1 - 0.62 * min(1, fine.size * 2.2) * (1 + cos(fine.wave)) / 2)))
            }
            for (r, row) in rows.enumerated() {
                let first = made.points.count
                for k in 0..<columns {
                    let (p, angle, down) = spot(k, row.t, lift: row.lift, more: row.more)
                    // Measure down the cloth before it flies up. A lifted hem can reach waist height.
                    if place == .waist, layer == 0, down < band {
                        // A deep fold can pull even the middle of the band above the seam.
                        // Delay its pull until lower down, still easing smoothly at both ends.
                        let depth = down / band
                        waistband.append((made.points.count, ease(depth * depth * depth)))
                    }
                    made.points.append(p)
                    made.pulls.append(pull(p, angle, down))
                }
                let now = Array(first..<(first + columns))
                if r > 0 {
                    let along = row.slot == 2 ? scallops : printed
                    for k in 0..<spans where k != halved || row.t <= 1 - tails {
                        let n = (k + 1) % columns, top = row.slot == 2 ? 0 : rows[r - 1].t, low = row.slot == 2 ? 1 : row.t
                        let corners = [(before[k], k, top), (now[k], k, low), (now[n], k + 1, low), (before[n], k + 1, top)], turned = isTurned ? [0, 3, 2, 1] : [0, 1, 2, 3]
                        let face = turned.map { corners[$0].0 }, isEdge = row.slot != 2 && bordered > 0 && (low > 1 - min(0.3, bordered / long) + 1e-6 || isOpen && min(k, spans - 1 - k) < borderColumns || row.t > 1 - tails && halved.map { k < $0 ? $0 - k <= borderColumns : k - $0 <= borderColumns } == true)
                        let slot = isEdge ? 1 : row.isDashed && k % 2 == 1 ? 0 : row.slot
                        for part in Self.whole(face, made.points) {
                            made.faces.append(part)
                            made.slots.append(slot)
                            shades.append(part.map { point in
                                let c = corners[turned[face.firstIndex(of: point)!]], t = row.slot == 2 ? 1 : min(1, c.2)
                                return light(t) * hollow(c.1, t)
                            })
                            marks.append(print.hasFigures && row.slot != 2 && low <= ClothPrint.zone + 1e-9 ? Self.marks(part.map { made.points[$0] }, on: figures, isTop: layer == 0) ?? part.map { _ in blank } : part.map { point in let c = corners[turned[face.firstIndex(of: point)!]]; return [Float(along[c.1]), Float(print == .none || row.slot == 2 ? c.2 : ClothPrint.down(c.2, isTop: layer == 0))] })
                        }
                    }
                }
                before = now
            }
        }
        return Cloth(garment: made, marks: marks, shades: shades, waistband: waistband)
    }

    /// How far down the thighs the bloomers reach.
    static let bloomers = 0.42

    /// The bloomers, cut from the skin from `begin` below a point down to the thighs, and how far outside of them each point of the body is.
    static func shorts(on body: FittingBody, from skin: Double, begin: Double, below center: V, isLeft: Bool, isFine: Bool, length: Double = 1) -> (fit: FittedGarment, outside: [Double], moved: Bool) {
        let u = body.height, up = body.up
        // A low-poly body has few rings of points. A hem a little lower takes in the one in the middle of the thighs.
        let outside = body.points.indices.map { i -> Double in
            let p = body.points[i], limb = simd_dot(p - center, body.across) > 0 ? (isLeft ? body.legs[0] : body.legs[1]) : (isLeft ? body.legs[1] : body.legs[0])
            guard body.arm[i] < 0.3, simd_dot(p - center, body.across) < u * 0.26 else { return u }
            return max(begin - simd_dot(center - p, up), (FittingBody.along(limb, p) - min(0.85, (isFine ? bloomers : 0.6) * length)) * simd_distance(limb[0], limb[1]))
        }
        var last = FittedGarment()
        // Should a cut ever leave a face that no mesh can have, it moves by a millimeter or two.
        for shift in [0, 0.0006, -0.0006, 0.0012, -0.0012] {
            var fit = FittedGarment()
            fit.points = body.points.indices.map { body.points[$0] + body.normals[$0] * skin }
            (fit.pulls, fit.faces, fit.slots) = (body.pulls, body.faces, body.faces.map { _ in 0 })
            fit.keep(outside.map { $0 + shift * u })
            fit.useWholeFaces(u)
            let most = isFine ? 800 : 200
            if fit.triangleCount > most, let fewer = fit.reduced(to: most, bones: 0, poses: []).fit { fit = fewer }
            fit.useWholeFaces(u)
            last = fit
            if fit.faces.isEmpty || (try? fit.mesh(id: MeshID(), smooth: false)) != nil { return (fit, outside, shift != 0) }
        }
        return (last, outside, true)
    }

    /// Turns the hems at the legs inward, into the leg, so that no one can look up between hem and skin.
    static func closeHems(of fit: inout FittedGarment, on body: FittingBody, below top: V) {
        struct Edge: Hashable { let a: Int, b: Int }
        var open = Set<Edge>()
        for face in fit.faces { for i in face.indices { open.insert(Edge(a: face[i], b: face[(i + 1) % face.count])) } }
        let hem = open.filter { edge in !open.contains(Edge(a: edge.b, b: edge.a)) && [edge.a, edge.b].allSatisfy { simd_dot(fit.points[$0] - top, body.up) < 0 } }.sorted { ($0.a, $0.b) < ($1.a, $1.b) }
        var inner = [Int: Int]()
        for k in Set(hem.flatMap { [$0.a, $0.b] }).sorted() {
            let p = fit.points[k], axes = body.legs.map { leg -> V in let way = simd_normalize(leg[1] - leg[0]); return leg[0] + way * simd_dot(p - leg[0], way) - p }, to = axes.min { simd_length($0) < simd_length($1) }!
            inner[k] = fit.points.count
            fit.points.append(p + simd_normalize(to) * min(body.height * 0.008, simd_length(to) * 0.4))
            fit.pulls.append(fit.pulls[k])
        }
        for edge in hem {
            for face in whole([edge.b, edge.a, inner[edge.a]!, inner[edge.b]!], fit.points) {
                fit.faces.append(face)
                fit.slots.append(0)
            }
        }
    }

    /// The points of the bloomers, which come last: one piece that is joined to no other.
    static func liningPoints(of mesh: MeshHandle) -> Int {
        let numbers = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) }), corners = mesh.corners, count = numbers.count
        var first = count - 1
        // From the last face backward, as long as a face touches what was found.
        for f in mesh.faces.reversed() {
            let p = (0..<Int(f.cornerCount)).map { numbers[corners[Int(f.cornerStart) + $0].vertexID]! }
            guard p.max()! >= first else { break }
            first = min(first, p.min()!)
        }
        return count - first
    }

    /// A face that is bent too far to be one becomes two triangles.
    static func whole(_ face: [Int], _ points: [V]) -> [[Int]] {
        let p = face.map { points[$0] }, normal = simd_cross(p[2] - p[0], p[3] - p[1]), size = simd_abs(normal), limit = 0.5 * size.max()
        let isFolded = !(limit > 0) || (0..<4).contains { i in
            let turn = simd_cross(p[(i + 1) % 4] - p[i], p[(i + 2) % 4] - p[(i + 1) % 4])
            return (0..<3).contains { size[$0] >= limit && turn[$0] * normal[$0] <= 1e-3 * size[$0] * size[$0] }
        }
        guard isFolded else { return [face] }
        return simd_distance(p[0], p[2]) <= simd_distance(p[1], p[3]) ? [[face[0], face[1], face[2]], [face[0], face[2], face[3]]] : [[face[0], face[1], face[3]], [face[1], face[2], face[3]]]
    }

    /// How far a sleeve stands out along its way: 0 at the ends and at the bands between its puffs, 1 in the middle of each. The first puff is the longest.
    static func puff(_ t: Double, _ count: Int) -> Double {
        let x = pow(max(0, min(1, t)), count > 1 ? 1.25 : 1) * Double(count)
        return abs(sin(.pi * x))
    }

    /// Lines around a sleeve, close together at the bands.
    private static func puffRows(_ count: Int, isFine: Bool, isLight: Bool, isSlanted: Bool) -> [Double] {
        let one = isSlanted && isFine ? (isLight ? [0.08, 0.22, 0.4, 0.6, 0.78, 0.92] : [0.04] + (1...13).map { Double($0) / 14 } + [0.96]) : isFine ? (isLight ? [0.08, 0.28, 0.72, 0.92] : count > 2 ? [0.08, 0.3, 0.7, 0.92] : [0.05, 0.13, 0.25, 0.40, 0.55, 0.70, 0.83, 0.93]) : [0.2, 0.5, 0.8]
        return (0..<count).flatMap { n in ((n > 0 ? [0] : []) + one).map { pow((Double(n) + $0) / Double(count), count > 1 ? 1 / 1.25 : 1) } }
    }

    private static let bulge = 0.36

    /// How steep a wave has to be for its line to be this much longer than it reaches.
    private static func steepness(for fullness: Double) -> Double {
        // Outward it goes like a wave, and sideways its crest bulges.
        func long(_ steep: Double) -> Double {
            (0..<48).reduce(0.0) { sum, i in
                let at = Double(i) / 48 * 2 * .pi, out = steep * sin(at), along = 1 + steep * 2 * bulge * cos(2 * at)
                return sum + (out * out + along * along).squareRoot()
            } / 48
        }
        var low = 0.0, high = 20.0
        for _ in 0..<40 { let middle = (low + high) / 2; if long(middle) < fullness { low = middle } else { high = middle } }
        return low
    }

    /// Measures the body, and what it wears, and hangs the cloth on it.
    func fitted(to body: FittingBody, bones: (hips: Int, legs: [Int]), over worn: [(points: [V], faces: [[Int]])] = [], isOver: Bool = false, isCarried: Bool = false, detail: Detail) throws -> Cloth {
        if let problem { throw PolyCoreError.invalidOperation(problem) }
        let u = body.height, up = body.up, floor = body.points.map { simd_dot($0, up) }.min() ?? 0
        func refused() -> PolyCoreError { .invalidOperation("The body has no clear \(place == .waist ? "waist" : place == .neck ? "neck" : "arms") to gather cloth around.") }
        switch place {
        case .waist:
            let high = body.crotch + body.trunk * (0.36 + 0.2 * start), foot = (body.legs[0][0] + body.legs[1][0]) / 2, center = foot + up * (high - simd_dot(foot, up))
            let drop = (high - floor) * 0.56 * length, count = 24, step = drop * 1.1 / Double(count)
            // Arms hang beside the hips and are left out, here and in the clothes.
            let trunk = [(points: body.points, faces: body.faces.filter { $0.allSatisfy { body.arm[$0] < 0.3 } })] + worn
            var levels = [[Double]](), near = [[Double]]()
            for k in 0...count {
                let down = Double(k) * step, share = Double(k) / Double(count)
                let cut = RuffleRing.outline(trunk, at: center - up * down, way: -up, front: body.forward, side: body.across, within: u * (isOver ? 0.6 : 0.26))
                guard var ring = cut ?? levels.last else { throw refused() }
                // Folds below reach out between the places that were measured.
                if isOver { ring = RuffleRing.wide(ring, 1).map { $0 + u * 0.004 } }
                // Below the hips it may come closer again, down to the legs.
                if let last = near.last { ring = zip(ring, last).map { max($0, $1 * (1 - 0.022 * (1 - flare) * (1 - flare))) } }
                ring = RuffleRing.soft(ring, 3)
                // It is tight at the hips, falls, and gets wider only on its way down.
                let wide = drop * (0.75 * flare) * pow(share, 1 + 0.8 * (1 - flare)), first = levels.first ?? ring
                near.append(ring.map { $0 + u * 0.004 })
                levels.append(zip(ring, first).map { max($0 + u * 0.004, $1 * (flare > 0.05 ? 1 : 0) + wide) })
            }
            let ring = RuffleRing(center: center, way: -up, front: body.forward, side: body.across, levels: levels, step: step)
            let close = RuffleRing(center: center, way: -up, front: body.forward, side: body.across, levels: near, step: step)
            let turn = facing / 180 * .pi * (simd_dot(body.legs[0][0] - body.legs[1][0], body.across) > 0 ? 1 : -1)
            let isLeft = simd_dot(body.legs[0][0] - body.legs[1][0], body.across) > 0
            let joint = simd_dot(center - (body.legs[0][0] + body.legs[1][0]) / 2, up), apart = max(u * 0.02, abs(simd_dot(body.legs[0][0] - center, body.across)))
            /// What follows the hips and what follows each leg. `blend` is how wide the passage between the legs is.
            func shared(_ legs: Double, _ x: Double, _ blend: Double, isCarried: Bool = false) -> VertexSkinInfluence {
                if isCarried {
                    // Each leg carries its own side, and the bones of the skirt the middle. So a leg that goes back does not pull the front down.
                    func own(_ x: Double) -> Double { let s = max(0, min(1, x / apart * 0.85 + 0.12)); return legs * s * s * (3 - 2 * s) }
                    let left = own(isLeft ? x : -x), right = own(isLeft ? -x : x)
                    return Self.influence([(bones.hips, max(0, 1 - left - right)), (bones.legs[0], left), (bones.legs[1], right)])
                }
                let s = max(0, min(1, 0.5 + 0.5 * x / (apart * blend))), side = s * s * (3 - 2 * s), first = legs * (isLeft ? side : 1 - side)
                return Self.influence([(bones.hips, 1 - legs), (bones.legs[0], first), (bones.legs[1], legs - first)])
            }
            var made = strips(on: ring, drop: drop, height: u, detail: detail, facing: turn, close: close) { p, angle, down in
                // The layers that are seen go with the legs near the hips and keep their own spread farther down. There a leg only pushes softly, or lace and prints would be pulled long.
                let t = max(0, min(1, (down - joint + u * 0.055) / (u * 0.12))), low = max(0, min(1, (down - joint) / (u * 0.22))), away = p - center, x = simd_dot(away, body.across), z = simd_dot(away, body.forward)
                // Bones of a skirt carry what stands away over a leg that comes forward, only as far as it has to go. What lies close to the leg goes with it.
                let out = atan2(max(0, hypot(x, z) - close.radius(angle, 0)), max(1e-6, simd_dot(p - center, -up)))
                return shared(t * t * (3 - 2 * t) * (0.95 - 0.45 * low) * (!isCarried ? max(0.3, 1 - max(0, out - 0.12) * 0.77) : max(0.08 + 0.5 * (1 - low), 1 - max(0, out - 0.12) * 1.7)), x, 1.2 + 2 * low, isCarried: isCarried)
            }
            // A piece that is open in front and lies over a skirt has none, or it would cover that skirt.
            guard !(opening > 0.001) || layers > 1 && !isOver else { return made }
            guard hasBloomers else { return made }
            // Short bloomers are cut from the body and go exactly with its skin. They alone keep hips and upper thighs out of sight in every pose, from every side.
            var (under, inside, _) = Self.shorts(on: body, from: u * 0.0015, begin: max(u * 0.004, joint - u * 0.13), below: center, isLeft: isLeft, isFine: detail.isFine, length: bloomersLength)
            Self.closeHems(of: &under, on: body, below: center - up * (max(u * 0.004, joint - u * 0.13) + u * 0.02))
            let first = made.garment.points.count, blank: SIMD2<Float> = [0, Float(ClothPrint.down(0.02, isTop: true))]
            guard !under.faces.isEmpty else { return made }
            made.lining = first
            // Skin only goes where all of the faces around a point lie below the bloomers, so that no gap opens at their edges.
            let tuck = detail.isFine ? u * 0.008 : u * -0.002
            made.covered = Set(body.points.indices.filter { inside[$0] < -tuck }).subtracting(body.faces.filter { $0.contains { inside[$0] >= -tuck } }.joined()).reduce(into: []) { $0.insert(body.ids[$1]) }
            made.garment.points += under.points
            made.garment.pulls += under.pulls
            for face in under.faces {
                made.garment.faces.append(face.map { $0 + first })
                made.garment.slots.append(0)
                made.marks.append(face.map { _ in blank })
                made.shades.append(face.map { _ in 0.55 })
            }
            return made
        case .neck:
            let way = simd_normalize(up + body.forward * 0.12), spot = body.collar(square: way), usual = spot.place
            var center = usual + way * (u * 0.034 * min(0, start))
            let side = body.across, front = simd_normalize(body.forward - way * simd_dot(body.forward, way)), wanted = u * 0.034 * length, within = spot.size * (1.9 + 0.9 * max(0, -start))
            let parts = [(points: body.points, faces: body.faces.filter { $0.allSatisfy { body.arm[$0] < 0.5 } })] + worn
            func ring(_ up: Double, from base: V) -> [Double]? { RuffleRing.outline(parts, at: base + way * up, way: way, front: front, side: side, within: within) }
            // The neck gets wider in front where the chin begins, and the edge ends below that.
            func ahead(_ ring: [Double]) -> Double { (-2...2).map { ring[($0 + RuffleRing.bins) % RuffleRing.bins] }.max()! }
            if start > 0 {
                // Up to where the chin begins, however high it is asked for.
                var least = Double.infinity
                for k in 0...24 {
                    let up = u * 0.034 * start * Double(k) / 24
                    guard let now = ring(up, from: usual).map(ahead), now < least * 1.12 else { break }
                    least = min(least, now)
                    center = usual + way * up
                }
            }
            var drop = wanted, least = Double.infinity
            for k in 0...24 {
                let up = wanted * 1.25 * Double(k) / 24
                guard let now = ring(up, from: center).map(ahead) else { continue }
                if now > least * 1.22 { drop = max(wanted * 0.3, min(wanted, up * 0.8)); break }
                least = min(least, now)
            }
            func cut(_ k: Int) -> [Double]? { ring(drop * Double(k) / 3.6, from: center) }
            guard let seam = cut(0) else { throw refused() }
            let first = RuffleRing.soft(seam, 4)
            // It stays clear of the chin and the back of the head.
            let levels = (0...4).map { k -> [Double] in
                let near = k == 0 ? first : cut(k).map { RuffleRing.soft($0, 4) } ?? first
                return zip(first, near).map { max($0 + u * 0.002 + drop * Double(k) / 4 * (0.05 + 0.8 * flare), $1 + u * 0.004) }
            }
            return gathered(RuffleRing(center: center, way: way, front: front, side: side, levels: levels, step: drop / 3.6), drop, body, detail, 0)
        case .wrists, .sleeves:
            var made = Cloth()
            let isPuff = place == .sleeves
            for (n, arm) in body.arms.enumerated() {
                // Along the arm from the wrist up, or down from the shoulder.
                let lengths = [simd_distance(arm[0], arm[1]), simd_distance(arm[1], arm[2])], usual = u * 0.042
                let up = max(-0.5, start) * usual + u * 0.012, isHigh = up > lengths[1], a = isPuff || isHigh ? arm[0] : arm[1], b = isPuff || isHigh ? arm[1] : arm[2]
                let way = simd_normalize(b - a), center = isPuff ? a + way * (u * 0.012 - start * usual) : b - way * min(isHigh ? up - lengths[1] : up, simd_distance(a, b) * 0.95), drop = isPuff ? lengths[0] * 0.92 * length : usual * length
                let front = simd_normalize(simd_cross(way, abs(simd_dot(way, body.up)) < 0.9 ? body.up : body.forward)), side = simd_cross(way, front), near = u * 0.085
                let mine = body.faces.filter { $0.allSatisfy { body.arm[$0] > 0.5 } }
                func cut(_ down: Double) -> [Double]? { RuffleRing.outline([(points: body.points, faces: mine)] + worn, at: center + way * down, way: way, front: front, side: side, within: near).map { RuffleRing.soft($0, 4) } }
                // At the shoulder a slice may miss the arm, so the next one down counts.
                guard let first = (0...40).lazy.compactMap({ cut(u * 0.005 * Double($0)) }).first else { throw refused() }
                let steps = isPuff ? 8 * max(2, layers) : 4
                var levels = [[Double]]()
                for k in 0...steps {
                    let t = Double(k) / Double(steps), under = isPuff ? cut(drop * t) ?? levels.last ?? first : first
                    let wide = isPuff ? u * 0.062 * flare * pow(Self.puff(t, layers), 0.6) : drop * t * (0.15 + 0.9 * flare)
                    // A puff grows out of the cloth below, without an edge.
                    levels.append(under.map { (isPuff && (k == 0 || k == steps) ? $0 * 0.97 : $0 + u * 0.002) + wide })
                }
                let part = gathered(RuffleRing(center: center, way: way, front: front, side: side, levels: levels, step: isPuff ? drop / Double(steps) : drop / 3.6), drop, body, detail, UInt64(n + 1)), base = made.garment.points.count
                made.garment.points += part.garment.points
                made.garment.pulls += part.garment.pulls
                made.garment.faces += part.garment.faces.map { $0.map { $0 + base } }
                made.garment.slots += part.garment.slots
                made.marks += part.marks
                made.shades += part.shades
            }
            return made
        }
    }

    /// Small ruffles go along with the skin at their seam as one piece, and puffs with the skin below each place.
    private func gathered(_ ring: RuffleRing, _ drop: Double, _ body: FittingBody, _ detail: Detail, _ salt: UInt64) -> Cloth {
        let heights = place == .sleeves ? 5 : 1
        let stations = (0..<heights).map { h -> [VertexSkinInfluence] in
            let down = heights == 1 ? 0 : drop * Double(h) / Double(heights - 1)
            let spots = (0..<12).map { k -> V in let a = Double(k) / 12 * 2 * .pi; return ring.center + ring.way * down + ring.direction(a) * (heights == 1 ? ring.radius(a, 0) : body.height * 0.02) }, near = body.faces(around: spots)
            return spots.map { body.pull(near: $0, among: near) ?? body.pulls[0] }
        }
        return strips(on: ring, drop: drop, height: body.height, detail: detail, salt: salt) { _, angle, down in
            let x = (angle / (2 * .pi) - (angle / (2 * .pi)).rounded(.down)) * 12, i = Int(x) % 12
            func at(_ h: Int) -> VertexSkinInfluence { Garment.mix(stations[h][i], stations[h][(i + 1) % 12], x - x.rounded(.down)) }
            guard heights > 1 else { return at(0) }
            let y = max(0, min(0.9999, down / drop)) * Double(heights - 1), h = Int(y)
            return Garment.mix(at(h), at(h + 1), y - Double(h))
        }
    }

    /// Four bones, unless `room` allows more because the wearer uses them.
    static func influence(_ shares: [(Int, Double)], room: Int = 4) -> VertexSkinInfluence {
        var pull = DetailedBody.Pull()
        for (bone, share) in shares where share > 1e-6 { pull.add(.init(bones: [bone], shares: [share]), 1) }
        return pull.influence(limit: room)
    }
}

extension FittingBody {
    /// Points beside covered ones. A strong bend splits four-sided faces, and their weight keeps both halves of a face out of sight that is hidden as a whole.
    /// No face that is in sight at rest is hidden through them, whole or split.
    func edge(of covered: Set<UInt64>) -> Set<UInt64> {
        var edge = Set<UInt64>(), shown = [[UInt64]]()
        for face in faces {
            let own = face.map { ids[$0] }, count = own.count { covered.contains($0) }
            if count > 0, 2 * count >= own.count { edge.formUnion(own) } else if count > 0 { shown.append(own) }
        }
        edge.subtract(covered)
        // One covered corner and two with this weight would be enough for a triangle.
        for face in shown where face.count(where: edge.contains) > 1 { edge.subtract(face) }
        return edge
    }
}

public extension DocumentSnapshot {
    /// The ruffles that a figure wears, in the order they were put on.
    func ruffles(on id: ObjectID) -> [ObjectID] {
        guard let rig = objects[id]?.kind.meshData?.skinBinding?.skeletonID else { return [] }
        return objectOrder.filter { objects[$0]?.ruffle != nil && objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig }
    }

    /// Gathers cloth around a figure. With `replacing`, a ruffle that is there is made again. A new color, print or limit leaves its bones and weights alone.
    /// Any other change makes them anew, and `newBones` tells how many came that were not there, such as those that somebody took out for a game.
    /// What lies over it is fitted again, so that it stays on top.
    func ruffleCommand(_ ruffle: Ruffle, on wearer: ObjectID, id new: ObjectID = ObjectID(), replacing old: ObjectID? = nil) throws -> (command: DocumentCommand, id: ObjectID, triangles: Int, newBones: Int) {
        let isLook = old.flatMap { objects[$0]?.ruffle }?.differsOnlyInLook(from: ruffle) == true
        let made = try oneRuffleCommand(ruffle, on: wearer, id: new, replacing: old, isLook: isLook), known = ruffles(on: wearer)
        let above = known.filter { $0 != old && objects[$0]?.ruffle?.place == ruffle.place && Self.lies($0, over: old, ruffle, in: known, scene: self) }.sorted { objects[$0]!.ruffle!.over < objects[$1]!.ruffle!.over }
        guard !above.isEmpty else { return made }
        var scene = try DocumentReducer.apply(command: made.command, to: self, selection: .init()).get().snapshot, commands = [made.command]
        for id in above {
            let next = try scene.oneRuffleCommand(objects[id]!.ruffle!, on: wearer, replacing: id, isLook: isLook)
            scene = try DocumentReducer.apply(command: next.command, to: scene, selection: .init()).get().snapshot
            commands.append(next.command)
        }
        if scene.skeletons != skeletons { return (change(to: scene, label: made.command.undoLabel), made.id, made.triangles, made.newBones) }
        return (.batch(commands: commands, label: made.command.undoLabel), made.id, made.triangles, made.newBones)
    }

    /// Whether a ruffle that is there lies over another, which is new when it has no ID.
    private static func lies(_ id: ObjectID, over other: ObjectID?, _ ruffle: Ruffle, in order: [ObjectID], scene: DocumentSnapshot) -> Bool {
        let mine = scene.objects[id]?.ruffle?.over ?? 0
        guard mine == ruffle.over else { return mine > ruffle.over }
        return other.flatMap { order.firstIndex(of: $0) }.map { order.firstIndex(of: id)! > $0 } ?? false
    }

    /// Without `hasBones` a skirt only goes with hips and legs, like one whose bones were taken out for a game.
    internal func oneRuffleCommand(_ ruffle: Ruffle, on wearer: ObjectID, id new: ObjectID = ObjectID(), replacing old: ObjectID? = nil, isLook: Bool, hasBones: Bool = true) throws -> (command: DocumentCommand, id: ObjectID, triangles: Int, newBones: Int) {
        guard let figure = objects[wearer], let data = figure.kind.meshData, let mesh = meshes[data.meshID], let binding = data.skinBinding, let known = skeletons[binding.skeletonID] else {
            throw PolyCoreError.invalidOperation("Choose a character with bones for the ruffles.")
        }
        let rig = known
        let world = matrix(of: wearer, asSeenBy: rig), body = try FittingBody(mesh, binding: binding, rig: rig, world: world), human = try HumanBones.found(in: rig)
        func number(_ id: JointID) -> Int { rig.joints.firstIndex { $0.id == id } ?? 0 }
        let legs = [human.left.thigh, human.right.thigh], hips = rig.joints[number(legs[0])].parentJointID.map(number) ?? 0
        var arms = Set([human.left.upperArm, human.right.upperArm].map(number))
        for (i, bone) in rig.joints.enumerated() where bone.parentJointID.map({ arms.contains(number($0)) }) == true { arms.insert(i) }
        // Cloth that was put on before lies below.
        let others = ruffles(on: wearer), under = others.filter { $0 != old && !Self.lies($0, over: old, ruffle, in: others, scene: self) }
        let worn = (garments(on: wearer).filter { objects[$0]?.garment?.kind != .hat } + under.filter { objects[$0]?.ruffle?.place == ruffle.place }).compactMap { id -> (points: [SIMD3<Double>], faces: [[Int]])? in
            guard let own = objects[id]?.kind.meshData, let cloth = meshes[own.meshID] else { return nil }
            let pulls = own.skinBinding?.vertexWeights ?? [:]
            let into = world.inverse * matrix(of: id, asSeenBy: rig), corners = cloth.corners, places = Dictionary(uniqueKeysWithValues: cloth.vertices.enumerated().map { ($1.id, $0) })
            // Sleeves hang beside the hips and belong to the arms.
            let isSleeve = cloth.vertices.map { vertex in pulls[vertex.id].map { pull in pull.slots.reduce(Float(0)) { arms.contains(Int(pull.joint($1))) ? $0 + pull.share($1) : $0 } > 0.3 } ?? false }
            let faces = cloth.faces.map { f in (0..<Int(f.cornerCount)).map { places[corners[Int(f.cornerStart) + $0].vertexID]! } }
            return (cloth.vertices.map { into.transformPoint(SIMD3(pgVec3d: $0.position)) }, ruffle.place == .waist ? faces.filter { !$0.contains { isSleeve[$0] } } : faces)
        }
        let isOver = under.contains { objects[$0]?.ruffle?.place == ruffle.place }, isDetailed = mesh.faceCount > 4000
        var made = Ruffle.Cloth()
        for detail in Ruffle.Detail.all.dropFirst(isDetailed ? 0 : 5) {
            made = try ruffle.fitted(to: body, bones: (hips, legs.map(number)), over: worn, isOver: isOver, isCarried: hasBones && ruffle.moving != nil, detail: detail)
            if made.garment.triangleCount <= ruffle.triangles ?? .max { break }
        }
        let count = made.garment.triangleCount
        if let limit = ruffle.triangles, count > limit { throw PolyCoreError.invalidOperation("This needs at least \(count) triangles. Ask for \(count), or for fewer layers or less fullness.") }
        let before = old.flatMap { objects[$0] }, id = before?.id ?? new, usual = "\(figure.name) \(ruffle.place.title)", names = Set(objects.values.map { $0.name.lowercased() })
        // A second skirt gets a number, and its materials with it.
        let title = before?.name ?? (names.contains(usual.lowercased()) ? (2...).lazy.map { "\(usual) \($0)" }.first { !names.contains($0.lowercased()) } ?? usual : usual)
        let plain = try MeshHandle.buildFromRaw(id: before?.kind.meshData?.meshID ?? MeshID(), positions: made.garment.points, faceCornerCounts: made.garment.faces.map { UInt32($0.count) },
                                                faceVertexIndices: made.garment.faces.flatMap { $0.map(UInt32.init) }, cornerUVs: made.marks.flatMap { $0 }, faceMaterialSlots: made.garment.slots).get().mesh
        // The shadow under each layer is painted on, so that it also shows in games. The fourth value deepens it in the anime look.
        // Hollow coverage saturates at the usual skirt depth (0.5). Deeper
        // folds still occlude more light at the bottom, leaving crests alone.
        let extra = ruffle.place == .waist ? Float(max(0, ruffle.depth - 0.5)) : 0
        let colors = made.shades.flatMap { $0 }.map { light in
            let hollow = extra * (1 - light) * (1 - light)
            return SIMD4<Float>(0.74 + 0.26 * light - 0.48 * hollow, 0.72 + 0.28 * light - 0.58 * hollow,
                                0.74 + 0.26 * light - 0.52 * hollow, 0.45 + 0.55 * light)
        }
        let isShaded = made.shades.contains { $0.contains { $0 < 0.99 } }
        let shaded = isShaded ? try plain.addingRawColorLayer(name: "Folds", colors: colors) : plain, cloth = isDetailed ? try shaded.smoothlyShaded() : shaded
        var commands = [DocumentCommand](), slots = before?.kind.meshData?.materialSlots ?? []
        func placed(_ picture: ImageResource) -> TextureBinding {
            let known = images.values.filter { $0.sha256 == picture.sha256 }.min { $0.id.uuidString < $1.id.uuidString }
            let image = known ?? ImageResource(name: picture.name, sha256: picture.sha256, format: picture.format, width: picture.width, height: picture.height, encodedBytes: picture.encodedBytes)
            if known == nil { commands.append(.addImage(image: image)) }
            return TextureBinding(imageID: image.id)
        }
        let printed = ruffle.print.image.map(placed)
        for (i, color) in [ruffle.color, ruffle.trim, ruffle.trim].enumerated() {
            let tint = SIMD4(color.x, color.y, color.z, 1)
            if slots.indices.contains(i), var known = slots[i].flatMap({ materials[$0] }) {
                let old = known
                // A picture that somebody chose stays. A print of ours follows the settings.
                let isOurs = known.baseColorTexture.map { used in images[used.imageID].map { image in ClothPrint.allCases.contains { $0 != .none && $0.name == image.name } } ?? false } ?? true
                if i == 0, isOurs { known.baseColorTexture = printed }
                if known.baseColorTexture == nil || i == 2 || isOurs { known.baseColorFactor = tint }
                guard known != old else { continue }
                commands.append(.updateMaterial(material: known))
            } else {
                var new = MaterialResource(name: [title, "\(title) Stitches", "\(title) Lace"][i], baseColorFactor: tint, metallicFactor: 0, roughnessFactor: 0.9)
                new.doubleSided = true
                if i == 0 { new.baseColorTexture = printed }
                if i == 2, let picture = LacePicture.image {
                    new.baseColorTexture = placed(picture)
                    new.alphaMode = .mask(cutoff: 0.5)
                }
                commands.append(.createMaterial(material: new))
                slots.append(new.id)
            }
        }
        if before != nil { commands.append(.replaceMesh(meshID: cloth.meshID, newMesh: cloth, label: "Gather Cloth")) } else {
            commands.append(.addObject(object: SceneObject(id: id, name: title, collectionID: figure.collectionID, parentID: wearer, childOrder: objectOrder.count, kind: .mesh(.init(meshID: cloth.meshID, materialSlots: slots))), mesh: cloth, meshName: title))
        }
        // Skirts that swing have bones of their own, and a change keeps those it can. What lies over such a skirt goes with its bones, so that nothing comes through.
        let used = old.map { ruffleBones(of: $0, on: rig) } ?? [], alone = used.subtracting(others.filter { $0 != old }.flatMap { ruffleBones(of: $0, on: rig) })
        let below = under.lazy.filter { objects[$0]?.ruffle?.place == ruffle.place }.map { self.ruffleBones(of: $0, on: rig) }.first { !$0.isEmpty } ?? []
        var start = self, after = rig, newBones = 0
        let isHung = hasBones && ruffle.moving != nil
        let same = isLook ? old.flatMap { samePulls(of: $0, on: cloth, rig: rig) } : nil
        if let same {
            made.garment.pulls = same
        } else if ruffle.place == .waist, isHung || !used.isEmpty || !below.isEmpty {
            let mine = below.isEmpty && isHung ? rig.joints.filter { used.contains($0.id) } : [], kept = Set(mine.map(\.id))
            // Without its own bones, which may get new places.
            var bare = rig
            bare.joints = rig.joints.filter { !kept.contains($0.id) }
            let lining = min(made.lining, made.garment.points.count), top = bare.joints.firstIndex { $0.id == rig.joints[hips].id } ?? 0
            let before = Dictionary(uniqueKeysWithValues: bare.joints.enumerated().map { ($1.id, $0) })
            func moved(_ pull: VertexSkinInfluence, _ way: (Int) -> Int) -> VertexSkinInfluence { pull.renumbered { UInt16(way(Int($0))) } }
            made.garment.pulls = made.garment.pulls.map { moved($0) { rig.joints.indices.contains($0) ? before[rig.joints[$0].id] ?? top : top } }
            var fresh = [JointNode]()
            if !below.isEmpty {
                let layerBelow = under.filter { objects[$0]?.ruffle?.place == ruffle.place }.flatMap { layer(of: $0, on: rig, world: world) }
                if var pulls = Ruffle.following(made.garment.points, on: layerBelow, reach: body.height * 0.03) {
                    // The nearest fold can hang well below the waistband. Keep the seam on the hips
                    // and ease into the underlying skirt's weights over one sampling distance.
                    let held = Ruffle.influence([(hips, 1)])
                    for (i, free) in made.waistband { pulls[i] = Garment.mix(held, pulls[i], free) }
                    made.garment.pulls = pulls
                }
            } else if isHung {
                let taken = Set(bare.joints.map(\.name))
                let number = mine.first.flatMap { $0.name.split(separator: " ").dropFirst().first.flatMap { Int($0) } } ?? (1...).first { n in !taken.contains { $0.hasPrefix("\(HairSwing.clothName)\(n) ") } }!
                let names = (1...Ruffle.directions).map { "\(HairSwing.clothName)\(number) \($0)" }, known = Dictionary(mine.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
                var layers = Array(made.garment.pulls.prefix(lining))
                fresh = Ruffle.hanging(Array(made.garment.points.prefix(lining)), &layers, on: body, world: world, rig: bare, hips: top, names: names, known: known)
                made.garment.pulls.replaceSubrange(0..<lining, with: layers)
            }
            let missing = fresh.count { joint in !rig.joints.contains { $0.id == joint.id } }
            if isLook, missing > 0, let old {
                // Bones were taken out since. They stay out, and the new cloth hangs on those that are left, as the old one did.
                let was = layer(of: old, on: rig, world: world, all: true), points = made.garment.points
                made.garment.pulls = Ruffle.following(Array(points.prefix(lining)), on: was.filter { !$0.isLining }.map { ($0.point, $0.pull) }, reach: body.height * 0.03) ?? Array(made.garment.pulls.prefix(lining))
                let inner = Array(points.dropFirst(lining)), below = was.filter(\.isLining)
                made.garment.pulls += Ruffle.following(inner, on: (below.isEmpty ? was : below).map { ($0.point, $0.pull) }, reach: body.height * 0.03) ?? inner.map { _ in made.garment.pulls[0] }
            } else {
                if old.flatMap({ objects[$0]?.ruffle?.moving }) != nil { newBones = missing }
                start = try laying(fresh, insteadOf: alone.subtracting(fresh.map(\.id)), under: rig.joints[hips].id, for: id, on: rig)
                after = start.skeletons[rig.id] ?? rig
                let numbers = Dictionary(uniqueKeysWithValues: after.joints.enumerated().map { ($1.id, $0) }), order = bare.joints.map(\.id) + fresh.map(\.id)
                made.garment.pulls = made.garment.pulls.map { moved($0) { numbers[order[$0]] ?? 0 } }
            }
        }
        let pulls = Dictionary(uniqueKeysWithValues: zip(cloth.vertices.map(\.id), made.garment.pulls))
        commands.append(.bindMeshToSkeleton(objectID: id, binding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: pulls, useDualQuaternion: binding.useDualQuaternion)))
        commands.append(.setRuffle(objectID: id, ruffle))
        // Below the bloomers the body is left out, as under clothes, so nothing can show however the figure moves.
        let ids = cloth.vertices.map(\.id), present = Set(ids), groupTitle = MeshObjectData.bloomersGroup, first = min(made.lining, ids.count)
        var groups = (before?.kind.meshData?.vertexGroups ?? []).filter { $0.name != groupTitle }.map { group in
            var group = group
            group.weights = VertexWeights(group.weights.dictionary.filter { present.contains($0.key) })
            return group
        }
        if first < ids.count { groups.append(VertexGroup(id: before?.kind.meshData?.vertexGroups.first { $0.name == groupTitle }?.id ?? VertexGroupID(), name: groupTitle, weights: VertexWeights(Dictionary(uniqueKeysWithValues: ids[first...].map { ($0, Float(1)) })))) }
        if groups != before?.kind.meshData?.vertexGroups ?? [] { commands.append(.setVertexGroups(objectID: id, groups: groups)) }
        if first < ids.count {
            // With two skirts only what both of them cover goes, so that either can be taken off.
            let shared = others.contains { $0 != old && objects[$0]?.kind.meshData?.hasBloomers == true }
            let covered = shared ? made.covered.intersection(data.coveredPoints(under: MeshObjectData.bloomersTitle)) : made.covered
            commands += hiding(body.whole(covered), beside: body.whole(body.edge(of: covered)), on: wearer, data, title: MeshObjectData.bloomersTitle)
        }
        // A belt lies on top of a skirt, also when the skirt comes later. It is laid on the figure as it is now, with the bones of a skirt that swings.
        if ruffle.place == .waist { commands += try start.layingStraps(on: wearer, after: commands, onlyHips: true) }
        let label = before == nil ? "Add \(ruffle.place.title)" : "Change \(ruffle.place.title)"
        guard after != rig || start.clips != clips else { return (.batch(commands: commands, label: label), id, made.garment.triangleCount, newBones) }
        // One change from here to the finished cloth, as for hair with bones.
        let scene = try DocumentReducer.apply(command: .batch(commands: commands, label: label), to: start, selection: .init()).get().snapshot
        return (change(to: scene, label: label), id, made.garment.triangleCount, newBones)
    }
}
