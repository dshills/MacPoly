import Foundation
import simd

/// Everything that makes the assets of a game look as if they belong together. An agent reads it, and follows it when it builds
/// pieces that MacPoly does not have ready.
public struct GameSetStyle: Codable, Sendable, Hashable {
    public var name: String
    public var shape: GameSetShape
    /// Linear RGB, with a color for every part.
    public var paints: [GameSetPart: ProjectPalette.Paint]
    /// How strongly the glowing parts shine.
    public var glow: Double
    /// The light of the view that suits it, by its name for agents.
    public var light: String

    public init(name: String, shape: GameSetShape, paints: [GameSetPart: ProjectPalette.Paint], glow: Double = 1.2, light: String = "goldenHour") {
        (self.name, self.shape, self.paints, self.glow, self.light) = (name, shape, paints, glow, light)
    }

    /// One of the three ready looks, for one kind of place.
    public init(_ look: GameSetLook, in theme: GameSetTheme) {
        self.init(name: look.title, shape: look.shape, paints: Dictionary(uniqueKeysWithValues: GameSetPart.allCases.map {
            ($0, .init(color: (try? PaletteEdit.color(look.color($0, in: theme))) ?? [0.5, 0.5, 0.5], roughness: look.roughness($0), metallic: look.metallic($0)))
        }), glow: look == .tale ? 3 : 1.2, light: look.light)
    }

    /// What has to change before it can be used, in words.
    public var problem: String? {
        let s = shape
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf8.count <= 60 else { return "Give the look a name of up to 60 letters." }
        guard (0.4...2.5).contains(s.chunk) else { return "chunk goes from 0.4 to 2.5." }
        guard (0.5...2).contains(s.tall) else { return "tall goes from 0.5 to 2." }
        guard (0...2).contains(s.soft) else { return "soft goes from 0 to 2." }
        guard (0...2).contains(s.crooked) else { return "crooked goes from 0 to 2." }
        guard (5...16).contains(s.sides) else { return "sides goes from 5 to 16." }
        guard (0...1).contains(s.pointed) else { return "pointed goes from 0 to 1." }
        guard (0...20).contains(glow) else { return "glow goes from 0 to 20." }
        guard GameSetPart.allCases.allSatisfy({ paints[$0] != nil }) else { return "Give every part a color." }
        return nil
    }

    // MARK: What a new piece has to keep to, in meters

    /// The usual thickness of a post, a beam or a handle on something as tall as a person.
    public var postWidth: Double { 0.12 * shape.chunk }
    /// How far edges are cut off. 0 leaves them sharp.
    public var edgeWidth: Double { shape.soft < 0.05 ? 0 : 0.035 * shape.soft * (0.6 + 0.4 * shape.chunk) }
    /// The most triangles for a piece whose longest side is this many meters: small things, things as tall as a person, and buildings.
    public func triangles(size: Double) -> Int { Int(((size < 1.4 ? 900 : size < 2.5 ? 1500 : 2300) * (0.55 + 0.055 * Double(shape.sides))) / 100) * 100 }
}

/// What a description of a game says about its set.
public struct GameSetBrief: Sendable, Hashable {
    public var theme: GameSetTheme
    public var pieces: [GameSetPiece]
    /// The words that were understood. Empty when nothing was, and the forest is only a guess.
    public var words: [String]

    /// Other names for the pieces.
    private static let names: [GameSetPiece: [String]] = [
        .tree: ["tree", "trees", "oak"], .pine: ["pine", "pines", "fir", "firs"], .palm: ["palm", "palms"], .cactus: ["cactus", "cacti", "cactuses"],
        .bareTree: ["bare", "leafless"], .rock: ["rock", "rocks", "stone", "stones", "boulder", "boulders"], .crystal: ["crystal", "crystals", "gem", "gems"],
        .chest: ["chest", "chests", "treasure"], .lantern: ["lantern", "lanterns", "lamp", "lamps", "streetlight"], .barrel: ["barrel", "barrels", "keg", "kegs"],
        .crate: ["crate", "crates", "box", "boxes"], .mushroom: ["mushroom", "mushrooms", "toadstool"], .signpost: ["signpost", "signposts", "sign", "signs"],
        .fence: ["fence", "fences"], .hut: ["hut", "huts", "house", "houses", "cottage", "cottages", "cabin", "cabins", "village"], .dome: ["dome", "domes", "habitat", "igloo"],
        .antenna: ["antenna", "antennas", "satellite", "radar"], .coral: ["coral", "corals", "reef"], .column: ["column", "columns", "pillar", "pillars", "ruin", "ruins", "temple", "temples"]
    ]

    /// Reads a sentence such as "a cozy pirate island with barrels". Pieces it names come first, and the place fills up the rest.
    public init(_ text: String, theme given: GameSetTheme? = nil, pieces wanted: [GameSetPiece] = []) {
        let said = text.lowercased().split { !$0.isLetter && $0 != "-" }.map(String.init)
        var scores = [GameSetTheme: Int](), known = [String]()
        for word in said { for theme in GameSetTheme.allCases where theme.words.contains(word) {
            // Words that fit many games count for less than a place.
            scores[theme, default: 0] += ["adventure", "cozy", "deep", "dark", "mountain", "mountains", "monster", "monsters", "treasure"].contains(word) ? 1 : 3
            known.append(word)
        } }
        let best = scores.values.max() ?? 0
        theme = given ?? GameSetTheme.allCases.filter { scores[$0] == best && best > 0 }.min { a, b in
            func first(_ t: GameSetTheme) -> Int { said.firstIndex { t.words.contains($0) } ?? .max }
            return first(a) < first(b)
        } ?? .forest
        if wanted.isEmpty {
            var named = [GameSetPiece]()
            for word in said { for piece in GameSetPiece.allCases where Self.names[piece]?.contains(word) == true && !named.contains(piece) { named.append(piece); known.append(word) } }
            pieces = Array((named + theme.pieces.filter { !named.contains($0) }).prefix(max(5, named.count)))
        } else { pieces = wanted }
        var seen = Set<String>()
        words = known.filter { seen.insert($0).inserted }
    }
}

/// What an object of a set remembers, so that another look can build it again.
public struct GameSetMember: Codable, Sendable, Hashable {
    public var piece: GameSetPiece
    public var seed: Int
    public var theme: GameSetTheme
    /// The name and the numbers of the look it was built with.
    public var look: String
    public var shape: GameSetShape
    /// Preserve custom lamp strength when more pieces are added.
    public var glow: Double?

    public var problem: String? {
        GameSetStyle(name: look, shape: shape, paints: Dictionary(uniqueKeysWithValues: GameSetPart.allCases.map { ($0, .init(color: .zero)) }), glow: glow ?? 1.2).problem
    }
    func form() -> GameSetForm { piece.form(shape, seed: seed, snow: theme == .snow) }
}

extension GameSetForm {
    /// The parts in the order of the material slots.
    var used: [GameSetPart] { var seen = Set<GameSetPart>(); return parts.filter { seen.insert($0).inserted } }
    var size: SIMD3<Double> { points.isEmpty ? .zero : points.reduce(points[0], simd_max) - points.reduce(points[0], simd_min) }
    var triangles: Int { faces.reduce(0) { $0 + $1.count - 2 } }

    func mesh(id: MeshID = MeshID()) throws -> MeshHandle {
        let order = Dictionary(uniqueKeysWithValues: used.enumerated().map { ($1, UInt32($0)) })
        return try MeshHandle.buildFromRaw(id: id, positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0.map(UInt32.init) },
                                           faceMaterialSlots: parts.map { order[$0]! }).get().mesh
    }

    /// Whether a mesh still has exactly this shape. A piece that somebody has worked on does not.
    func matches(_ mesh: MeshHandle) -> Bool {
        guard mesh.vertexCount == points.count, mesh.faceCount == faces.count else { return false }
        return zip(mesh.vertices, points).allSatisfy { simd_distance(SIMD3($0.position.x, $0.position.y, $0.position.z), $1) < 1e-6 }
    }
}

public struct MadeGameSet: Sendable {
    public let command: DocumentCommand
    public let objectIDs: [ObjectID]
    /// What a person should know, such as pieces that kept a shape made by hand.
    public let notes: [String]
}

public extension DocumentSnapshot {
    /// The objects of the set, in the order of the project.
    var gameSetPieces: [ObjectID] { objectOrder.filter { objects[$0]?.gameSet != nil } }

    /// The look that the set has now, with the colors that the palette shows.
    var gameSetStyle: GameSetStyle? {
        guard let member = gameSetPieces.first.flatMap({ objects[$0]?.gameSet }) else { return nil }
        var style = GameSetLook.allCases.first { $0.title == member.look }.map { GameSetStyle($0, in: member.theme) } ?? GameSetStyle(.storybook, in: member.theme)
        style.name = member.look
        style.shape = member.shape
        if let glow = member.glow { style.glow = glow }
        for (part, id) in gameSetMaterials { if let m = materials[id] { style.paints[part] = .init(color: [m.baseColorFactor.x, m.baseColorFactor.y, m.baseColorFactor.z], roughness: m.roughnessFactor, metallic: m.metallicFactor) } }
        return style
    }

    /// The materials that the set shares. What no piece shows is known by its color in the palette.
    var gameSetMaterials: [GameSetPart: MaterialID] {
        var found = [GameSetPart: MaterialID]()
        for id in gameSetPieces {
            guard let object = objects[id], let member = object.gameSet, let data = object.kind.meshData else { continue }
            for (part, material) in zip(member.form().used, data.materialSlots) where found[part] == nil && material.flatMap({ materials[$0] }) != nil { found[part] = material }
        }
        guard !found.isEmpty, let palette else { return found }
        for part in GameSetPart.allCases where found[part] == nil {
            if let slot = palette.swatch(named: part.title)?.slot, let link = palette.links.first(where: { $0.slot == slot }) { found[part] = link.material }
        }
        return found
    }

    /// Adds a set of matching pieces in one undo step. All of them share their materials, and the materials follow the project's palette,
    /// which gets the other looks as well. With a set in the project already, the new pieces join it and everything takes the new look.
    func gameSetCommand(_ brief: GameSetBrief, style: GameSetStyle, seed: Int = 1, ids given: [ObjectID]? = nil, onIsland: Bool = false) throws -> MadeGameSet {
        if let problem = style.problem { throw PolyCoreError.invalidOperation(problem) }
        guard !brief.pieces.isEmpty, brief.pieces.count <= 40 else { throw PolyCoreError.invalidOperation("A set takes 1 to 40 pieces at a time.") }
        guard !isReadOnly else { throw PolyCoreError.invalidOperation("This project is read-only.") }
        let ids = given ?? brief.pieces.map { _ in ObjectID() }
        guard ids.count == brief.pieces.count, Set(ids).count == ids.count, ids.allSatisfy({ objects[$0] == nil }) else { throw PolyCoreError.invalidOperation("Every piece needs an ID of its own.") }
        var next = self, notes = [String]()
        if !gameSetPieces.isEmpty { notes += try next.restyle(style, theme: brief.theme) }
        let materials = try next.dress(style, theme: brief.theme)
        let old = gameSetPieces.first.flatMap { objects[$0]?.collectionID }
        let home: CollectionID
        if let old, collections[old] != nil, !collectionChainLocked(old) { home = old } else {
            let node = CollectionNode(name: freeName("Game Set", among: collections.values.map(\.name)), parentID: rootCollectionID)
            next.collections[node.id] = node
            next.collections[rootCollectionID]?.childCollectionIDs.append(node.id)
            home = node.id
        }
        let forms = brief.pieces.enumerated().map { i, piece in GameSetMember(piece: piece, seed: seed &+ i, theme: brief.theme, look: style.name, shape: style.shape, glow: style.glow) }.map { ($0, $0.form()) }
        let places = Self.places(forms.map(\.1), after: visibleEdge)
        var names = Set(objects.values.map(\.name))
        for (i, (member, form)) in forms.enumerated() {
            let mesh = try form.mesh(), name = freeName(member.piece.title, among: names)
            names.insert(name)
            var object = SceneObject(id: ids[i], name: name, collectionID: home, childOrder: next.objectOrder.count, transform: places[i],
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: form.used.map { materials[$0]! })), gameAsset: try Self.gameSpec(form))
            object.gameSet = member
            next.meshes[mesh.meshID] = mesh
            next.objects[object.id] = object
            next.objectOrder.append(object.id)
            next.collections[home]?.objectIDs.append(object.id)
        }
        if onIsland {
            if gameSetPieces.isEmpty { try next.setStage(for: ids, theme: brief.theme) } else { notes.append("The island comes with the first pieces of a set, so these stand beside it.") }
        }
        return MadeGameSet(command: .applyLibrary(LibraryTransition(before: self, after: next, label: "Add Game Set")), objectIDs: ids, notes: notes)
    }

    /// Gives the whole set another look: its colors, and the shape of every piece that nobody has changed by hand.
    func gameSetLookCommand(_ style: GameSetStyle) throws -> MadeGameSet {
        if let problem = style.problem { throw PolyCoreError.invalidOperation(problem) }
        guard !isReadOnly else { throw PolyCoreError.invalidOperation("This project is read-only.") }
        guard let theme = gameSetPieces.first.flatMap({ objects[$0]?.gameSet?.theme }) else { throw PolyCoreError.invalidOperation("There is no game set in this project yet.") }
        var next = self
        let notes = try next.restyle(style, theme: theme)
        _ = try next.dress(style, theme: theme)
        guard next != self else { throw PolyCoreError.invalidOperation("The set already has this look.") }
        return MadeGameSet(command: .applyLibrary(LibraryTransition(before: self, after: next, label: "Change Look to \(style.name)")), objectIDs: gameSetPieces, notes: notes)
    }

    // MARK: Parts of the work

    /// Builds the pieces again. Their places, names and everything that hangs on them stay.
    private mutating func restyle(_ style: GameSetStyle, theme: GameSetTheme) throws -> [String] {
        let known = gameSetMaterials
        var kept = [String](), locked = [String]()
        for id in gameSetPieces {
            guard var object = objects[id], var member = object.gameSet, var data = object.kind.meshData, let mesh = meshes[data.meshID] else { continue }
            let before = member.form()
            guard !effectiveLocked(objectID: id) else { locked.append(object.name); continue }
            guard before.matches(mesh) else { kept.append(object.name); continue }
            (member.look, member.shape, member.theme, member.glow) = (style.name, style.shape, theme, style.glow)
            let after = member.form()
            let made = try after.mesh(id: MeshID())
            // A slot that somebody gave another material keeps it.
            let own = Dictionary(zip(before.used, data.materialSlots).filter { $1 != nil && known[$0] != $1 }, uniquingKeysWith: { a, _ in a })
            let spec = try Self.gameSpec(before)
            data.meshID = made.meshID
            data.materialSlots = after.used.map { own[$0] ?? known[$0] }
            object.kind = .mesh(data)
            if object.gameAsset?.hasSameParts(as: spec) == true { object.gameAsset = try Self.gameSpec(after) }
            object.gameSet = member
            meshes[made.meshID] = made
            objects[id] = object
        }
        let used = Set(objects.values.compactMap { $0.kind.meshData?.meshID })
        for id in meshes.keys where !used.contains(id) && (sculpts[id] == nil) { meshes[id] = nil }
        var notes = [String]()
        if !kept.isEmpty { notes.append("These pieces were changed by hand, so they keep their shape and only take the new colors: \(kept.joined(separator: ", ")).") }
        if !locked.isEmpty { notes.append("These pieces are locked and keep their shape: \(locked.joined(separator: ", ")).") }
        return notes
    }

    /// Makes the shared materials and the palette with its looks, and shows this style.
    private mutating func dress(_ style: GameSetStyle, theme: GameSetTheme) throws -> [GameSetPart: MaterialID] {
        var known = gameSetMaterials
        let earlier = gameSetPieces.first.flatMap { objects[$0]?.gameSet?.theme }
        var next = palette ?? ProjectPalette(name: "Game Set", lookName: style.name)
        let isFresh = palette == nil
        let ready = GameSetLook.allCases.map { GameSetStyle($0, in: theme) }
        var looks = ready
        if let i = looks.firstIndex(where: { $0.name.caseInsensitiveCompare(style.name) == .orderedSame }) { looks[i] = style } else { looks.append(style) }
        // Colors that somebody changed stay, unless the place is another one or the look brings new ones.
        var added = Set<UUID>()
        for look in looks where next.look(named: look.name) == nil { added.insert(try next.addLook(look.name)) }
        if isFresh { added = Set(next.looks.map(\.id)) }
        for part in GameSetPart.allCases where part != .snow || theme == .snow {
            let paint = style.paints[part]!
            var slot = known[part].flatMap { next.slot(of: $0) }, isNew = false
            if slot == nil { slot = try next.add(part.title, paint); isNew = true }
            for look in looks {
                guard let id = next.look(named: look.name)?.id else { continue }
                if isNew || added.contains(id) || earlier != theme || (look == style && !ready.contains(style)) {
                    next.set(slot: slot!, look.paints[part]!, look: id)
                }
            }
            if known[part] == nil {
                let material = MaterialResource(name: freeName(part.title, among: materials.values.map(\.name)), baseColorFactor: SIMD4(paint.color, 1), metallicFactor: paint.metallic, roughnessFactor: paint.roughness)
                materials[material.id] = material
                known[part] = material.id
            }
            next.link(known[part]!, to: slot)
        }
        if let id = next.look(named: style.name)?.id { next.choose(look: id) }
        let revision = self.revision
        self = try applying(next)
        self.revision = revision
        if let id = known[.glow], let color = materials[id]?.baseColorFactor { materials[id]?.emissiveFactor = SIMD3(color.x, color.y, color.z) * style.glow }
        // Pieces that kept an older shape still belong to the new look by their colors.
        return known
    }

    /// The right-hand end of what stands in the project already, or nil when nothing does.
    private var visibleEdge: Double? {
        objectOrder.compactMap { id -> Double? in
            guard let object = objects[id], object.viewportVisible, let mesh = object.kind.meshData.flatMap({ meshes[$0.meshID] }), mesh.vertexCount > 0 else { return nil }
            let world = worldMatrix(objectID: id), box = mesh.bounds
            var edge = -Double.infinity
            for i in 0..<8 {
                let corner = SIMD4<Double>(i & 1 == 0 ? box.min.x : box.max.x, i & 2 == 0 ? box.min.y : box.max.y, i & 4 == 0 ? box.min.z : box.max.z, 1)
                edge = max(edge, (world * corner).x)
            }
            return edge
        }.max()
    }

    /// Large pieces stand in the back and small ones in front, with room between them.
    internal static func places(_ forms: [GameSetForm], after edge: Double?) -> [Transform] {
        let sizes = forms.map(\.size), back = sizes.indices.filter { max(sizes[$0].x, sizes[$0].y) > 1.75 }, front = sizes.indices.filter { !back.contains($0) }
        var rows = [(ids: [Int], z: Double)](), z = -1.25
        for row in stride(from: 0, to: back.count, by: 6).map({ Array(back[$0..<min($0 + 6, back.count)]) }).reversed() { rows.append((row, z)); z -= 3.4 }
        z = 1.05
        for row in stride(from: 0, to: front.count, by: 6).map({ Array(front[$0..<min($0 + 6, front.count)]) }) { rows.append((row, z)); z += 1.7 }
        var result = [Transform](repeating: .identity, count: forms.count)
        // Seen from the front right, where the camera of the set stands.
        func side(_ x: Double, _ z: Double) -> Double { x - 0.42 * z }
        var trunks = [(low: Double, high: Double)]()
        for row in rows {
            let gap = 0.45, wide = row.ids.reduce(-gap) { $0 + sizes[$1].x + gap }
            var x = -wide / 2
            for (k, i) in row.ids.enumerated() {
                let turn = forms[i].size.x > 2 ? 14.0 : [-14, 10, 18, -8][k % 4]
                result[i] = Transform(translation: [x + sizes[i].x / 2, 0, row.z + 0.22 * Double(k % 2)], rotation: Quatd(axis: [0, 1, 0], angleDegrees: turn))
                x += sizes[i].x + gap
            }
            if row.z == -1.25 {
                // Only what is near the ground can be hidden, such as a trunk and not its leaves.
                trunks = row.ids.map { i in
                    let at = result[i].translation, foot = forms[i].points.filter { $0.y < 0.9 }.map { side(at.x + $0.x, at.z) }
                    return (foot.min() ?? 0, foot.max() ?? 0)
                }
            } else if row.z == 1.05, !trunks.isEmpty {
                clear(row.ids, trunks)
            }
        }
        /// Moves a whole row sideways, and changes its order, until the tall pieces in it hide as little as possible.
        func clear(_ ids: [Int], _ trunks: [(low: Double, high: Double)]) {
            let gap = 0.45, z = 1.05, wide = ids.reduce(-gap) { $0 + sizes[$1].x + gap }
            var best = (cost: Double.infinity, order: ids, shift: 0.0)
            func hidden(_ order: [Int], _ shift: Double) -> Double {
                var x = -wide / 2 + shift, cost = 0.0
                for i in order {
                    let low = side(x, z), high = side(x + sizes[i].x, z), tall = max(0.1, sizes[i].y - 0.4)
                    for t in trunks { cost += max(0, min(high, t.high) - max(low, t.low)) * tall }
                    x += sizes[i].x + gap
                }
                return cost
            }
            var orders = [ids]
            for a in ids.indices { for b in ids.indices where b > a { var o = ids; o.swapAt(a, b); orders.append(o) } }
            for (k, order) in orders.enumerated() { for step in -8...8 {
                let shift = Double(step) * 0.1, cost = hidden(order, shift) + 0.03 * abs(shift) + (k == 0 ? 0 : 0.01)
                if cost < best.cost - 1e-9 { best = (cost, order, shift) }
            } }
            var x = -wide / 2 + best.shift
            for i in best.order {
                result[i].translation.x = x + sizes[i].x / 2
                x += sizes[i].x + gap
            }
        }
        if let edge, let low = result.indices.map({ result[$0].translation.x - sizes[$0].x / 2 }).min() { for i in result.indices { result[i].translation.x += edge + 1 - low } }
        return result
    }

    /// Detail levels and a collision shape, so that a piece is ready for a game at once.
    private static func gameSpec(_ form: GameSetForm) throws -> GameAssetSpec {
        GameAssetSpec(levels: form.triangles >= 200 ? [DetailLevel(source: .reduced(ratio: 0.5), screenCoverage: 0.2)] : [], collisions: [.init(geometry: .convexHull())])
    }
}

private extension GameAssetSpec {
    /// The same settings, whatever their IDs are.
    func hasSameParts(as other: Self) -> Bool {
        levels.map(\.source) == other.levels.map(\.source) && levels.map(\.screenCoverage) == other.levels.map(\.screenCoverage)
            && collisions.map(\.geometry) == other.collisions.map(\.geometry) && cullCoverage == other.cullCoverage && screenPixels == other.screenPixels
    }
}

// MARK: - Does it fit?

/// What keeps an object from looking like the rest of its set, each with what to do about it.
public struct GameSetFit: Sendable {
    public let objectID: ObjectID
    public let name: String
    public let triangles: Int
    public let budget: Int
    /// The share of its corners that are cut off or gentle, by length. 1 has no sharp edge.
    public let softness: Double
    public let problems: [String]
}

public extension DocumentSnapshot {
    /// Compares objects with the look of the set. Without a list it looks at the set and at everything that shares its collection.
    func gameSetFit(_ ids: [ObjectID]? = nil) throws -> [GameSetFit] {
        guard let style = gameSetStyle else { throw PolyCoreError.invalidOperation("There is no game set in this project yet.") }
        let homes = Set(gameSetPieces.compactMap { objects[$0]?.collectionID }).subtracting([rootCollectionID]), shared = Set(gameSetMaterials.values)
        let chosen = ids ?? objectOrder.filter { objects[$0]?.gameSet != nil || objects[$0].map { homes.contains($0.collectionID) } == true }
        return chosen.compactMap { id -> GameSetFit? in
            guard let object = objects[id], let data = object.kind.meshData, let mesh = meshes[data.meshID], mesh.faceCount > 0 else { return nil }
            var problems = [String]()
            // Colors
            let slots = Set(mesh.faces.map { Int($0.materialSlot) }), used = slots.map { $0 < data.materialSlots.count ? data.materialSlots[$0] : nil }
            let strange = Set(used.compactMap { $0 }).subtracting(shared).compactMap { materials[$0]?.name }.sorted()
            if !strange.isEmpty { problems.append("It shows \(strange.map { "‘\($0)’" }.joined(separator: ", ")), which the set does not use. Give those faces one of the set's materials.") }
            if used.contains(where: { $0 == nil }) { problems.append("Some faces have no material. Give them one of the set's materials.") }
            // Triangles
            let world = worldMatrix(objectID: id), box = mesh.bounds
            let scale = SIMD3<Double>(simd_length(world.columns.0), simd_length(world.columns.1), simd_length(world.columns.2)), size = (box.max - box.min) * scale
            let triangles = mesh.faces.reduce(0) { $0 + Int($1.cornerCount) - 2 }, budget = style.triangles(size: size.max())
            if triangles > budget { problems.append("It has \(triangles) triangles, and a piece of this size gets up to \(budget). Use fewer sides or reduce it.") }
            // Edges
            let soft = mesh.softness
            if style.shape.soft >= 0.9, soft < 0.45 { problems.append("Its edges are sharp, and this look cuts them off. Bevel them by about \(Self.centimeters(style.edgeWidth)).") }
            if style.edgeWidth == 0, object.gameSet == nil, soft > 0.92, triangles > 60 { problems.append("Its edges are rounded, and this look keeps them crisp. Leave out bevels and small steps.") }
            // Foot
            if abs(box.min.y) * scale.y > max(0.03, size.y * 0.03) {
                problems.append("Its pivot is not at its foot: the mesh begins \(Self.centimeters(abs(box.min.y) * scale.y)) \(box.min.y < 0 ? "below" : "above") it. A game places the pivot on the ground.")
            }
            return GameSetFit(objectID: id, name: object.name, triangles: triangles, budget: budget, softness: soft, problems: problems)
        }
    }

    private static func centimeters(_ meters: Double) -> String { "\(max(1, Int((meters * 100).rounded()))) cm" }
}

extension MeshHandle {
    /// How much of the length of all corners is gentle, less than 62 degrees. Flat edges do not count.
    var softness: Double {
        var sides = [UInt64: [SIMD3<Double>]]()
        let corners = self.corners
        for face in faces {
            let normal = faceNormal(faceID: face.id)
            for c in corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)] { sides[c.edgeID, default: []].append(normal) }
        }
        var gentle = 0.0, sharp = 0.0
        for (edge, normals) in sides {
            guard normals.count == 2 else { sharp += edgeLength(edgeID: edge); continue }
            let turn = simd_dot(normals[0], normals[1])
            guard turn < cos(8.0 * .pi / 180) else { continue }
            if turn > cos(62.0 * .pi / 180) { gentle += edgeLength(edgeID: edge) } else { sharp += edgeLength(edgeID: edge) }
        }
        return gentle + sharp > 0 ? gentle / (gentle + sharp) : 1
    }
}

// MARK: - A picture of a set before it is built

public extension DocumentSnapshot {
    /// The set on a patch of its ground, with a camera in front of it.
    static func gameSetPreview(_ brief: GameSetBrief, style: GameSetStyle, seed: Int = 1) throws -> DocumentSnapshot {
        let empty = DocumentSnapshot.makeEmpty(name: "Preview"), made = try empty.gameSetCommand(brief, style: style, seed: seed)
        var scene = try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot
        try scene.setStage(for: made.objectIDs, theme: brief.theme)
        return scene
    }

    /// Stands the pieces on a patch of their ground and points a level camera at them. A pirate island gets sea and sky as well.
    /// Everything it adds is in a collection of its own, so that it is easy to hide or to remove.
    internal mutating func setStage(for ids: [ObjectID], theme: GameSetTheme) throws {
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for id in ids {
            guard let object = objects[id], let mesh = object.kind.meshData.flatMap({ meshes[$0.meshID] }) else { continue }
            let box = mesh.bounds, at = object.transform.translation
            low = simd_min(low, at + box.min)
            high = simd_max(high, at + box.max)
        }
        guard low.x <= high.x else { return }
        let home = CollectionNode(name: freeName("Game Set Island", among: collections.values.map(\.name)), parentID: rootCollectionID)
        collections[home.id] = home
        collections[rootCollectionID]?.childCollectionIDs.append(home.id)
        func put(_ object: SceneObject) {
            var object = object
            object.name = freeName(object.name, among: objects.values.map(\.name))
            object.childOrder = objectOrder.count
            objects[object.id] = object
            objectOrder.append(object.id)
            collections[home.id]?.objectIDs.append(object.id)
        }
        let middle = SIMD3((low.x + high.x) / 2, 0, (low.z + high.z) / 2), reach = max((high.x - low.x) / 2, (high.z - low.z) / 2) + 0.7, ring = 40
        func shore(_ radius: Double, _ y: Double) -> [SIMD3<Double>] {
            (0..<ring).map { k in
                let a = -2 * Double.pi * Double(k) / Double(ring), r = radius * (1 + 0.03 * sin(5 * a) + 0.02 * sin(3 * a))
                return [middle.x + r * cos(a), y, middle.z + r * sin(a)]
            }
        }
        var ground = GameSetForm()
        for (share, y) in [(1.0, 0.0), (1.015, -0.12), (0.95, -0.45)] { ground.points += shore(reach * share, y) }
        ground.faces.append(Array(0..<ring))
        for level in 0..<2 { for k in 0..<ring {
            let a = level * ring, b = a + ring, next = (k + 1) % ring
            ground.faces.append([a + k, b + k, b + next, a + next])
        } }
        ground.faces.append((0..<ring).reversed().map { 2 * ring + $0 })
        ground.parts = Array(repeating: .ground, count: 1 + ring) + Array(repeating: .bark, count: ring + 1)
        if theme == .snow { ground.parts[0] = .snow }
        let mesh = try ground.mesh(), known = gameSetMaterials
        meshes[mesh.meshID] = mesh
        put(SceneObject(name: "Ground", collectionID: home.id, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: ground.used.map { known[$0] }))))

        let atSea = theme == .pirate
        if atSea {
            for (name, color, roughness, radius, y) in [("Sea", "#1fa3a8", 0.35, 400.0, -0.20), ("Foam", "#c9f1ea", 0.8, reach * 1.13, -0.19)] {
                var water = GameSetForm()
                water.points = shore(radius, y)
                water.faces = [Array(0..<ring)]
                water.parts = [.ground]
                let mesh = try water.mesh(), material = MaterialResource(name: freeName(name, among: materials.values.map(\.name)), baseColorFactor: SIMD4(try PaletteEdit.color(color), 1), metallicFactor: 0, roughnessFactor: roughness)
                meshes[mesh.meshID] = mesh
                materials[material.id] = material
                put(SceneObject(name: name, collectionID: home.id, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id]))))
            }
            // Light that the artist made stays.
            if environment.sunSky == nil, environment.hdriImageID == nil, !environment.hdriVisibleInBackground, environment.preset == .studio {
                let command = commandToUse(SunSky(placement: .angles(elevation: 38, azimuth: 235), haze: 0.15))
                let revision = self.revision
                self = try DocumentReducer.apply(command: command, to: self, selection: .init()).get().snapshot
                self.revision = revision
                // Light from the sky in the shadows, so that dark wood keeps its color.
                environment.ambientIntensity = max(environment.ambientIntensity, 0.7)
            }
        }
        // A low camera shows the horizon behind the island.
        let way: SIMD3<Double> = simd_normalize(SIMD3<Double>(0.42, atSea ? 0.17 : 0.34, 1))
        let right: SIMD3<Double> = simd_normalize(simd_cross(SIMD3<Double>(0, 1, 0), way)), up: SIMD3<Double> = simd_cross(way, right)
        var corners = [SIMD3<Double>]()
        for id in ids {
            guard let object = objects[id], let data = object.kind.meshData, let box = meshes[data.meshID]?.bounds else { continue }
            let at = object.transform.translation
            for x in [box.min.x, box.max.x] { for y in [box.min.y, box.max.y] { for z in [box.min.z, box.max.z] { corners.append(at + SIMD3<Double>(x, y, z)) } } }
        }
        // Everything is in a picture of 16 to 9, with a little air around it. The lens shows 0.36 to each side and 0.2 up and down for each meter.
        var target = SIMD3<Double>(middle.x, high.y * 0.45, middle.z)
        func farEnough() -> Double {
            var far: Double = reach * 2.4
            for corner in corners {
                let p: SIMD3<Double> = corner - target
                let aside: Double = abs(simd_dot(p, right)) / 0.33, above: Double = abs(simd_dot(p, up)) / 0.18
                far = max(far, simd_dot(p, way) + max(aside, above))
            }
            return far
        }
        /// How far the middle of what is seen lies from the middle of the picture.
        func off(_ axis: SIMD3<Double>, _ distance: Double) -> Double {
            var least = Double.infinity, most = -Double.infinity
            for corner in corners {
                let p: SIMD3<Double> = corner - target
                let seen: Double = simd_dot(p, axis) / (distance - simd_dot(p, way))
                least = min(least, seen)
                most = max(most, seen)
            }
            return least <= most ? (least + most) / 2 * distance : 0
        }
        for _ in 0..<6 {
            let distance = farEnough(), aside = off(right, distance), above = off(up, distance)
            target += right * aside + up * above
        }
        let distance = farEnough()
        let camera = SceneObject(name: "Set Camera", collectionID: home.id,
                                 transform: CameraMath.cameraWorldTransform(eye: target + way * distance, target: target),
                                 kind: .camera(CameraData(projection: .perspective(focalLengthMM: 50))))
        put(camera)
        renderSettings.activeCameraID = camera.id
    }
}
