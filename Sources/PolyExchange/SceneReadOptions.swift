import Foundation

/// A part of a USD scene that comes in several versions, such as the color of a car.
public struct SceneVariant: Sendable, Hashable, Identifiable {
    public let path: String
    public let name: String
    public let options: [String]
    /// The version that was read. Nil when the file does not choose one.
    public let selected: String?

    /// USD's own way to write it, such as `/Car{color}`.
    public var id: String { "\(path){\(name)}" }
    /// The part it belongs to.
    public var part: String { path.split(separator: "/").last.map(String.init) ?? "Scene" }
}

/// Everything that changes what a scene file reads as. Each format uses what applies to it.
public struct SceneReadOptions: Sendable, Equatable {
    /// Leaves out skeletons, skins, shape keys, moving points and clips.
    public var staticOnly: Bool
    /// The size of one unit of the file in metres, for Alembic, which does not name its unit.
    public var scale: Double
    /// The version to use for each `SceneVariant.id`.
    public var variants: [String: String]

    public init(staticOnly: Bool = false, scale: Double = 1, variants: [String: String] = [:]) {
        self.staticOnly = staticOnly
        self.scale = scale
        self.variants = variants
    }
}

/// Finds the choices of a USD scene across its layers.
struct USDVariantFinder {
    private struct Sheet {
        var sets = [(path: String, name: String, options: [String])]()
        var picks = [(path: String, name: String, option: String)]()
        /// Prims that bring in another layer, or one of its prims.
        var links = [(path: String, file: String, target: String?)]()
        var first: String?
    }

    private var sheets = [String: Sheet]()

    /// `files` gives the copy behind each name in the layer.
    mutating func note(_ layer: USDReader, as filename: String, files: [String: String]) {
        var sheet = Sheet()
        sheet.sets = layer.variantSets
        sheet.first = layer.root.metadata["defaultPrim"].flatMap { layer.enclosed($0, "\"", "\"") }.map { "/" + $0 } ?? layer.root.children.first?.path
        func links(_ range: Range<Int>?, _ path: String) {
            guard let range else { return }
            for match in layer.text(range).matches(of: /@([^@]*)@(?:<([^>]*)>)?/) {
                if let file = files[String(match.1)] { sheet.links.append((path, file, path.isEmpty ? "" : match.2.map(String.init))) }
            }
        }
        links(layer.root.metadata["subLayers"], "")
        func visit(_ prim: USDPrim) {
            if let range = prim.metadata["variants"] {
                for match in layer.text(range).matches(of: /string\s+"?([^\s="]+)"?\s*=\s*"([^"]*)"/) { sheet.picks.append((prim.path, String(match.1), String(match.2))) }
            }
            links(prim.metadata["references"], prim.path)
            links(prim.metadata["payload"], prim.path)
            prim.children.forEach(visit)
        }
        layer.root.children.forEach(visit)
        sheets[filename] = sheet
    }

    /// Every choice with its path in the finished scene, starting from the strongest layer.
    func choices(from main: String) -> [SceneVariant] {
        var sets = [(path: String, name: String, options: [String])](), known = Set<String>(), picks = [String: String](), visits = 0
        func visit(_ filename: String, _ inside: String, _ outside: String, _ depth: Int) {
            visits += 1
            guard visits < 4096, depth < 32, let sheet = sheets[filename] else { return }
            func place(_ path: String) -> String? { path == inside || path.hasPrefix(inside + "/") ? outside + path.dropFirst(inside.count) : nil }
            for item in sheet.picks { if let path = place(item.path), case let id = "\(path){\(item.name)}", picks[id] == nil { picks[id] = item.option } }
            for item in sheet.sets { if let path = place(item.path), known.insert("\(path){\(item.name)}").inserted { sets.append((path, item.name, item.options)) } }
            for link in sheet.links {
                if link.path.isEmpty { visit(link.file, inside, outside, depth + 1) } else if let path = place(link.path), let target = link.target ?? sheets[link.file]?.first { visit(link.file, target, path, depth + 1) }
            }
        }
        visit(main, "", "", 0)
        return sets.prefix(256).map { set in
            let pick = picks["\(set.path){\(set.name)}"]
            return SceneVariant(path: set.path, name: set.name, options: set.options, selected: pick.flatMap { set.options.contains($0) ? $0 : nil })
        }
    }

    /// The choices after `wanted`, and a layer on top of `main` that makes them. No layer when nothing changes.
    static func apply(_ wanted: [String: String], to choices: [SceneVariant], main: USDReader, file: String) throws -> (choices: [SceneVariant], layer: String?) {
        guard !wanted.isEmpty else { return (choices, nil) }
        for (id, option) in wanted.sorted(by: { $0.key < $1.key }) {
            guard let choice = choices.first(where: { $0.id == id }) else {
                throw ExchangeError.invalidInput("The file has no choice named \(id)." + (choices.isEmpty ? "" : " It has " + choices.prefix(8).map(\.id).joined(separator: ", ") + "."))
            }
            guard choice.options.contains(option) else { throw ExchangeError.invalidInput("\(id) cannot be ‘\(option)’. Choose " + choice.options.prefix(16).joined(separator: ", ") + ".") }
        }
        let result = choices.map { SceneVariant(path: $0.path, name: $0.name, options: $0.options, selected: wanted[$0.id] ?? $0.selected) }
        let changed = zip(choices, result).filter { $0.selected != $1.selected }.map(\.1)
        guard !changed.isEmpty else { return (result, nil) }

        final class Branch { var picks = [(String, String)](), names = [String](), below = [String: Branch]() }
        let top = Branch()
        for choice in changed {
            var branch = top
            for name in choice.path.split(separator: "/").map(String.init) {
                if branch.below[name] == nil { branch.names.append(name); branch.below[name] = Branch() }
                branch = branch.below[name]!
            }
            branch.picks.append((choice.name, choice.selected!))
        }
        // Settings of the whole scene count only in the topmost layer.
        var lines = ["#usda 1.0", "("]
        for key in ["defaultPrim", "upAxis", "metersPerUnit", "kilogramsPerUnit", "timeCodesPerSecond", "framesPerSecond", "startTimeCode", "endTimeCode"] {
            if let range = main.root.metadata[key] { lines.append("    \(key) = \(main.text(range))") }
        }
        lines += ["    subLayers = [@\(file)@]", ")"]
        func write(_ branch: Branch) {
            for name in branch.names {
                let child = branch.below[name]!
                lines.append("over \"\(name)\"")
                if !child.picks.isEmpty { lines += ["(", "    variants = {"] + child.picks.map { "        string \($0.0) = \"\($0.1)\"" } + ["    }", ")"] }
                lines.append("{")
                write(child)
                lines.append("}")
            }
        }
        write(top)
        return (result, lines.joined(separator: "\n") + "\n")
    }
}
