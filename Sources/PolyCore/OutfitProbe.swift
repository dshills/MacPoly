import Foundation
import simd

/// Finds places where something that lies under clothes at rest comes through them in a pose.
public struct OutfitProbe: Sendable {
    public struct Hole: Sendable, Equatable {
        /// The piece that something comes through, and what comes through it.
        public let piece: ObjectID, under: ObjectID
        public let bone: Int
        /// How far it sticks out, in meters of the figure's own space, and where.
        public let depth: Double, point: SIMD3<Double>
    }

    private struct Layer: Sendable {
        let id: ObjectID
        var rest = [SIMD3<Double>](), bones = [SIMD4<Int>](), share = [SIMD4<Double>](), faces = [[Int]]()

        func posed(_ skin: [simd_double4x4]) -> [SIMD3<Double>] {
            rest.indices.map { i in
                var sum = SIMD3<Double>.zero
                for k in 0..<4 where share[i][k] > 0 { sum += skin[bones[i][k]].transformPoint(rest[i]) * share[i][k] }
                return sum
            }
        }
    }
    /// A point or the middle of a face that is out of sight at rest.
    private struct Spot: Sendable { let layer: Int, face: Int, point: Int?, over: Int, normal: SIMD3<Double> }

    private var layers = [Layer](), spots = [Spot](), gloves = Set<Int>()
    /// The faces of the body that clothes leave out.
    private var left = [[Int]]()
    private let height: Double
    /// How many places are looked at.
    public var count: Int { spots.count }

    /// Nil when the figure wears nothing.
    public init?(_ wearer: ObjectID, in scene: DocumentSnapshot) {
        guard let id = scene.objects[wearer]?.kind.meshData?.skinBinding?.skeletonID, let rig = scene.skeletons[id] else { return nil }
        let worn = scene.garments(on: wearer)
        guard !worn.isEmpty else { return nil }
        var tall = (low: Double.infinity, high: -Double.infinity)
        // A chin that rests on a collar is no hole.
        let head = (try? HumanBones.found(in: rig)).flatMap { bones in rig.joints.firstIndex { $0.id == bones.head } }
        var skin = [[Int]]()
        for object in [wearer] + worn {
            guard let data = scene.objects[object]?.kind.meshData, let mesh = scene.meshes[data.meshID], let binding = data.skinBinding else { continue }
            let world = scene.matrix(of: object, asSeenBy: rig), hidden = [data.covered, data.covered(under: MeshObjectData.bloomersTitle)].filter { !$0.isEmpty }
            var layer = Layer(id: object), place = [UInt64: Int]()
            for vertex in mesh.vertices {
                guard let pull = binding.vertexWeights[vertex.id]?.four else { continue }
                place[vertex.id] = layer.rest.count
                layer.rest.append(world.transformPoint(SIMD3(pgVec3d: vertex.position)))
                layer.bones.append(SIMD4<Int>((0..<4).map { min(Int(pull.jointIndices[$0]), rig.joints.count - 1) }))
                layer.share.append(SIMD4<Double>(pull.weights))
                tall = (min(tall.low, layer.rest.last!.y), max(tall.high, layer.rest.last!.y))
            }
            let corners = mesh.corners
            let fabricSlots = scene.objects[object]?.garment?.tints.count
            var skinIndex = [Int: Int]()
            for face in mesh.faces {
                let ids = (0..<Int(face.cornerCount)).map { corners[Int(face.cornerStart) + $0].vertexID }
                if layers.isEmpty { skin.append(ids.compactMap { place[$0] }) }
                guard !hidden.contains(where: { part in ids.reduce(Float(0)) { $0 + (part[$1] ?? 0) } / Float(ids.count) >= 0.5 }) else {
                    if layers.isEmpty { left.append(ids.compactMap { place[$0] }) }
                    continue
                }
                let ring = ids.compactMap { place[$0] }
                // Coarse body faces are clipped at hems and stored with the garment,
                // after its fabric materials. Test these patches as exposed skin.
                // Treating them as a second collar makes a shirt hit its wearer's neck.
                if let fabricSlots, face.materialSlot >= fabricSlots, !layers.isEmpty {
                    var patch = [Int]()
                    for i in ring {
                        if let previous = skinIndex[i] {
                            patch.append(previous)
                        } else {
                            let index = layers[0].rest.count
                            skinIndex[i] = index
                            patch.append(index)
                            layers[0].rest.append(layer.rest[i])
                            layers[0].bones.append(layer.bones[i])
                            layers[0].share.append(layer.share[i])
                        }
                    }
                    layers[0].faces.append(patch)
                } else {
                    layer.faces.append(ring)
                }
            }
            layers.append(layer)
        }
        height = max(tall.high - tall.low, 1e-9)
        guard layers.count > 1 else { return nil }
        let points = layers.map(\.rest)
        let body = ClothSearch([(points[0], skin)], cell: height * 0.025)
        for over in 1..<layers.count {
            let cloth = search(over, points), isHat = scene.objects[layers[over].id]?.garment?.kind == .hat
            // Leather lies close to a finger. What is further away covers the finger beside it.
            let isGlove = scene.objects[layers[over].id]?.garment?.kind == .gloves
            if isGlove { gloves.insert(over) }
            for (l, layer) in layers[..<over].enumerated() {
                /// Whether a place is covered at rest. The side of a cuff or collar that looks at the skin is never seen.
                func isUnder(_ p: SIMD3<Double>, _ way: SIMD3<Double>, _ i: Int) -> Bool {
                    if l == 0 { if !isHat, layer.bones[i][0] == head { return false } } else if body.reach(from: p, along: way, within: height * 0.012) > 0 { return false }
                    return cloth.reach(from: p, along: way, within: height * (isGlove ? 0.003 : 0.05)) > 0
                }
                let normals = FittingBody.normals(points[l], layer.faces)
                var seen = Set<Int>()
                for (f, face) in layer.faces.enumerated() {
                    for i in face where seen.insert(i).inserted {
                        if isUnder(points[l][i], normals[i], i) { spots.append(Spot(layer: l, face: f, point: i, over: over, normal: normals[i])) }
                    }
                    let (middle, way) = Self.middle(face, points[l])
                    if isUnder(middle, way, face[0]) { spots.append(Spot(layer: l, face: f, point: nil, over: over, normal: way)) }
                }
            }
        }
    }

    private static func middle(_ face: [Int], _ points: [SIMD3<Double>]) -> (SIMD3<Double>, SIMD3<Double>) {
        var way = SIMD3<Double>.zero
        for k in 1..<max(1, face.count - 1) { way += simd_cross(points[face[k]] - points[face[0]], points[face[k + 1]] - points[face[0]]) }
        return (face.reduce(.zero) { $0 + points[$1] } / Double(max(face.count, 1)), way.normalized() ?? [0, 1, 0])
    }

    /// Whether a face of the cloth belongs to this place at rest. An arm that rests against the neck brings its sleeve along, which is no hole.
    private func isNear(_ hit: ClothSearch.Hit, _ spot: Spot, _ over: Int) -> Bool {
        let layer = layers[spot.layer], p = spot.point.map { layer.rest[$0] } ?? Self.middle(layer.faces[spot.face], layer.rest).0, cloth = layers[over], ring = cloth.faces[hit.face]
        // The underside of a cuff is seen on purpose.
        guard simd_dot(Self.middle(ring, cloth.rest).1, spot.normal) > 0.35 else { return false }
        // Locate the actual hit on the undeformed triangle. A long sleeve
        // triangle can have a corner near the collar even when the hit is on the arm.
        let restHit = hit.position(on: ring, in: cloth.rest)
        return simd_distance(restHit, p) < height * 0.09
    }

    private func search(_ layer: Int, _ points: [[SIMD3<Double>]]) -> ClothSearch { ClothSearch([(points[layer], layers[layer].faces)], cell: height * 0.025) }

    /// Places at rest where the body is left out and nothing covers it, so that one looks right through the figure.
    public func gaps() -> [SIMD3<Double>] {
        let cover = ClothSearch(layers.map { ($0.rest, $0.faces) }, cell: height * 0.025), rest = layers[0].rest, step = height * 0.012, floor = rest.map(\.y).min() ?? 0
        // The whole body stands in the way of a look from outside too, such as the other leg.
        let all = ClothSearch(layers.map { ($0.rest, $0.faces) } + [(rest, left)], cell: height * 0.05)
        func isSeen(_ p: SIMD3<Double>, _ way: SIMD3<Double>) -> Bool {
            let side = (abs(way.y) < 0.9 ? simd_cross(way, [0, 1, 0]) : simd_cross(way, [1, 0, 0])).normalized() ?? [1, 0, 0], other = simd_cross(way, side)
            let looks = [way] + (0..<8).map { k in let a = Double(k) * .pi / 4; return simd_normalize(way + (side * cos(a) + other * sin(a)) * 0.7) }
            return looks.count { all.reach(from: p + way * (height * 0.001), along: $0, within: height * 0.6) == 0 } >= 5
        }
        var found = [SIMD3<Double>]()
        for face in left where face.count > 2 {
            let (middle, way) = Self.middle(face, rest)
            // Nobody sees the soles.
            if way.y < -0.7, middle.y < floor + height * 0.02 { continue }
            for k in 1..<(face.count - 1) {
                let a = rest[face[0]], b = rest[face[k]], c = rest[face[k + 1]]
                let n = max(2, min(24, Int((max(simd_distance(a, b), simd_distance(b, c), simd_distance(c, a)) / step).rounded(.up))))
                for i in 0..<n { for j in 0..<(n - i) {
                    let p = a + (b - a) * ((Double(i) + 1.0 / 3) / Double(n)) + (c - a) * ((Double(j) + 1.0 / 3) / Double(n))
                    // It starts inside. A strip of skin that a piece brings along lies exactly here, and cloth cuts the corners of a coarse body.
                    if cover.reach(from: p - way * (height * 0.03), along: way, within: height * 0.126) == 0, isSeen(p, way) { found.append(p) }
                } }
            }
        }
        return found
    }

    /// `skin` moves each bone from rest to the pose. Deeper than `least`, a share of the height, counts.
    public func holes(_ skin: [simd_double4x4], least: Double = 0.0015) -> [Hole] {
        let points = layers.map { $0.posed(skin) }, normals = zip(layers, points).map { FittingBody.normals($1, $0.faces) }
        var found = [Hole]()
        for over in 1..<layers.count {
            // Behind a finger is the glove of the next one, so gloves are looked for less deep than a finger is thick.
            let cloth = search(over, points), deepest = height * (gloves.contains(over) ? 0.005 : 0.02)
            for spot in spots where spot.over == over {
                let (middle, flat) = Self.middle(layers[spot.layer].faces[spot.face], points[spot.layer])
                let p = spot.point.map { points[spot.layer][$0] } ?? middle, way = spot.point.map { normals[spot.layer][$0] } ?? flat
                guard cloth.reach(from: p, along: way, within: height * 0.05) == 0, let deep = cloth.nearest(from: p, along: -way, within: deepest, where: { isNear($0, spot, over) }), deep > height * least else { continue }
                let i = spot.point ?? layers[spot.layer].faces[spot.face][0]
                found.append(Hole(piece: layers[over].id, under: layers[spot.layer].id, bone: layers[spot.layer].bones[i][0], depth: deep, point: p))
            }
        }
        return found
    }
}

extension MeshObjectData {
    static let coveredTitle = "Under Clothes"
    /// Skin below the bloomers of a skirt has a part of its own, so that clothes and skirts come and go without each other.
    static let bloomersTitle = "Under Bloomers"
    /// The points of a skirt that are its bloomers.
    static let bloomersGroup = "Bloomers"
    var hasBloomers: Bool { vertexGroups.contains { $0.name == Self.bloomersGroup && !$0.weights.ids.isEmpty } }

    /// Everything that is left out below clothes and bloomers.
    var hiddenBelowClothes: Set<UInt64> { coveredPoints.union(coveredPoints(under: Self.bloomersTitle)) }

    /// The points that clothes leave out, by how much each counts. A face goes when its corners reach one half on average.
    var covered: [UInt64: Float] { covered(under: Self.coveredTitle) }

    func covered(under title: String) -> [UInt64: Float] {
        guard case .group(let id)? = coveredBy(title)?.reach?.source else { return [:] }
        return vertexGroups.first { $0.id == id }?.weights.dictionary ?? [:]
    }

    /// Those that clothes cover themselves, without the ones beside them.
    var coveredPoints: Set<UInt64> { coveredPoints(under: Self.coveredTitle) }
    func coveredPoints(under title: String) -> Set<UInt64> { Set(covered(under: title).filter { $0.value >= 0.5 }.keys) }

    /// The modifier that leaves them out.
    var coveredBy: ModifierSpec? { coveredBy(Self.coveredTitle) }

    func coveredBy(_ title: String) -> ModifierSpec? {
        modifiers.first { modifier in
            guard case .hide? = modifier.kind.shaping, case .group(let group)? = modifier.reach?.source else { return false }
            return vertexGroups.contains { $0.id == group && $0.name == title }
        }
    }
}
