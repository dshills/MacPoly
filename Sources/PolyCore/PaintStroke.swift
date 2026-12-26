import Foundation
import PolyGeometry
import simd

/// What a brush puts down. A nil value leaves that channel alone.
public struct PaintValues: Sendable, Hashable {
    /// sRGB.
    public var color: SIMD3<Double>?
    public var roughness, metalness: Double?
    /// 0.5 is level, 1 the highest and 0 the lowest place.
    public var height: Double?
    public init(color: SIMD3<Double>? = nil, roughness: Double? = nil, metalness: Double? = nil, height: Double? = nil) {
        self.color = color; self.roughness = roughness; self.metalness = metalness; self.height = height
    }
    public var isEmpty: Bool { planes.isEmpty }
    var planes: [PaintPlane] {
        (color == nil ? [] : [.color]) + (roughness == nil && metalness == nil ? [] : [.finish]) + (height == nil ? [] : [.height])
    }
    var isValid: Bool {
        ([color?.x, color?.y, color?.z, roughness, metalness, height] as [Double?]).allSatisfy { $0.map { $0.isFinite && (0...1).contains($0) } ?? true }
    }
    /// Premultiplied values as the kernel wants them.
    func kernel(_ plane: PaintPlane) -> [Float] {
        switch plane {
        case .color: color.map { [$0.x, $0.y, $0.z].map { Float(ColorService.sRGBToLinear(Float($0))) } + [1] } ?? [0, 0, 0, 0]
        case .finish: [Float(roughness ?? 0), roughness == nil ? 0 : 1, Float(metalness ?? 0), metalness == nil ? 0 : 1]
        case .height: [Float(height ?? 0.5), 1, 0, 0]
        case .mask: [0, 1, 0, 0]
        }
    }
    func channels(_ plane: PaintPlane) -> [Bool] { plane == .finish ? [roughness != nil, metalness != nil] : [true, true] }
}

public struct PaintBrush: Sendable {
    public enum Tool: String, CaseIterable, Sendable { case paint, erase, smear, blur, clone }
    public enum Sizing: String, CaseIterable, Sendable {
        /// Points on the canvas, so zooming in paints finer.
        case screen
        /// Meters on the object, whatever the zoom.
        case scene
    }
    public var tool = Tool.paint
    /// Points or meters, by `sizing`.
    public var radius = 40.0
    public var sizing = Sizing.screen
    public var strength = 1.0
    public var hardness = 0.5
    /// Distance between dabs as a share of the brush width.
    public var spacing = 0.1
    /// How far dabs stray, as a share of the brush width.
    public var scatter = 0.0
    /// Degrees.
    public var angle = 0.0
    public var followsStroke = false
    /// Turns every dab at random.
    public var randomAngle = false
    public var pressureSizes = true
    public var pressureStrengthens = false
    /// Passing a place twice in one stroke adds up.
    public var buildsUp = false
    /// Paints the other side of the object as well, left to right.
    public var mirrors = false
    /// Nil is round.
    public var tip: PaintPicture?
    /// Used instead of the plain color.
    public var picture: PaintPicture?
    public var values = PaintValues(color: [0.8, 0.2, 0.15])
    /// Paints the mask of the layer: 1 shows it, 0 hides it. The values above are not used then.
    public var mask: Double?
    public var seed: UInt32 = 1
    public init() {}

    func validate() throws {
        func inside(_ v: Double, _ r: ClosedRange<Double>) -> Bool { v.isFinite && r.contains(v) }
        guard inside(radius, 1e-6...1e5), inside(strength, 0...1), inside(hardness, 0...1), inside(spacing, 0.02...4), inside(scatter, 0...4),
              angle.isFinite, values.isValid, mask.map({ inside($0, 0...1) }) ?? true else {
            throw PolyCoreError.invalidOperation("A brush needs strength, hardness and values from 0 to 1, spacing from 0.02 to 4 and scatter from 0 to 4.")
        }
        guard mask != nil || !values.isEmpty else { throw PolyCoreError.invalidOperation("Turn on color, roughness, metalness or height to paint.") }
    }
}

/// A picture that lies over the canvas and is painted through.
public struct PaintStencil: Sendable {
    public var picture: PaintPicture
    /// Canvas points.
    public var center: SIMD2<Double>
    /// Width and height in points.
    public var size: SIMD2<Double>
    /// Degrees, clockwise.
    public var angle: Double
    var isValid: Bool {
        [center.x, center.y, size.x, size.y, angle].allSatisfy { $0.isFinite && abs($0) <= 1e6 } && min(size.x, size.y) >= 1e-3
    }
    public init(picture: PaintPicture, center: SIMD2<Double>, size: SIMD2<Double>, angle: Double = 0) {
        self.picture = picture; self.center = center; self.size = size; self.angle = angle
    }
    /// Factors of x, y and 1 that give the place in the picture.
    var map: (u: SIMD3<Double>, v: SIMD3<Double>) {
        let a = angle * .pi / 180, c = cos(a), s = sin(a)
        return ([c / size.x, s / size.x, 0.5 - (c * center.x + s * center.y) / size.x],
                [-s / size.y, c / size.y, 0.5 - (-s * center.x + c * center.y) / size.y])
    }
}

/// Regions of the visible maps that changed, for a live view.
public struct PaintPreviewRegion: Sendable {
    public let imageID: ImageID
    public let dimensions: SIMD2<Int>
    public let x, y, width, height: Int
    /// Tightly packed RGBA8.
    public let bytes: [UInt8]
}

/// A stroke in progress that a viewport can show before it is part of the document.
public protocol PaintPreviewSource: AnyObject {
    var imageIDs: Set<ImageID> { get }
    func takePreviewRegions(replay: Bool) throws -> [PaintPreviewRegion]
}

/// One brush stroke on one layer. Distances are measured on the surface, so borders of UV pieces do not matter.
/// Use it from one thread at a time.
public final class PaintStroke: PaintPreviewSource {
    private final class Cell {
        /// Texels touched since the last preview, relative to the block.
        var changed = CGRect.null
        /// Strongest coverage so far.
        let coverage = UnsafeMutablePointer<Float>.allocate(capacity: PaintBlock.texels)
        /// Per-texel paint of planes that take it from a picture or another place.
        var paint: [PaintPlane: UnsafeMutablePointer<Float>] = [:]
        var before: [PaintPlane: PaintPixels] = [:]
        var after: [PaintPlane: PaintPixels] = [:]
        init() { coverage.initialize(repeating: 0, count: PaintBlock.texels) }
        deinit { coverage.deallocate(); for p in paint.values { p.deallocate() } }
        var bytes: Int { PaintBlock.bytes * (1 + 4 * paint.count + before.count + after.count) }
    }

    public let brush: PaintBrush
    public let surface: PaintSurface
    public let compositor: PaintCompositor
    public let stack: PaintStack
    public let layerID: UUID
    public let slot: Int
    /// Live view goes to these maps. A map that did not exist before needs its image from `PaintCompositor.change`.
    private let maps: [PaintMap: [Int: ImageID]]
    private let view: PaintView
    private let stencil: PaintStencil?
    private let cloneSource: PaintSurface.Hit?
    private let planes: [PaintPlane]
    private let opaque: Bool

    private var cells: [PaintPlace: Cell] = [:]
    private var pending: Set<PaintPlace> = []
    private var unsent: Set<PaintPlace> = []
    private var last: (position: SIMD2<Double>, pressure: Double)?
    private var travelled = 0.0
    private var step = 1.0
    private var heading: SIMD2<Double>?
    private var started: SIMD2<Double>?
    private var lastDab: SIMD3<Double>?
    private var random: UInt64
    private var held = 0
    public private(set) var dabs = 0
    /// Memory ran out. The stroke keeps what it has and takes no more.
    public private(set) var isFull = false
    /// Places without texture coordinates were passed over.
    public private(set) var missedUVs = false

    public static let memoryLimit = 768 << 20

    public init(stack: PaintStack, layer: UUID, surface: PaintSurface, slot: Int, compositor: PaintCompositor, brush: PaintBrush, view: PaintView,
                stencil: PaintStencil? = nil, cloneSource: PaintSurface.Hit? = nil, maps: [PaintMap: [Int: ImageID]]? = nil) throws {
        try brush.validate()
        guard let i = stack.index(of: layer) else { throw PolyCoreError.invalidOperation("Choose a paint layer first.") }
        guard stack.layers[i].isVisible, stack.layers[i].opacity > 0 else {
            throw PolyCoreError.invalidOperation("‘\(stack.layers[i].name)’ is hidden. Show it to paint on it.")
        }
        guard surface.width == stack.width, surface.height == stack.height else { throw PolyCoreError.invalidOperation("The surface was prepared for another map size.") }
        if let stencil, !stencil.isValid { throw PolyCoreError.invalidOperation("The picture over the canvas needs a size above zero.") }
        if brush.mask != nil, !stack.layers[i].hasMask { throw PolyCoreError.invalidOperation("Add a mask to this layer first.") }
        if brush.mask == nil, brush.values.height != nil, let problem = stack.heightProblem { throw PolyCoreError.invalidOperation(problem) }
        if brush.tool == .clone, cloneSource == nil { throw PolyCoreError.invalidOperation("Hold Option and click the place to copy from.") }
        if brush.tool == .clone, brush.mask != nil { throw PolyCoreError.invalidOperation("Clone copies paint, not masks.") }
        try surface.prepare(slot: slot)
        self.stack = stack; self.brush = brush; self.surface = surface; self.compositor = compositor; self.view = view
        self.stencil = brush.tool == .paint || brush.tool == .erase ? stencil : nil
        self.cloneSource = brush.tool == .clone ? cloneSource : nil
        self.slot = slot; self.maps = maps ?? stack.maps
        layerID = layer
        planes = brush.mask != nil ? [.mask] : brush.values.planes
        opaque = brush.tool != .smear && brush.tool != .blur
        random = UInt64(brush.seed) &* 0x9E37_79B9_7F4A_7C15 | 1
        for map in affectedMaps { try compositor.prepare(stack, map: map) }
        if brush.tool == .clone { for map in PaintMap.allCases where planes.contains(map.plane) { try compositor.prepare(stack, map: map) } }
    }

    /// Maps that this stroke can change.
    private var affectedMaps: [PaintMap] {
        PaintMap.allCases.filter { map in
            planes.contains(map.plane) || (planes == [.mask] && stack.layers.contains { $0.id == layerID && $0.holds(map.plane) })
        }
    }

    private func next() -> Double {
        random ^= random << 13; random ^= random >> 7; random ^= random << 17
        return Double(random >> 11) / Double(1 << 53)
    }

    // MARK: Movement

    /// Continues the stroke to a place on the canvas.
    /// One call puts down at most 4096 dabs. False means that the place was not reached. Call it again with the same place to go on.
    @discardableResult
    public func move(to position: SIMD2<Double>, pressure: Double = 1) throws -> Bool {
        guard position.x.isFinite, position.y.isFinite, !isEnded else { return true }
        let pressure = min(1, max(0, pressure.isFinite ? pressure : 1))
        guard let start = last else {
            started = position
            last = (position, pressure)
            // A tip that follows the stroke waits for a direction.
            if !(brush.followsStroke && brush.tip != nil) { try dab(at: position, pressure: pressure) }
            return true
        }
        let way = position - start.position, length = simd_length(way)
        guard length > 0 else { return true }
        heading = way / length
        if dabs == 0, let started, brush.followsStroke { try dab(at: started, pressure: start.pressure) }
        var at = step - travelled, count = 0
        while at <= length, count < 4096, !isFull {
            let t = at / length
            travelled = 0
            try dab(at: start.position + way * t, pressure: start.pressure + (pressure - start.pressure) * t)
            at += step
            count += 1
        }
        if at <= length, !isFull {
            // Too far for one step. The next move goes on from here.
            travelled = 0
            let t = (at - step) / length
            last = (start.position + way * t, start.pressure + (pressure - start.pressure) * t)
            return false
        }
        travelled = length - (at - step)
        last = (position, pressure)
        return true
    }

    private var isEnded = false
    /// Call at the end. From then on `result` may run beside a viewport that still shows the stroke.
    public func end() throws {
        guard !isEnded else { return }
        isEnded = true
        if dabs == 0, let started, brush.followsStroke { try dab(at: started, pressure: last?.pressure ?? 1) }
        flush()
    }

    private func hit(at position: SIMD2<Double>) -> PaintSurface.Hit? {
        guard let ray = view.ray(at: position), let hit = surface.hit(origin: ray.origin, direction: ray.direction), hit.slot == slot else { return nil }
        if hit.texelSize <= 0 { missedUVs = true; return nil }
        return hit
    }

    private func dab(at place: SIMD2<Double>, pressure: Double) throws {
        guard !isFull else { return }
        var place = place
        // Steps follow the size under the pointer, also off the object.
        guard let center = hit(at: place) else { step = max(1, step); return }
        let perPoint = view.pointLength(at: center.point)
        let size = brush.pressureSizes ? 0.15 + 0.85 * pressure : 1
        let radius = max(center.texelSize * 0.75, (brush.sizing == .screen ? brush.radius * perPoint : brush.radius) * size)
        let points = radius / perPoint
        // Where the surface turns away, a short way on the canvas is a long way on the surface.
        let facing = view.ray(at: place).map { abs(simd_dot(simd_normalize($0.direction), simd_normalize(center.normal))) } ?? 1
        step = max(0.5, 2 * points * brush.spacing * (facing.isFinite ? max(0.1, facing) : 1))
        var target = center
        if brush.scatter > 0 {
            let away = sqrt(next()) * brush.scatter * 2 * points, angle = next() * 2 * .pi
            place += SIMD2(cos(angle), sin(angle)) * away
            guard let found = hit(at: place) else { return }
            target = found
        }
        var across = view.right
        if brush.followsStroke, let heading { across = view.right * heading.x - view.up * heading.y }
        let turn = brush.angle * .pi / 180 + (brush.randomAngle ? next() * 2 * .pi : 0)
        let flow = brush.strength * (brush.pressureStrengthens ? pressure : 1)
        try stamp(point: target.point, normal: target.normal, across: across, turn: turn, radius: radius, flow: flow, mirrored: false)
        if brush.mirrors, let other = surface.mirrored(point: target.point, normal: target.normal, across: across),
           simd_distance(other.point, target.point) > radius * 1e-3 {
            try stamp(point: other.point, normal: other.normal, across: other.across, turn: -turn, radius: radius, flow: flow, mirrored: true)
        }
        lastDab = target.point
        dabs += 1
    }

    private var previousMirror: SIMD3<Double>?

    /// Unit vectors in the plane of the brush. A reflected frame keeps down where it is on the painted side.
    private func frame(normal: SIMD3<Double>, across: SIMD3<Double>, turn: Double, reflected: Bool = false) -> (SIMD3<Double>, SIMD3<Double>) {
        var a = across - normal * simd_dot(across, normal)
        if simd_length(a) < 1e-6 { a = simd_cross(normal, abs(normal.x) < 0.8 ? [1, 0, 0] : [0, 1, 0]) }
        a = simd_normalize(a)
        let d = simd_normalize(simd_cross(a, normal))
        let down = d * cos(turn) - a * sin(turn)
        return (a * cos(turn) + d * sin(turn), reflected ? -down : down)
    }

    private func cell(_ place: PaintPlace) -> Cell? {
        if let cell = cells[place] { return cell }
        guard held < Self.memoryLimit else { isFull = true; return nil }
        let made = Cell(), layer = stack.layers[stack.index(of: layerID)!]
        for plane in planes {
            let old = layer.planes[plane]?[place]?.pixels ?? .filled(plane.empty)
            made.before[plane] = old
            made.after[plane] = old.copy()
            let needsPaint = opaque && (brush.tool == .clone || (plane == .color && (brush.picture != nil || stencil != nil) && brush.tool == .paint)
                                        || (stencil != nil && plane == planes.first))
            if needsPaint {
                let p = UnsafeMutablePointer<Float>.allocate(capacity: PaintBlock.bytes)
                p.initialize(repeating: 0, count: PaintBlock.bytes)
                made.paint[plane] = p
            }
        }
        cells[place] = made
        held += made.bytes
        return made
    }

    private func withTip<T>(_ body: (PGPaintPicture) throws -> T) rethrows -> T {
        guard let tip = brush.tip else { return try body(PGPaintPicture(pixels: nil, width: 0, height: 0)) }
        return try tip.withKernel(body)
    }

    private func stamp(point: SIMD3<Double>, normal: SIMD3<Double>, across: SIMD3<Double>, turn: Double, radius: Double, flow: Double, mirrored: Bool) throws {
        let patch = try surface.near(slot: slot, center: point, normal: normal, radius: radius * (brush.tip == nil ? 1 : 1.42))
        guard !patch.places.isEmpty else { return }
        // A cross product turns over in a mirror. Round brushes have no up or down, so their frame does not matter.
        let reflected = mirrored && (brush.tip != nil || brush.picture != nil)
        let (a, d) = frame(normal: normal, across: across, turn: turn, reflected: reflected)
        func floats(_ v: SIMD3<Double>) -> (Float, Float, Float) { (Float(v.x), Float(v.y), Float(v.z)) }
        var dab = PGPaintDab(center: floats(point - patch.origin), across: floats(a), down: floats(d), radius: Float(radius), hardness: Float(brush.hardness),
                             flow: Float(flow), buildUp: brush.buildsUp, tip: PGPaintPicture(pixels: nil, width: 0, height: 0))
        let work: [(index: Int, place: PaintPlace, cell: Cell)] = patch.places.enumerated().compactMap { i, p in
            // The margin of a piece that ends on the border of a UV square reaches into squares without a map.
            stack.tiles.contains(p.tile) ? cell(p).map { (i, p, $0) } : nil
        }
        guard !work.isEmpty else { return }
        let offset: SIMD3<Double>? = mirrored ? previousMirror.map { point - $0 } : lastDab.map { point - $0 }
        if mirrored { previousMirror = point }

        let changed: [Bool] = try withTip { tip -> [Bool] in
            dab.tip = tip
            switch brush.tool {
            case .paint, .erase, .clone: return try lay(dab, patch, work, point: point, radius: radius, reflected: reflected)
            case .smear, .blur: return pull(dab, patch, work, offset: offset, a: a, d: d, inward: reflected ? simd_cross(d, a) : simd_cross(a, d), radius: radius)
            }
        }
        for (item, touched) in zip(work, changed) where touched {
            pending.insert(item.place)
            unsent.insert(item.place)
        }
    }

    private func withDab<T>(_ dab: PGPaintDab, _ body: (UnsafePointer<PGPaintDab>) -> T) -> T { withUnsafePointer(to: dab, body) }

    private func lay(_ dab: PGPaintDab, _ patch: PaintSurface.Patch, _ work: [(index: Int, place: PaintPlace, cell: Cell)],
                     point: SIMD3<Double>, radius: Double, reflected: Bool) throws -> [Bool] {
        let source = try cloneSource.flatMap { try copy(from: $0, dab: dab, point: point, radius: radius, reflected: reflected) }
        if cloneSource != nil, source == nil { return work.map { _ in false } }
        let rows = stencil.map { view.kernelRows(origin: patch.origin, u: $0.map.u, v: $0.map.v) }
        let picture = stencil?.picture ?? brush.picture
        let shared = PaintShared(value: (work, dab))
        return paintParallel(work.count) { i in
            let (item, dab) = (shared.value.0[i], shared.value.1), n = PaintBlock.texels
            return withUnsafeTemporaryAllocation(of: PGPaintTexel.self, capacity: n) { texels in
                withUnsafeTemporaryAllocation(of: Float.self, capacity: n) { added in
                    guard patch.read(item.index, into: texels.baseAddress!) > 0 else { return false }
                    return withDab(dab) { dab in
                        var bounds = PGPaintBounds()
                        guard pg_paint_stamp_bounds(texels.baseAddress, dab, item.cell.coverage, added.baseAddress, &bounds) else { return false }
                        let rect = CGRect(x: Int(bounds.x0), y: Int(bounds.y0),
                                          width: Int(bounds.x1 - bounds.x0), height: Int(bounds.y1 - bounds.y0))
                        item.cell.changed = item.cell.changed.union(rect)
                        for (plane, paint) in item.cell.paint {
                            if let cells = source?.cells[plane] {
                                pg_paint_tint_cells(texels.baseAddress, dab, 1.42, cells, UInt32(source!.size), added.baseAddress, paint)
                            } else if let picture {
                                picture.withKernel { pg_paint_tint(texels.baseAddress, dab, rows, $0, PG_PAINT_COLOR, added.baseAddress, paint) }
                            }
                        }
                        return true
                    }
                }
            }
        }
    }

    /// A picture of the visible result around the place that belongs to this dab.
    private func copy(from source: PaintSurface.Hit, dab: PGPaintDab, point: SIMD3<Double>, radius: Double, reflected: Bool) throws -> (cells: [PaintPlane: [Float]], size: Int)? {
        guard let started, let from = view.project(source.point), let now = view.project(point), let ray = view.ray(at: from + now - started),
              let hit = surface.hit(origin: ray.origin, direction: ray.direction), hit.slot == slot, hit.texelSize > 0 else { return nil }
        let patch = try surface.near(slot: slot, center: hit.point, normal: hit.normal, radius: radius * 2.05)
        let (a, d) = frame(normal: hit.normal, across: SIMD3(Double(dab.across.0), Double(dab.across.1), Double(dab.across.2)), turn: 0, reflected: reflected)
        var other = dab
        let c = hit.point - patch.origin
        other.center = (Float(c.x), Float(c.y), Float(c.z))
        other.across = (Float(a.x), Float(a.y), Float(a.z)); other.down = (Float(d.x), Float(d.y), Float(d.z))
        let size = min(512, max(16, Int(2 * 1.42 * radius / hit.texelSize)))
        let cells = gather(other, patch, reach: 1.42, size: size, planes: planes) { [compositor, stack] plane, place in
            compositor.visible(stack, plane: plane, place: place)
        }
        return (cells.mapValues { grid in
            var grid = grid
            pg_paint_complete(&grid, UInt32(size), 0)
            return grid
        }, size)
    }

    private func gather(_ dab: PGPaintDab, _ patch: PaintSurface.Patch, reach: Float, size: Int, planes: [PaintPlane],
                        pixels: @escaping (PaintPlane, PaintPlace) -> PaintPixels?) -> [PaintPlane: [Float]] {
        let count = patch.places.count, parts = min(8, count), tiles = stack.tiles
        let shared = PaintShared(value: (dab, pixels))
        let grids = paintParallel(parts) { part -> [[Float]] in
            var made = planes.map { _ in [Float](repeating: 0, count: size * size * 5) }
            withUnsafeTemporaryAllocation(of: PGPaintTexel.self, capacity: PaintBlock.texels) { texels in
                for i in stride(from: part, to: count, by: parts) where tiles.contains(patch.places[i].tile) && patch.read(i, into: texels.baseAddress!) > 0 {
                    for (n, plane) in planes.enumerated() {
                        guard let source = shared.value.1(plane, patch.places[i]) else { continue }
                        withDab(shared.value.0) { pg_paint_gather(texels.baseAddress, $0, reach, source.bytes, plane.kernel, &made[n], UInt32(size)) }
                    }
                }
            }
            return made
        }
        return Dictionary(uniqueKeysWithValues: planes.enumerated().map { n, plane in
            var sum = grids[0][n]
            for other in grids.dropFirst() { other[n].withUnsafeBufferPointer { o in for i in sum.indices { sum[i] += o[i] } } }
            return (plane, sum)
        })
    }

    /// Smear drags paint along the stroke. Blur evens it out. Both work on what the layer holds.
    private func pull(_ dab: PGPaintDab, _ patch: PaintSurface.Patch, _ work: [(index: Int, place: PaintPlace, cell: Cell)],
                      offset: SIMD3<Double>?, a: SIMD3<Double>, d: SIMD3<Double>, inward: SIMD3<Double>, radius: Double) -> [Bool] {
        var shift: [Float] = [0, 0]
        if brush.tool == .smear {
            // The first dab only picks up paint.
            guard let offset else { return work.map { _ in false } }
            shift = [Float(simd_dot(offset, a) / radius), Float(simd_dot(offset, d) / radius)]
            guard abs(shift[0]) + abs(shift[1]) > 1e-6 else { return work.map { _ in false } }
        }
        let reach: Float = brush.tip == nil ? 1 : 1.42
        let texel = surface.hit(origin: patch.origin + inward * radius * 1e-3, direction: -inward)?.texelSize
        let radiusTexels = texel.map { $0 > 0 ? radius / $0 : 128 } ?? 128
        let size = min(brush.tool == .smear ? 256 : 128, max(16, Int(2 * Double(reach) * radiusTexels)))
        let known = Dictionary(uniqueKeysWithValues: work.map { ($0.place, $0.cell) })
        let sharedCells = PaintShared(value: known)
        let cells = gather(dab, patch, reach: reach, size: size, planes: planes) { plane, place in sharedCells.value[place]?.after[plane] }.mapValues { grid in
            var grid = grid
            pg_paint_complete(&grid, UInt32(size), brush.tool == .blur ? max(1, Float(size) * 0.06) : 0)
            return grid
        }
        let shared = PaintShared(value: (work, dab))
        let channels = brush.values
        return paintParallel(work.count) { i in
            let item = shared.value.0[i]
            return withUnsafeTemporaryAllocation(of: PGPaintTexel.self, capacity: PaintBlock.texels) { texels in
                guard patch.read(item.index, into: texels.baseAddress!) > 0 else { return false }
                var touched = false
                for plane in planes {
                    withDab(shared.value.1) {
                        touched = pg_paint_pull(texels.baseAddress, $0, reach, cells[plane]!, UInt32(size), shift, plane.kernel, channels.channels(plane),
                                                item.cell.after[plane]!.bytes) || touched
                    }
                }
                return touched
            }
        }
    }

    // MARK: Result

    /// Lays collected coverage over the layer.
    private func flush() {
        // Checked without a write, so that ended strokes can be read from two threads.
        guard !pending.isEmpty else { return }
        defer { pending.removeAll() }
        guard opaque else { return }
        let work = pending.compactMap { cells[$0] }
        let shared = PaintShared(value: work)
        let erase = brush.tool == .erase, values = brush.values, mask = brush.mask, fades = stencil != nil
        _ = paintParallel(work.count) { i in
            let cell = shared.value[i]
            let bounds = PGPaintBounds(x0: UInt32(cell.changed.minX), y0: UInt32(cell.changed.minY),
                                       x1: UInt32(cell.changed.maxX), y1: UInt32(cell.changed.maxY))
            let share = fades ? cell.paint[planes[0]] : nil
            for plane in planes {
                let own = brush.tool == .clone || (plane == .color && !erase) ? cell.paint[plane] : nil
                var value = values.kernel(plane)
                if plane == .mask { value[0] = Float(erase ? 1 - mask! : mask!) }
                pg_paint_apply_bounds(cell.before[plane]!.bytes, cell.after[plane]!.bytes, plane.kernel, cell.coverage, own ?? share, value,
                                      values.channels(plane), 1, erase && plane != .mask, own == nil && share != nil, bounds)
            }
        }
    }

    /// Images that the stroke can change.
    public var imageIDs: Set<ImageID> { Set(affectedMaps.flatMap { maps[$0].map { Array($0.values) } ?? [] }) }
    public var hasChanges: Bool { !cells.isEmpty && dabs > 0 }

    /// Changed parts of the visible maps since the last call. `replay` gives everything again.
    public func takePreviewRegions(replay: Bool = false) -> [PaintPreviewRegion] {
        flush()
        let places = replay ? Set(cells.keys) : unsent
        unsent.removeAll()
        guard !places.isEmpty else { return [] }
        let side = PaintBlock.side, block = CGRect(x: 0, y: 0, width: PaintBlock.side, height: PaintBlock.side)
        let bounds = CGRect(x: 0, y: 0, width: stack.width, height: stack.height)
        let changed = places.compactMap { place -> (PaintPlace, CGRect)? in
            guard let cell = cells[place] else { return nil }
            defer { cell.changed = .null }
            let area = replay || !opaque ? block : cell.changed
            return (place, area.offsetBy(dx: CGFloat(place.x * side), dy: CGFloat(place.y * side)))
        }
        let shared = PaintShared(value: cells), id = layerID
        let working: PaintCompositor.Working = { layer, plane, place in layer == id ? shared.value[place]?.after[plane] : nil }
        let sharedWorking = PaintShared(value: working)
        return affectedMaps.flatMap { map -> [PaintPreviewRegion] in
            guard let ids = maps[map] else { return [] }
            // A height change also changes normals across a block boundary. Keep the
            // extra texel in the same UDIM tile, including at partial edge blocks.
            var regions: [PaintPlace: CGRect] = [:]
            for (place, area) in changed {
                let r = (map == .normal ? area.insetBy(dx: -1, dy: -1) : area).intersection(bounds)
                guard !r.isEmpty else { continue }
                for y in Int(r.minY) / side...(Int(r.maxY) - 1) / side {
                    for x in Int(r.minX) / side...(Int(r.maxX) - 1) / side {
                        let key = PaintPlace(tile: place.tile, x: x, y: y)
                        let part = r.intersection(CGRect(x: x * side, y: y * side, width: side, height: side))
                        regions[key] = (regions[key] ?? .null).union(part)
                    }
                }
            }
            let list = regions.sorted { $0.key < $1.key }
            return paintParallel(list.count) { [stack, compositor] i -> PaintPreviewRegion? in
                let (place, area) = list[i]
                guard let image = ids[place.tile] else { return nil }
                let x = Int(area.minX), y = Int(area.minY), width = Int(area.width), height = Int(area.height)
                let window = PaintWindow(x: x % side, y: y % side, width: width, height: height)
                let pixels = compositor.pixels(stack, map: map, place: place, working: sharedWorking.value, window: window)
                let bytes = Array(UnsafeBufferPointer(start: pixels.bytes, count: width * height * 4))
                return PaintPreviewRegion(imageID: image, dimensions: [stack.width, stack.height], x: x, y: y,
                                          width: width, height: height, bytes: bytes)
            }.compactMap { $0 }
        }
    }

    /// The stack with this stroke in its layer.
    public func result() throws -> PaintStack {
        try end()
        let list = cells.map { ($0.key, $0.value) }
        let shared = PaintShared(value: list)
        var blocks: [PaintPlane: [PaintPlace: PaintBlock?]] = [:]
        for plane in planes {
            let made = paintParallel(list.count) { i -> PaintBlock?? in
                let cell = shared.value[i].1, before = cell.before[plane]!, after = cell.after[plane]!
                if memcmp(before.bytes, after.bytes, PaintBlock.bytes) == 0 { return .none }
                return .some(plane.block(after.copy()))
            }
            for (item, block) in zip(list, made) { if case .some(let block) = block { blocks[plane, default: [:]][item.0] = .some(block) } }
        }
        return try stack.replacing(blocks, in: layerID)
    }
}

// MARK: - Fill and gradient

public enum PaintRegion: Sendable {
    /// Everything that shows the material.
    case object
    case faces(Set<UInt64>)
    case island(PaintSurface.Hit)
    /// Connected places whose visible color differs by no more than `tolerance`, from 0 to 1.
    case similar(PaintSurface.Hit, tolerance: Double)
}

public struct PaintGradient: Sendable {
    public var isRadial: Bool
    /// Canvas points.
    public var start, end: SIMD2<Double>
    /// sRGB color at the end. Nil fades out, for every channel.
    public var endColor: SIMD3<Double>?
    public init(isRadial: Bool = false, start: SIMD2<Double>, end: SIMD2<Double>, endColor: SIMD3<Double>? = nil) {
        self.isRadial = isRadial; self.start = start; self.end = end; self.endColor = endColor
    }
}

public extension PaintStack {
    /// Fills a part of the surface on one layer. `mask` paints the mask of the layer instead of `values`.
    func filling(_ region: PaintRegion, layer id: UUID, values: PaintValues, mask: Double? = nil, strength: Double = 1, erase: Bool = false,
                 gradient: PaintGradient? = nil, view: PaintView? = nil, surface: PaintSurface, slot: Int, compositor: PaintCompositor,
                 isCancelled: @Sendable () -> Bool = { false }) throws -> PaintStack {
        guard let index = index(of: id) else { throw PolyCoreError.invalidOperation("Choose a paint layer first.") }
        let layer = layers[index]
        guard values.isValid, strength.isFinite, (0...1).contains(strength), mask.map({ $0.isFinite && (0...1).contains($0) }) ?? true else {
            throw PolyCoreError.invalidOperation("A fill needs values and a strength from 0 to 1.")
        }
        guard surface.width == width, surface.height == height else { throw PolyCoreError.invalidOperation("The surface was prepared for another map size.") }
        let planes = mask != nil ? [PaintPlane.mask] : values.planes
        guard !planes.isEmpty else { throw PolyCoreError.invalidOperation("Turn on color, roughness, metalness or height to fill.") }
        if mask != nil, !layer.hasMask { throw PolyCoreError.invalidOperation("Add a mask to this layer first.") }
        if planes.contains(.height), let heightProblem { throw PolyCoreError.invalidOperation(heightProblem) }
        if let gradient {
            guard PaintValues(color: gradient.endColor).isValid else { throw PolyCoreError.invalidOperation("The end color of a gradient goes from 0 to 1.") }
            guard view != nil, gradient.start.x.isFinite, gradient.start.y.isFinite, gradient.end.x.isFinite, gradient.end.y.isFinite,
                  simd_distance(gradient.start, gradient.end) > 1e-9 else {
                throw PolyCoreError.invalidOperation("Drag from the start of the gradient to its end.")
            }
        }
        let mapped = try surface.prepare(slot: slot, isCancelled: isCancelled)
        guard !mapped.isEmpty else { throw PolyCoreError.invalidOperation("This surface has no texture coordinates. Unwrap it first.") }

        var marks: [UInt8]?
        var patch: PaintSurface.Patch?
        var list: [PaintPlace] = places
        switch region {
        // Between the pieces as well, so that smaller mip levels stay clean. Tiles that this object never reaches can belong to another one.
        case .object:
            if gradient != nil { patch = try surface.faces(nil, slot: slot) }
            else if isTiled { list = list.filter { mapped.contains($0.tile) } }
        case .faces(let ids):
            guard !ids.isEmpty else { throw PolyCoreError.invalidOperation("Select faces to fill them.") }
            patch = try surface.faces(ids, slot: slot)
            if patch!.places.isEmpty { throw PolyCoreError.invalidOperation("The selected faces do not show this material.") }
        case .island(let hit): patch = try surface.island(hit)
        case .similar(let hit, let tolerance):
            guard tolerance.isFinite, (0...1).contains(tolerance), let tile = hit.tile, tiles.contains(tile) else {
                throw PolyCoreError.invalidOperation("Click a place that has texture coordinates.")
            }
            try compositor.prepare(self, map: .color, isCancelled: isCancelled)
            marks = try similar(to: hit, tile: tile, tolerance: UInt32(tolerance * 255 + 0.5), surface: surface, compositor: compositor, mapped: mapped, isCancelled: isCancelled)
            if gradient != nil { patch = try surface.faces(nil, slot: slot) }
        }
        var patchIndex: [PaintPlace: Int] = [:]
        if let patch {
            for (i, place) in patch.places.enumerated() { patchIndex[place] = i }
            list = patch.places
        }
        let known = Set(tiles)
        list = list.filter { known.contains($0.tile) }

        let order = Dictionary(uniqueKeysWithValues: mapped.enumerated().map { ($0.element, $0.offset) })
        let rows = patch.flatMap { p in view?.kernelRows(origin: p.origin) }
        let shared = PaintShared(value: (list, patch, marks))
        let n = PaintBlock.texels, side = PaintBlock.side
        var blocks: [PaintPlane: [PaintPlace: PaintBlock?]] = [:]
        for group in stride(from: 0, to: list.count, by: 64) {
            if isCancelled() { throw CancellationError() }
            let count = min(64, list.count - group)
            let made = paintParallel(count) { i -> [PaintBlock??] in
                let place = shared.value.0[group + i]
                let coverage = UnsafeMutablePointer<Float>.allocate(capacity: n)
                defer { coverage.deallocate() }
                coverage.initialize(repeating: 1, count: n)
                let texels = UnsafeMutablePointer<PGPaintTexel>.allocate(capacity: n)
                defer { texels.deallocate() }
                if let patch = shared.value.1 {
                    _ = patch.read(patchIndex[place]!, into: texels)
                    for t in 0..<n { coverage[t] = texels[t].facing > -1.5 ? 1 : 0 }
                }
                func limitToMarks() {
                    guard let marks = shared.value.2 else { return }
                    guard let tile = order[place.tile] else { coverage.update(repeating: 0, count: n); return }
                    for y in 0..<side { for x in 0..<side {
                        let px = place.x * side + x, py = place.y * side + y
                        if px >= width || py >= height || marks[(tile * height + py) * width + px] != 2 { coverage[y * side + x] = 0 }
                    } }
                }
                var results: [PaintBlock??] = []
                for plane in planes {
                    let before = layer.planes[plane]?[place]?.pixels ?? .filled(plane.empty), after = PaintPixels()
                    var value = values.kernel(plane)
                    if let mask, plane == .mask { value[0] = Float(mask) }
                    var paint: UnsafeMutablePointer<Float>?
                    defer { paint?.deallocate() }
                    if let gradient, let rows {
                        paint = .allocate(capacity: n * 4)
                        paint!.initialize(repeating: 0, count: n * 4)
                        var end: [Float] = [0, 0, 0, 0]
                        if plane == .color, let color = gradient.endColor { end = PaintValues(color: color).kernel(.color) }
                        // A mask runs to its opposite.
                        if plane == .mask { end = [1 - value[0], 1, 0, 0] }
                        let line = [Float(gradient.start.x), Float(gradient.start.y), Float(gradient.end.x), Float(gradient.end.y)]
                        pg_paint_gradient(texels, rows, line, gradient.isRadial, value, end, coverage, paint)
                    }
                    limitToMarks()
                    pg_paint_apply(before.bytes, after.bytes, plane.kernel, coverage, paint, value, values.channels(plane), Float(strength),
                                   erase && plane != .mask, false)
                    results.append(memcmp(before.bytes, after.bytes, PaintBlock.bytes) == 0 ? .none : .some(plane.block(after)))
                }
                return results
            }
            for (i, results) in made.enumerated() {
                for (plane, block) in zip(planes, results) {
                    if case .some(let block) = block { blocks[plane, default: [:]][list[group + i]] = .some(block) }
                }
            }
        }
        return try replacing(blocks, in: id)
    }

    private func similar(to hit: PaintSurface.Hit, tile: Int, tolerance: UInt32, surface: PaintSurface, compositor: PaintCompositor, mapped: [Int],
                         isCancelled: () -> Bool) throws -> [UInt8] {
        let side = PaintBlock.side
        let own = compositor.pixels(self, map: .color, place: PaintPlace(tile: tile, x: hit.x / side, y: hit.y / side))
        let start = own.bytes + (hit.y % side * side + hit.x % side) * 4
        let color = [start[0], start[1], start[2], start[3]]
        var marks = [UInt8](repeating: 0, count: mapped.count * width * height)
        struct Out: @unchecked Sendable { let base: UnsafeMutablePointer<UInt8> }
        try marks.withUnsafeMutableBufferPointer { buffer in
            let out = Out(base: buffer.baseAddress!)
            for (t, number) in mapped.enumerated() where tiles.contains(number) {
                if isCancelled() { throw CancellationError() }
                _ = paintParallel(rows * columns) { i in
                    let x = i % columns, y = i / columns
                    let pixels = compositor.pixels(self, map: .color, place: PaintPlace(tile: number, x: x, y: y))
                    for row in 0..<min(side, height - y * side) {
                        pg_paint_similar(pixels.bytes + row * side * 4, color, tolerance, out.base + ((t * height + y * side + row) * width + x * side),
                                         min(side, width - x * side))
                    }
                }
            }
        }
        try surface.flood(&marks, tiles: mapped, from: hit)
        return marks
    }
}
