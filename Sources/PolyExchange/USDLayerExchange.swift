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
    static var hasConverter: Bool { FileManager.default.isExecutableFile(atPath: "/usr/bin/usdcat") }
    private static let limit = 512 << 20

    private static func temporary<T>(_ body: (URL) throws -> T) throws -> T {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions:0o700])
        defer { try? manager.removeItem(at: root) }
        return try body(root.resolvingSymlinksInPath())
    }

    private static func convert(_ file: URL, to ext: String, flatten: Bool = false) throws -> Data {
        guard hasConverter else { throw ExchangeError.unsupportedFeature("Install macOS USD tools for layer or crate conversion.") }
        let folder = file.deletingLastPathComponent()
        let result = folder.appendingPathComponent(UUID().uuidString + "." + ext)
        let log = folder.appendingPathComponent(UUID().uuidString + ".log")
        defer { try? FileManager.default.removeItem(at: result); try? FileManager.default.removeItem(at: log) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/usdcat")
        process.currentDirectoryURL = folder
        process.environment = ["PATH":"/usr/bin:/bin","HOME":folder.path,"TMPDIR":folder.path]
        process.arguments = [file.path, "-o", result.path] + (flatten ? ["--flatten","--skipSourceFileComment"] : [])
        try Data().write(to: log)
        let errors = try FileHandle(forWritingTo: log)
        defer { try? errors.close() }
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let deadline = ProcessInfo.processInfo.systemUptime + 45
        while process.isRunning {
            if Task.isCancelled || ProcessInfo.processInfo.systemUptime > deadline ||
                ((try? result.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > limit {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
                try Task.checkCancellation()
                throw ExchangeError.invalidInput("USD conversion exceeded its time or output budget.")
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

    public static func read(from url: URL, authorizedRoot: URL? = nil) throws -> USDImportResult {
        let main = try ExchangeFiles.read(url)
        let name = url.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == "usdz" {
            return try USDImporter.importUSDZ(data: main, name: name)
        }
        let root = try authorizedRoot.map(ExchangeRoot.init)
        return try temporary { folder in
            var remaining = limit - main.count
            var active = Set<URL>(), names = [URL:String](), images = [String:Data]()
            var composed = false
            let matcher = try NSRegularExpression(pattern: #"@([^@\r\n]+)@"#)
            func stage(_ bytes: Data, source: URL) throws -> String {
                guard active.count < 32, active.insert(source).inserted, names.count < 256 else {
                    throw ExchangeError.invalidInput("Cyclic or over-budget USD composition.")
                }
                defer { active.remove(source) }
                let index = names.count
                let filename = "Layer\(index).usda"
                names[source] = filename
                var ascii = bytes
                if bytes.starts(with: "PXR-USDC".utf8) {
                    let crate = folder.appendingPathComponent("Layer\(index).usdc")
                    try bytes.write(to: crate)
                    ascii = try convert(crate, to: "usda")
                    remaining -= ascii.count
                }
                guard remaining >= 0, let text = String(data: ascii, encoding: .utf8),
                      text.hasPrefix("#usda 1.0"), !text.contains("@@@"), !text.contains("`"),
                      !text.contains("\u{0}"), !text.contains("assetPaths.timeSamples") else {
                    throw ExchangeError.invalidInput("Expected a bounded USD layer with literal relative asset paths.")
                }
                if ["subLayers", "references", "variantSet", "payload", "inherits", "specializes"].contains(where: text.contains) {
                    composed = true
                }
                let count = text.utf8.filter { $0 == 64 }.count
                guard count <= 8192 else { throw ExchangeError.invalidInput("Too many USD references.") }
                let matches = matcher.matches(in: text, range: NSRange(text.startIndex..., in: text))
                guard count == matches.count * 2 else { throw ExchangeError.invalidInput("Malformed USD asset references.") }
                var normalized = "", last = text.startIndex
                for match in matches {
                    try Task.checkCancellation()
                    guard let root, let range = Range(match.range, in: text) else {
                        throw ExchangeError.invalidInput("Choose an authorized directory to resolve USD assets.")
                    }
                    let token = String(text[range].dropFirst().dropLast())
                    let resolved = try root.resolve(token, relativeTo: source)
                    guard !active.contains(resolved) else { throw ExchangeError.invalidInput("Cyclic USD reference.") }
                    let entry: String
                    if let existing = names[resolved] { entry = existing }
                    else {
                        let blob = try root.read(token, relativeTo: source, maximumBytes: remaining)
                        remaining -= blob.count
                        let ext = resolved.pathExtension.lowercased()
                        switch ext {
                        case "usda","usdc","usd":
                            entry = try stage(blob, source: resolved)
                        case "png","jpeg","jpg":
                            guard names.count < 256 else { throw ExchangeError.invalidInput("Too many USD assets.") }
                            entry = "Image\(names.count)." + ext
                            images[entry] = blob
                            names[resolved] = entry
                            try blob.write(to: folder.appendingPathComponent(entry))
                        default: throw ExchangeError.unsupportedFeature("Unsupported USD asset type " + ext)
                        }
                    }
                    normalized += text[last..<range.lowerBound] + "@" + entry + "@"
                    last = range.upperBound
                }
                normalized += text[last...]
                try Data(normalized.utf8).write(to: folder.appendingPathComponent(filename))
                return filename
            }
            let mainLayer = folder.appendingPathComponent(try stage(main, source: url.standardizedFileURL.resolvingSymlinksInPath()))
            let data = try composed ? convert(mainLayer, to: "usda", flatten: true) : ExchangeFiles.read(mainLayer)
            guard let text = String(data: data, encoding: .utf8) else { throw ExchangeError.invalidInput("Invalid USD data.") }
            return try USDImporter.parseUSDA(text: text.replacingOccurrences(of: "@" + folder.path + "/", with: "@"),
                                             embeddedFiles: images, name: name)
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
            text = """
            #usda 1.0
            (
                defaultPrim = "Scene"
                metersPerUnit = 1
                upAxis = "Y"
                subLayers = [@\(output.prefix)Scene.usda@]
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
