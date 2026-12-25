import Foundation

/// What a script will ask for, read from its text before it runs.
///
/// This only prepares the question. Reading can miss things, so the session still
/// checks every command, and a script never gets more than the list that was shown.
public struct ScriptNeeds: Sendable, Equatable {
    public struct Need: Sendable, Equatable {
        public let permission: ExtensionPermission
        /// Where the script first uses it, or else where it lists it.
        public let line: Int
        /// The call that needs it. Nil for one that is only listed.
        public let call: String?
        /// For the person, such as "add, change and remove shapes".
        public var words: String { ScriptNeeds.words(permission) }
    }

    /// Exactly what a yes covers.
    public let list: [Need]
    /// False when the script works its list out while it runs, so that it may ask for something else.
    public let isCertain: Bool
    /// Whether the script holds a list of its own. If not, it gets what its calls need.
    public let isWritten: Bool
    /// What its calls need, listed or not.
    public let used: [Need]
    /// The part of `used` that is called on the open project, or on something that came from it. The rest goes by its name alone, and text.find("a") only looks like ours.
    public let surelyUsed: [Need]

    public var permissions: [ExtensionPermission] { list.map(\.permission) }
    /// Used without being on the script's own list, so the script will stop there.
    public var missing: [Need] { used.filter { !permissions.contains($0.permission) } }

    /// The part of `missing` that no other call can be mistaken for.
    public var surelyMissing: [Need] { surelyUsed.filter { !permissions.contains($0.permission) } }

    public init(text: String, language: ScriptLanguage) {
        var reader = Reader(ScriptWords(text, language).words, language)
        reader.findUses()
        let order = ScriptingAPI.permissions
        func sorted(_ needs: [ExtensionPermission: Need]) -> [Need] { order.compactMap { needs[$0] } }
        used = sorted(reader.used)
        surelyUsed = sorted(reader.surelyUsed)
        let written = reader.written()
        isWritten = written != .absent
        switch written {
        case .absent:
            list = used
            isCertain = !reader.isOpenEnded
        case .listed(let lines, let isWhole):
            list = order.compactMap { permission in lines[permission].map { reader.used[permission] ?? Need(permission: permission, line: $0, call: nil) } }
            isCertain = isWhole
        case .unknown:
            list = used
            isCertain = false
        }
    }

    // MARK: Words for the person

    private static let parts: [(name: String, read: ExtensionPermission, edit: ExtensionPermission)] = [
        ("objects", .read, .edit), ("shapes", .meshRead, .meshEdit), ("materials", .materialRead, .materialEdit), ("modifiers", .modifierRead, .modifierEdit)]

    public static func words(_ permission: ExtensionPermission) -> String {
        if let part = parts.first(where: { $0.read == permission }) { return "look at \(part.name)" }
        if let part = parts.first(where: { $0.edit == permission }) { return "add, change and remove \(part.name)" }
        return permission == .tools ? "use all of MacPoly’s tools" : permission.rawValue
    }

    /// "It asks to look at objects and shapes, and to add, change and remove materials."
    public static func sentence(_ permissions: [ExtensionPermission]) -> String {
        func list(_ words: [String]) -> String {
            words.count < 2 ? words.joined() : words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
        }
        if permissions.contains(.tools) {
            return "It asks to use all of MacPoly’s tools, so it can change anything in this project. You can undo everything it does in one step. It asks again before a tool uses files."
        }
        let edits = parts.filter { permissions.contains($0.edit) }.map(\.name)
        let reads = parts.filter { permissions.contains($0.read) && !permissions.contains($0.edit) }.map(\.name)
        let asks = [reads.isEmpty ? nil : "look at \(list(reads))", edits.isEmpty ? nil : "add, change and remove \(list(edits))"].compactMap { $0 }
        guard !asks.isEmpty else { return "It does not ask to look at or change anything in this project." }
        return "It asks to \(asks.joined(separator: ", and to ")). You can undo everything it does in one step."
    }
}

// MARK: - Reading

private enum Written: Equatable {
    case absent
    /// The line of each permission, and whether the whole list was read.
    case listed([ExtensionPermission: Int], isWhole: Bool)
    case unknown
}

private struct Reader {
    typealias Word = ScriptWords.Word
    private enum Thing { case scene, object, material, modifier, collection, mesh }

    let words: [Word]
    let language: ScriptLanguage
    var used = [ExtensionPermission: ScriptNeeds.Need]()
    var surelyUsed = [ExtensionPermission: ScriptNeeds.Need]()
    /// Names that hold the project or something from it everywhere in the script.
    private var ours = Set<String>()
    /// Whether the use being looked at is on one of these.
    private var isSure = false
    /// A call that works out what it does while it runs.
    var isOpenEnded = false
    private var things: [String: Thing] = ["scene": .scene]

    init(_ words: [Word], _ language: ScriptLanguage) {
        self.words = words
        self.language = language
    }

    /// base_color, baseColor and BaseColor are one name.
    private static func plain(_ name: some StringProtocol) -> String { name.lowercased().filter { $0 != "_" && $0 != "." } }

    private static let commands = Dictionary(ScriptingAPI.commands.map { (plain($0.name), $0.permission) }, uniquingKeysWith: { first, _ in first })
    private static let modifiers = Set(ScriptingAPI.modifiers.map { plain($0.name) })
    private static let operations = Set(ScriptingAPI.meshOperations.map { plain($0.name) })
    /// These also mean something else in many programs.
    private static let common: Set<String> = ["cut", "delete", "fill", "merge", "rotate", "scale", "smooth", "sphere", "spin", "split", "translate", "collapse", "intersect", "bridge", "shear", "rip"]
    /// Methods that mean the same wherever they are called.
    private static let methods: [String: ExtensionPermission] = [
        "addsized": .edit, "addlight": .edit, "addcamera": .edit, "lookat": .edit, "changelight": .edit, "changecamera": .edit, "addmesh": .meshEdit, "addmaterial": .materialEdit, "addcollection": .edit, "addmodifier": .modifierEdit,
        "objects": .read, "collections": .read, "findcollection": .read, "materials": .materialRead, "findmaterial": .materialRead,
        "removeunusedmaterials": .materialEdit, "selection": .read, "select": .edit, "place": .edit, "setcollection": .edit, "setparent": .edit, "clearparent": .edit,
        "setmaterial": .materialEdit, "clearmaterial": .materialEdit, "changematerial": .materialEdit, "settexture": .materialEdit, "cleartexture": .materialEdit,
        "readmesh": .meshRead, "replacemesh": .meshEdit, "reducemesh": .meshEdit, "enable": .modifierEdit,
        // In C, the name also says what it is about.
        "placeobject": .edit, "listobjects": .read, "listcollections": .read, "listmaterials": .materialRead, "listmodifiers": .modifierRead,
        "applymodifier": .modifierEdit, "enablemodifier": .modifierEdit, "movemodifier": .modifierEdit, "renamemodifier": .modifierEdit, "removemodifier": .modifierEdit,
        "renamematerial": .materialEdit, "copymaterial": .materialEdit, "removematerial": .materialEdit,
        "renamecollection": .edit, "showcollection": .edit, "lockcollection": .edit, "setcollectionparent": .edit]
    private static let listed: [String: ExtensionPermission] = Dictionary(uniqueKeysWithValues: ScriptingAPI.permissions.map {
        (plain($0.rawValue.split(separator: ".").reversed().joined()), $0)
    })

    private func isSign(_ index: Int, _ text: String) -> Bool { words.indices.contains(index) && words[index].kind == .sign && words[index].text == text }
    private func isName(_ index: Int, _ text: String) -> Bool { words.indices.contains(index) && words[index].kind == .name && words[index].text == text }

    /// Where the parts of a call's arguments are, for the bracket at this index.
    private func arguments(_ open: Int) -> [Range<Int>] {
        var depth = 0, start = open + 1, found = [Range<Int>](), at = open
        while at < words.count {
            if words[at].kind == .sign {
                switch words[at].text {
                case "(", "[", "{": depth += 1
                case ")", "]", "}":
                    depth -= 1
                    if depth == 0 {
                        if start < at { found.append(start..<at) }
                        return found
                    }
                case "," where depth == 1:
                    found.append(start..<at)
                    start = at + 1
                default: break
                }
            }
            at += 1
        }
        return found
    }

    /// The name before the dot at this index: seat in seat.mesh, and add in scene.add("A").remove.
    private func owner(_ dot: Int) -> Int? {
        var at = dot - 1
        while isSign(at, "?") || isSign(at, "!") { at -= 1 }
        if isSign(at, ")") || isSign(at, "]") {
            var depth = 0
            while at >= 0 {
                if words[at].kind == .sign {
                    if [")", "]"].contains(words[at].text) { depth += 1 } else if ["(", "["].contains(words[at].text) { depth -= 1 }
                }
                at -= 1
                if depth == 0 { break }
            }
        }
        return at >= 0 && words[at].kind == .name ? at : nil
    }

    // MARK: Uses

    private mutating func use(_ permission: ExtensionPermission, _ index: Int) {
        let need = ScriptNeeds.Need(permission: permission, line: words[index].line, call: words[index].text)
        if used[permission].map({ $0.line > need.line }) ?? true { used[permission] = need }
        if isSure, surelyUsed[permission].map({ $0.line > need.line }) ?? true { surelyUsed[permission] = need }
    }

    mutating func findUses() {
        findThings()
        findOurs()
        for index in words.indices where words[index].kind == .name {
            let word = words[index].text, isCall = isSign(index + 1, "(")
            isSure = language == .c || (language == .cpp && (word.hasPrefix("mp_") || (word == "Tools" && isSign(index + 2, "(") && isOurs(index + 3))))
            if language == .c || language == .cpp, word.hasPrefix("mp_") {
                if isCall, !isSign(index - 1, ".") { useC(String(word.dropFirst(3)), index) }
                continue
            }
            // Tools tools(scene);
            if word == "Tools", language == .cpp { use(.tools, index) }
            guard let dot = [".", "?.", "->"].first(where: { isSign(index - 1, $0) }).map({ _ in index - 1 }) else { continue }
            let name = Self.plain(word), before = owner(dot).map { words[$0].text }
            isSure = comesFromProject(dot)
            if name == "tools" || before?.lowercased() == "tools" { use(.tools, index) }
            else if isCall { useCall(name, index, before) }
            else if language == .python {
                isSure = isSure && (thing(before) == .object || name == "selection")
                useProperty(name, index, isScene: thing(before) == .scene)
            }
        }
        if words.contains(where: { $0.kind == .name && ["getattr", "eval", "exec", "__import__", "importlib"].contains($0.text) }), language == .python { isOpenEnded = true }
    }

    private mutating func findThings() {
        for index in words.indices where words[index].kind == .name {
            let word = words[index].text
            if word == "Scene" {
                // scene: Scene, scene *macpoly.Scene, Scene &scene, scene: &Scene
                var after = index + 1, before = index - 1
                while isSign(after, "&") || isSign(after, "*") { after += 1 }
                if (language == .cpp || language == .c), words.indices.contains(after), words[after].kind == .name { things[words[after].text] = .scene }
                while [":", "&", "*", ".", "::"].contains(where: { isSign(before, $0) }) || isName(before, "macpoly") { before -= 1 }
                if language != .cpp, before >= 0, words[before].kind == .name { things[words[before].text] = .scene }
            }
            if word == "mp_scene", isSign(index + 1, "*"), index + 2 < words.count { things[words[index + 2].text] = .scene }
            if language == .python, word == "as", index + 1 < words.count, isSign(index - 1, ")") { things[words[index + 1].text] = .scene }
            guard isSign(index + 1, "(") else { continue }
            let name = Self.plain(word)
            if let list = openers[word] {
                // async (scene) => and |scene|
                for range in arguments(index + 1).dropFirst(list) {
                    for at in range where words[at].kind == .name && (isSign(at + 1, "=>") || (isSign(at - 1, "(") && isSign(at + 1, ")") && isSign(at + 2, "=>")) || (isSign(at - 1, "|") && isSign(at + 1, "|"))) {
                        things[words[at].text] = .scene
                        break
                    }
                }
            }
            let isModifier = name == "addmodifier" || (name.hasPrefix("add") && Self.modifiers.contains(String(name.dropFirst(3))))
                || (isSign(index - 1, ".") && owner(index - 1).map { words[$0].text == "modifiers" } ?? false)
            let made: Thing? = isModifier ? .modifier : name.hasSuffix("addmaterial") || name.hasSuffix("findmaterial") ? .material
                : name.hasSuffix("addcollection") || name.hasSuffix("findcollection") ? .collection
                : ["addsized", "addmesh", "addlight", "addcamera"].contains(where: name.hasSuffix) ? .object
                : ["add", "find"].contains(name) && isSign(index - 1, ".") && thing(owner(index - 1).map { words[$0].text }) == .scene ? .object : nil
            guard let made else { continue }
            var at = index
            while at > 0, words[at - 1].line == words[index].line, !["=", ":="].contains(where: { isSign(at, $0) }) { at -= 1 }
            guard isSign(at, "=") || isSign(at, ":=") else { continue }
            while at > 0, words[at - 1].line == words[index].line {
                at -= 1
                if words[at].kind == .name, !["let", "const", "var", "auto", "mut", "err", "_"].contains(words[at].text) { things[words[at].text] = made }
            }
        }
    }

    // MARK: What surely is ours

    private func isOurs(_ index: Int) -> Bool {
        words.indices.contains(index) && words[index].kind == .name && ours.contains(words[index].text) && ![".", "?.", "->", "::"].contains { isSign(index - 1, $0) }
    }

    /// Whether the call after this dot is on a name of ours, or on its mesh, modifiers or tools.
    private func comesFromProject(_ dot: Int) -> Bool {
        guard let at = owner(dot) else { return false }
        if (at + 1..<dot).allSatisfy({ isSign($0, "?") || isSign($0, "!") }), isOurs(at) { return true }
        return ["mesh", "modifiers", "tools"].contains(Self.plain(words[at].text)) && [".", "?.", "->"].contains { isSign(at - 1, $0) } && isOurs(at - 2)
    }

    private func closing(_ open: Int) -> Int? {
        var depth = 0
        for at in words.indices.dropFirst(open) where words[at].kind == .sign {
            if ["(", "[", "{"].contains(words[at].text) { depth += 1 } else if [")", "]", "}"].contains(words[at].text) { depth -= 1 }
            if depth == 0 { return at }
        }
        return nil
    }

    /// Follows the project from where the script opens it to the names that hold what it gives back.
    /// A name that also stands for something else, anywhere in the script, is left out.
    private mutating func findOurs() {
        guard language != .c else { return }
        var places = [String: Set<Int>](), scenes = Set<String>()
        func isEnd(_ index: Int) -> Bool { !words.indices.contains(index) }
        func hold(_ index: Int, isScene: Bool) {
            guard words.indices.contains(index), words[index].kind == .name else { return }
            places[words[index].text, default: []].insert(index)
            if isScene { scenes.insert(words[index].text) }
        }
        let makers: Set<String> = ["add", "find", "addsized", "addlight", "addcamera", "addmesh", "addmaterial", "findmaterial", "addcollection", "findcollection"]
        let hasOwnScene = words.indices.contains { index in isName(index, "Scene") && !isSign(index + 1, ",") && !isSign(index + 1, "}") && ["class", "struct", "interface", "type", "enum"].contains { isName(index - 1, $0) } }

        for index in words.indices where words[index].kind == .name {
            let word = words[index].text, isPart = [".", "::", "?.", "->"].contains { isSign(index - 1, $0) }, isLibrary = !isPart || isName(index - 2, "macpoly")
            if word == "Scene", isLibrary, !hasOwnScene {
                if language == .cpp {
                    if isSign(index + 1, "&") { hold(index + 2, isScene: true) }
                } else {
                    var before = isPart ? index - 3 : index - 1
                    while isSign(before, "&") || isName(before, "mut") { before -= 1 }
                    if isSign(before, language == .go ? "*" : ":") { hold(before - 1, isScene: true) }
                }
            }
            guard isSign(index + 1, "("), let end = closing(index + 1) else { continue }
            if let list = openers[word], isLibrary {
                if language == .python, isName(end + 1, "as") { hold(end + 2, isScene: true) }
                for range in arguments(index + 1).dropFirst(list) {
                    if let at = range.first(where: { words[$0].kind == .name && (isSign($0 + 1, "=>") || (isSign($0 - 1, "(") && isSign($0 + 1, ")") && isSign($0 + 2, "=>")) || (isSign($0 - 1, "|") && isSign($0 + 1, "|"))) }) {
                        hold(at, isScene: true)
                    }
                }
            }
            // seat = scene.add("Seat"), and nothing more after it.
            guard makers.contains(Self.plain(word)), isSign(index - 1, "."), index >= 4, scenes.contains(words[index - 2].text) else { continue }
            let sign = isName(index - 3, "await") ? index - 4 : index - 3
            guard isSign(sign, "=") || isSign(sign, ":=") else { continue }
            let name = language == .go && isSign(sign - 2, ",") ? sign - 3 : sign - 1
            guard isEnd(name - 1) || words[name - 1].line < words[name].line || words[name - 1].kind == .name || [";", "{", "}"].contains(where: { isSign(name - 1, $0) }) else { continue }
            var after = end + 1
            while isSign(after, "?") || isSign(after, "!") { after += 1 }
            guard isEnd(after) || isSign(after, ";") || (words[after].line > words[end].line && ![".", "?.", "->"].contains { isSign(after, $0) }) else { continue }
            hold(name, isScene: false)
        }

        // The names between a function's brackets are its own.
        var parameters = Set<Int>(), mixed = Set<Int>()
        for index in words.indices {
            if ["def", "func", "fn", "function"].contains(where: { isName(index, $0) }) {
                parameters.formUnion(words.indices.dropFirst(index).prefix { language == .python ? !isSign($0, ")") : !isSign($0, "{") })
            }
            if language != .python, isSign(index, "("), let end = closing(index), isSign(end + 1, "{") || isSign(end + 1, "=>") { parameters.formUnion(index...end) }
            if ["for", "lambda", "catch", "import"].contains(where: { isName(index, $0) }) || isSign(index, "=>") || (language == .rust && isSign(index, "|")) { mixed.insert(words[index].line) }
        }
        func isAnother(_ index: Int) -> Bool {
            if [".", "?.", "->", "::"].contains(where: { isSign(index - 1, $0) || isSign(index + 1, $0) }) { return false }
            if parameters.contains(index) || mixed.contains(words[index].line) { return true }
            if ["as", "let", "const", "var", "auto", "mut", "class"].contains(where: { isName(index - 1, $0) }) || (language == .typescript && isSign(index + 1, ":")) { return true }
            if language == .cpp, index > 0, words[index - 1].kind == .name, words[index - 1].text != "return" { return true }
            return words.indices.dropFirst(index + 1).prefix { words[$0].line == words[index].line }.contains { isSign($0, "=") || isSign($0, ":=") }
        }
        var other = Set<String>()
        for index in words.indices where words[index].kind == .name {
            if let held = places[words[index].text], !held.contains(index), isAnother(index) { other.insert(words[index].text) }
        }
        ours = Set(places.keys).subtracting(other)
    }

    private func thing(_ owner: String?) -> Thing? {
        guard let owner else { return nil }
        if let known = things[owner] { return known }
        let name = owner.lowercased()
        for (part, thing) in [("material", Thing.material), ("modifier", .modifier), ("collection", .collection), ("mesh", .mesh)] where name.contains(part) { return thing }
        return nil
    }

    private mutating func useC(_ rest: String, _ index: Int) {
        let name = Self.plain(rest)
        if rest.hasPrefix("tool_") || rest == "tool" { return use(.tools, index) }
        if rest.hasPrefix("cmd_") {
            if let permission = Self.commands[Self.plain(rest.dropFirst(4))] ?? nil { use(permission, index) }
            return
        }
        switch name {
        case "command", "batch": useCommand(index, first: 1)
        case "add", "move", "remove", "rename", "show", "lock": use(.edit, index)
        case "find", "list": use(.read, index)
        case "apply": use(.modifierEdit, index)
        default:
            if let permission = Self.methods[name] { use(permission, index) }
            else if Self.operations.contains(name) { use(.meshEdit, index) }
            else if name.hasPrefix("add"), Self.modifiers.contains(String(name.dropFirst(3))) { use(.modifierEdit, index) }
        }
    }

    /// command("object.add", …) names what it does. A batch, or a name from elsewhere, may not.
    private mutating func useCommand(_ index: Int, first: Int = 0) {
        let given = arguments(index + 1)
        if given.count > first, given[first].count == 1, words[given[first].lowerBound].kind == .text, let permission = Self.commands[Self.plain(words[given[first].lowerBound].text)] {
            if let permission { use(permission, index) }
        } else {
            isOpenEnded = true
        }
    }

    private mutating func useCall(_ name: String, _ index: Int, _ before: String?) {
        let thing = thing(before), given = arguments(index + 1)
        func startsWithText() -> Bool { given.first.map { words[$0.lowerBound].kind == .text } ?? false }
        if thing == .scene, let permission = Self.commands[name] { return permission.map { use($0, index) } ?? () }
        if before == "modifiers" || before == "Modifiers" { return name == "list" ? use(.modifierRead, index) : Self.modifiers.contains(name) || name == "add" ? use(.modifierEdit, index) : () }
        if thing == .mesh {
            if name == "read" { return use(.meshRead, index) }
            // Lists in TypeScript have a reduce of their own, which takes a function.
            if name == "reduce", !given.joined().contains(where: { isSign($0, "=>") }) { return use(.meshEdit, index) }
            if name == "replace" || name == "edit" || Self.operations.contains(name) { return use(.meshEdit, index) }
        }
        switch name {
        case "tool" where thing == .scene: return use(.tools, index)
        case "command", "batch", "run":
            if thing == .scene { useCommand(index) }
            return
        case "add":
            if thing == .scene || (thing == nil && given.count > 1) { use(.edit, index) }
            return
        case "find":
            if thing == .scene || startsWithText() { use(.read, index) }
            return
        case "read": return (language == .python && thing != .object) || thing == .scene ? () : use(.read, index)
        case "reduce" where language == .cpp: return use(.meshEdit, index)
        case "edit" where language == .rust: return use(.meshEdit, index)
        case "modifiers": return language == .python ? () : use(.modifierRead, index)
        case "remove", "rename", "copy", "set", "apply", "change", "move", "moveto", "show", "lock":
            switch thing {
            case .material: return use(.materialEdit, index)
            case .modifier: return use(.modifierEdit, index)
            case .collection: return use(.edit, index)
            default: break
            }
            switch name {
            case "copy", "set": return
            case "apply": return use(.modifierEdit, index)
            case "change": return use(.materialEdit, index)
            // In C++, a place in the scene comes in braces, and a place in the list is a number.
            case "move": return use(language == .cpp && given.first.map { words[$0.lowerBound].kind != .number } ?? true ? .edit : .modifierEdit, index)
            case "moveto": return language == .rust ? use(.modifierEdit, index) : ()
            default: return use(.edit, index)
            }
        default: break
        }
        if let permission = Self.methods[name] { use(permission, index) }
        else if let permission = Self.commands[name] { if let permission { use(permission, index) } }
        else if Self.operations.contains(name), language == .cpp || !Self.common.contains(name) { use(.meshEdit, index) }
        else if name.hasPrefix("add"), Self.modifiers.contains(String(name.dropFirst(3))) { use(.modifierEdit, index) }
    }

    /// seat.position = (0, 1, 0) moves the object, and seat.position alone reads it.
    private mutating func useProperty(_ name: String, _ index: Int, isScene: Bool) {
        guard ["name", "position", "rotation", "degrees", "scale"].contains(name) || (name == "selection" && isScene) else { return }
        let isChanged = isSign(index + 1, "+=") || isSign(index + 1, "-=") || isSign(index + 1, "*=") || isSign(index + 1, "/=")
        if isChanged || isSign(index + 1, "=") { use(.edit, index) }
        if !isSign(index + 1, "=") { use(.read, index) }
    }

    // MARK: The script's own list

    /// The calls that open the project, and where their list stands.
    private var openers: [String: Int] {
        switch language {
        case .python: ["script": 1]
        case .typescript, .cpp: ["run": 1]
        case .rust: ["run": 1, "try_run": 1]
        case .go: ["Main": 2, "Run": 2]
        case .c: ["mp_open": 0]
        }
    }

    func written() -> Written {
        let calls = words.indices.filter { index in
            guard words[index].kind == .name, openers[words[index].text] != nil, isSign(index + 1, "(") else { return false }
            if isName(index - 1, "def") || isName(index - 1, "func") || isName(index - 1, "fn") || isName(index - 1, "function") { return false }
            // scene.run and other methods with the same name are something else.
            return isSign(index - 1, ".") ? isName(index - 2, "macpoly") : language == .go ? false : true
        }
        guard calls.count == 1, let call = calls.first, let place = openers[words[call].text] else { return .unknown }
        let given = arguments(call + 1)
        switch language {
        case .python:
            if let named = given.first(where: { isName($0.lowerBound, "needs") && isSign($0.lowerBound + 1, "=") }) { return list(named.dropFirst(2)) }
            // Something like **options.
            if given.contains(where: { isSign($0.lowerBound, "*") }) { return .unknown }
            return given.count > 1 && !isSign(given[1].lowerBound + 1, "=") ? list(given[1]) : .absent
        case .typescript, .cpp, .rust:
            if language == .rust { return given.count > 1 ? list(given[1]) : .unknown }
            return given.count > 2 ? list(given[1]) : .absent
        case .go:
            return given.count > 2 ? list(given[2].lowerBound..<given[given.count - 1].upperBound) : .absent
        case .c:
            return given.isEmpty ? .unknown : list(given[place])
        }
    }

    private func list(_ range: Range<Int>, follows: Bool = true) -> Written {
        var lines = [ExtensionPermission: Int](), isWhole = true, unknown = [Int]()
        for index in range {
            let word = words[index]
            switch word.kind {
            case .text:
                if let permission = ScriptingAPI.permissions.first(where: { $0.rawValue == word.text }) { lines[permission] = lines[permission] ?? word.line }
            case .name:
                if ["macpoly", "Permission", "as", "const", "tuple", "list", "set"].contains(word.text) { continue }
                let name = Self.plain(word.text), short = language == .c || language == .cpp ? name.replacing(/^mp/, with: "") : name
                if let permission = Self.listed[short] { lines[permission] = lines[permission] ?? word.line } else { unknown.append(index) }
            case .number: isWhole = isWhole && word.text == "0"
            case .sign: isWhole = isWhole && ["[", "]", "(", ")", "{", "}", ",", "|", "&", ".", "::"].contains(word.text)
            }
        }
        if unknown.isEmpty { return lines.isEmpty && isWhole ? .absent : lines.isEmpty ? .unknown : .listed(lines, isWhole: isWhole) }
        // One name for the whole list, given its value once and used only here.
        guard follows, unknown.count == 1, lines.isEmpty, isWhole, let value = value(of: words[unknown[0]].text) else {
            return lines.isEmpty ? .unknown : .listed(lines, isWhole: false)
        }
        return list(value, follows: false)
    }

    private func value(of name: String) -> Range<Int>? {
        let places = words.indices.filter { words[$0].kind == .name && words[$0].text == name && !(language == .python && isSign($0 + 1, "=") && name == "needs" && isSign($0 - 1, ",")) }
        guard places.count == 2, let first = places.first else { return nil }
        var at = first + 1
        // The type between the name and its value.
        while at < words.count, words[at].line == words[first].line, !isSign(at, "="), !isSign(at, ":=") { at += 1 }
        guard isSign(at, "=") || isSign(at, ":=") else { return nil }
        let start = at + 1
        var depth = 0
        at = start
        while at < words.count {
            if words[at].kind == .sign {
                if ["(", "[", "{"].contains(words[at].text) { depth += 1 } else if [")", "]", "}"].contains(words[at].text) { depth -= 1 }
                if depth < 0 || (depth == 0 && words[at].text == ";") { break }
            }
            at += 1
            // Python and Go end a line without a sign.
            if depth == 0, at < words.count, words[at].line > words[at - 1].line, !isSign(at, "|"), !isSign(at - 1, "|"), language != .rust || !isSign(at, ".") { break }
        }
        return start < at ? start..<at : nil
    }
}
