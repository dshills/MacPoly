import Foundation

/// Where an imported object came from and how it looked then, so that a changed file can replace it.
public struct ImportSource: Codable, Hashable, Sendable {
    /// The name of the file, without its folder. Projects travel, and folders say more than people want to share.
    public var file: String
    /// Tells apart two files of the same name. Made from the whole path, which cannot be read back.
    public var place: String
    /// The object in that file: its name after the names of its parents.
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
        let texts = [file, place, part, mesh ?? ""] + materials
        return (credit?.utf8.count ?? 0) <= 2048 && texts.allSatisfy { $0.count <= Self.maximumText } && materials.count <= Self.maximumSlots && figure?.isInRange != false
            && (shapes ?? [:]).allSatisfy { $0.key.count <= Self.maximumText && $0.value.count <= Self.maximumText } && (shapes?.count ?? 0) <= Self.maximumShapes
            && transform.translation.isFinite && transform.rotation.isFinite && transform.scale.isFinite ? nil : "The note about the imported file is out of range."
    }

    public static func place(of url: URL) -> String {
        String(ImageResource.computeSHA256Hex(Data(url.standardizedFileURL.resolvingSymlinksInPath().path.utf8)).prefix(32))
    }

    /// The object's own name, without its parents.
    var leaf: String { part.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? part }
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
    func rememberingImport(of url: URL) -> DocumentSnapshot {
        var next = self, used = [String: Int]()
        let file = url.lastPathComponent, place = ImportSource.place(of: url)
        for id in objectOrder {
            guard let object = objects[id] else { continue }
            var names = [object.name], parent = object.parentID, steps = 0
            while let up = parent.flatMap({ objects[$0] }), steps < 256 {
                names.append(up.name)
                parent = up.parentID
                steps += 1
            }
            // A slash inside a name would look like another parent.
            var part = names.reversed().map { $0.replacingOccurrences(of: "/", with: "∕") }.joined(separator: "/")
            used[part, default: 0] += 1
            if let count = used[part], count > 1 { part += " (\(count))" }
            let data = object.kind.meshData
            next.objects[id]?.importSource = ImportSource(file: file, place: place, part: part, mesh: data.flatMap { meshes[$0.meshID]?.importHash },
                                                          materials: data?.materialSlots.map { $0.flatMap { materials[$0]?.name } ?? "" } ?? [], transform: object.transform, shapes: data.flatMap(Self.shapeNotes))
        }
        for (id, figure) in next.importedFigures() { next.objects[id]?.importSource?.figure = figure }
        return next
    }
}
