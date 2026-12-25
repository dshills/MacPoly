import Foundation
import PolyGeometry
import simd

/// Parts of a mesh in words, such as "top rim" or "vertical edges on the left". The words are looked up on the shape as it is,
/// so a script that keeps them still works after the shape changed. Words with more than one meaning are refused, with the choices.
public struct PartWords {
    public struct Unclear: LocalizedError, Sendable {
        public let message: String
        /// Words that work on this mesh instead, each with what it would pick.
        public let candidates: [String]
        public var errorDescription: String? { candidates.isEmpty ? message : message + " Try \(candidates.joined(separator: ", "))." }
    }

    public struct Part: Sendable, Equatable {
        public let domain: ComponentDomain
        public let ids: [UInt64]

        public init(domain: ComponentDomain, ids: [UInt64]) { (self.domain, self.ids) = (domain, ids) }
    }

    public static let help = "Which part, in words: top, bottom, left, right, front, back or sides, also with rim, as in \"top rim\". "
        + "\"vertical edges\", \"sharp edges\", \"open edges\", \"edges between top and sides\", \"faces facing up\", \"upper half\", \"above 80%\", "
        + "\"material Oak\", \"group Lip\", \"bone Head\", \"near Handle within 0.02\". Join with and, narrow with on, leave out with except. Front is +Z in the object's own axes."

    // MARK: What is known

    private let mesh: MeshHandle
    private let object: ObjectID
    private let scene: DocumentSnapshot
    private let earlier: Part?
    private let shape: Shape
    private var named: [(kind: String, name: String)] = []

    /// `earlier` is what "result" means.
    public init(_ object: SceneObject, mesh: MeshHandle, in scene: DocumentSnapshot, earlier: Part? = nil) {
        (self.object, self.mesh, self.scene, self.earlier) = (object.id, mesh, scene, earlier)
        shape = Shape(mesh)
        guard let data = object.kind.meshData else { return }
        named = data.materialSlots.compactMap { $0.flatMap { scene.materials[$0]?.name } }.map { ("material", $0) } + data.vertexGroups.map { ("group", $0.name) }
        if let rig = data.skinBinding.flatMap({ scene.skeletons[$0.skeletonID] }) { named += rig.joints.map { ("bone", $0.name) } }
        var seen = Set<String>()
        named = named.filter { seen.insert($0.kind + " " + $0.name.lowercased()).inserted }
    }

    /// The part that the words mean. With a kind, faces or edges that would be a guess are refused.
    public func find(_ text: String, as wanted: ComponentDomain? = nil) throws -> Part {
        guard text.count <= 500 else { throw Unclear(message: "The words for a part are too long.", candidates: []) }
        var reader = Reader(Self.split(text))
        guard !reader.isDone else { throw Unclear(message: "Say which part.", candidates: usual(wanted)) }
        var found = try list(&reader, wanted: wanted)
        guard reader.isDone else { throw unknown(reader.rest, wanted) }
        // "vertical edges" where faces are needed.
        if let wanted, found.domain != wanted, !found.isEmpty { found = try turned(found, into: wanted, called: text, all: false) }
        guard !found.isEmpty else { throw Unclear(message: "Nothing on this mesh is '\(text)'.", candidates: usual(wanted)) }
        return Part(domain: found.domain, ids: found.ids.sorted())
    }

    // MARK: Reading

    private struct Word { let text: String, plain: String, isName: Bool }

    private struct Reader {
        var words: [Word], at = 0
        init(_ words: [Word]) { self.words = words }
        var isDone: Bool { at >= words.count }
        var next: String? { isDone || words[at].isName ? nil : words[at].plain }
        var rest: String { words[min(at, words.count)...].map(\.text).joined(separator: " ") }
        mutating func take(_ any: String...) -> Bool {
            guard let next, any.contains(next) else { return false }
            at += 1
            return true
        }
        mutating func skipArticles() { while take("the", "its", "a") {} }
    }

    private static func split(_ text: String) -> [Word] {
        var words = [Word](), current = "", quote: Character?
        func end(name: Bool = false) {
            if !current.isEmpty || name { words.append(Word(text: current, plain: current.lowercased(), isName: name)) }
            current = ""
        }
        for c in text {
            if let q = quote {
                if c == q || (q == "“" && c == "”") { end(name: true); quote = nil } else { current.append(c) }
            } else if c == "\"" || c == "“" || (c == "'" && current.isEmpty) { end(); quote = c
            } else if c.isWhitespace { end()
            } else if c == "," || c == "+" { end(); words.append(Word(text: String(c), plain: "and", isName: false))
            } else { current.append(c) }
        }
        end(name: quote != nil)
        return words
    }

    private struct Found {
        var domain: ComponentDomain
        var ids: Set<UInt64>
        /// Only "edges" was said, not which.
        var isBare = false
        var isEmpty: Bool { ids.isEmpty }
    }

    /// "a and b except c"
    private func list(_ r: inout Reader, wanted: ComponentDomain?) throws -> Found {
        func sum(_ r: inout Reader) throws -> Found {
            var all = try item(&r, wanted: wanted)
            while r.take("and", "or", "plus") {
                if r.take("and") {}
                let more = try item(&r, wanted: wanted ?? all.domain)
                guard more.domain == all.domain else { throw mixed(all.domain, more.domain) }
                all.ids.formUnion(more.ids)
            }
            return all
        }
        var all = try sum(&r)
        while r.take("except", "without", "minus", "not", "but") {
            if r.take("not", "for") {}
            let less = try sum(&r)
            guard less.domain == all.domain else { throw mixed(all.domain, less.domain) }
            all.ids.subtract(less.ids)
        }
        return all
    }

    private func mixed(_ a: ComponentDomain, _ b: ComponentDomain) -> Unclear {
        Unclear(message: "One part is made of \(Self.plural(a)) and the other of \(Self.plural(b)).", candidates: ["the same kind for both, such as \"edges of top\""])
    }

    /// One group of words and what narrows it.
    private func item(_ r: inout Reader, wanted: ComponentDomain?) throws -> Found {
        var found = try base(&r, wanted: wanted)
        while !r.isDone {
            if r.take("on", "in", "of", "at", "from") {
                // A place narrows by position, and any other part by what belongs to it.
                r.skipArticles()
                if let keep = try place(&r) { found.ids = found.ids.filter { keep(shape.fraction($0, found.domain), shape.middle($0, found.domain)) }; continue }
                let from = r.at, within = try base(&r, wanted: nil, asRegion: true)
                if found.isBare, within.domain == .face {
                    found = try turned(within, into: .edge, called: r.words[from..<r.at].map(\.text).joined(separator: " "), all: false)
                    continue
                }
                found.ids.formIntersection(shape.touching(within.ids, from: within.domain, to: found.domain))
            } else if ["above", "below"].contains(r.next), let keep = try place(&r) {
                found.ids = found.ids.filter { keep(shape.fraction($0, found.domain), shape.middle($0, found.domain)) }
            } else if r.next == "near" {
                found.ids.formIntersection(try near(&r, found.domain))
            } else { break }
        }
        return found
    }

    private typealias Place = (_ share: SIMD3<Double>, _ point: SIMD3<Double>) -> Bool

    /// "upper half", "above 80%" or "below 0.3", in the object's own axes.
    private func place(_ r: inout Reader) throws -> Place? {
        let start = r.at
        if let word = r.next, word == "above" || word == "below" {
            r.at += 1
            guard var text = r.next else { throw Unclear(message: "Say how high, after '\(word)'.", candidates: ["\"\(word) 80%\" of the height", "\"\(word) 0.5\" meters"]) }
            r.at += 1
            var isShare = false
            if text.hasSuffix("%") { text.removeLast(); isShare = true } else if text.hasSuffix("m"), Double(text.dropLast()) != nil { text.removeLast() }
            guard let value = Double(text), value.isFinite else { throw Unclear(message: "'\(text)' is not a height.", candidates: ["\"\(word) 80%\" of the height", "\"\(word) 0.5\" meters"]) }
            if !isShare { _ = r.take("m", "meters", "meter") }
            return { share, point in
                let height = isShare ? share.y * 100 : point.y
                return word == "above" ? height >= value : height <= value
            }
        }
        let sides: [String: (Int, Bool)] = ["upper": (1, true), "top": (1, true), "lower": (1, false), "bottom": (1, false), "right": (0, true), "left": (0, false),
                                           "front": (2, true), "back": (2, false)]
        let parts = ["half": 0.5, "third": 1 / 3.0, "quarter": 0.25, "part": 0.5]
        guard let (axis, high) = r.next.flatMap({ sides[$0] }) else { return nil }
        r.at += 1
        guard let size = r.next.flatMap({ parts[$0] }) else { r.at = start; return nil }
        r.at += 1
        return { share, _ in high ? share[axis] >= 1 - size : share[axis] <= size }
    }

    private static let directions: [String: SIMD3<Double>] = [
        "top": [0, 1, 0], "up": [0, 1, 0], "upward": [0, 1, 0], "upwards": [0, 1, 0], "bottom": [0, -1, 0], "down": [0, -1, 0], "downward": [0, -1, 0], "downwards": [0, -1, 0],
        "right": [1, 0, 0], "left": [-1, 0, 0], "front": [0, 0, 1], "forward": [0, 0, 1], "forwards": [0, 0, 1], "back": [0, 0, -1], "backward": [0, 0, -1], "backwards": [0, 0, -1],
        "+x": [1, 0, 0], "-x": [-1, 0, 0], "+y": [0, 1, 0], "-y": [0, -1, 0], "+z": [0, 0, 1], "-z": [0, 0, -1]
    ]
    private static let sides = ["top", "bottom", "right", "left", "front", "back", "sides", "side"]
    private static let nouns: [String: ComponentDomain] = ["face": .face, "faces": .face, "edge": .edge, "edges": .edge, "point": .vertex, "points": .vertex,
                                                           "vertex": .vertex, "vertices": .vertex]

    /// The words up to the next one that joins or narrows.
    private func base(_ r: inout Reader, wanted: ComponentDomain?, asRegion: Bool = false) throws -> Found {
        r.skipArticles()
        let start = r.at
        var noun: ComponentDomain?, region: Set<UInt64>?, called = "", rim = false, all = false, loops: String?, edgeKind: String?, narrow: Place?, exact: Found?
        reading: while !r.isDone {
            if let (kind, name) = try name(&r) { exact = try part(named: name, kind: kind); called = "\(kind) \(name)"; continue }
            guard let word = r.next else { throw unknown(r.rest, wanted) }
            let before = r.at
            if before == start || !["above", "below"].contains(word), let keep = try place(&r) { narrow = keep; continue }
            r.at += 1
            switch word {
            case "all", "every", "whole", "everything": all = true
            case "result":
                guard let earlier else { throw Unclear(message: "No earlier step on this object left a result.", candidates: usual(wanted)) }
                exact = Found(domain: earlier.domain, ids: Set(earlier.ids)); called = "result"
            case "rim", "rims", "outline", "border": rim = true
            case "outer", "inner": loops = word
            case "vertical", "upright", "horizontal", "level", "sharp", "smooth", "open", "seam", "seams":
                guard edgeKind == nil else { throw Unclear(message: "'\(edgeKind!)' and '\(word)' together are unclear.", candidates: ["\"\(word) edges\""]) }
                edgeKind = ["upright": "vertical", "level": "horizontal", "seams": "seam"][word] ?? word
            case "facing", "looking", "pointing":
                guard let way = r.next.flatMap({ Self.directions[$0] }) else { throw Unclear(message: "Say which way, after '\(word)'.", candidates: ["\"facing up\"", "\"facing front\"", "\"facing left\""]) }
                called = "facing \(r.next!)"; r.at += 1
                region = shape.facing(way)
            case "between":
                let a = try base(&r, wanted: nil, asRegion: true)
                guard r.take("and") else { throw Unclear(message: "'between' needs two parts.", candidates: ["\"edges between top and sides\""]) }
                let b = try base(&r, wanted: nil, asRegion: true)
                guard a.domain == .face, b.domain == .face else { throw Unclear(message: "'between' needs two groups of faces.", candidates: ["\"edges between top and sides\""]) }
                exact = Found(domain: .edge, ids: shape.edges(between: a.ids, and: b.ids)); called = "between"
            case _ where Self.sides.contains(word) || Self.directions[word] != nil:
                guard region == nil else { throw Unclear(message: "'\(called) \(word)' is unclear.", candidates: ["\"\(called) and \(word)\" for both", "\"faces facing \(word) on the \(called) half\""]) }
                called = word == "side" ? "sides" : word
                region = called == "sides" ? shape.sides : shape.outermost(Self.directions[word]!)
            default:
                guard let kind = Self.nouns[word] else {
                    r.at = before
                    if ["and", "or", "plus", "except", "without", "minus", "not", "but", "on", "in", "of", "at", "from", "above", "below", "near"].contains(word) { break reading }
                    throw unknown(r.rest, wanted)
                }
                noun = kind
            }
        }
        if r.at == start {
            guard r.next == "near" else { throw unknown(r.rest, wanted) }
            let domain = asRegion ? .face : wanted ?? .face
            return Found(domain: domain, ids: try near(&r, domain))
        }

        // "outer rim of top" names its region behind the word.
        if rim, region == nil, exact == nil, r.take("of", "on", "around") {
            r.skipArticles()
            let around = try base(&r, wanted: nil, asRegion: true)
            guard around.domain == .face else { throw Unclear(message: "A rim goes around faces.", candidates: usual(.edge)) }
            exact = around
        }
        if let region {
            guard !region.isEmpty else {
                let hint = Self.sides.contains(called) && called != "sides" ? "No flat part lies at the \(called) of this mesh." : "No faces are '\(called)' here."
                throw Unclear(message: hint, candidates: (Self.sides.contains(called) && called != "sides" ? ["\"\(called) half\""] : []) + usual(wanted))
            }
            exact = Found(domain: .face, ids: region)
        }

        var found: Found
        if rim {
            guard let around = exact else {
                let open = shape.openEdges
                guard !open.isEmpty else { throw Unclear(message: "Say which rim.", candidates: rims()) }
                return Found(domain: .edge, ids: open)
            }
            guard around.domain == .face else { throw Unclear(message: "A rim goes around faces.", candidates: usual(.edge)) }
            found = Found(domain: .edge, ids: shape.outline(of: around.ids, loops: loops))
        } else if let edgeKind {
            guard noun != .face, noun != .vertex || wanted != .face else { throw Unclear(message: "'\(edgeKind)' describes edges.", candidates: usual(.face)) }
            let some = try edges(edgeKind, all: all)
            found = Found(domain: .edge, ids: exact.map { some.intersection(shape.touching($0.ids, from: $0.domain, to: .edge)) } ?? some)
        } else if let exact {
            found = exact
        } else {
            guard all || noun != nil || narrow != nil else { throw Unclear(message: "Say which part.", candidates: usual(wanted)) }
            let domain = noun ?? wanted ?? .face
            found = Found(domain: domain, ids: shape.everything(domain), isBare: domain == .edge && !all && narrow == nil)
        }
        if let loops, !rim { throw Unclear(message: "'\(loops)' goes with a rim.", candidates: ["\"\(loops) rim of top\""]) }
        if let target = noun ?? (asRegion ? nil : wanted), target != found.domain { found = try turned(found, into: target, called: called, all: all) }
        if let narrow { found.ids = found.ids.filter { narrow(shape.fraction($0, found.domain), shape.middle($0, found.domain)) } }
        return found
    }

    /// Points are always the corners of a part. Edges of faces are only clear when all of them lie on its rim.
    private func turned(_ found: Found, into target: ComponentDomain, called: String, all: Bool) throws -> Found {
        switch (found.domain, target) {
        case (_, .vertex): return Found(domain: .vertex, ids: shape.touching(found.ids, from: found.domain, to: .vertex))
        case (.face, .edge):
            let every = shape.touching(found.ids, from: .face, to: .edge), rim = shape.outline(of: found.ids, loops: nil)
            if all || every == rim { return Found(domain: .edge, ids: every) }
            throw Unclear(message: "The edges of '\(called)' can be its rim or all of them.", candidates: ["\"\(called) rim\" (\(rim.count) edges)", "\"all \(called) edges\" (\(every.count) edges)"])
        case (.edge, .face), (.vertex, .face), (.vertex, .edge):
            throw Unclear(message: "\(Self.plural(target).capitalized) are needed here, and these words name \(Self.plural(found.domain)).", candidates: usual(target))
        default: return found
        }
    }

    private func edges(_ kind: String, all: Bool) throws -> Set<UInt64> {
        switch kind {
        case "open": return shape.openEdges
        case "seam": return shape.marked(PG_EDGE_SEAM.rawValue)
        case "sharp": return shape.sharpEdges
        case "smooth": return shape.everything(.edge).subtracting(shape.sharpEdges)
        default:
            let along = shape.edges(vertical: kind == "vertical"), sharp = along.intersection(shape.sharpEdges)
            if all || along == sharp { return along }
            guard !sharp.isEmpty || along.isEmpty else {
                throw Unclear(message: "The \(kind) edges here all lie on a smooth or flat surface.", candidates: ["\"all \(kind) edges\" (\(along.count) edges)"] + rims().prefix(3))
            }
            // Lines inside a flat or round surface are no corners, and nobody means them without saying "all".
            return sharp
        }
    }

    // MARK: Names

    /// A name behind its kind, such as "material Oak", or alone when only one thing has it.
    private func name(_ r: inout Reader) throws -> (kind: String, name: String)? {
        guard !r.isDone else { return nil }
        let kinds = ["material", "group", "bone"]
        func longest(_ kind: String?, from at: Int) -> (kind: String, name: String, end: Int)? {
            named.filter { kind == nil || $0.kind == kind }.compactMap { entry -> (String, String, Int)? in
                if r.words[at].isName { return r.words[at].plain == entry.name.lowercased() ? (entry.kind, entry.name, at + 1) : nil }
                let parts = Self.split(entry.name.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "'", with: "")).map(\.plain)
                let end = at + parts.count
                return !parts.isEmpty && end <= r.words.count && r.words[at..<end].map(\.plain) == parts ? (entry.kind, entry.name, end) : nil
            }.max { $0.2 < $1.2 }.map { (kind: $0.0, name: $0.1, end: $0.2) }
        }
        if let kind = r.next, kinds.contains(kind) {
            guard r.at + 1 < r.words.count, let match = longest(kind, from: r.at + 1) else {
                let given = r.at + 1 < r.words.count ? r.words[r.at + 1].text : ""
                let known = named.filter { $0.kind == kind }.map(\.name)
                guard !known.isEmpty else { throw Unclear(message: "This object has no \(kind)\(kind == "bone" ? "s that move it" : "s").", candidates: usual(nil)) }
                throw Unclear(message: "This object has no \(kind) '\(given)'.", candidates: Self.nearest(given, known).map { "\"\(kind) \($0)\"" })
            }
            r.at = match.end
            return (match.kind, match.name)
        }
        // Words of the language win over a name that happens to be the same.
        if let word = r.next, Self.directions[word] != nil || Self.nouns[word] != nil || Self.language.contains(word) { return nil }
        guard let match = longest(nil, from: r.at) else { return nil }
        let same = named.filter { $0.name.lowercased() == match.name.lowercased() }
        guard same.count == 1 else { throw Unclear(message: "'\(match.name)' is the name of several things here.", candidates: same.map { "\"\($0.kind) \($0.name)\"" }) }
        r.at = match.end
        return (match.kind, match.name)
    }

    private static let language: Set<String> = ["the", "its", "a", "and", "or", "plus", "except", "without", "minus", "not", "but", "on", "in", "of", "at", "from", "above", "below", "near", "between",
        "all", "every", "whole", "everything", "result", "rim", "rims", "outline", "border", "outer", "inner", "vertical", "upright", "horizontal", "level", "sharp", "smooth", "open",
        "seam", "seams", "facing", "looking", "pointing", "sides", "side", "upper", "lower", "around"]

    private func part(named name: String, kind: String) throws -> Found {
        guard let data = scene.objects[object]?.kind.meshData else { return Found(domain: .face, ids: []) }
        switch kind {
        case "material":
            let slots = Set(data.materialSlots.indices.filter { data.materialSlots[$0].flatMap { scene.materials[$0]?.name.lowercased() } == name.lowercased() })
            return Found(domain: .face, ids: Set(mesh.faces.lazy.filter { slots.contains(Int($0.materialSlot)) }.map(\.id)))
        case "group":
            guard let weights = data.vertexGroups.first(where: { $0.name == name })?.weights else { return Found(domain: .face, ids: []) }
            return Found(domain: .face, ids: shape.faces(where: { Double(weights[$0]) }))
        default:
            guard let skin = data.skinBinding, let joint = scene.skeletons[skin.skeletonID]?.joints.firstIndex(where: { $0.name == name }) else { return Found(domain: .face, ids: []) }
            return Found(domain: .face, ids: shape.faces(where: { id in
                guard let own = skin.vertexWeights[id] else { return 0 }
                return (0..<4).reduce(0.0) { Int(own.jointIndices[$1]) == joint ? $0 + Double(own.weights[$1]) : $0 }
            }))
        }
    }

    /// "near Handle within 0.02"
    private func near(_ r: inout Reader, _ domain: ComponentDomain) throws -> Set<UInt64> {
        r.at += 1
        r.skipArticles()
        let others = scene.objectOrder.compactMap { scene.objects[$0] }.filter { $0.id != object && $0.kind.meshData != nil }
        guard !r.isDone else { throw Unclear(message: "Say which object, after 'near'.", candidates: others.prefix(5).map { "\"near \($0.name)\"" }) }
        var matches = [(object: SceneObject, end: Int)]()
        for other in others {
            if r.words[r.at].isName { if r.words[r.at].plain == other.name.lowercased() { matches.append((other, r.at + 1)) }; continue }
            let parts = Self.split(other.name).map(\.plain), end = r.at + parts.count
            if !parts.isEmpty, end <= r.words.count, r.words[r.at..<end].map(\.plain) == parts { matches.append((other, end)) }
        }
        let furthest = matches.map(\.end).max() ?? 0
        matches.removeAll { $0.end < furthest }
        guard let (other, end) = matches.first else {
            throw Unclear(message: "There is no other mesh object '\(r.words[r.at].text)'.", candidates: Self.nearest(r.words[r.at].text, others.map(\.name)).map { "\"near \($0)\"" })
        }
        guard matches.count == 1 else { throw Unclear(message: "\(matches.count) objects are named '\(other.name)'. Rename one of them first.", candidates: []) }
        r.at = end
        var reach = max(simd_length(mesh.bounds.max - mesh.bounds.min) * 0.02, 1e-6)
        if r.take("within") {
            guard let text = r.next, let value = Double(text.hasSuffix("m") ? String(text.dropLast()) : text), value > 0, value.isFinite else {
                throw Unclear(message: "Say how near, after 'within'.", candidates: ["\"near \(other.name) within 0.02\""])
            }
            r.at += 1
            _ = r.take("m", "meters", "meter")
            reach = value
        }
        guard let data = other.kind.meshData, let theirs = scene.meshes[data.meshID] else { return [] }
        let own = scene.worldMatrix(objectID: object), world = scene.worldMatrix(objectID: other.id)
        let toOwn = own.inverse * world
        // Distances count in the object's own meters, like every other length here.
        let index = try theirs.makeSurfaceIndex(targetToSource: toOwn).get()
        var close = Set<UInt64>()
        for vertex in mesh.vertices where index.nearest(to: SIMD3(pgVec3d: vertex.position), maxDistance: reach) != nil { close.insert(vertex.id) }
        var picked = shape.touching(close, from: .vertex, to: domain)
        // A small thing can sit in the middle of a large face, away from all its corners.
        if domain == .face {
            let mine = try mesh.makeSurfaceIndex().get()
            for vertex in theirs.vertices {
                let p = toOwn.transformPoint(SIMD3(pgVec3d: vertex.position))
                if let hit = mine.nearest(to: p, maxDistance: reach) { picked.insert(hit.faceID) }
            }
        }
        return picked
    }

    // MARK: Choices

    private func unknown(_ text: String, _ wanted: ComponentDomain?) -> Unclear {
        let word = text.split(separator: " ").first.map(String.init) ?? text
        let known = Array(Self.directions.keys.filter { $0.count > 2 }) + Array(Self.language.filter { $0.count > 3 }) + Self.nouns.keys
        let close = Self.nearest(word, known + named.map(\.name)).filter { Self.edits($0.lowercased(), word.lowercased()) <= max(1, word.count / 3) }
        return Unclear(message: "'\(text.prefix(80))' is not a part that this mesh has a name for.", candidates: close.prefix(3).map { "\"\($0)\"" } + usual(wanted))
    }

    private func rims() -> [String] {
        ["top", "bottom", "front", "back", "left", "right"].compactMap { side in
            let edges = shape.outline(of: shape.outermost(Self.directions[side]!), loops: nil).count
            return edges == 0 ? nil : "\"\(side) rim\" (\(edges) edges)"
        }
    }

    /// Words that pick something on this mesh, with how much.
    private func usual(_ wanted: ComponentDomain?) -> [String] {
        var choices = [String]()
        if wanted == .edge {
            choices = rims()
            let along = shape.edges(vertical: true).intersection(shape.sharpEdges).count
            if along > 0 { choices.append("\"vertical edges\" (\(along) edges)") }
            if !shape.sharpEdges.isEmpty { choices.append("\"sharp edges\" (\(shape.sharpEdges.count) edges)") }
        } else {
            choices = ["top", "bottom", "front", "back", "left", "right"].compactMap { side in
                let faces = shape.outermost(Self.directions[side]!).count
                return faces == 0 ? nil : "\"\(side)\" (\(faces) \(faces == 1 ? "face" : "faces"))"
            }
            if !shape.sides.isEmpty { choices.append("\"sides\" (\(shape.sides.count) faces)") }
            choices += named.prefix(4).map { "\"\($0.kind) \($0.name)\"" }
        }
        return choices + (choices.isEmpty ? ["\"upper half\"", "\"above 80%\""] : [])
    }

    private static func nearest(_ text: String, _ known: [String]) -> [String] {
        let plain = text.lowercased()
        return Array(Set(known)).map { (name: $0, off: $0.lowercased().contains(plain) && !plain.isEmpty ? 0 : edits($0.lowercased(), plain)) }
            .sorted { ($0.off, $0.name) < ($1.off, $1.name) }.prefix(5).map(\.name)
    }

    private static func edits(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in a.indices {
            var corner = row[0]
            row[0] = i + 1
            for j in b.indices { (corner, row[j + 1]) = (row[j + 1], min(row[j + 1] + 1, row[j] + 1, corner + (a[i] == b[j] ? 0 : 1))) }
        }
        return row[b.count]
    }

    public static func plural(_ domain: ComponentDomain) -> String { [.vertex: "points", .edge: "edges", .face: "faces"][domain]! }
}
