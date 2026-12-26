import Foundation
import PolyGeometry
import simd

/// Parts of the surface that a brush leaves alone by itself.
public struct SculptAutoMask: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Only the face set under the start of the stroke.
    public static let faceSet = Self(rawValue: 1 << 0)
    /// Only the connected part under the start of the stroke.
    public static let connected = Self(rawValue: 1 << 1)
    public static let openBorders = Self(rawValue: 1 << 2)
    public static let cavities = Self(rawValue: 1 << 3)
    public static let edges = Self(rawValue: 1 << 4)
    public static let all: Self = [.faceSet, .connected, .openBorders, .cavities, .edges]
}

public struct SculptStamp: Codable, Sendable, Hashable {
    public enum Placement: String, Codable, CaseIterable, Sendable {
        /// Repeated along the stroke and always the same way up.
        case upright
        /// Repeated and turned with the stroke.
        case along
        /// Printed like a paint roller, without repeats on the spot.
        case rolled
        /// Placed once where the drag starts. The drag sets size and turn.
        case drag
    }

    public var pattern: SculptStampPattern
    public var placement: Placement
    /// Size of the picture relative to the brush.
    public var scale: Double
    /// Degrees.
    public var angle: Double
    /// Random turn, 0 for none and 1 for any angle.
    public var randomTurn: Double

    public init(pattern: SculptStampPattern = .pores, placement: Placement = .upright, scale: Double = 1, angle: Double = 0, randomTurn: Double = 0) {
        self.pattern = pattern
        self.placement = placement
        self.scale = scale
        self.angle = angle
        self.randomTurn = randomTurn
    }
}

/// Everything about a brush that did not exist before stamps. Absent in brushes saved earlier.
public struct SculptBrushOptions: Codable, Sendable, Hashable {
    public var autoMask: SculptAutoMask
    /// How strongly cavities and edges are protected, 0 to 1.
    public var creaseAmount: Double
    public var stamp: SculptStamp?
    /// Distance between dabs relative to the brush radius. Without it the brush keeps its own spacing.
    public var spacing: Double?
    /// Height of the Layer brush in object units. Zero follows the brush size.
    public var layerHeight: Double
    /// Degrees between the planes of the Multi-plane Scrape.
    public var planeAngle: Double

    public init(autoMask: SculptAutoMask = [], creaseAmount: Double = 1, stamp: SculptStamp? = nil, spacing: Double? = nil,
                layerHeight: Double = 0, planeAngle: Double = 60) {
        self.autoMask = autoMask
        self.creaseAmount = creaseAmount
        self.stamp = stamp
        self.spacing = spacing
        self.layerHeight = layerHeight
        self.planeAngle = planeAngle
    }

    public func validate() throws {
        func check(_ ok: Bool, _ message: String) throws { if !ok { throw PolyCoreError.invalidOperation(message) } }
        try check(autoMask.isSubset(of: .all), "Unknown automatic mask.")
        try check((0...1).contains(creaseAmount), "Protect cavities and edges by 0 to 1.")
        try check(spacing.map { (0.05...4).contains($0) } ?? true, "Space dabs by 0.05 to 4 times the brush radius.")
        try check((0...1e6).contains(layerHeight), "The layer height starts at zero.")
        try check((1...170).contains(planeAngle), "Choose 1 to 170 degrees between the two planes.")
        if let stamp {
            try check((0.05...20).contains(stamp.scale), "Scale the stamp by 0.05 to 20.")
            try check(abs(stamp.angle) <= 360, "Turn the stamp by at most 360 degrees.")
            try check((0...1).contains(stamp.randomTurn), "The random turn goes from 0 to 1.")
        }
    }
}

public extension SculptBrushKind {
    /// Brushes that move the surface with the pointer need a stroke, so a stamp cannot be placed with them by dragging.
    var needsMotion: Bool {
        switch self {
        case .grab, .snakeHook, .elasticGrab, .clothFold, .nudge, .slideRelax, .multiplaneScrape, .pose: true
        default: false
        }
    }
    var takesStamp: Bool { self != .pose && self != .faceSet }
    var takesAutoMask: Bool { self != .faceSet }
    /// These keep the same points for the whole stroke, also while dynamic detail is on.
    var keepsTopology: Bool { self == .layer || self == .pose || self == .faceSet }
    /// Brushes that packages could store before the sculpt tools.
    var isOriginal: Bool {
        switch self {
        case .layer, .blob, .fill, .nudge, .slideRelax, .multiplaneScrape, .pose, .faceSet: false
        default: true
        }
    }
}

/// The options as one stroke uses them, with the parts that are not saved with a brush.
struct SculptStrokeOptions {
    let brush: SculptBrushOptions
    let stamp: SculptStampHandle?
    let up: SIMD3<Double>
    let faceSet: UInt32
    let seed: UInt32

    func apply(to handle: SculptSessionHandle, up: SIMD3<Double>? = nil) throws {
        var c = PGSculptOptions()
        c.autoMask = UInt32(brush.autoMask.rawValue)
        c.creaseAmount = brush.creaseAmount
        c.planeAngle = brush.planeAngle * .pi / 180
        c.layerHeight = brush.layerHeight
        c.faceSet = faceSet
        c.stampScale = 1
        c.stampUp = (up ?? self.up).pgVec3d
        c.seed = seed
        if let settings = brush.stamp, let stamp {
            c.stamp = stamp.rawRef
            c.stampMode = switch settings.placement {
            case .upright, .drag: PG_STAMP_UPRIGHT
            case .along: PG_STAMP_ALONG
            case .rolled: PG_STAMP_ROLLED
            }
            c.stampScale = settings.scale
            c.stampAngle = settings.angle * .pi / 180
            c.stampJitter = settings.randomTurn
            c.stampWhole = settings.placement == .drag
        }
        try handle.set(options: &c)
    }
}

/// One sculpt stroke on any kind of surface: fixed triangles, dynamic detail or detail levels.
/// The source stays unchanged until the caller publishes the result.
public final class SculptStroke {
    public enum Surface {
        case mesh(MeshHandle)
        case dynamic(MeshHandle, edgeLength: Double)
        case levels(MultiresSculpt, cage: MeshHandle)
    }
    public enum Outcome {
        case mesh(MeshHandle)
        case levels(MultiresSculpt)
        public var mesh: MeshHandle {
            switch self {
            case .mesh(let mesh): mesh
            case .levels(let sculpt): sculpt.activeMesh
            }
        }
    }

    public let brush: MultiresBrush
    /// The set that the Face Set brush paints.
    public let faceSet: UInt32
    public private(set) var dynamic: DynamicTopologySession?
    private var fixed: SculptSessionHandle?
    private var multires: MultiresSession?
    private let options: SculptStrokeOptions?
    private let radialCount: Int
    private let radialAxis: SIMD3<Double>

    /// `up` is the upward direction of the view in object space. It keeps stamps upright on the screen.
    public init(_ surface: Surface, brush: MultiresBrush, radialCount: Int = 1, radialAxis: SIMD3<Double> = SIMD3(0, 1, 0),
                picture: StampPicture? = nil, faceSet: UInt32? = nil, up: SIMD3<Double> = SIMD3(0, 1, 0), seed: UInt32 = 1,
                documentID: DocumentID? = nil) throws {
        try brush.validate()
        guard (1...64).contains(radialCount), radialAxis.isFinite, simd_length_squared(radialAxis) > 1e-18, up.isFinite else {
            throw PolyCoreError.invalidOperation("Choose 1 to 64 radial copies.")
        }
        let kind = brush.kind, stamp = brush.options?.stamp
        guard stamp == nil || kind.takesStamp else { throw PolyCoreError.invalidOperation("\(kind.displayName) does not use a stamp.") }
        guard stamp?.placement != .drag || !kind.needsMotion else {
            throw PolyCoreError.invalidOperation("\(kind.displayName) follows the pointer, so its stamp cannot be placed by dragging.")
        }
        self.brush = brush
        self.radialCount = radialCount
        self.radialAxis = simd_normalize(radialAxis)
        let limit: Int
        let mesh: MeshHandle
        switch surface {
        case .mesh(let m), .dynamic(let m, _): (mesh, limit) = (m, MeshHandle.maximumFaceSets)
        case .levels(let sculpt, _): (mesh, limit) = (sculpt.activeMesh, MultiresSculpt.maximumFaceSets)
        }
        if kind == .faceSet {
            let free = if case .levels(let sculpt, _) = surface { sculpt.nextFaceSet } else { mesh.nextFaceSet }
            self.faceSet = faceSet ?? free
            guard self.faceSet >= 1, self.faceSet <= limit else {
                throw PolyCoreError.invalidOperation("This sculpt already has \(limit) face sets. Remove some first.")
            }
        } else { self.faceSet = 0 }
        options = brush.options != nil || kind == .faceSet
            ? SculptStrokeOptions(brush: brush.options ?? .init(), stamp: try stamp.map { try SculptStampHandle(picture ?? $0.pattern.picture) },
                                  up: up, faceSet: self.faceSet, seed: seed)
            : nil
        switch surface {
        case .mesh(let mesh):
            let handle = try mesh.beginSculptSession().get()
            try options?.apply(to: handle)
            fixed = handle
        case .dynamic(let mesh, let edgeLength):
            dynamic = try DynamicTopologySession(mesh: mesh, detailSize: edgeLength, documentID: documentID)
            dynamic?.options = options
        case .levels(let sculpt, let cage):
            multires = try MultiresSession(sculpt: sculpt, cage: cage)
            try multires?.set(options)
        }
    }

    /// `view` points from the eye to the surface.
    public func dab(_ sample: SculptSample, view: SIMD3<Double>) throws {
        for pass in 0..<radialCount {
            let turn = pass == 0 ? Quatd.identity : Quatd(axis: radialAxis, angleDegrees: 360 / Double(radialCount) * Double(pass))
            func turned(_ v: SIMD3<Double>) -> SIMD3<Double> { pass == 0 ? v : turn.rotate(v) }
            var copy = sample
            copy.position = turned(sample.position)
            copy.normal = turned(sample.normal)
            copy.delta = copy.position - turned(sample.position - sample.delta)
            try dabOnce(copy, view: turned(view), pass: pass, brush: brush)
        }
    }

    private func dabOnce(_ sample: SculptSample, view: SIMD3<Double>, pass: Int, brush: MultiresBrush) throws {
        if let multires { return try multires.dab(brush: brush, sample: sample, pass: pass) }
        if let dynamic { return try dynamic.dab(brush: brush, sample: sample, pass: pass) }
        guard let fixed else { throw PolyCoreError.invalidOperation("The sculpt stroke is closed.") }
        if radialCount > 1 { try fixed.select(pass: pass) }
        _ = try fixed.dab(brush: brush.kind, worldPos: sample.position, prevWorldPos: sample.position - sample.delta,
                          surfaceNormal: sample.normal, radius: brush.radius, strength: brush.strength, pressure: sample.pressure,
                          symmetryX: brush.symmetryX, frontFaceOnly: brush.frontFaceOnly, viewDirection: view, invert: brush.invert).get()
    }

    /// Takes the stroke back and puts one stamp at the place where the drag began. Calling it again moves the same stamp.
    public func place(_ sample: SculptSample, radius: Double, up: SIMD3<Double>, view: SIMD3<Double>) throws {
        guard let options, options.brush.stamp?.placement == .drag else {
            throw PolyCoreError.invalidOperation("Choose a stamp that is placed by dragging.")
        }
        try reset()
        for pass in 0..<radialCount {
            let turn = pass == 0 ? Quatd.identity : Quatd(axis: radialAxis, angleDegrees: 360 / Double(radialCount) * Double(pass))
            func turned(_ v: SIMD3<Double>) -> SIMD3<Double> { pass == 0 ? v : turn.rotate(v) }
            let up = turned(up)
            if let fixed { try options.apply(to: fixed, up: up) }
            try multires?.set(options, up: up)
            dynamic?.up = up
            var copy = sample
            copy.position = turned(sample.position)
            copy.normal = turned(sample.normal)
            copy.delta = .zero
            var brush = brush
            brush.radius = radius
            try dabOnce(copy, view: turned(view), pass: pass, brush: brush)
        }
    }

    private func reset() throws {
        try fixed?.reset()
        try multires?.reset()
        dynamic?.reset()
    }

    /// One call of `steps` gives at most this many dabs, so that a pointer event stays short.
    private static let maximumSteps = 512
    /// More dabs than any drawn stroke needs. Beyond it a script most likely chose the wrong brush size.
    private static let maximumDabs = 200_000.0

    /// Dabs along a line, evenly spaced and at most 512. The rest of the line waits for the next call.
    public static func steps(from start: SIMD3<Double>, to end: SIMD3<Double>, spacing: Double) -> [SIMD3<Double>] {
        let length = simd_distance(start, end)
        guard spacing > 1e-9, length.isFinite, length >= spacing else { return [] }
        let direction = (end - start) / length
        return (1...Int(min(Double(maximumSteps), length / spacing))).map { start + direction * (spacing * Double($0)) }
    }

    /// Runs a whole stroke of samples, as a script or tool gives it.
    public func run(_ samples: [SculptSample], view: SIMD3<Double>?) throws {
        try run(samples, view: view, didFinishBatch: {})
    }

    /// Report progress between bounded batches, even for a single long segment.
    func run(_ samples: [SculptSample], view: SIMD3<Double>?, didFinishBatch: () -> Void) throws {
        try Task.checkCancellation()
        guard let first = samples.first, samples.count <= 65536 else { throw PolyCoreError.invalidOperation("Give a stroke 1 to 65,536 points.") }
        func look(_ s: SculptSample) -> SIMD3<Double> { view ?? -simd_normalize(s.normal) }
        if brush.options?.stamp?.placement == .drag {
            guard samples.count >= 2, let last = samples.last, simd_distance(first.position, last.position) > 1e-9 else {
                throw PolyCoreError.invalidOperation("Give two points: where the stamp starts and how far the drag goes.")
            }
            let drag = last.position - first.position
            return try place(first, radius: simd_length(drag), up: drag, view: look(first))
        }
        let spacing = brush.radius * (brush.kind.needsMotion ? 0.25 : brush.options?.spacing ?? 0.25)
        let path = zip(samples, samples.dropFirst()).reduce(0.0) { $0 + simd_distance($1.0.position, $1.1.position) }
        guard !(path / spacing > Self.maximumDabs) else {
            throw PolyCoreError.invalidOperation("This stroke is too long for its brush: it needs more than 200,000 dabs. Use a larger brush, wider spacing or a shorter path.")
        }
        var last = first
        last.delta = .zero
        try dab(last, view: look(last))
        for (index, target) in samples.enumerated().dropFirst() {
            try Task.checkCancellation()
            let start = last, length = simd_distance(start.position, target.position)
            var placed = 0, more = true
            while more {
                var points = Self.steps(from: last.position, to: target.position, spacing: spacing)
                placed += points.count
                // Far from the origin a tiny step can round to nothing.
                more = points.count == Self.maximumSteps && simd_distance(points[points.count - 1], last.position) > spacing * 1e-6
                // The pointer has to arrive with a brush that carries the surface along.
                if !more, brush.kind.needsMotion || index == samples.count - 1 && placed == 0 { points.append(target.position) }
                for point in points where simd_distance(point, last.position) > spacing * 1e-6 {
                    try Task.checkCancellation()
                    let t = length > 0 ? simd_distance(start.position, point) / length : 1
                    let normal = start.normal + (target.normal - start.normal) * t
                    let next = SculptSample(position: point, normal: simd_length_squared(normal) > 1e-12 ? normal : target.normal,
                                            pressure: start.pressure + (target.pressure - start.pressure) * t, tilt: target.tilt,
                                            delta: point - last.position)
                    try dab(next, view: look(next))
                    last = next
                }
                if more { didFinishBatch() }
            }
        }
    }

    public func snapshot() throws -> MeshHandle {
        if let multires { return try multires.snapshot() }
        if let dynamic { return try dynamic.snapshot() }
        guard let mesh = fixed?.snapshot() else { throw PolyCoreError.invalidOperation("The sculpt stroke is closed.") }
        return mesh
    }

    public func finish() throws -> Outcome {
        defer { fixed = nil; multires = nil; dynamic = nil }
        if let multires { return .levels(try multires.finish(paintedFaceSets: brush.kind == .faceSet)) }
        if let dynamic { return .mesh(try dynamic.finish()) }
        guard let fixed else { throw PolyCoreError.invalidOperation("The sculpt stroke is closed.") }
        return .mesh(try fixed.finish().get().mesh)
    }

    public func cancel() {
        fixed?.cancel()
        multires?.cancel()
        dynamic?.cancel()
        fixed = nil
        multires = nil
        dynamic = nil
    }
}
