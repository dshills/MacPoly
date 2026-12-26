import Foundation
import PolyCore

public struct USDVariant: Sendable {
    public let name: String
    public let snapshot: DocumentSnapshot
    public init(name: String, snapshot: DocumentSnapshot) {
        self.name = name
        self.snapshot = snapshot
    }
}

/// Composition is resolved by the Mac's signed system tool, never a search-path
/// executable. No original input URL is given to the resolver. Convert a crate
/// as one layer, enumerate and rebase authorized assets, then compose the copy.
public enum USDLayerExchange {
    /// Part of macOS. Tests point it elsewhere.
    @TaskLocal static var converter = "/usr/bin/usdcat"
    @TaskLocal static var converterLimit = ConverterLimit()
    static var hasConverter: Bool { FileManager.default.isExecutableFile(atPath: converter) }
    private static let limit = 512 << 20

    private static func temporary<T>(_ body: (URL) throws -> T) throws -> T {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions:0o700])
        defer { try? manager.removeItem(at: root) }
        return try body(root.resolvingSymlinksInPath())
    }

    private static func convert(_ file: URL, to ext: String, flatten: Bool = false) throws -> Data {
        guard hasConverter else { 
            throw ExchangeError.unsupportedFeature("macOS reads this kind of USD file with its own tool, \(converter), which is missing from this Mac. " +
                "Update or reinstall macOS, or save the file as USD text (.usda) without other layers in the app that made it.")
        }
        let folder = file.deletingLastPathComponent()
        let result = folder.appendingPathComponent(UUID().uuidString + "." + ext)
        let log = folder.appendingPathComponent(UUID().uuidString + ".log")
        defer { try? FileManager.default.removeItem(at: result); try? FileManager.default.removeItem(at: log) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: converter)
        process.currentDirectoryURL = folder
        process.environment = ["PATH":"/usr/bin:/bin","HOME":folder.path,"TMPDIR":folder.path]
        process.arguments = [file.path, "-o", result.path] + (flatten ? ["--flatten","--skipSourceFileComment"] : [])
        try Data().write(to: log)
        let errors = try FileHandle(forWritingTo: log)
        defer { try? errors.close() }
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let start = ProcessInfo.processInfo.systemUptime, budget = converterLimit
        while process.isRunning {
            // A URL remembers the first size it was asked for, so each look takes a new one.
            let isTooLarge = ((try? URL(fileURLWithPath: result.path).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > limit
            let reason = isTooLarge ? "This USD file becomes larger than 512 MB when it is read. Save it with less detail or in smaller parts."
                : budget.reached(by: process.processIdentifier, since: start)
            if Task.isCancelled || reason != nil {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
                try Task.checkCancellation()
                throw ExchangeError.invalidInput(reason ?? "")
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        let warnings = try ExchangeFiles.read(log, limit: 1 << 20)
        guard process.terminationStatus == 0, warnings.isEmpty else {
            let detail = String(decoding: warnings.prefix(1024), as: UTF8.self)
            throw ExchangeError.invalidInput("System USD conversion reported an error or warning. " + detail)
        }
        return try ExchangeFiles.read(result)
    }

    public static func read(from url: URL, authorizedRoot: URL? = nil, variants: [String: String] = [:]) throws -> USDImportResult {
        let main = try ExchangeFiles.read(url)
        let name = url.deletingPathExtension().lastPathComponent
        if main.starts(with: [0x50, 0x4B, 0x03, 0x04]) || url.pathExtension.lowercased() == "usdz" {
            return try USDImporter.importUSDZ(data: main, name: name, variants: variants)
        }
        return try compose(main, at: url.standardizedFileURL.resolvingSymlinksInPath(), files: authorizedRoot.map { .folder(try ExchangeRoot($0)) }, name: name, variants: variants)
    }

    /// Where a layer may find the files it names.
    enum Files {
        case folder(ExchangeRoot)
        case archive([String: Data])

        func resolve(_ token: String, from layer: URL) throws -> URL {
            switch self {
            case .folder(let root): return try root.resolve(token, relativeTo: layer)
            case .archive(let files):
                let folder = Array(layer.pathComponents.dropFirst().dropLast())
                // A plain path is looked up beside the layer first, then from the top of the archive.
                for base in token.hasPrefix(".") ? [folder] : [folder, []] {
                    var names = base, inside = true
                    for part in token.split(separator: "/", omittingEmptySubsequences: false) where part != "." {
                        if part == ".." { inside = inside && names.popLast() != nil } else { names.append(String(part)) }
                    }
                    let path = names.joined(separator: "/")
                    if inside, files[path] != nil { return URL(fileURLWithPath: "/" + path) }
                }
                throw ExchangeError.invalidInput("The USDZ archive does not contain ‘\(token)’.")
            }
        }

        func load(_ token: String, from layer: URL, limit: Int) throws -> Data {
            switch self {
            case .folder(let root): return try root.read(token, relativeTo: layer, maximumBytes: limit)
            case .archive(let files):
                let path = try resolve(token, from: layer).path.dropFirst()
                guard let data = files[String(path)], data.count <= limit else { throw ExchangeError.invalidInput("The USD scene is too large.") }
                return data
            }
        }
    }

    /// Reads one layer with everything it refers to, all of it through `files`.
    static func compose(_ main: Data, at url: URL, files: Files?, name: String, variants: [String: String] = [:]) throws -> USDImportResult {
        try temporary { folder in
            var remaining = limit - main.count
            var active = Set<URL>(), names = [URL: String](), images = [String: USDImage](), warnings = [String](), finder = USDVariantFinder()

            func parse(_ bytes: Data, _ index: Int) throws -> USDReader {
                guard remaining >= 0 else { throw ExchangeError.invalidInput("The USD scene is too large.") }
                guard bytes.starts(with: "PXR-USDC".utf8) else { return try USDReader(bytes) }
                let crate = folder.appendingPathComponent("Layer\(index).usdc")
                try bytes.write(to: crate)
                defer { try? FileManager.default.removeItem(at: crate) }
                let text = try convert(crate, to: "usda")
                remaining -= text.count
                guard remaining >= 0 else { throw ExchangeError.invalidInput("The USD scene is too large.") }
                return try USDReader(text)
            }

            /// Copies a layer beside the others, with every path in it pointing at a copy.
            func stage(_ layer: USDReader, source: URL) throws -> String {
                guard active.count < 32, active.insert(source).inserted else { throw ExchangeError.invalidInput("The USD layers refer to each other in a loop.") }
                defer { active.remove(source) }
                let filename = names[source] ?? "Layer\(names.count).usda"
                names[source] = filename
                var text = Data(), last = 0, links = [String: String]()
                for range in layer.assets {
                    let token = layer.text(range)
                    let copy: String
                    if layer.descriptiveAssets.contains(range) {
                        // Never expose an unstaged asset path to the system compositor.
                        copy = "Omitted"
                    } else {
                        copy = try entry(token, from: source)
                        links[token] = copy
                    }
                    text += layer.data[last..<range.lowerBound] + Data(copy.utf8)
                    last = range.upperBound
                }
                text += layer.data[last...]
                try text.write(to: folder.appendingPathComponent(filename))
                finder.note(layer, as: filename, files: links)
                return filename
            }

            func entry(_ token: String, from source: URL) throws -> String {
                try Task.checkCancellation()
                let ext = (token as NSString).pathExtension.lowercased()
                let isLayer = ["usd", "usda", "usdc"].contains(ext)
                guard isLayer || ["png", "jpg", "jpeg"].contains(ext) else {
                    warnings.append("The linked file ‘\(token)’ was left out. MacPoly opens USD layers and PNG or JPEG images.")
                    return "Omitted"
                }
                guard let files else {
                    if isLayer { throw ExchangeError.invalidInput("This USD file uses other layers, such as ‘\(token)’. Choose the folder that holds them.") }
                    warnings.append("The image ‘\(token)’ is a separate file. Choose its folder to include it.")
                    return "Omitted"
                }
                do {
                    let resolved = try files.resolve(token, from: source)
                    guard !active.contains(resolved) else { throw ExchangeError.invalidInput("The USD layers refer to each other in a loop.") }
                    if let known = names[resolved] { return known }
                    guard names.count < 4096 else { throw ExchangeError.invalidInput("The USD scene uses too many files.") }
                    let blob = try files.load(token, from: source, limit: remaining)
                    remaining -= blob.count
                    if isLayer { return try stage(parse(blob, names.count), source: resolved) }
                    let filename = "Image\(names.count)." + ext
                    names[resolved] = filename
                    images[filename] = USDImage(name: resolved.deletingPathExtension().lastPathComponent, data: blob)
                    return filename
                } catch let error as ExchangeError where !isLayer {
                    warnings.append("The image ‘\(token)’ was left out. \(error.localizedDescription)")
                    return "Omitted"
                }
            }

            names[url] = "Layer0.usda"
            var layer = try parse(main, 0)
            if layer.isComposed {
                let filename = try stage(layer, source: url)
                var first = folder.appendingPathComponent(filename)
                let picked = try USDVariantFinder.apply(variants, to: finder.choices(from: filename), main: layer, file: filename)
                if let text = picked.layer {
                    first = folder.appendingPathComponent("Choices.usda")
                    try Data(text.utf8).write(to: first)
                }
                layer = try USDReader(convert(first, to: "usda", flatten: true))
                var builder = USDSceneBuilder(layer: layer, images: images, usesCopies: true, name: name, warnings: warnings)
                var result = try builder.build()
                result.variants = picked.choices
                return result
            }
            _ = try USDVariantFinder.apply(variants, to: [], main: layer, file: "")
            active.insert(url)
            var found = [String: USDImage](), tried = Set<String>()
            for range in layer.assets where !layer.descriptiveAssets.contains(range) {
                let token = layer.text(range)
                if tried.insert(token).inserted { found[token] = images[try entry(token, from: url)] }
            }
            var builder = USDSceneBuilder(layer: layer, images: found, usesCopies: false, name: name, warnings: warnings)
            return try builder.build()
        }
    }

    public static func write(_ snapshot: DocumentSnapshot, to url: URL,
                             options: USDExportOptions = .init(), overwrite: Bool = false) throws -> ExchangeConversionReport {
        let output = try ExchangeFiles(url)
        let format = url.pathExtension.lowercased()
        if format == "usdz" {
            let result = try USDExporter.exportUSDZ(snapshot: snapshot, options: options)
            try output.publish(result.data, overwrite: overwrite)
            return result.report
        }
        guard ["usd","usda","usdc"].contains(format) else { throw ExchangeError.invalidInput("Expected a USD destination.") }
        let result = try USDExporter.exportUSDA(snapshot: snapshot, options: options)
        var resources = result.textures
        var text = result.usdaString.replacingOccurrences(of: "@textures/", with: "@" + output.prefix + "textures/")
        if format == "usd" {
            resources["Scene.usda"] = Data(result.usdaString.utf8)
            // The outer layer decides how fast a file plays, so it names the same times as the scene.
            let times = result.usdaString.prefix { $0 != ")" }.split(separator: "\n").filter { line in
                ["framesPerSecond", "timeCodesPerSecond", "startTimeCode", "endTimeCode"].contains { line.hasPrefix("    \($0) = ") }
            }
            text = """
            #usda 1.0
            (
                defaultPrim = "Scene"
                metersPerUnit = 1
                upAxis = "Y"
                subLayers = [@\(output.prefix)Scene.usda@]\(times.map { "\n" + $0 }.joined())
            )

            """
        }
        var data = Data(text.utf8)
        if format == "usdc" {
            data = try temporary { folder in
                let source = folder.appendingPathComponent("Scene.usda")
                try data.write(to: source)
                return try convert(source, to: "usdc")
            }
        }
        try output.publish(data, resources: resources, overwrite: overwrite)
        return result.report
    }

    /// One referenced, independently editable stage per named design. Each
    /// variant's own conversion must succeed before the root becomes visible.
    public static func writeVariants(_ variants: [USDVariant], selected: String, to url: URL,
                                     options: USDExportOptions = .init(),
                                     overwrite: Bool = false) throws -> [ExchangeConversionReport] {
        guard ["usd","usda"].contains(url.pathExtension.lowercased()), (1...64).contains(variants.count),
              Set(variants.map(\.name)).count == variants.count, variants.contains(where: { $0.name == selected }),
              variants.allSatisfy({ $0.name.range(of: #"^[A-Za-z_][A-Za-z0-9_]{0,62}\z"#, options: .regularExpression) != nil })
        else { throw ExchangeError.invalidInput("Select a unique USD variant by its ASCII identifier.") }
        let output = try ExchangeFiles(url)
        var resources = [String:Data](), reports = [ExchangeConversionReport](), remaining = limit
        var lines = ["#usda 1.0","(","    defaultPrim = \"Scene\"","    metersPerUnit = 1","    upAxis = \"Y\"",")",
                     "def Xform \"Scene\" (","    variants = { string design = \"\(selected)\" }",
                     "    prepend variantSets = \"design\"",")","{","    variantSet \"design\" = {"]
        for variant in variants {
            let value = try USDExporter.exportUSDA(snapshot: variant.snapshot, options: options)
            let path = variant.name + ".usda"
            resources[path] = Data(value.usdaString.utf8)
            remaining -= value.usdaString.utf8.count
            for (key, bytes) in value.textures where resources[key] == nil {
                remaining -= bytes.count
                resources[key] = bytes
            }
            guard remaining >= 0 else { throw ExchangeError.invalidInput("USD variant package exceeds its budget.") }
            reports.append(value.report)
            lines += ["        \"\(variant.name)\" (", "            prepend references = @\(output.prefix)\(path)@", "        ) {}"]
        }
        lines += ["    }","}",""]
        try output.publish(Data(lines.joined(separator: "\n").utf8), resources: resources, overwrite: overwrite)
        return reports
    }
}
