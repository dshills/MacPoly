import Foundation
import PolyCore
import PolyEvaluation
import os
import simd

/// Size, outline, pattern and reach of the lights in one picture, for both ray tracers.
/// Scenes that use none of it, with 16 lights or fewer, keep the kernel and the light masks they always had.
struct LightShapes: Sendable {
    /// Final pictures and the ray traced view take this many lights. Each point then chooses a few of them.
    static let limit = 1024
    /// Pictures on lights are read at this size or smaller.
    private static let pictureSide = 1024

    enum Pattern: Sendable {
        case none
        case profile(columns: Int, levels: [Float])
        /// Bytes in the order red, green, blue, alpha, in sRGB.
        case picture(width: Int, height: Int, cells: [UInt32])
    }

    struct Shape: Sendable {
        /// Radius in meters. For a sun, 1 minus the cosine of half its width.
        var size: Float = 0
        var isEllipse = false
        var pattern = Pattern.none
        /// The directions that a pattern is measured from.
        var ahead = SIMD3<Float>(0, 0, -1), across = SIMD3<Float>(1, 0, 0), above = SIMD3<Float>(0, 1, 0)
        /// Tangent of the outer angle of a spot light.
        var spread: Float = 1

        /// The part of the rectangle around it that a panel fills.
        var share: Float { isEllipse ? .pi / 4 : 1 }

        var isPlain: Bool {
            if case .none = pattern { return size == 0 && !isEllipse }
            return false
        }
    }

    let shapes: [Shape]
    private let lights: [EvaluatedLight]
    private let clusters: [Cluster]

    /// Lights that hang close together. Lights far away are then judged together. Matches PTLightCluster.
    struct Cluster: Sendable {
        var center = SIMD3<Float>.zero
        var radius: Float = 0
        /// Negative for suns, which are equally close to everything.
        var power: Float = 0
        /// Meters, or 0 when a light reaches without end.
        var range: Float = 0
        var first: Int, count: Int
    }

    /// Lights that show in the picture, in the order that the tracer numbers them. A long list is sorted by place.
    static func used(in packet: RenderPacket, forRender: Bool) -> [EvaluatedLight] {
        let lights = Array(packet.lights.lazy.filter { (forRender ? $0.renderVisible : $0.viewportVisible) && $0.intensity > 0 }.prefix(limit))
        return lights.count > ShaderConstants.maxLights ? grouped(lights).flatMap { $0 } : lights
    }

    /// Suns first, then groups that halve the longest side of the space they hang in until each is small.
    private static func grouped(_ lights: [EvaluatedLight]) -> [[EvaluatedLight]] {
        func isSun(_ light: EvaluatedLight) -> Bool { if case .directional = light.kind { true } else { false } }
        let suns = lights.filter(isSun), others = lights.filter { !isSun($0) }
        // The kernel holds 64 groups. Halving can leave them half full.
        let size = max(8, (others.count + 27) / 28)
        func split(_ part: [EvaluatedLight]) -> [[EvaluatedLight]] {
            guard part.count > size else { return part.isEmpty ? [] : [part] }
            var low = part[0].worldPosition, high = low
            for light in part { low = simd_min(low, light.worldPosition); high = simd_max(high, light.worldPosition) }
            let sides = high - low, axis = sides.x >= max(sides.y, sides.z) ? 0 : sides.y >= sides.z ? 1 : 2
            let sorted = part.sorted { ($0.worldPosition[axis], $0.objectID.uuidString) < ($1.worldPosition[axis], $1.objectID.uuidString) }
            return split(Array(sorted[..<(part.count / 2)])) + split(Array(sorted[(part.count / 2)...]))
        }
        let sunGroups = stride(from: 0, to: suns.count, by: max(8, (suns.count + 7) / 8)).map { Array(suns[$0..<min(suns.count, $0 + max(8, (suns.count + 7) / 8))]) }
        return sunGroups + split(others)
    }

    private static func cluster(_ group: [EvaluatedLight], first: Int) -> Cluster {
        var made = Cluster(first: first, count: group.count)
        let place = group.reduce(SIMD3<Float>.zero) { $0 + $1.cameraRelativePosition } / Float(group.count)
        for light in group {
            var power = Float(light.linearColor.max() * light.intensity)
            var extent: Float = Float(light.shaping.sourceRadius)
            if case .area(let width, let height) = light.kind {
                power *= Float(width * height)
                extent = Float((width * width + height * height).squareRoot() / 2)
            }
            if case .directional = light.kind { made.power -= power; continue }
            made.power += power
            made.radius = max(made.radius, simd_distance(light.cameraRelativePosition, place) + extent)
        }
        made.center = place
        let ranges = group.map { Float($0.range ?? 0) }
        made.range = ranges.contains { $0 <= 0 } ? 0 : ranges.max() ?? 0
        return made
    }

    init(_ lights: [EvaluatedLight], images: [ImageID: ImageResource]) {
        self.lights = lights
        var first = 0
        clusters = lights.count > ShaderConstants.maxLights ? Self.grouped(lights).map { group in
            defer { first += group.count }
            return Self.cluster(group, first: first)
        } : []
        shapes = lights.map { Self.shape($0, images: images) }
    }

    /// Whether the tracer needs the kernel that knows about shapes.
    var isNeeded: Bool { lights.count > ShaderConstants.maxLights || shapes.contains { !$0.isPlain } }

    private static func shape(_ light: EvaluatedLight, images: [ImageID: ImageResource]) -> Shape {
        guard light.shaping != .standard else { return Shape() }
        var shape = Shape()
        let ahead = SIMD3<Float>(light.worldDirection), right = SIMD3<Float>(light.worldRight), up = SIMD3<Float>(light.worldUp)
        (shape.ahead, shape.across, shape.above) = (ahead, right, up)
        var takesPicture = false
        switch light.kind {
        case .directional:
            let half = light.shaping.sunAngleDegrees * .pi / 360
            shape.size = Float(2 * sin(half / 2) * sin(half / 2))
            return shape
        case .point:
            shape.size = Float(light.shaping.sourceRadius)
            // A lamp hangs, so its profile starts straight below it.
            (shape.ahead, shape.across, shape.above) = (-up, right, ahead)
        case .spot:
            shape.size = Float(light.shaping.sourceRadius)
            shape.spread = Float(tan(min(acos(min(1, max(-1, light.outerCosine))), 85 * .pi / 180)))
            takesPicture = true
        case .area:
            shape.isEllipse = light.shaping.outline == .ellipse
            takesPicture = true
        }
        switch light.shaping.pattern {
        case .profile(let profile):
            shape.pattern = .profile(columns: profile.columns, levels: profile.levels.map { Float($0) / 65535 })
        case .picture(let id):
            if takesPicture, let image = images[id], let read = picture(image) { shape.pattern = read }
        case nil: break
        }
        return shape
    }

    private static let read = OSAllocatedUnfairLock<[(key: String, pattern: Pattern)]>(initialState: [])

    /// Kept for a while, because the live view prepares its lights again whenever one moves.
    private static func picture(_ image: ImageResource) -> Pattern? {
        if let known = read.withLock({ $0.first { $0.key == image.sha256 }?.pattern }) { return known }
        let scale = min(1, Double(pictureSide) / Double(max(1, image.width, image.height)))
        guard let made = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true, width: max(1, Int(Double(image.width) * scale)),
                                                  height: max(1, Int(Double(image.height) * scale))) else { return nil }
        let cells = stride(from: 0, to: made.bytes.count - 3, by: 4).map { i in
            UInt32(made.bytes[i]) | UInt32(made.bytes[i + 1]) << 8 | UInt32(made.bytes[i + 2]) << 16 | UInt32(made.bytes[i + 3]) << 24
        }
        let pattern = Pattern.picture(width: made.width, height: made.height, cells: cells)
        read.withLock { kept in
            kept.append((image.sha256, pattern))
            if kept.count > 8 { kept.removeFirst() }
        }
        return pattern
    }

    // MARK: Which lights reach which objects

    /// The lights that reach an object, one bit each.
    private func mask(_ object: ObjectID, _ transport: TransportOptions) -> [UInt32] {
        var words = [UInt32](repeating: 0, count: max(1, (lights.count + 31) / 32))
        for (i, light) in lights.enumerated() where transport.allows(light, receiver: object) { words[i / 32] |= 1 << UInt32(i % 32) }
        return words
    }

    /// The words for the shader and the light mask of each object. The words are nil when every light is plain.
    func packed(for objects: some Sequence<ObjectID>, transport: TransportOptions, groups: LightGroupPasses? = nil) -> (words: [UInt32]?, masks: [ObjectID: UInt32]) {
        let chooses = !transport.links.isEmpty || lights.contains { $0.shaping.reach != .everything }
        let objects = chooses ? Set(objects) : []
        let planes = groups?.passes.count ?? 0
        guard isNeeded || planes > 0 else {
            // Bits without a light stay set, as they always were.
            let unused = lights.count >= 32 ? 0 : UInt32.max << UInt32(lights.count)
            return (nil, Dictionary(uniqueKeysWithValues: objects.map { ($0, mask($0, transport)[0] | unused) }))
        }
        let count = max(1, (lights.count + 31) / 32)
        var rows = [[UInt32](repeating: .max, count: count)], known = [rows[0]: UInt32(1)], masks = [ObjectID: UInt32]()
        for object in objects {
            let row = mask(object, transport)
            if let place = known[row] { masks[object] = place; continue }
            rows.append(row)
            known[row] = UInt32(rows.count)
            masks[object] = UInt32(rows.count)
        }
        let clusterStart = 8 + rows.count * count, first = clusterStart + clusters.count * 8, shapeWords = 20
        var words: [UInt32] = [UInt32(count), 8, UInt32(first), UInt32(ShaderConstants.maxLights), UInt32(clusters.count), UInt32(clusterStart), UInt32(planes), 0]
        for row in rows { words += row }
        for cluster in clusters {
            for number in [cluster.center.x, cluster.center.y, cluster.center.z, cluster.radius, cluster.power, cluster.range] { words.append(number.bitPattern) }
            words += [UInt32(cluster.first), UInt32(cluster.count)]
        }
        var cells = [UInt32]()
        for (shape, light) in zip(shapes, lights) {
            let start = UInt32(first + shapes.count * shapeWords + cells.count)
            var kind = 0, columns = 0, height = 0
            switch shape.pattern {
            case .none: break
            case .profile(let wide, let levels):
                (kind, columns, height) = (1, wide, levels.count / wide)
                cells += levels.map(\.bitPattern)
            case .picture(let wide, let high, let picture):
                (kind, columns, height) = (2, wide, high)
                cells += picture
            }
            let numbers: [UInt32] = [shape.size.bitPattern, shape.isEllipse ? 1 : 0, UInt32(kind), start, UInt32(columns), UInt32(height), UInt32((groups?.index(of: light) ?? -1) + 1), shape.spread.bitPattern]
            words += numbers
            for axis in [shape.ahead, shape.across, shape.above] { words += [axis.x.bitPattern, axis.y.bitPattern, axis.z.bitPattern] }
            words += [0, 0, 0]
        }
        return (words + cells, masks)
    }
}

// MARK: - The same rules for the processor

extension LightShapes.Shape {
    /// `away` points from the light. `at` is the place on a panel, from -0.5 to 0.5.
    func color(away: SIMD3<Float>, at: SIMD2<Float> = .zero, onPanel: Bool = false) -> SIMD3<Float> {
        let along = simd_dot(away, ahead), side = SIMD2(simd_dot(away, across), simd_dot(away, above))
        switch pattern {
        case .none: return .one
        case .profile(let columns, let levels):
            let rows = levels.count / columns
            let down = acos(min(1, max(-1, along))) * Float(rows - 1) / .pi
            // The poles have no azimuth. Use the first column for either sign of zero.
            let azimuth = columns == 1 || side == .zero ? 0 : atan2(side.y, side.x)
            let part = azimuth / (2 * .pi) + 1, turn = (part - part.rounded(.down)) * Float(columns)
            let row = min(Int(down), rows - 2), column = Int(turn) % columns, next = (column + 1) % columns
            let a = down - Float(row), b = columns == 1 ? 0 : turn - turn.rounded(.down)
            func level(_ row: Int, _ column: Int) -> Float { levels[row * columns + column] }
            let top = level(row, column) * (1 - b) + level(row, next) * b, low = level(row + 1, column) * (1 - b) + level(row + 1, next) * b
            return SIMD3(repeating: top * (1 - a) + low * a)
        case .picture(let width, let height, let cells):
            var uv = SIMD2<Float>(repeating: 0.5) - at
            if !onPanel {
                guard along > 1e-4 else { return .zero }
                var q = side / (along * spread)
                if width > height { q.x *= Float(height) / Float(width) } else { q.y *= Float(width) / Float(height) }
                guard abs(q.x) <= 1, abs(q.y) <= 1 else { return .zero }
                uv = SIMD2(0.5 + 0.5 * q.x, 0.5 - 0.5 * q.y)
            }
            let place = uv * SIMD2(Float(width), Float(height)) - 0.5, corner = place.rounded(.down), part = place - corner
            func cell(_ x: Float, _ y: Float) -> SIMD3<Float> {
                let word = cells[min(height - 1, max(0, Int(y))) * width + min(width - 1, max(0, Int(x)))]
                func linear(_ shift: UInt32) -> Float {
                    let n = Float(word >> shift & 255) / 255
                    return n <= 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4)
                }
                return SIMD3(linear(0), linear(8), linear(16))
            }
            let top = simd_mix(cell(corner.x, corner.y), cell(corner.x + 1, corner.y), SIMD3(repeating: part.x))
            let low = simd_mix(cell(corner.x, corner.y + 1), cell(corner.x + 1, corner.y + 1), SIMD3(repeating: part.x))
            return simd_mix(top, low, SIMD3(repeating: part.y))
        }
    }

    /// `at` runs from -0.5 to 0.5 across the panel.
    func holds(_ at: SIMD2<Float>) -> Bool { !isEllipse || simd_length_squared(at) <= 0.25 }

    func panelPoint(_ draw: SIMD2<Float>) -> SIMD2<Float> {
        guard isEllipse else { return draw - 0.5 }
        return 0.5 * draw.x.squareRoot() * SIMD2(cos(2 * .pi * draw.y), sin(2 * .pi * draw.y))
    }

    /// A direction to a round light that covers `cap`, 1 minus the cosine of half its width, and the factor that keeps
    /// the light on a surface that faces its middle the same for every size.
    static func aim(_ middle: SIMD3<Float>, cap: Float, _ draw: SIMD2<Float>) -> (direction: SIMD3<Float>, factor: Float) {
        let helper: SIMD3<Float> = abs(middle.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
        let t = simd_normalize(simd_cross(helper, middle)), b = simd_cross(middle, t)
        let low = draw.x * cap, side = max(0, low * (2 - low)).squareRoot(), turn = 2 * Float.pi * draw.y
        return (simd_normalize(t * (side * cos(turn)) + b * (side * sin(turn)) + middle * (1 - low)), 2 / (2 - cap))
    }

    /// Toward a point on a ball, with the distance to its surface.
    static func aim(_ middle: SIMD3<Float>, distance: Float, radius: Float, _ draw: SIMD2<Float>) -> (direction: SIMD3<Float>, distance: Float, factor: Float) {
        let ratioSquared = radius * radius / (distance * distance)
        let share = min(ratioSquared, 0.9999)
        let cap = share / (1 + (1 - share).squareRoot())
        let (direction, factor) = aim(middle, cap: cap, draw)
        guard distance > radius else { return (direction, 0, factor) }

        // Use the sampled angle. Rounding its cosine to a dot product can lose the entire
        // radius of a distant light. Factor sin²(rim) - sin²(sample) for grazing rays.
        let low = draw.x * cap, along = distance * (1 - low)
        let halfChord: Float
        if ratioSquared > share {
            // The capped cone ends inside the silhouette.
            halfChord = max(0, along * along - (distance - radius) * (distance + radius)).squareRoot()
        } else {
            halfChord = radius * max(0, (1 - draw.x) * (1 - low / (2 - cap))).squareRoot()
        }
        // Use the conjugate near the surface, where along and halfChord nearly agree.
        let hit = radius < distance * 0.5 ? along - halfChord : (distance - radius) * ((distance + radius) / (along + halfChord))
        return (direction, hit, factor)
    }
}
