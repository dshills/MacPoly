import Foundation

/// Where an imported object came from and how it looked then, so that a changed file can replace it.
public struct ImportSource: Codable, Hashable, Sendable {
    /// The name of the file, without its folder. Projects travel, and folders say more than people want to share.
    public var file: String
    /// Tells apart two files of the same name. Made from the whole path, which cannot be read back.
    public var place: String
    /// Display label including parents. Replacement uses matchingPath.
    public var part: String
    /// The mesh as it came in. Nil on objects without one.
    public var mesh: String?
    /// The names of its materials in the file, one for each slot.
    public var materials: [String]
    public var transform: Transform
    /// The shape keys by name, each as a digest. Nil on objects without any.
    public var shapes: [String: String]?
    /// Nil on objects without bones.
    public var figure: Figure?
    /// Attribution travels with each part even if it leaves its original group.
    public var credit: String?

    public static let maximumText = 1024, maximumSlots = 256, maximumShapes = 8192

    public init(file: String, place: String, part: String, mesh: String? = nil, materials: [String] = [], transform: Transform = .identity, shapes: [String: String]? = nil, figure: Figure? = nil) {
        self.file = String(file.suffix(Self.maximumText))
        self.place = place
        self.part = String(part.suffix(Self.maximumText))
        self.mesh = mesh
        self.materials = materials.prefix(Self.maximumSlots).map { String($0.prefix(Self.maximumText)) }
        self.transform = transform
        self.shapes = shapes
        self.figure = figure
    }

    /// Why this cannot be stored, in one sentence.
    public var problem: String? {
        if let components {
            guard (1...257).contains(components.count), components.allSatisfy({ component in
                component.occurrence > 0 && String(data: component.name, encoding: .utf8) != nil
            }) else {
                return "The path of the imported part is out of range."
            }
        }
        let texts = [file, place, part, mesh ?? ""] + materials
        return (credit?.utf8.count ?? 0) <= 2048 && texts.allSatisfy { $0.count <= Self.maximumText } && materials.count <= Self.maximumSlots && figure?.isInRange != false
            && (shapes ?? [:]).allSatisfy { $0.key.count <= Self.maximumText && $0.value.count <= Self.maximumText } && (shapes?.count ?? 0) <= Self.maximumShapes
            && transform.translation.isFinite && transform.rotation.isFinite && transform.scale.isFinite ? nil : "The note about the imported file is out of range."
    }

    public static func place(of url: URL) -> String {
        String(ImageResource.computeSHA256Hex(Data(url.standardizedFileURL.resolvingSymlinksInPath().path.utf8)).prefix(32))
    }

    // The plain label can be the entire stored path. Match its exact UTF-8,
    // even when Swift considers two different spellings canonically equal.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.file == rhs.file && lhs.place == rhs.place && lhs.part.utf8.elementsEqual(rhs.part.utf8)
            && lhs.components == rhs.components && lhs.mesh == rhs.mesh && lhs.materials == rhs.materials
            && lhs.transform == rhs.transform && lhs.shapes == rhs.shapes && lhs.figure == rhs.figure && lhs.credit == rhs.credit
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(file)
        hasher.combine(place)
        hasher.combine(Data(part.utf8))
        hasher.combine(components)
        hasher.combine(mesh)
        hasher.combine(materials)
        hasher.combine(transform)
        hasher.combine(shapes)
        hasher.combine(figure)
        hasher.combine(credit)
    }

    /// Exact UTF-8 and the position among equally named siblings. Unlike a display
    /// label, neither a literal slash nor a number in the name has special meaning.
    struct Component: Codable, Hashable, Sendable {
        let name: Data
        let occurrence: Int

        var label: String {
            var text = String(decoding: name, as: UTF8.self)
            text = text.replacingOccurrences(of: "\\", with: "\\\\", options: .literal).replacingOccurrences(of: "/", with: "\\/", options: .literal)
            if Self.isNumbered(text) { text = text.replacingOccurrences(of: " (", with: " \\(") }
            return occurrence == 1 ? text : "\(text) (\(occurrence))"
        }

        // An earlier glTF or FBX import could have allocated any ".001" style
        // suffix globally. Escape a literal one only when we have the node name.
        static func allocatedBase(_ text: String) -> String? {
            guard let dot = text.lastIndex(of: ".") else { return nil }
            let suffix = text[text.index(after: dot)...]
            guard suffix.count >= 3, suffix.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = Int(suffix), number > 0, suffix.count == 3 || suffix.first != "0" else { return nil }
            return String(text[..<dot])
        }

        var authoredLabel: String {
            let text = label
            guard let base = Self.allocatedBase(text) else { return text }
            return base + "\\" + text.dropFirst(base.count)
        }

        static func isNumbered(_ text: String) -> Bool {
            guard text.hasSuffix(")"), let start = text.range(of: " (", options: .backwards),
                  let number = Int(text[start.upperBound...].dropLast()), number >= 2 else { return false }
            return text.hasSuffix(" (\(number))")
        }
    }

    /// Only store extra information when the ordinary path cannot be read back
    /// exactly. Old notes folded "/" into "∕", numbered whole paths and kept
    /// just the tail of long paths. None of those labels proves identity.
    fileprivate var components: [Component]?

    private var recordedPath: [Component]? {
        if let components { return components }
        guard part.count < Self.maximumText, !part.unicodeScalars.contains("∕"), !Component.isNumbered(part) else { return nil }
        let names = part.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
        guard names.count <= 256 else { return nil }
        return names.map { Component(name: Data($0), occurrence: 1) }
    }

    var usesAllocatedNames: Bool {
        let name = file.lowercased()
        return name.hasSuffix(".glb") || name.hasSuffix(".gltf") || name.hasSuffix(".fbx")
    }

    var matchingPath: [Component]? {
        guard let path = recordedPath else { return nil }
        // Older notes used the globally allocated display name. Even a
        // component array could have been made from that name (e.g. A/B).
        if usesAllocatedNames,
           path.contains(where: { $0.name.contains(UInt8(ascii: ".")) && Component.allocatedBase($0.label) != nil }) {
            let label = path.map(\.authoredLabel).joined(separator: "/")
            guard label.count <= Self.maximumText, part.utf8.elementsEqual(label.utf8) else { return nil }
        }
        return path
    }
}

extension MeshHandle {
    /// The same for the same shape, UVs and normals, whichever mesh of a scene it is. The usual hash also covers the mesh's own ID,
    /// and a mesh gets a new one when it joins a scene.
    var importHash: String { clone(withNewID: Self.importID).contentHashHex }
    private static let importID = MeshID(rawValue: UUID(uuid: (0x6d, 0x70, 0x69, 0x6d, 0x70, 0x6f, 0x40, 0x01, 0x80, 0, 0, 0, 0, 0, 0, 1)))
}

public extension DocumentSnapshot {
    private static func shapeNotes(_ data: MeshObjectData) -> [String: String]? {
        guard !data.shapeKeys.isEmpty, data.shapeKeys.count <= ImportSource.maximumShapes else { return nil }
        let names = data.shapeKeys.importNames
        return Dictionary(data.shapeKeys.map { (names[$0.id] ?? $0.name, $0.importHash) }) { a, _ in a }
    }

    /// The scene of a file that was just read, with every object knowing where it came from.
    func rememberingImport(of url: URL, authoredNames: [ObjectID: String]? = nil,
                           authoredParents: [ObjectID: ObjectID] = [:]) -> DocumentSnapshot {
        struct Sibling: Hashable { let parent: ObjectID?; let name: Data }
        var next = self, counts = [Sibling: Int](), components = [ObjectID: ImportSource.Component]()
        let file = url.lastPathComponent, place = ImportSource.place(of: url)
        // Children may precede their parents. Number siblings once in source order.
        for id in objectOrder {
            guard let object = objects[id] else { continue }
            let name = authoredNames?[id] ?? object.name
            let key = Sibling(parent: authoredParents[id] ?? object.parentID, name: Data(name.utf8))
            let occurrence = counts[key, default: 0] + 1
            counts[key] = occurrence
            components[id] = .init(name: key.name, occurrence: occurrence)
        }
        for id in objectOrder {
            guard let object = objects[id], let own = components[id] else { continue }
            var path = [own], parent = authoredParents[id] ?? object.parentID
            while let up = parent, let component = components[up], path.count <= 256 {
                path.append(component)
                parent = authoredParents[up] ?? objects[up]?.parentID
            }
            path.reverse()
            let part = path.map { authoredNames == nil ? $0.label : $0.authoredLabel }.joined(separator: "/")
            let data = object.kind.meshData
            var source = ImportSource(file: file, place: place, part: part, mesh: data.flatMap { meshes[$0.meshID]?.importHash },
                                      materials: data?.materialSlots.map { $0.flatMap { materials[$0]?.name } ?? "" } ?? [], transform: object.transform, shapes: data.flatMap(Self.shapeNotes))
            if parent == nil, source.matchingPath != path { source.components = path }
            next.objects[id]?.importSource = source
        }
        for (id, figure) in next.importedFigures() { next.objects[id]?.importSource?.figure = figure }
        return next
    }
}
