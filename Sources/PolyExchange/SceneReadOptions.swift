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
    // A reference replaces whole USD path components. Swift String equality
    // would also match a canonically equivalent spelling of the target.
    private struct Component: Hashable {
        let bytes: Data
        var text: String { String(decoding: bytes, as: UTF8.self) }
    }
    private typealias Path = [Component]

    private static func components(_ path: String) -> Path {
        path.utf8.split(separator: UInt8(ascii: "/")).map { Component(bytes: Data($0)) }
    }

    private struct Key: Hashable {
        let path: Path
        let name: Data
    }

    private struct Sheet {
        var sets = [(path: Path, name: String, options: [String])]()
        var picks = [(path: Path, name: String, option: String)]()
        /// Prims that bring in another layer, or one of its prims.
        var links = [(path: Path, file: String, target: Path?)]()
        var first: Path?
    }

    private var sheets = [String: Sheet]()

    /// `files` gives the copy behind each name in the layer.
    mutating func note(_ layer: USDReader, as filename: String, files: [String: String]) {
        var sheet = Sheet()
        sheet.sets = layer.variantSets.map { (Self.components($0.path), $0.name, $0.options) }
        let first = layer.root.metadata["defaultPrim"].flatMap { layer.enclosed($0, "\"", "\"") }.map { "/" + $0 } ?? layer.root.children.first?.path
        sheet.first = first.map(Self.components)
        func links(_ range: Range<Int>?, _ path: String) {
            guard let range else { return }
            for match in layer.text(range).matches(of: /@([^@]*)@(?:<([^>]*)>)?/) {
                if let file = files[String(match.1)] {
                    sheet.links.append((Self.components(path), file, match.2.map { Self.components(String($0)) }))
                }
            }
        }
        links(layer.root.metadata["subLayers"], "")
        func visit(_ prim: USDPrim) {
            if let range = prim.metadata["variants"] {
                for match in layer.text(range).matches(of: /string\s+"?([^\s="]+)"?\s*=\s*"([^"]*)"/) { sheet.picks.append((Self.components(prim.path), String(match.1), String(match.2))) }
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
        var sets = [(key: Key, options: [String])](), known = Set<Key>(), picks = [Key: String](), visits = 0
        func visit(_ filename: String, _ inside: Path, _ outside: Path, _ depth: Int) {
            visits += 1
            guard visits < 4096, depth < 32, let sheet = sheets[filename] else { return }
            func place(_ path: Path) -> Path? {
                guard path.starts(with: inside) else { return nil }
                return outside + path.dropFirst(inside.count)
            }
            for item in sheet.picks {
                guard let path = place(item.path) else { continue }
                let key = Key(path: path, name: Data(item.name.utf8))
                if picks[key] == nil { picks[key] = item.option }
            }
            for item in sheet.sets {
                guard let path = place(item.path) else { continue }
                let key = Key(path: path, name: Data(item.name.utf8))
                if known.insert(key).inserted { sets.append((key, item.options)) }
            }
            for link in sheet.links {
                if link.path.isEmpty { visit(link.file, inside, outside, depth + 1) }
                else if let path = place(link.path), let target = link.target ?? sheets[link.file]?.first {
                    visit(link.file, target, path, depth + 1)
                }
            }
        }
        visit(main, [], [], 0)
        return sets.map { set in
            let selected = picks[set.key].flatMap { pick in set.options.first { $0.utf8.elementsEqual(pick.utf8) } }
            return SceneVariant(path: "/" + set.key.path.map(\.text).joined(separator: "/"), name: String(decoding: set.key.name, as: UTF8.self),
                                options: set.options, selected: selected)
        }
    }

    /// The choices after `wanted`, and a layer on top of `main` that makes them. No layer when nothing changes.
    static func apply(_ wanted: [String: String], to choices: [SceneVariant], main: USDReader, file: String) throws -> (choices: [SceneVariant], layer: String?) {
        // The selection dictionary and both pickers use String identity. Keep
        // the file's defaults for collisions, even across the display limit.
        var seen = Set<String>(), ambiguous = Set<String>()
        for choice in choices.prefix(256) {
            if !seen.insert(choice.id).inserted || Set(choice.options).count != choice.options.count {
                ambiguous.insert(choice.id)
            }
        }
        for choice in choices.dropFirst(256) where seen.contains(choice.id) { ambiguous.insert(choice.id) }
        let offered = choices.prefix(256).filter { !ambiguous.contains($0.id) }
        guard !wanted.isEmpty else { return (offered, nil) }
        var result = offered, changed = IndexSet()
        for (id, option) in wanted.sorted(by: { $0.key < $1.key }) {
            guard !ambiguous.contains(id) else {
                throw ExchangeError.invalidInput("The USD choice \(id) is ambiguous because several names have equivalent spellings. Keep the file's defaults or rename the conflicting prims or versions.")
            }
            guard let index = offered.firstIndex(where: { $0.id.utf8.elementsEqual(id.utf8) }) else {
                throw ExchangeError.invalidInput("The file has no choice named \(id)." + (offered.isEmpty ? "" : " It has " + offered.prefix(8).map(\.id).joined(separator: ", ") + "."))
            }
            let choice = offered[index]
            guard choice.options.contains(where: { $0.utf8.elementsEqual(option.utf8) }) else {
                throw ExchangeError.invalidInput("\(id) cannot be ‘\(option)’. Choose " + choice.options.prefix(16).joined(separator: ", ") + ".")
            }
            if choice.selected?.utf8.elementsEqual(option.utf8) == true { continue }
            result[index] = SceneVariant(path: choice.path, name: choice.name, options: choice.options, selected: option)
            changed.insert(index)
        }
        guard !changed.isEmpty else { return (result, nil) }

        final class Branch { var picks = [(String, String)](), names = Path(), below = [Component: Branch]() }
        let top = Branch()
        for index in changed {
            let choice = result[index]
            var branch = top
            for name in components(choice.path) {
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
                lines.append("over \"\(name.text)\"")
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
