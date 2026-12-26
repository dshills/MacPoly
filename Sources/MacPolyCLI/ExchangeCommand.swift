import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage

struct ExchangeOptions: Sendable, Equatable {
    static let help = """
    Usage: macpoly exchange profiles [--json]
           macpoly exchange preflight <scene.macpoly> --format <extension> [--frame N] [--sidecars | --draco-bits N]
                   [--engine gltf|unreal|unity|godot] [--join-colors] [--unlit] [--eight-bones] [--no-blinking] [--json]
           macpoly exchange export <scene.macpoly> --format <extension> --output <file>
                   [--frame N] [--sidecars | --draco-bits N] [--engine gltf|unreal|unity|godot] [--join-colors] [--unlit] [--eight-bones] [--no-blinking]
                   [--allow-loss code,code] [--overwrite] [--json]
           macpoly exchange import <file> --output <new.macpoly> [--root <directory> | --svg-curves]
                   [--static] [--unit meters|centimeters|millimeters] [--choose part=version] [--json]
           macpoly exchange motion-save <scene.macpoly> --object <name|UUID> --output <file.pc2|file.mdd> [--json]
           macpoly exchange motion-open <scene.macpoly> --object <name|UUID> --motion <file.pc2|file.mdd>
                   --output <new.macpoly> [--json]

           macpoly exchange collection-preflight <scene.macpoly> --recipe <jobs.json> [--json]
           macpoly exchange collection-export <scene.macpoly> --recipe <jobs.json>
                   --output <new-directory> [--allow-loss code,code] [--json]

           macpoly exchange game-asset <scene.macpoly> --object <name|UUID> --output <new.macpoly>
                   [--lods 0.5,0.25 | --lod-objects name,name] [--screen 0.5,0.25] [--cull 0.02]
                   [--collision hollow,box,sphere,capsule,convex,mesh] [--collision-objects name,name] [--json]

    Use --sidecars for OBJ material libraries and --root to authorize referenced assets.
    Use --draco-bits 8...20 for lossy sequential Draco position and UV0 compression in GLB or glTF.
    Use --static to leave out skeletons, shape keys and all motion of FBX, USD and Alembic files.
    Use --unit for what one unit of an Alembic file is. The default is meters.
    Use --choose once for each version of a USD part, such as --choose "/Car{color}=red". The notes of an import list them.
    motion-save writes where every point of a mesh goes during the active clip. motion-open plays such a file on the mesh.
    Use --svg-curves for editable Bézier models at 90 px/in with the origin at bottom left.
    Use --no-blinking when the game blinks the eyes of characters itself.
    Use --engine for the detail level and collision names an engine expects. GLB and glTF default
    to MSFT_lod and OMI physics. FBX defaults to Unreal Engine.
    Use --join-colors to put plain colors into one small picture, so that they share one material
    in GLB, glTF and FBX files. The scene stays as it is.
    Use --unlit for unlit materials on objects with light in their points, so that lamps in the
    engine do not light them twice. GLB and glTF only.
    Use --eight-bones to write up to eight bones for each point in GLB, glTF and FBX files. Without
    it the file keeps the four strongest, which every engine reads.
    game-asset replaces the object's detail levels and collision. Omit both to remove them.
    Use --collision hollow for an arch, a hut or a chair. It fits several hulls and keeps the openings free.
    Collision objects act as convex hulls placed where they stand around the object.
    Import always creates a verified new package. Export requires explicit loss codes.
    """
    enum Operation: String, Sendable {
        case profiles, preflight, export, `import`
        case collectionPreflight = "collection-preflight", collectionExport = "collection-export"
        case gameAsset = "game-asset"
        case motionSave = "motion-save", motionOpen = "motion-open"
    }
    var recipe: URL?
    let operation: Operation
    var input: URL?
    var output: URL?
    var root: URL?
    var format: ExchangeFormat?
    var frame: Int?
    var approved = Set<ExchangeLossCode>()
    var sidecars = false
    var joinsColors = false
    var unlit = false
    var eightBones = false
    var blinking = true
    var dracoBits: Int?
    var engine: GameAssetConvention?
    var asset = GameAssetRequest()
    var svgCurves = false
    var staticOnly = false
    var unit: LengthUnit?
    var versions = [String: String]()
    var object: String?
    var motion: URL?
    var overwrite = false
    let json: Bool

    init(_ args: [String]) throws {
        json = args.contains("--json")
        let invalid = CLIUsageError(command: .exchange, code: "cli.exchange.arguments",
            message: "Invalid exchange operation, format or options.", suggestedAction: Self.help, jsonRequested: json)
        guard let name = args.first, let op = Operation(rawValue: name) else { throw invalid }
        operation = op
        var tokens = args.dropFirst().makeIterator()
        if op != .profiles {
            guard let path = tokens.next(), !path.isEmpty, !path.hasPrefix("-") else { throw invalid }
            input = URL(fileURLWithPath: path)
        }
        var seen = Set<String>()
        while let token = tokens.next() {
            guard seen.insert(token).inserted || token == "--choose" else { throw invalid }
            if token == "--json" { continue }
            if token == "--sidecars", op == .export || op == .preflight { sidecars = true; continue }
            if token == "--join-colors", op == .export || op == .preflight { joinsColors = true; continue }
            if token == "--unlit", op == .export || op == .preflight { unlit = true; continue }
            if token == "--eight-bones", op == .export || op == .preflight { eightBones = true; continue }
            if token == "--no-blinking", op == .export || op == .preflight { blinking = false; continue }
            if token == "--svg-curves", op == .import { svgCurves = true; continue }
            if token == "--static", op == .import { staticOnly = true; continue }
            if token == "--overwrite", op == .export { overwrite = true; continue }
            guard let value = tokens.next(), !value.isEmpty, !value.hasPrefix("--") else { throw invalid }
            switch (op,token) {
            case (.collectionPreflight, "--recipe"), (.collectionExport, "--recipe"):
                recipe = URL(fileURLWithPath: value)
            case (.collectionExport, "--output"): output = URL(fileURLWithPath: value, isDirectory: true)
            case (.import,"--root"): root = URL(fileURLWithPath: value, isDirectory: true)
            case (.import,"--output"),(.export,"--output"): output = URL(fileURLWithPath: value)
            case (.preflight,"--format"),(.export,"--format"): format = ExchangeFormat(rawValue: value.lowercased())
            case (.preflight,"--draco-bits"),(.export,"--draco-bits"):
                guard let bits = Int(value), (8...20).contains(bits) else { throw invalid }
                dracoBits = bits
            case (.preflight, "--engine"), (.export, "--engine"):
                guard let choice = GameAssetConvention(rawValue: value) else { throw invalid }
                engine = choice
            case (.import, "--unit"):
                guard let choice = LengthUnit(rawValue: value) else { throw invalid }
                unit = choice
            case (.import, "--choose"):
                guard let mark = value.lastIndex(of: "="), mark != value.startIndex, versions.updateValue(String(value[value.index(after: mark)...]), forKey: String(value[..<mark])) == nil else { throw invalid }
            case (.motionSave, "--object"), (.motionOpen, "--object"): object = value
            case (.motionSave, "--output"), (.motionOpen, "--output"): output = URL(fileURLWithPath: value)
            case (.motionOpen, "--motion"): motion = URL(fileURLWithPath: value)
            case (.gameAsset, "--output"): output = URL(fileURLWithPath: value)
            case (.gameAsset, _):
                guard try asset.read(token, value) else { throw invalid }
            case (.preflight,"--frame"),(.export,"--frame"):
                guard let n = Int(value) else { throw invalid }
                frame = n
            case (.export,"--allow-loss"), (.collectionExport, "--allow-loss"):
                for item in value.components(separatedBy: ",") {
                    guard let code = ExchangeLossCode(rawValue: item), approved.insert(code).inserted else { throw invalid }
                }
            default: throw invalid
            }
        }
        if op == .profiles { return }
        if op == .collectionPreflight || op == .collectionExport {
            guard recipe != nil, op == .collectionPreflight || output != nil else { throw invalid }
            return
        }
        if op == .gameAsset {
            guard asset.isValid, output?.pathExtension.lowercased() == "macpoly" else { throw invalid }
            return
        }
        if op == .motionSave || op == .motionOpen {
            let file = op == .motionSave ? output : motion
            guard object != nil, file.flatMap(PointCacheFile.Format.init(url:)) != nil, op == .motionSave || output?.pathExtension.lowercased() == "macpoly" else { throw invalid }
            return
        }
        if op == .import {
            guard let input, output?.pathExtension.lowercased() == "macpoly" else { throw invalid }
            format = ExchangeFormat(rawValue: input.pathExtension.lowercased())
        }
        let isUSD = [ExchangeFormat.usd, .usda, .usdc, .usdz].contains { $0 == format }
        guard let format, dracoBits == nil && !unlit || format == .glb || format == .gltf, !eightBones || format == .glb || format == .gltf || format == .fbx,
              engine.map({ GameAssetConvention.supported(by: format).contains($0) }) ?? true,
              !joinsColors || !GameAssetConvention.supported(by: format).isEmpty,
              !sidecars || format == .obj, !svgCurves || (format == .svg && root == nil), !staticOnly || format == .fbx || format == .abc || isUSD, unit == nil || format == .abc, versions.isEmpty || isUSD,
              op != .export || output?.pathExtension.lowercased() == format.rawValue else { throw invalid }
    }
}

struct ExchangeCommandResult: Sendable, Encodable, Equatable {
    let kind = "exchange"
    let operation: String
    let profiles: [ExchangeProfile]
    let report: ExchangeConversionReport?
    let batch: CollectionExportReport?
}

enum ExchangeCommand {
    static func run(_ options: ExchangeOptions) -> CLIExitCode {
        var profiles = [ExchangeProfile]()
        var batch: CollectionExportReport?
        var report: ExchangeConversionReport?
        var outputs = [CLIOutputRecord]()
        var hash: String?
        var versions = [SceneVariant]()
        func finish(_ status: CLIExitCode, _ diagnostics: [CLIDiagnostic] = []) -> CLIExitCode {
            let payload = ExchangeCommandResult(operation: options.operation.rawValue, profiles: profiles, report: report, batch: batch)
            var warnings = (report?.warnings ?? []).map { CLIDiagnostic(code: $0.code, severity: .warning, message: $0.message) }
            for loss in report?.losses ?? [] {
                warnings.append(.init(code: "exchange.loss", severity: .warning,
                    message: loss.message, lossCode: loss.code.rawValue))
            }
            let envelope = CLIEnvelope(command: .exchange, status: status == .ok ? .ok : .error, exitCode: status,
                documentHash: hash, outputs: outputs, warnings: warnings, errors: diagnostics, result: .exchange(payload))
            CLIIO.emitEnvelope(envelope, jsonMode: options.json) {
                var lines = profiles.map { "v\($0.version) \($0.format.rawValue.uppercased()) \($0.direction.rawValue) · \($0.available ? "available" : "unavailable") · \($0.notes.joined(separator: " "))" }
                for loss in report?.losses ?? [] {
                    lines.append("[\(loss.code.rawValue)] " + loss.message + " " + loss.affectedEntities.joined(separator: ", "))
                }
                for item in batch?.entries ?? [] {
                    lines.append("\(item.filename) · \(item.collectionName) · \(item.members.count) members · \(item.externalDependencies.count) external dependencies · \(item.skippedHidden) hidden")
                }
                for choice in versions { lines.append("--choose \"\(choice.id)=…\": " + choice.options.joined(separator: ", ") + (choice.selected.map { " (used: \($0))" } ?? "")) }
                if options.operation == .gameAsset || options.operation == .motionOpen { lines += report?.informationalNotes ?? [] }
                if let step = report?.engineStep { lines.append(step) }
                lines.append(contentsOf: outputs.map(\.path))
                return lines.joined(separator: "\n")
            }
            return status
        }
        do {
            if options.operation == .profiles {
                profiles = ExchangeRegistry.profiles
                return finish(.ok)
            }
            guard let input = options.input else { return finish(.usage) }
            if let source = options.recipe {
                let recipe = try CollectionExportRecipe.read(source)
                let doc = try PackageReader().read(at: input)
                guard !doc.requiresRepair else { throw ExchangeError.invalidInput("Repair the package before exporting.") }
                let plan = try CollectionExportPlan(snapshot: doc.snapshot, recipe: recipe)
                batch = plan.report
                hash = plan.report.documentHash
                let check = plan.report.combined
                report = check
                if check.isBlocked { throw ExchangeError.blocked(check) }
                if let dest = options.output {
                    try plan.publish(to: dest, approved: options.approved)
                    outputs = recipe.jobs.compactMap { job in
                        guard let kind = CLIOutputKind(rawValue: job.format.rawValue) else { return nil }
                        return .init(path: dest.appendingPathComponent(job.filename).path, kind: kind)
                    }
                }
                return finish(.ok)
            }
            if options.operation == .motionSave || options.operation == .motionOpen, let output = options.output, let name = options.object {
                let doc = try PackageReader().read(at: input), scene = doc.snapshot
                guard !doc.requiresRepair else { throw ExchangeError.invalidInput("Repair the package first.") }
                guard !FileManager.default.fileExists(atPath: output.path) else { throw POSIXError(.EEXIST) }
                let named = scene.objects.values.filter { $0.name == name }
                guard named.count < 2 else { throw ExchangeError.invalidInput("\(named.count) objects are named ‘\(name)’. Give the UUID of one: " + named.map(\.id.uuidString).sorted().joined(separator: ", ") + ".") }
                guard let object = ObjectID(uuidString: name).flatMap({ scene.objects[$0] }) ?? named.first,
                      let mesh = object.kind.meshData.flatMap({ scene.meshes[$0.meshID] }) else { throw ExchangeError.invalidInput("There is no mesh object named ‘\(name)’.") }
                if let file = options.motion {
                    let fps = scene.renderSettings.activeClipID.flatMap { scene.clips[$0]?.preciseFPS } ?? 24
                    let loaded = try PointCacheFile.load(file, onto: mesh, named: object.name, fps: fps)
                    let next = try DocumentReducer.apply(command: loaded.cache.command(for: object.id, in: scene), to: scene, selection: SelectionState()).get().snapshot
                    report = ExchangeConversionReport(informationalNotes: loaded.warnings)
                    try PackageWriter().publishImport(next, to: output)
                    hash = next.semanticHash()
                    outputs = [.init(path: output.path, kind: .macpoly)]
                } else if let kind = CLIOutputKind(rawValue: output.pathExtension.lowercased()) {
                    try PointCacheFile.write(MotionRecording(scene, objectID: object.id), to: output)
                    hash = scene.semanticHash()
                    outputs = [.init(path: output.path, kind: kind)]
                }
                return finish(.ok)
            }
            if options.operation == .gameAsset, let output = options.output {
                let doc = try PackageReader().read(at: input)
                guard !doc.requiresRepair else { throw ExchangeError.invalidInput("Repair the package first.") }
                guard !FileManager.default.fileExists(atPath: output.path) else { throw POSIXError(.EEXIST) }
                let (snapshot, notes) = try options.asset.apply(to: doc.snapshot)
                report = ExchangeConversionReport(informationalNotes: notes)
                try PackageWriter().publishImport(snapshot, to: output)
                hash = snapshot.semanticHash()
                outputs = [.init(path: output.path, kind: .macpoly)]
                return finish(.ok)
            }
            guard let format = options.format else { return finish(.usage) }
            profiles = [ExchangeRegistry.profile(format, direction: options.operation == .import ? .read : .write)]
            if options.operation == .import, let dest = options.output {
                if options.svgCurves { profiles = [SVGCurveImport.profile] }
                // As in the app: every object knows its file, and meshes on the same bones are one figure.
                let imported = try options.svgCurves
                    ? SVGCurveImport.read(input)
                    : ExchangeRegistry.read(format, from: input, authorizedRoot: options.root, options: .init(staticOnly: options.staticOnly, scale: (options.unit ?? .meters).metersPerUnit, variants: options.versions)).remembering(input)
                if let unknown = options.versions.keys.sorted().first(where: { id in !imported.variants.contains { $0.id == id } }) { throw ExchangeError.invalidInput("‘\(unknown)’ is not a version of this file.") }
                versions = imported.variants
                report = imported.report
                guard !imported.report.isBlocked, !imported.isPartialPreview else { throw ExchangeError.blocked(imported.report) }
                guard !FileManager.default.fileExists(atPath: dest.path) else { throw POSIXError(.EEXIST) }
                try PackageWriter().publishImport(imported.snapshot, to: dest)
                hash = imported.snapshot.semanticHash()
                outputs = [.init(path: dest.path, kind: .macpoly)]
            } else {
                let doc = try PackageReader().read(at: input)
                guard !doc.requiresRepair else { throw ExchangeError.invalidInput("Repair the package before exporting.") }
                hash = doc.snapshot.semanticHash()
                let scene = options.blinking ? doc.snapshot : doc.snapshot.withoutBlinking()
                let check = ExchangeRegistry.preflight(format, snapshot: scene, frame: options.frame, sidecars: options.sidecars, dracoBits: options.dracoBits, gameAssets: options.engine, joinsColors: options.joinsColors, unlit: options.unlit, eightBones: options.eightBones)
                report = check
                if check.isBlocked { throw ExchangeError.blocked(check) }
                if options.operation == .export, let dest = options.output, let kind = CLIOutputKind(rawValue: format.rawValue) {
                    report = try ExchangeRegistry.write(format, snapshot: scene, to: dest, frame: options.frame,
                        approved: options.approved, sidecars: options.sidecars, overwrite: options.overwrite,
                        dracoBits: options.dracoBits, gameAssets: options.engine, joinsColors: options.joinsColors, unlit: options.unlit, eightBones: options.eightBones)
                    outputs = [.init(path: dest.path, kind: kind)]
                }
            }
            return finish(.ok)
        } catch let error as StorageError {
            let result = CLIErrorMapper.mapStorageError(error, userPackagePath: options.input?.path ?? "")
            return finish(result.exitCode, [result.diagnostic])
        } catch {
            let status: CLIExitCode
            switch error {
            case ExchangeError.unapprovedLosses, ExchangeError.unsupportedFeature, ExchangeError.blocked:
                status = .unsupportedOrUnapprovedLoss
            case ExchangeError.ioFailure, is POSIXError, is CocoaError: status = .ioOrPermission
            default: status = .invalidInput
            }
            return finish(status, [.init(code: "cli.exchange", severity: .error, message: error.localizedDescription)])
        }
    }
}
