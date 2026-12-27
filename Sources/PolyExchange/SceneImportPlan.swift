import Foundation
import PolyCore

/// Choices of the import window that stay the same from one import to the next.
public struct SceneImportSettings: Sendable, Equatable, Codable {
    public var addsToScene = true
    /// Leaves out skeletons, shape keys, moving points and clips.
    public var staticOnly = false
    /// The unit of Alembic files, which do not name it.
    public var alembicUnit = LengthUnit.meters
    public var obj = OBJAxisProfile()
    /// glTF keeps time in seconds. Nil finds the rate that the keys were made for.
    public var framesPerSecond: Int?
    public var allowsPartialPreview = false

    public init() {}

    private enum CodingKeys: String, CodingKey { case addsToScene, staticOnly, alembicUnit, obj, framesPerSecond = "gltfFramesPerSecond", allowsPartialPreview }

    /// Settings from another version keep what still makes sense.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self), usual = Self()
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? values.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        addsToScene = read(.addsToScene, usual.addsToScene)
        staticOnly = read(.staticOnly, usual.staticOnly)
        alembicUnit = read(.alembicUnit, usual.alembicUnit)
        obj = read(.obj, usual.obj)
        framesPerSecond = read(.framesPerSecond, Int?.none).map { min(TimeClock.maxFPS, max(TimeClock.minFPS, $0)) }
        allowsPartialPreview = read(.allowsPartialPreview, usual.allowsPartialPreview)
    }

    /// Reads one file the way the import window does. Linked files come only from `folder`.
    /// `projectRate` settles the frames a second of glTF files whose keys fit several rates.
    public func read(_ file: URL, folder: URL? = nil, variants: [String: String] = [:], projectRate: Int? = nil) throws -> ExchangeImportResult {
        guard let format = SceneImportPlan.format(of: file) else { throw ExchangeError.invalidInput("MacPoly cannot open this kind of file.") }
        var result: ExchangeImportResult
        switch format {
        case .glb: result = try GLBImporter.importGLB(from: file, options: GLBImportOptions(defaultFPS: framesPerSecond, allowPartialPreview: allowsPartialPreview, projectFPS: projectRate))
        case .obj where folder != nil: result = try OBJMaterials.read(from: file, authorizedRoot: folder!, profile: obj)
        case .obj: result = try importOBJ(from: file, axisProfile: obj)
        default: return try ExchangeRegistry.read(format, from: file, authorizedRoot: folder, options: .init(staticOnly: staticOnly, scale: alembicUnit.metersPerUnit, variants: variants)).remembering(file)
        }
        if staticOnly, !result.isPartialPreview {
            // Removing motion keeps the object IDs and their original file paths.
            var still = ExchangeImportResult(snapshot: result.snapshot.withoutMotion(), bounds: result.bounds, report: result.report, variants: result.variants)
            still.authoredNames = result.authoredNames
            still.authoredParents = result.authoredParents
            result = still
        }
        return result.remembering(file)
    }
}

/// Puts one or more files into a scene in a single step.
public enum SceneImportPlan {
    /// Every file that the import window takes, most common first.
    public static let extensions = ["fbx", "usdz", "usd", "usda", "usdc", "glb", "gltf", "abc", "obj", "stl", "ply"]

    static func format(of file: URL) -> ExchangeFormat? {
        let ext = file.pathExtension.lowercased()
        return extensions.contains(ext) ? ExchangeFormat(rawValue: ext) : nil
    }

    public struct Outcome: Sendable {
        /// One command, and so one step to undo.
        public let command: DocumentCommand
        /// The scene afterwards.
        public let snapshot: DocumentSnapshot
        public let objects: [ObjectID]
        /// The animation that now plays, if the scene had none of its own.
        public let clip: ClipID?
        /// Files that took the place of their earlier import.
        public let replacements: [ImportReplacement]
    }

    /// Files keep the places they have in themselves, so parts of one scene still fit together.
    /// `replacing` has one entry for each file that takes the place of its earlier import, and nil for those that are added.
    public static func add(_ results: [ExchangeImportResult], to scene: DocumentSnapshot, replacing: [SceneImportReplace?] = []) throws -> Outcome {
        guard !results.isEmpty else { throw ExchangeError.invalidInput("Choose a file first.") }
        var commands = [DocumentCommand](), now = scene, clip: ClipID?, replacements = [ImportReplacement]()
        func apply(_ command: DocumentCommand) throws {
            now = try DocumentReducer.apply(command: command, to: now, selection: SelectionState()).get().snapshot
            // Inside one step the revision stays the same, and the next file is checked against it.
            now.revision = scene.revision
            commands.append(command)
        }
        let isStill = scene.renderSettings.activeClipID.flatMap { scene.clips[$0] }.map { $0.tracks.isEmpty && $0.action == nil } ?? true
        for (index, result) in results.enumerated() {
            try Task.checkCancellation()
            if index < replacing.count, let choice = replacing[index] {
                guard let replacement = try result.replacement(in: now, choice) else {
                    throw ExchangeError.invalidInput("Nothing in your scene that can be replaced came from “\(result.snapshot.objects.values.lazy.compactMap(\.importSource?.file).first ?? result.snapshot.name)”. Add it instead.")
                }
                try apply(replacement.command())
                replacements.append(replacement)
                continue
            }
            let before = Set(now.clips.keys)
            try apply(result.appendCommand(to: now))
            guard clip == nil, isStill, scene.meshMotions.isEmpty, let source = result.snapshot.renderSettings.activeClipID.flatMap({ result.snapshot.clips[$0] }) else { continue }
            let added = now.clips.values.filter { !before.contains($0.id) }.sorted { $0.id < $1.id }
            clip = (added.first { $0.name == source.name && $0.startFrame == source.startFrame && $0.endFrame == source.endFrame } ?? added.first)?.id
        }
        if let clip {
            var settings = now.renderSettings
            settings.activeClipID = clip
            try apply(.updateRenderSettings(settings))
        }
        let known = Set(scene.objects.keys), label = (replacements.count == results.count ? "Replace " : "Import ") + (results.count == 1 ? results[0].snapshot.name : "\(results.count) Files")
        return Outcome(command: commands.count == 1 ? commands[0] : .batch(commands: commands, label: label), snapshot: now, objects: now.objectOrder.filter { !known.contains($0) }, clip: clip, replacements: replacements)
    }

    /// A new scene with everything in it. A single file is taken as it is.
    public static func scene(_ results: [ExchangeImportResult]) throws -> DocumentSnapshot {
        guard let first = results.first else { throw ExchangeError.invalidInput("Choose a file first.") }
        guard results.count > 1 else { return first.snapshot }
        guard !results.contains(where: \.isPartialPreview) else { throw ExchangeError.unsupportedFeature("A view-only copy opens on its own. Import that file by itself.") }
        return try add(Array(results.dropFirst()), to: first.snapshot).snapshot
    }
}

/// What a file brings, in words that need no knowledge of file formats.
public struct SceneImportSummary: Sendable, Equatable {
    public struct Line: Sendable, Equatable {
        /// The name of a system symbol.
        public let symbol: String
        public let text: String
    }

    public let contents: [Line]
    /// What stays behind or changes.
    public let changes: [String]
    public let size: String?
    /// Whether anything moves.
    public let isAnimated: Bool
    /// Whether choosing a folder would bring more in.
    public let wantsFolder: Bool

    public init(_ result: ExchangeImportResult) {
        let scene = result.snapshot, objects = scene.objects.values
        func count(_ number: Int, _ one: String, _ many: String) -> String { number == 1 ? "1 " + one : "\(number.formatted()) " + many }
        var lines = [Line]()
        func add(_ symbol: String, _ number: Int, _ one: String, _ many: String, _ rest: String = "") { if number > 0 { lines.append(Line(symbol: symbol, text: count(number, one, many) + rest)) } }

        let meshes = objects.compactMap(\.kind.meshData), curves = meshes.count { if case .curve? = scene.geometrySources[$0.meshID] { return true }; return false }
        let skinned = Set(meshes.compactMap { $0.skinBinding?.skeletonID }), bones = scene.skeletons.values.reduce(0) { $0 + $1.joints.count }
        if !skinned.isEmpty { add("figure.walk", skinned.count, "character", "characters", " with " + count(bones, "bone", "bones")) } else { add("figure.stand", scene.skeletons.count, "skeleton", "skeletons", " with " + count(bones, "bone", "bones")) }
        add("cube", meshes.count - curves, "shape", "shapes")
        add("scribble.variable", curves, "curve", "curves")
        let clips = scene.clips.values.filter { !$0.tracks.isEmpty || !scene.meshCaches.isEmpty }
        if clips.count == 1, let clip = clips.first {
            let seconds = Double(clip.endFrame - clip.startFrame) / clip.preciseFPS
            lines.append(Line(symbol: "play.circle", text: "Animation, " + seconds.formatted(.number.precision(.fractionLength(0...1))) + (abs(seconds - 1) < 0.05 ? " second" : " seconds")))
        } else { add("play.circle", clips.count, "animation", "animations") }
        add("wind", scene.meshCaches.count, "shape", "shapes", " with moving points")
        add("face.smiling", meshes.reduce(0) { $0 + $1.shapeKeys.count }, "shape key", "shape keys")
        add("paintpalette", scene.materials.count, "material", "materials", scene.images.isEmpty ? "" : " with " + count(scene.images.count, "picture", "pictures"))
        add("camera", objects.count { $0.kind.cameraData != nil }, "camera", "cameras")
        add("lightbulb", objects.count { $0.kind.lightData != nil }, "light", "lights")
        if lines.isEmpty { add("square.dashed", objects.count, "empty object", "empty objects") }
        contents = lines
        changes = result.report.warnings.map(\.message)
        isAnimated = !clips.isEmpty
        wantsFolder = changes.contains(where: Self.asksForFolder)
        size = result.bounds.isValid ? Self.describe(result.bounds.extents) : nil
    }

    /// Whether a message says that a folder is missing.
    public static func asksForFolder(_ message: String) -> Bool {
        let text = message.lowercased()
        return ["choose its folder", "choose the folder", "authorized", "authorize"].contains(where: text.contains)
    }

    /// Lengths in the unit that people would use.
    static func describe(_ size: SIMD3<Double>) -> String {
        let (scale, unit) = size.max() < 0.01 ? (1000.0, "mm") : size.max() < 1 ? (100.0, "cm") : (1.0, "m")
        func text(_ value: Double) -> String { (value * scale).formatted(.number.precision(.significantDigits(1...3))) }
        return "\(text(size.x)) × \(text(size.y)) × \(text(size.z)) \(unit)"
    }
}
