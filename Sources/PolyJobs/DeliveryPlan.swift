import Foundation
import PolyCore

/// Shot and camera names are independent of filenames. References into a
/// package are stable entity IDs so a worker never guesses by display name.
public struct DeliveryCut: Sendable, Codable, Equatable {
    public var frame: Int
    public var camera: ObjectID
    public init(frame: Int, camera: ObjectID) {
        self.frame = frame
        self.camera = camera
    }
}

public enum DeliveryImage: String, Sendable, Codable { case png, exr }

public struct DeliveryShot: Sendable, Codable, Equatable {
    public var name: String
    public var start, end: Int
    public var scene: SceneID?
    public var layer: ViewLayerID?
    public var clip: ClipID?
    public var camera: ObjectID?
    public var cuts: [DeliveryCut]?
    public var image: DeliveryImage?
    public var simulation: String?
    public var passes: Bool?
    /// Apply the source package display transform once after compositing a PNG.
    public var useFilmColor: Bool?
    public var includeDrawing: Bool?
    public var graph: String?
    public var output: String?
    /// Graph source names map either to other shots or to relative still or
    /// sequence paths. Temporal offsets come from the graph itself.
    public var inputs: [String: String]?
    public var files: [String: String]?
    public var movie: MovieOutputFormat?
    public var transfer: MovieTransfer?
    public var audio: String?
    public var timecodeStart: Int?

    public init(name: String, start: Int, end: Int, scene: SceneID? = nil, layer: ViewLayerID? = nil,
                clip: ClipID? = nil, camera: ObjectID? = nil, cuts: [DeliveryCut]? = nil,
                image: DeliveryImage = .png, passes: Bool = false, graph: String? = nil,
                output: String? = nil, inputs: [String: String]? = nil, files: [String: String]? = nil,
                movie: MovieOutputFormat? = nil, transfer: MovieTransfer? = nil, audio: String? = nil, timecodeStart: Int? = nil,
                includeDrawing: Bool = false, useFilmColor: Bool = false) {
        self.name = name
        self.start = start
        self.end = end
        self.scene = scene
        self.layer = layer
        self.clip = clip
        self.camera = camera
        self.cuts = cuts
        self.image = image
        self.passes = passes
        self.useFilmColor = useFilmColor ? true : nil
        self.includeDrawing = includeDrawing ? true : nil
        self.graph = graph
        self.output = output
        self.inputs = inputs
        self.files = files
        self.movie = movie
        self.transfer = transfer
        self.audio = audio
        self.timecodeStart = timecodeStart
    }

    func camera(at frame: Int) -> ObjectID? { cuts?.last(where: { $0.frame <= frame })?.camera ?? camera }
}

public struct DeliveryPlan: Sendable, Codable, Equatable {
    public var version: Int
    public var package: String
    /// A new, single-component generation directory relative to the job file.
    public var generation: String
    public var width, height: Int
    public var shots: [DeliveryShot]
    public var rate: RationalRate
    public var transparent: Bool?
    public var samples: Int?
    public var filename: String?
    /// Renders the PNG and movie shots. Nil is Quick. EXR shots are always traced.
    public var engine: RenderEngineKind?
    /// Samples, bounces, lens and shutter of traced shots. `samples` then counts for Quick only.
    public var tracing: PathTracerSettings?
    /// False leaves the project's compositing graph out. True also applies it to EXR shots, which otherwise stay raw.
    public var compositing: Bool?

    public init(package: String, generation: String, width: Int, height: Int,
                shots: [DeliveryShot], rate: RationalRate, transparent: Bool = false,
                samples: Int = 1, filename: String = "{shot}-{frame}", engine: RenderEngineKind? = nil,
                tracing: PathTracerSettings? = nil, compositing: Bool? = nil) {
        version = engine != nil || tracing != nil || compositing != nil ? 3 : shots.contains { $0.useFilmColor == true } ? 2 : 1
        self.engine = engine
        self.tracing = tracing
        self.compositing = compositing
        self.package = package
        self.generation = generation
        self.width = width
        self.height = height
        self.shots = shots
        self.rate = rate
        self.transparent = transparent
        self.samples = samples
        self.filename = filename
    }

    public static func load(_ file: URL) throws -> Self {
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max <= 4 * 1024 * 1024 else {
            throw DeliveryError("Delivery manifest exceeds 4 MiB.")
        }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
    }

    func stem(_ shot: DeliveryShot, _ frame: Int) -> String {
        (filename ?? "{shot}-{frame}").replacingOccurrences(of: "{shot}", with: shot.name)
            .replacingOccurrences(of: "{frame}", with: String(format: "%04d", frame))
    }

    public func validate() throws {
        guard (1...3).contains(version), Self.safeName(generation), (16...4096).contains(width),
              (16...4096).contains(height), (1...120).contains(rate.value), (1...4096).contains(samples ?? 1),
              (1...1024).contains(shots.count), Set(shots.map { $0.name.lowercased() }).count == shots.count else {
            throw DeliveryError("Use delivery version 1 to 3, unique shot names, a valid generation, 16…4096 dimensions and 1…120 fps.")
        }
        guard version >= 3 || (engine == nil && tracing == nil && compositing == nil) else {
            throw DeliveryError("Use delivery version 3 to choose the engine, its settings or compositing.")
        }
        if let tracing, tracing.motionBlurShutter > 0, engine != .pathTracer, shots.contains(where: { $0.graph == nil && $0.image != .exr }) {
            throw DeliveryError(RenderEngineKind.raster.motionBlurRefusal!)
        }
        var names = Set<String>()
        var count = 0
        for shot in shots {
            guard Self.safeName(shot.name), shot.start.magnitude <= 1_000_000_000,
                  shot.end.magnitude <= 1_000_000_000, shot.end >= shot.start else {
                throw DeliveryError("Invalid shot name or frame range in '\(shot.name)'.")
            }
            count += shot.end - shot.start + 1
            guard count <= 100_000 else { throw DeliveryError("Limit one delivery to 100,000 frame tasks.") }
            for frame in shot.start...shot.end {
                let stem = stem(shot, frame)
                guard Self.safeName(stem), names.insert(stem.lowercased()).inserted else {
                    throw DeliveryError("Unsafe or colliding output template at '\(stem)'. Use {shot} and {frame}.")
                }
            }
            var last = shot.start - 1
            for cut in shot.cuts ?? [] {
                guard cut.frame > last, cut.frame <= shot.end else {
                    throw DeliveryError("Camera cuts must be in range and strictly increasing in '\(shot.name)'.")
                }
                last = cut.frame
            }
            if shot.image == .exr, shot.passes == true, usesProjectGraph(shot) {
                throw DeliveryError("Composited pictures have no passes. Turn off passes in '\(shot.name)', or turn off compositing for this delivery.")
            }
            if shot.graph == nil, shot.image != .exr, engine != .pathTracer, ![1,4].contains(samples ?? 1) {
                throw DeliveryError("Use 1 or 4 samples for raster source shots.")
            }
            if let movie = shot.movie {
                guard movie != .pngSequence, shot.image != .exr,
                      transparent != true || movie == .proRes4444 else {
                    throw DeliveryError("Movies require PNG input. Use ProRes 4444 for alpha.")
                }
                if let first = shot.timecodeStart {
                    guard first >= 0, first < Int(Int32.max) - (shot.end - shot.start),
                          movie == .proRes422 || movie == .proRes4444 else {
                        throw DeliveryError("Source timecode requires ProRes and a non-negative frame number.")
                    }
                }
                guard (movie == .proRes4444 || width.isMultiple(of: 2)),
                      (movie == .proRes4444 || movie == .proRes422 || height.isMultiple(of: 2)) else {
                    throw DeliveryError("Use even output dimensions for this movie codec.")
                }
            } else if shot.audio != nil || shot.timecodeStart != nil || shot.transfer != nil {
                throw DeliveryError("Audio and timecode require a movie in '\(shot.name)'.")
            }
            if shot.useFilmColor == true, version < 2 || shot.graph == nil || shot.image == .exr {
                throw DeliveryError("Use delivery version 2 and PNG graph output for the film display transform.")
            }
            if shot.includeDrawing == true && shot.graph != nil {
                throw DeliveryError("Enable drawing on a source shot, or bind an .mpdraw file to the graph.")
            }
            if shot.graph != nil && (shot.scene != nil || shot.layer != nil || shot.clip != nil ||
                shot.camera != nil || shot.cuts != nil) {
                throw DeliveryError("Set cameras, scenes and layers on the source shots of a graph.")
            }
            if shot.graph == nil && (shot.files != nil || shot.inputs != nil || shot.output != nil) {
                throw DeliveryError("Only a compositing shot accepts graph input bindings.")
            }
            if shot.passes == true && (shot.image != .exr || shot.graph != nil) {
                throw DeliveryError("Pass groups require a source EXR shot.")
            }
        }
    }

    /// Settings of traced pictures. Older plans traced EXR files with these fixed values.
    func traceSettings() -> PathTracerSettings {
        var settings = tracing ?? PathTracerSettings(samplesPerPixel: samples ?? 1, maxBounces: 4, enableDenoiser: false)
        settings.enableAOVExport = false
        return settings
    }

    /// Pictures that another shot composites stay raw.
    func usesProjectGraph(_ shot: DeliveryShot) -> Bool {
        guard compositing != false, shot.graph == nil else { return false }
        let isRead = shots.contains { $0.inputs?.values.contains(shot.name) == true }
        return !isRead && (shot.image != .exr || compositing == true)
    }

    static func safeName(_ value: String) -> Bool {
        (1...128).contains(value.utf8.count) && !value.hasPrefix(".") &&
        value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
                                (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }
}

public struct DeliveryError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ reason: String) { errorDescription = reason }
}

public struct DeliveryTaskID: Sendable, Hashable, Codable, CustomStringConvertible {
    public let shot: String
    public let frame: Int
    public var description: String { "\(shot)[\(frame)]" }
    public init(shot: String, frame: Int) { self.shot = shot; self.frame = frame }
}

/// Iterative topological sort avoids recursion even for a long chain of frames.
public struct DeliverySchedule: Sendable {
    public struct Link: Sendable, Hashable {
        public let source: String
        public let offset: Int
        public init(source: String, offset: Int) { self.source = source; self.offset = offset }
    }
    public let tasks: [DeliveryTaskID]
    public let dependencies: [DeliveryTaskID: [DeliveryTaskID]]

    public init(plan: DeliveryPlan, links: [String: [Link]]) throws {
        try plan.validate()
        let byName = Dictionary(uniqueKeysWithValues: plan.shots.map { ($0.name, $0) })
        var ordered = [DeliveryTaskID]()
        var outgoing = [DeliveryTaskID: [DeliveryTaskID]]()
        var requirements = [DeliveryTaskID: [DeliveryTaskID]]()
        var pending = [DeliveryTaskID: Int]()
        var edges = 0
        for shot in plan.shots {
            let sources = links[shot.name] ?? []
            for frame in shot.start...shot.end {
                let task = DeliveryTaskID(shot: shot.name, frame: frame)
                var inputs = [DeliveryTaskID]()
                for link in sources {
                    guard let other = byName[link.source], link.offset.magnitude <= 100_000,
                          (other.start...other.end).contains(frame + link.offset) else {
                        throw DeliveryError("Missing dependency \(link.source) offset \(link.offset) for \(task).")
                    }
                    let input = DeliveryTaskID(shot: link.source, frame: frame + link.offset)
                    inputs.append(input)
                    outgoing[input, default: []].append(task)
                    edges += 1
                    guard edges <= 1_000_000 else { throw DeliveryError("Too many temporal dependencies.") }
                }
                requirements[task] = inputs
                pending[task] = inputs.count
                if inputs.isEmpty { ordered.append(task) }
            }
        }
        var head = 0
        while head < ordered.count {
            for child in outgoing[ordered[head]] ?? [] {
                pending[child, default: 0] -= 1
                if pending[child] == 0 { ordered.append(child) }
            }
            head += 1
        }
        if ordered.count != pending.count {
            let blocked = pending.filter { $0.value > 0 }.keys.map(\.description).sorted().prefix(8)
            throw DeliveryError("Cycle in shot dependencies: " + blocked.joined(separator: ", "))
        }
        tasks = ordered
        dependencies = requirements
    }
}
