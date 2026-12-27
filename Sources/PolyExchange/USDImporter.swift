import Foundation
import PolyCore

// MARK: - V2.0 Native Pure-Swift USD (.usda) & Apple Quick Look (.usdz) Importer

public struct USDImportResult: Sendable {
    public let snapshot: DocumentSnapshot
    public let importedObjectCount: Int
    public let importedMeshCount: Int
    public let importedMaterialCount: Int
    public let importedImageCount: Int
    public let warnings: [String]
    /// Local prim identifiers used for replacement, independent of displayName.
    var authoredNames: [ObjectID: String] = [:]
    /// A moving parent can place the mesh through its skeleton alone.
    var authoredParents: [ObjectID: ObjectID] = [:]
    /// Parts of the file that come in several versions.
    public var variants: [SceneVariant] = []
}

public enum USDImporter {

    /// Reads a `.usdz` archive, a binary layer or a text layer that needs no other files.
    public static func importUSD(data: Data, name: String = "Imported USD", variants: [String: String] = [:]) throws -> USDImportResult {
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return try importUSDZ(data: data, name: name, variants: variants) }
        guard data.starts(with: "PXR-USDC".utf8) || data.starts(with: "#usda".utf8) else {
            throw ExchangeError.invalidInput("This is not a USD file.")
        }
        return try USDLayerExchange.compose(data, at: URL(fileURLWithPath: "/Stage.usd"), files: nil, name: name, variants: variants)
    }

    /// The first layer in the archive is the scene. It may use other files inside the archive and none outside.
    public static func importUSDZ(data: Data, name: String = "Imported USDZ", variants: [String: String] = [:]) throws -> USDImportResult {
        let (files, order) = try extractUncompressedZIP(data: data)
        guard let main = order.first(where: { ["usd", "usda", "usdc"].contains(($0 as NSString).pathExtension.lowercased()) }), let layer = files[main] else {
            throw ExchangeError.invalidInput("The USDZ archive has no USD scene in it.")
        }
        return try USDLayerExchange.compose(layer, at: URL(fileURLWithPath: "/" + main), files: .archive(files), name: name, variants: variants)
    }

    /// One USD path can arrive as a group and a mesh or as one object.
    /// Replacement preserves scene parenting, so present the incoming pose
    /// in the saved layout. Never change the source notes of held copies.
    static func replacementFile(_ input: ExchangeImportResult, from origin: ImportSource, in scene: DocumentSnapshot) throws -> DocumentSnapshot? {
        let file = input.snapshot
        let named = scene.objectOrder.filter {
            scene.objects[$0]?.importSource?.file.caseInsensitiveCompare(origin.file) == .orderedSame
        }
        // No source notes means the only available match is a display name
        // and materials. Neither identifies a USD prim.
        guard !named.isEmpty else { return nil }
        let same = named.filter { scene.objects[$0]?.importSource?.place == origin.place }
        let previous = same.isEmpty ? named : same
        let place = previous.first.flatMap { scene.objects[$0]?.importSource?.place }

        // A dot between two quoted names is the boundary folded by the
        // builder. Use exact UTF-8, including for names Swift considers equal.
        func key(_ part: String) -> Data {
            Data(part.replacingOccurrences(of: "\".\"", with: "\"/\"", options: .literal).utf8)
        }
        // The shared matcher can follow an otherwise unique leaf after a
        // move. A different USD ancestor instead means a different prim.
        func leaf(_ part: String) -> Data {
            let start = part.lastIndex(of: "/").map { part.index(after: $0) } ?? part.startIndex
            return Data(part[start...].utf8)
        }
        let incoming = Set(file.objects.values.compactMap { $0.importSource.map { key($0.part) } })
        var saved = [Data: [ObjectID]](), missing = Set<Data>()
        for id in previous {
            guard let part = scene.objects[id]?.importSource?.part else { continue }
            let path = key(part)
            saved[path, default: []].append(id)
            if !incoming.contains(path) { missing.insert(leaf(part)) }
        }
        let parents = Set(file.objects.values.compactMap(\.parentID))
        let animated = Set(file.clips.values.flatMap { $0.tracks.map(\.target.objectID) })
        let savedMotion = Set(scene.clips.values.flatMap { $0.tracks.map(\.target.objectID) })
        func unsafe(_ object: SceneObject) -> PolyCoreError {
            .invalidOperation("Cannot replace “\(object.name)” from “\(origin.file)” safely because the USD group and mesh have different placements. Import the file as a new copy instead.")
        }
        func plain(_ object: SceneObject) -> Bool {
            object.physics == nil && object.constraints.isEmpty && object.kind.meshData?.skinBinding == nil
        }
        func sameParent(_ a: ObjectID?, _ b: ObjectID?) -> Bool {
            if a == nil && b == nil { return true }
            guard let a, let b, let old = scene.objects[a]?.importSource, let new = file.objects[b]?.importSource else { return false }
            return old.file.caseInsensitiveCompare(origin.file) == .orderedSame && old.place == place
                && new.file == origin.file && new.place == origin.place && old.part.utf8.elementsEqual(new.part.utf8)
        }

        enum Change {
            case expand(ObjectID, group: String, mesh: String)
            case fold(ObjectID, under: ObjectID, mesh: String)
        }
        var changes = [Change]()
        for id in file.objectOrder {
            guard let mesh = file.objects[id], let source = mesh.importSource else { continue }
            guard let ids = saved[key(source.part)], let first = ids.first, let old = scene.objects[first]?.importSource else {
                if missing.contains(leaf(source.part)) {
                    throw PolyCoreError.invalidOperation("“\(mesh.name)” in “\(origin.file)” has a different USD parent. Import the file as a new copy instead.")
                }
                continue
            }
            guard mesh.kind.meshData != nil else { continue }
            guard ids.allSatisfy({ scene.objects[$0]?.importSource?.part.utf8.elementsEqual(old.part.utf8) == true }) else { throw unsafe(mesh) }
            if source.part.utf8.elementsEqual(old.part.utf8) { continue }
            let copies = ids.compactMap { scene.objects[$0] }

            // Only an unambiguous, untruncated final group/mesh pair can
            // change representation. Leave animated and detached spaces alone.
            guard source.part.count < ImportSource.maximumText, old.part.count < ImportSource.maximumText,
                  !source.part.contains("\\"), !source.part.unicodeScalars.contains("∕"), plain(mesh),
                  mesh.transform == source.transform,
                  source.file == origin.file, source.place == origin.place,
                  !parents.contains(id), !animated.contains(id), input.authoredParents[id] == nil,
                  file.meshCaches[id] == nil, file.meshMotions[id] == nil,
                  copies.allSatisfy({ $0.kind.meshData != nil && plain($0) && !savedMotion.contains($0.id)
                      && scene.meshCaches[$0.id] == nil && scene.meshMotions[$0.id] == nil }) else {
                throw unsafe(mesh)
            }
            if let split = old.part.lastIndex(of: "/"),
               (old.part[..<split] + "." + old.part[old.part.index(after: split)...]).utf8.elementsEqual(source.part.utf8) {
                let group = String(old.part[..<split])
                for copy in copies {
                    guard let parent = copy.parentID.flatMap({ scene.objects[$0] }), case .empty = parent.kind,
                          !savedMotion.contains(parent.id), parent.importSource?.file == copy.importSource?.file,
                          parent.importSource?.place == copy.importSource?.place,
                          parent.importSource?.part.utf8.elementsEqual(group.utf8) == true,
                          sameParent(parent.parentID, mesh.parentID), plain(parent) else { throw unsafe(mesh) }
                }
                changes.append(.expand(id, group: group, mesh: old.part))
            } else {
                guard let parent = mesh.parentID.flatMap({ file.objects[$0] }), case .empty = parent.kind,
                      parent.importSource?.file == origin.file, parent.importSource?.place == origin.place,
                      let group = parent.importSource?.part, let leaf = input.authoredNames?[id],
                      (group + "." + leaf).utf8.elementsEqual(old.part.utf8),
                      (group + "/" + leaf).utf8.elementsEqual(source.part.utf8),
                      parent.transform == parent.importSource?.transform, mesh.transform == .identity,
                      plain(parent), !animated.contains(parent.id),
                      copies.allSatisfy({ sameParent($0.parentID, parent.parentID) }) else { throw unsafe(mesh) }
                changes.append(.fold(id, under: parent.id, mesh: old.part))
            }
        }

        // Validate the whole batch before constructing a private projection.
        var result = file
        for change in changes {
            switch change {
            case let .expand(id, group, path):
                let mesh = file.objects[id]!
                let parent = SceneObject(name: mesh.name, collectionID: mesh.collectionID, parentID: mesh.parentID,
                                         childOrder: mesh.childOrder, transform: mesh.transform, kind: .empty,
                                         importSource: ImportSource(file: origin.file, place: origin.place, part: group, transform: mesh.transform))
                result.objects[parent.id] = parent
                result.objectOrder.append(parent.id)
                result.collections[parent.collectionID]?.objectIDs.append(parent.id)
                result.objects[id]?.parentID = parent.id
                result.objects[id]?.transform = .identity
                result.objects[id]?.importSource?.part = path
                result.objects[id]?.importSource?.transform = .identity
            case let .fold(id, parent, path):
                let group = file.objects[parent]!
                result.objects[id]?.parentID = group.parentID
                result.objects[id]?.transform = group.transform
                result.objects[id]?.importSource?.part = path
                result.objects[id]?.importSource?.transform = group.transform
            }
        }
        return result
    }

    // MARK: - Uncompressed ZIP Reader (USDZ Spec)

    private static func extractUncompressedZIP(data source: Data) throws -> (files: [String: Data], order: [String]) {
        let data = source.startIndex == 0 ? source : Data(source)
        var order: [String] = []
        var result: [String: Data] = [:]
        var offset = 0
        let total = data.count

        func readU16(_ pos: Int) -> UInt16 {
            UInt16(data[pos]) | (UInt16(data[pos + 1]) << 8)
        }
        func readU32(_ pos: Int) -> UInt32 {
            UInt32(data[pos])
                | (UInt32(data[pos + 1]) << 8)
                | (UInt32(data[pos + 2]) << 16)
                | (UInt32(data[pos + 3]) << 24)
        }

        while offset + 30 <= total {
            let sig = readU32(offset)
            if sig == 0x0201_4B50 || sig == 0x0605_4B50 {
                break // Reached Central Directory or EOCD
            }
            guard sig == 0x0403_4B50 else {
                throw ExchangeError.invalidInput("Invalid ZIP local header signature at offset \(offset).")
            }
            let compMethod = readU16(offset + 8)
            let compSize = Int(readU32(offset + 18))
            let nameLen = Int(readU16(offset + 26))
            let extraLen = Int(readU16(offset + 28))
            let nameStart = offset + 30
            let dataStart = nameStart + nameLen + extraLen
            let dataEnd = dataStart + compSize
            guard dataEnd <= total else {
                throw ExchangeError.invalidInput("Truncated ZIP entry at offset \(offset).")
            }
            let nameData = data.subdata(in: nameStart..<(nameStart + nameLen))
            let payload = data.subdata(in: dataStart..<dataEnd)
            guard let fileName = String(data: nameData, encoding: .utf8), !fileName.contains("\\"),
                  fileName.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }),
                  result[fileName] == nil, result.count < 4096, compMethod == 0,
                  readU16(offset + 6) & 9 == 0, Int(readU32(offset + 22)) == compSize,
                  USDZArchiveWriter.computeCRC32(payload) == readU32(offset + 14) else {
                throw ExchangeError.invalidInput("Invalid, compressed or damaged USDZ entry.")
            }
            result[fileName] = payload
            order.append(fileName)
            offset = dataEnd
        }
        return (result, order)
    }
}
