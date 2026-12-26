import Foundation
import simd

/// A figure from a few settings, low-poly or detailed: one closed mesh from the crown to the soles, so that no joint can open,
/// with bones and exact weights. Hair, clothes and props go on as objects of their own.
public struct CharacterBody: Sendable, Equatable {
    public enum Build: String, Sendable, CaseIterable, Codable, Identifiable {
        case hero, tall, small, stocky, realistic
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    /// Meters from the soles to the crown.
    public var height: Double
    /// Shares of the height: the head from chin to crown, and the legs from the floor to the hip joint.
    public var head: Double, legs: Double
    /// 1 is an ordinary build. Bigger is broader and thicker.
    public var width: Double
    public var detail: Detail
    /// Expose the knees and calves between shorts and ankle shoes on a detailed figure.
    public var bareLegs = false
    /// Additional surface relief on the limbs and hands, with pose-driven joint volume.
    /// Zero keeps the original surface and omits the corrective shape keys.
    public var muscleTone = 0.0
    /// Only a detailed body has a face that can be shaped.
    public var face: FaceShape
    /// Linear colors.
    public var colors: [Part: SIMD3<Double>]
    /// Brows without a color of their own are a shade of the hair and follow it.
    let browsFollowHair: Bool
    /// A full hand has bones, knuckles and a nail for every finger. Without it all fingers share their bones. A low-poly body always has the simple hand.
    public var hand: HandModel.Look?
    public var hasFullHands: Bool { detail != .lowPoly && hand != nil }

    public enum Part: String, Sendable, CaseIterable, Codable {
        case skin, hair, top, bottom, shoes, eyes
        case lips
        /// Only a detailed body has these.
        case belt, eyeWhites, pupils
        case brows
        /// The dark inside of the mouth.
        case mouth
        /// Only the face of an anime figure has these. Lines are the folds of the lids.
        case irisRims, glints, lashes, lines
        static let natural: [Part] = [.skin, .hair, .top, .bottom, .shoes, .eyes, .lips, .belt, .eyeWhites, .pupils, .brows, .mouth]
        /// Only a full hand has these.
        case nails
        public static let lowPoly: [Part] = [.skin, .hair, .top, .bottom, .shoes, .eyes, .lips, .brows, .mouth]
    }

    public static let ordinaryColors: [Part: SIMD3<Double>] = [
        .skin: [0.78, 0.47, 0.31], .hair: [0.13, 0.055, 0.03], .top: [0.06, 0.26, 0.30], .bottom: [0.10, 0.085, 0.11], .shoes: [0.17, 0.075, 0.035], .eyes: [0.012, 0.012, 0.018],
        .eyeWhites: [0.76, 0.75, 0.72], .pupils: [0.006, 0.006, 0.007], .mouth: [0.045, 0.010, 0.010]
    ]

    public init(_ build: Build = .hero, height: Double? = nil, head: Double? = nil, legs: Double? = nil, width: Double? = nil, detail: Detail = .lowPoly, face: FaceShape = .init(), hand: HandModel.Look? = .ordinary, colors: [Part: SIMD3<Double>] = [:]) {
        var usual: (Double, Double, Double, Double)
        switch build {
        case .hero: usual = (1.5, 0.215, 0.455, 1)
        case .tall: usual = (1.95, 0.165, 0.505, 0.95)
        case .small: usual = (1.0, 0.30, 0.385, 1.05)
        case .stocky: usual = (1.4, 0.215, 0.395, 1.38)
        case .realistic: usual = (1.75, 0.135, 0.50, 0.92)
        }
        // A drawn face belongs on a grown-up body: the hero then stands a good seven heads tall.
        if face.style == .anime, build == .hero { usual = (1.7, 0.135, 0.54, 0.70) }
        self.height = height ?? usual.0
        self.head = head ?? usual.1
        self.legs = legs ?? usual.2
        self.width = width ?? usual.3
        self.detail = detail
        self.face = face
        self.hand = hand
        var all = Self.ordinaryColors
        if detail != .lowPoly { all[.eyes] = [0.10, 0.045, 0.02] }
        let isAnime = face.style == .anime && detail != .lowPoly
        if isAnime { all.merge([.skin: [0.89, 0.53, 0.37], .eyes: [0.46, 0.74, 0.95], .eyeWhites: [0.90, 0.88, 0.88], .pupils: [0.006, 0.008, 0.028], .hair: [0.86, 0.57, 0.20], .mouth: [0.20, 0.035, 0.035]]) { $1 } }
        all.merge(colors) { $1 }
        // Lips, brows and belt go with the skin, the hair and the shoes, unless they have a color of their own.
        all[.lips] = colors[.lips] ?? all[.skin]! * (isAnime ? [0.94, 0.70, 0.68] : [0.82, 0.60, 0.68])
        all[.irisRims] = colors[.irisRims] ?? all[.eyes]! * [0.02, 0.02, 0.09]
        all[.lines] = colors[.lines] ?? all[.skin]! * [0.92, 0.76, 0.70]
        all[.lashes] = colors[.lashes] ?? [0.022, 0.009, 0.008]
        all[.glints] = colors[.glints] ?? .one
        all[.brows] = colors[.brows] ?? all[.hair]! * (isAnime ? Self.drawnBrows : ColorLink.brows)
        browsFollowHair = colors[.brows] == nil
        all[.nails] = colors[.nails] ?? simd_min(all[.skin]! * [1.05, 0.86, 0.92], .one)
        all[.belt] = colors[.belt] ?? all[.shoes]! * 0.55
        self.colors = all
    }

    /// Drawn brows are much darker than the hair, so that they still carry the look under a fringe.
    static let drawnBrows = 0.17

    static func ordinaryColor(_ part: Part, _ detail: Detail) -> SIMD3<Double> { CharacterBody(detail: detail).colors[part] ?? .one }

    /// What has to change before a body can be made, in words.
    public var problem: String? {
        guard (0.1...20).contains(height) else { return "The height goes from 0.1 to 20 meters." }
        guard (0.10...0.42).contains(head) else { return "The head takes 0.10 to 0.42 of the height." }
        guard (0.25...0.60).contains(legs) else { return "The legs take 0.25 to 0.60 of the height." }
        guard head + legs <= 0.78 else { return "Head and legs together take more than 0.78 of the height, which leaves no room for a chest." }
        guard (0.6...1.8).contains(width) else { return "The width goes from 0.6 to 1.8." }
        guard (0...1).contains(muscleTone) else { return "Muscle tone goes from 0 to 1." }
        if muscleTone > 0, detail == .lowPoly { return "Muscle tone needs medium, high or highest detail." }
        if bareLegs, detail == .lowPoly { return "Bare legs need medium, high or highest detail." }
        if face.style == .anime, detail == .lowPoly { return "An anime face needs the detail medium, high or highest." }
        if let problem = face.problem { return problem }
        if let problem = hand?.problem { return problem }
        guard colors.values.allSatisfy({ $0.isFinite && $0.min() >= 0 && $0.max() <= 1 }) else { return "Color values go from 0 to 1." }
        return nil
    }

    public struct Made: Sendable {
        public let mesh: MeshHandle
        public let skeleton: SkeletonResource
        public let binding: MeshSkinBinding
        /// The part of the figure in each material slot.
        public let slots: [Part]
        /// How the points of the mesh move for each expression.
        public let expressions: [(expression: FaceExpression, deltas: [UInt64: SIMD3<Double>])]
    }

    /// The figure stands on the floor at zero, faces +Z and holds its arms out.
    public func make(name: String, meshID: MeshID = MeshID()) throws -> Made {
        if let problem { throw PolyCoreError.invalidOperation(problem) }
        if detail != .lowPoly { return try makeDetailed(name: name, meshID: meshID) }
        let h = height, w = width, chin = h * (1 - head), hip = h * legs, neck = chin - h * 0.022, trunk = neck - hip
        let bulk = w.squareRoot()
        // Limbs, seen from the front.
        let armR = h * 0.030 * bulk, legR = h * 0.050 * bulk
        let half = min(h * 0.112 * w, trunk * 0.62), shoulderX = half * 0.92, shoulderY = neck - trunk * 0.135
        let arm = (hip * 0.40 + trunk * 0.42), ankleX = max(h * 0.052 * w, legR * 1.12), ankleY = h * 0.050, footZ = h * 0.06
        var markers = HumanRigMarkers(points: [
            .hips: [0, hip + h * 0.015, 0], .spine: [0, hip + trunk * 0.30, 0], .neck: [0, neck - h * 0.004, 0],
            .shoulder: [shoulderX, shoulderY, 0], .elbow: [shoulderX + arm * 0.52, shoulderY, -h * 0.0015], .wrist: [shoulderX + arm, shoulderY, 0],
            .knee: [ankleX * 0.98, ankleY + (hip - ankleY) * 0.50, h * 0.004], .ankle: [ankleX, ankleY, 0]
        ], bounds: BoundingBox3d(min: [-shoulderX - arm * 1.2, 0, -h * 0.1], max: [shoulderX + arm * 1.2, h, h * 0.1]), center: 0)
        markers[.neck].y = min(markers[.neck].y, h * 0.98)
        var rig = try markers.skeleton(name: name)
        let palm = h * 0.0215 * (1 + head)
        for s in ["L", "R"] { try rig.addMitten(side: s, knuckles: palm * 1.55, middle: palm * 2.55, tip: palm * 3.6) }
        rig.recomputeInverseBindMatrices()
        func bone(_ name: String) throws -> Int {
            guard let i = rig.joints.firstIndex(where: { $0.name == name }) else { throw PolyCoreError.invalidOperation("The skeleton has no \(name).") }
            return i
        }

        var points = [SIMD3<Double>](), pulls = [[(Int, Double)]](), faces = [[Int]](), parts = [Part]()
        func add(_ p: SIMD3<Double>, _ pull: [(Int, Double)]) -> Int { points.append(p); pulls.append(pull); return points.count - 1 }
        func face(_ corners: [Int], _ part: Part) { faces.append(corners); parts.append(part) }
        let hips = try bone("Hips"), spine = try bone("Spine"), chest = try bone("Chest"), throat = try bone("Neck"), skull = try bone("Head")

        // Trunk and head: rings of ten, front first, then to the figure's left.
        let ten = 10
        func ring(_ y: Double, _ a: Double, _ b: Double, z: Double = 0, flat: Double = 0, _ pull: (Int) -> [(Int, Double)]) -> [Int] {
            (0..<ten).map { k in
                let t = Double.pi / 2 - 2 * .pi * Double(k) / Double(ten)
                // `flat` pushes the ring toward a rounded box.
                let s = 1 + flat * abs(sin(2 * t)) * 0.5
                return add([a * cos(t) * s, y, z + b * sin(t) * s], pull(k))
            }
        }
        func leg(_ k: Int) -> String? { (1...4).contains(k) ? "Thigh.L" : (6...9).contains(k) ? "Thigh.R" : nil }
        func shoulder(_ k: Int) -> String? { k == 2 || k == 3 ? "L" : k == 7 || k == 8 ? "R" : nil }
        let thighs = try (bone("Thigh.L"), bone("Thigh.R"))
        let crotch = hip - h * 0.045
        let r0 = ring(crotch, h * 0.098 * w, h * 0.064 * bulk) { k in
            switch leg(k) { case "Thigh.L": [(hips, 0.45), (thighs.0, 0.55)]; case "Thigh.R": [(hips, 0.45), (thighs.1, 0.55)]; default: [(hips, 0.8), (thighs.0, 0.1), (thighs.1, 0.1)] }
        }
        for k in [0, 5] { points[r0[k]].y -= h * 0.006 }
        let r1 = ring(hip + h * 0.012, h * 0.094 * w, h * 0.067 * bulk) { k in leg(k) == nil ? [(hips, 1)] : [(hips, 0.9), (leg(k) == "Thigh.L" ? thighs.0 : thighs.1, 0.1)] }
        let waist = hip + trunk * 0.33
        let r2 = ring(waist, h * 0.077 * w, h * 0.056 * bulk) { _ in [(hips, 0.35), (spine, 0.65)] }
        func side(_ k: Int, _ own: Double) throws -> [(Int, Double)] {
            guard let s = shoulder(k) else { return [(chest, 1)] }
            return [(chest, 1 - own), (try bone("Upper Arm." + s), own)]
        }
        let pulls3 = try (0..<ten).map { try side($0, 0.18) }, pulls4 = try (0..<ten).map { try side($0, 0.40) }, pulls5 = try (0..<ten).map { try side($0, 0.30) }
        let r3 = ring(shoulderY - armR * 1.15, half * 0.95, h * 0.063 * bulk, flat: 0.2) { k in [(spine, 0.25)] + pulls3[k].map { ($0.0, $0.1 * 0.75) } }
        let r4 = ring(shoulderY, half * 0.97, h * 0.062 * bulk, flat: 0.15) { pulls4[$0] }
        let r5 = ring(shoulderY + armR * 1.0, half * 0.80, h * 0.050 * bulk, z: -h * 0.002) { pulls5[$0] }
        let neckR = min(h * 0.032 * bulk, h * head * 0.24)
        let r6 = ring(neck - h * 0.004, neckR * 1.1, neckR * 1.05) { _ in [(chest, 0.6), (throat, 0.4)] }
        // The skull. Everything above the chin follows the head alone.
        let hh = h * head, hw = hh * 0.40, only = [(skull, 1.0)]
        let r7 = ring(chin + hh * 0.05, neckR * 1.0, neckR * 1.0, z: -hh * 0.02) { _ in [(throat, 0.5), (skull, 0.5)] }
        let r8 = ring(chin + hh * 0.02, hw * 0.62, hw * 0.74, z: hh * 0.05) { _ in only }
        let r9 = ring(chin + hh * 0.22, hw * 0.93, hw * 0.98, z: hh * 0.02) { _ in only }
        let r10 = ring(chin + hh * 0.55, hw * 1.0, hw * 1.04, z: 0) { _ in only }
        let r11 = ring(chin + hh * 0.72, hw * 1.04, hw * 1.12, z: -hh * 0.005) { _ in only }
        let r12 = ring(chin + hh * 0.92, hw * 0.72, hw * 0.78, z: -hh * 0.03) { _ in only }
        let crown = add([0, h, -hh * 0.04], only)
        func wall(_ a: [Int], _ b: [Int], skip: Set<Int> = [], _ part: (Int) -> Part) {
            for k in 0..<a.count where !skip.contains(k) { let n = (k + 1) % a.count; face([a[k], a[n], b[n], b[k]], part(k)) }
        }
        let sleeves: Set = [2, 7]
        wall(r0, r1) { _ in .bottom }
        wall(r1, r2) { _ in .top }
        wall(r2, r3) { _ in .top }
        wall(r3, r4, skip: sleeves) { _ in .top }
        wall(r4, r5, skip: sleeves) { _ in .top }
        wall(r5, r6) { _ in .top }
        wall(r6, r7) { _ in .skin }
        wall(r7, r8) { _ in .skin }
        wall(r8, r9) { (3...6).contains($0) ? .hair : .skin }
        wall(r9, r10) { (2...7).contains($0) ? .hair : .skin }
        wall(r10, r11) { _ in .hair }
        wall(r11, r12) { _ in .hair }
        for k in 0..<ten { face([r12[k], r12[(k + 1) % ten], crown], .hair) }

        for (sign, s) in [(1.0, "L"), (-1.0, "R")] {
            let isLeft = sign > 0
            // Arm: six corners that continue the opening in the trunk, from low in front to low behind and over the top.
            let k0 = isLeft ? 2 : 8, k1 = isLeft ? 3 : 7
            var last = [r3[k0], r3[k1], r4[k1], r5[k1], r5[k0], r4[k0]]
            let upper = try bone("Upper Arm." + s), fore = try bone("Forearm." + s), hand = try bone("Hand." + s)
            let corners: [SIMD2<Double>] = [[-0.87, 0.5], [-0.87, -0.5], [0, -1], [0.87, -0.5], [0.87, 0.5], [0, 1]]
            func cuff(_ x: Double, _ r: Double, tall: Double = 1, deep: Double = 1, y: Double = 0, z: Double = 0, _ pull: [(Int, Double)]) -> [Int] {
                corners.map { add([sign * x, shoulderY + y + $0.x * r * tall, z + $0.y * r * deep], pull) }
            }
            let ex = shoulderX + arm * 0.52, wx = shoulderX + arm, knuckle = try bone("Fingers." + s), finger = try bone("Fingertips." + s)
            let rows: [([Int], Part)] = [
                (cuff(max(shoulderX, half) + arm * 0.10, armR * 1.12, [(chest, 0.08), (upper, 0.92)]), .top),
                (cuff(shoulderX + arm * 0.34, armR * 1.10, [(upper, 1)]), .top),
                (cuff(shoulderX + arm * 0.35, armR * 0.84, [(upper, 1)]), .top),
                (cuff(ex - armR * 0.95, armR * 0.82, [(upper, 0.92), (fore, 0.08)]), .skin),
                (cuff(ex, armR * 0.84, [(upper, 0.5), (fore, 0.5)]), .skin),
                (cuff(ex + armR * 0.95, armR * 0.82, [(upper, 0.08), (fore, 0.92)]), .skin),
                (cuff(wx - palm * 0.2, armR * 0.66, [(fore, 0.55), (hand, 0.45)]), .skin),
                (cuff(wx + palm * 0.8, palm, tall: 0.74, deep: 1.26, z: palm * 0.10, [(hand, 1)]), .skin),
                (cuff(wx + palm * 1.65, palm, tall: 0.72, deep: 1.26, z: palm * 0.08, [(hand, 0.5), (knuckle, 0.5)]), .skin),
                (cuff(wx + palm * 2.6, palm, tall: 0.62, deep: 1.18, z: palm * 0.05, [(knuckle, 0.5), (finger, 0.5)]), .skin),
                (cuff(wx + palm * 3.6, palm, tall: 0.46, deep: 0.90, [(finger, 1)]), .skin)
            ]
            for (row, part) in rows { wall(last, row) { _ in part }; last = row }
            face(last, .skin)

            // Leg: the front and back middle of the trunk close its inside.
            last = isLeft ? [r0[0], r0[1], r0[2], r0[3], r0[4], r0[5]] : [r0[0], r0[9], r0[8], r0[7], r0[6], r0[5]]
            let thigh = isLeft ? thighs.0 : thighs.1, shin = try bone("Shin." + s), foot = try bone("Foot." + s), toes = try bone("Toes." + s)
            func band(_ y: Double, _ r: Double, x: Double, z: Double = 0, turn: Double = 0, _ pull: [(Int, Double)]) -> [Int] {
                (0..<6).map { k in
                    let t = (120 - 60 * Double(k) - turn) * .pi / 180
                    return add([sign * (x + r * cos(t)), y, z + r * sin(t)], pull)
                }
            }
            let knee = markers[.knee], kneeR = legR * 0.80, topX = max(knee.x, legR * 1.02)
            let bands: [([Int], Part)] = [
                (band(crotch - legR * 0.95, legR * 1.02, x: topX, turn: 6, [(hips, 0.04), (thigh, 0.96)]), .bottom),
                (band(knee.y + kneeR * 1.0, kneeR * 1.04, x: knee.x, z: knee.z, [(thigh, 0.92), (shin, 0.08)]), .bottom),
                (band(knee.y, kneeR * 1.02, x: knee.x, z: knee.z, [(thigh, 0.5), (shin, 0.5)]), .bottom),
                (band(knee.y - kneeR * 1.0, kneeR * 0.98, x: knee.x, z: knee.z * 0.8, [(thigh, 0.08), (shin, 0.92)]), .bottom),
                (band(ankleY + h * 0.030, legR * 0.74, x: ankleX, [(shin, 1)]), .bottom),
                (band(ankleY + h * 0.029, legR * 0.86, x: ankleX, [(shin, 0.85), (foot, 0.15)]), .shoes)
            ]
            for (row, part) in bands { wall(last, row) { _ in part }; last = row }
            // Shoe: toe, ball and heel corners. The ball lies exactly below its joint.
            func shoe(_ y: (toe: Double, ball: Double, heel: Double), _ grow: Double) -> [Int] {
                let wide = h * 0.030 * bulk * grow, tip = footZ + h * 0.052 * grow, back = -h * 0.040 * grow
                return [add([sign * (ankleX - wide * 0.66), y.toe, tip], [(toes, 1)]), add([sign * (ankleX + wide * 0.80), y.toe, tip * 0.97], [(toes, 1)]),
                        add([sign * (ankleX + wide * 1.12), y.ball, footZ], [(foot, 0.5), (toes, 0.5)]), add([sign * (ankleX + wide * 0.80), y.heel, back], [(foot, 1)]),
                        add([sign * (ankleX - wide * 0.80), y.heel, back], [(foot, 1)]), add([sign * (ankleX - wide * 0.96), y.ball, footZ], [(foot, 0.5), (toes, 0.5)])]
            }
            let mid = shoe((h * 0.022, h * 0.034, h * 0.040), 0.96), sole = shoe((0, 0, 0), 1.04)
            wall(last, mid) { _ in .shoes }
            wall(mid, sole) { _ in .shoes }
            face([sole[0], sole[1], sole[2], sole[5]], .shoes)
            face([sole[5], sole[2], sole[3], sole[4]], .shoes)

            // An eye, set into the face.
            let ey = chin + hh * FaceExpressions.simpleEye.y, eyeX = hw * 0.40, r = hh * 0.052, ez = hw * 0.985
            func oval(_ z: Double, _ size: Double) -> [Int] {
                (0..<6).map { k in let t = Double(k) * .pi / 3 + .pi / 6; return add([sign * eyeX + r * size * cos(t), ey + r * 1.5 * size * sin(t), z - abs(r * size * cos(t)) * 0.12], only) }
            }
            let inside = oval(ez - hh * 0.09, 1), front = oval(ez - hh * 0.012, 1)
            wall(inside, front) { _ in .eyes }
            face(front, .eyes)
            face(inside, .eyes)
        }

        // Two brows and a mouth lie on the face. They come last, so that every point before them keeps its place in the mesh.
        typealias Row = (y: Double, x: Double, near: Double, side: Double)
        func row(_ y: Double, _ a: Double, _ b: Double, _ z: Double) -> Row {
            (y, 0.4 * a * sin(Double.pi / 5), z + 0.4 * b, z + 0.4 * b * cos(Double.pi / 5))
        }
        let rows = [row(0.02, 0.62, 0.74, 0.05), row(0.22, 0.93, 0.98, 0.02), row(0.55, 1, 1.04, 0), row(0.72, 1.04, 1.12, -0.005)]
        /// How far the flat faces of the head reach forward, in head units.
        func front(_ x: Double, _ y: Double) -> Double {
            let i = min(max((rows.firstIndex { $0.y > y } ?? 3) - 1, 0), 2), low = rows[i], high = rows[i + 1], t = (y - low.y) / (high.y - low.y)
            let wide = low.x + (high.x - low.x) * t, near = low.near + (high.near - low.near) * t, side = low.side + (high.side - low.side) * t
            return near + (side - near) * abs(x) / wide
        }
        func onFace(_ x: Double, _ y: Double, _ off: Double) -> Int { add([x * hh, chin + y * hh, (front(x, y) + off) * hh], only) }
        let browStart = points.count
        for sign in [1.0, -1.0] {
            let ends = [(0.088, FaceExpressions.simpleBrow.inner, 0.011), (0.222, FaceExpressions.simpleBrow.outer, 0.007)].map { x, y, half in
                [(-half, -0.02), (half, -0.02), (half, 0.012), (-half, 0.012)].map { onFace(sign * x, y + $0.0, $0.1) }
            }
            wall(ends[0], ends[1]) { _ in .brows }
            for end in ends { face(end, .brows) }
        }
        let mouthStart = points.count
        func lips(_ wide: Double, _ low: Double, _ high: Double, _ off: Double) -> [Int] {
            [(-1.0, 0.75), (-0.5, -0.8), (0, -1), (0.5, -0.8), (1, 0.75), (0.5, 0.9), (0, 0.75), (-0.5, 0.9)].map { x, y in
                onFace(FaceExpressions.simpleMouth.y * wide * x, FaceExpressions.simpleMouth.x + (y < 0 ? low : high) * y, off)
            }
        }
        let buried = lips(1, 0.018, 0.014, -0.03), rim = lips(1, 0.018, 0.014, 0.008), gap = lips(0.80, 0.0015, 0.0015, 0.006)
        wall(buried, rim) { _ in .lips }
        wall(rim, gap) { _ in .lips }
        // Upright strips follow the bend in the middle of the face, also when the mouth is open.
        for strip in [[0, 1, 7], [1, 2, 6, 7], [2, 3, 5, 6], [3, 4, 5]] { face(strip.map { gap[$0] }, .mouth) }
        face(buried, .lips)
        let eyes = Set(zip(faces, parts).filter { $1 == .eyes }.flatMap(\.0)), form = FaceExpressions(u: hh, chin: chin, front: front, isLowPoly: true)
        func region(_ i: Int) -> FaceExpressions.Region? { i >= mouthStart ? .mouth : i >= browStart ? .brow : eyes.contains(i) ? .eye : pulls[i].contains { $0.0 == skull } ? .skin : nil }

        faces = Self.facingOut(faces, points)
        let slots = Part.lowPoly
        let mesh = try MeshHandle.buildFromRaw(id: meshID, positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0.map { UInt32($0) } },
                                               cornerUVs: nil, faceMaterialSlots: parts.map { UInt32(slots.firstIndex(of: $0) ?? 0) }).get().mesh
        var weights = [UInt64: VertexSkinInfluence]()
        for (vertex, pull) in zip(mesh.vertices, pulls) {
            var bones = SIMD4<UInt16>.zero, share = SIMD4<Float>.zero
            for (i, item) in pull.sorted(by: { $0.1 > $1.1 }).prefix(4).enumerated() { bones[i] = UInt16(item.0); share[i] = Float(item.1) }
            weights[vertex.id] = VertexSkinInfluence(jointIndices: bones, weights: share)
        }
        return Made(mesh: mesh, skeleton: rig, binding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights), slots: slots,
                    expressions: FaceExpression.basic.map { ($0, Self.byVertex(form.shifts($0, points, region), mesh)) })
    }

    static func byVertex(_ shifts: [Int: SIMD3<Double>], _ mesh: MeshHandle) -> [UInt64: SIMD3<Double>] {
        let vertices = mesh.vertices
        return Dictionary(uniqueKeysWithValues: shifts.map { (vertices[$0].id, $1) })
    }

    /// Turns every face of each closed part the same way, and then outward.
    static func facingOut(_ faces: [[Int]], _ points: [SIMD3<Double>]) -> [[Int]] {
        struct Edge: Hashable { let a, b: Int }
        var result = faces, owners = [Edge: [Int]](), seen = Set<Int>()
        for (i, f) in faces.enumerated() { for k in f.indices { let a = f[k], b = f[(k + 1) % f.count]; owners[Edge(a: min(a, b), b: max(a, b)), default: []].append(i) } }
        func has(_ f: [Int], _ a: Int, _ b: Int) -> Bool { f.indices.contains { f[$0] == a && f[($0 + 1) % f.count] == b } }
        for first in faces.indices where seen.insert(first).inserted {
            var part = [first], next = 0
            while next < part.count {
                let i = part[next], f = result[i]
                next += 1
                for k in f.indices {
                    let a = f[k], b = f[(k + 1) % f.count]
                    for j in owners[Edge(a: min(a, b), b: max(a, b))] ?? [] where seen.insert(j).inserted {
                        if has(result[j], a, b) { result[j].reverse() }
                        part.append(j)
                    }
                }
            }
            let volume = part.reduce(0.0) { sum, i in
                let f = result[i], a = points[f[0]]
                return sum + (1..<(f.count - 1)).reduce(0.0) { $0 + simd_dot(a, simd_cross(points[f[$1]], points[f[$1 + 1]])) }
            }
            if volume < 0 { for i in part { result[i].reverse() } }
        }
        return result
    }
}

extension SkeletonResource {
    /// Two bones that close a simple hand: all fingers together, and their tips. They continue the hand along its own direction.
    mutating func addMitten(side: String, knuckles: Double, middle: Double, tip: Double) throws {
        guard let hand = joints.first(where: { $0.name == "Hand." + side }) else { throw PolyCoreError.invalidOperation("The skeleton has no Hand.\(side).") }
        let first = JointNode(name: "Fingers." + side, parentJointID: hand.id, restLocalTransform: Transform(translation: [0, knuckles, 0]), boneLength: middle - knuckles)
        joints.append(first)
        joints.append(JointNode(name: "Fingertips." + side, parentJointID: first.id, restLocalTransform: Transform(translation: [0, middle - knuckles, 0]), boneLength: tip - middle))
    }
}
