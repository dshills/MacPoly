import Foundation
import PolyCore

/// `volumes/<object UUID>.mpvolumes`: the baked smoke or fire of one object, exactly as `VolumeBake.encoded` holds it.
/// `Schemas/mpvolumes.layout.md` describes the bytes.
///
/// A bake can always be made again and the scene cannot, so a damaged one is left out and named instead of refusing the project.
enum VolumeMember {
    static let directory = "volumes/", suffix = ".mpvolumes"
    static var maximumBytes: UInt64 { UInt64(VolumeBake.maximumBytesPerBake) }

    enum Loaded: Sendable {
        case bake(VolumeBake)
        case damaged(String)
    }

    static func path(for id: ObjectID) -> String { directory + id.uuidString + suffix }

    static func isMember(_ path: String) -> Bool { path.hasPrefix(directory) && path.hasSuffix(suffix) }

    static func objectID(of path: String) throws -> ObjectID {
        guard isMember(path), let id = ObjectID(uuidString: String(path.dropFirst(directory.count).dropLast(suffix.count))),
              Self.path(for: id) == path else {
            throw StorageError.invalidPath(path: path, reason: "Invalid object UUID filename.")
        }
        return id
    }

    static func load(_ data: Data) -> Loaded {
        do { return .bake(try VolumeBake(validating: data)) } catch { return .damaged(error.localizedDescription) }
    }

    static func members(of snapshot: DocumentSnapshot) -> [(path: String, bake: VolumeBake)] {
        snapshot.volumeBakes.sorted { $0.key < $1.key }.map { (path(for: $0.key), $0.value) }
    }

    /// Reads a shared recovery file. Anything wrong with it only costs the bake.
    static func recover(from url: URL, bytes: UInt64, sha256: String, fileSystem: any StorageFileSystem) -> Loaded {
        guard fileSystem.itemExists(at: url), (try? fileSystem.isSymlink(at: url)) == false else { return .damaged("The file is missing.") }
        guard bytes <= maximumBytes, (try? fileSystem.attributes(at: url))?.size == bytes, let data = try? fileSystem.readData(at: url) else {
            return .damaged("The file has the wrong size or cannot be read.")
        }
        let loaded = load(data)
        if case .bake(let bake) = loaded, bake.digest != sha256 { return .damaged("Its contents differ from the saved scene.") }
        return loaded
    }
}

extension PackageCodec {
    /// Ties each member to its object and to its exact contents.
    static func encodeVolumeIndex(_ bakes: [ObjectID: VolumeBake]) -> CanonicalJSONValue {
        .array(bakes.keys.sorted().map { .object(["objectID": .string($0.uuidString), "digest": .string(bakes[$0]!.digest)]) })
    }

    static func decodeVolumeIndex(_ value: CanonicalJSONValue?, objects: [ObjectID: SceneObject], member: String) throws -> [ObjectID: String] {
        guard let value else { return [:] }
        guard let rows = value.arrayValue, !rows.isEmpty, rows.count <= objects.count else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid list of baked smoke.")
        }
        var index = [ObjectID: String]()
        for row in rows {
            guard let fields = row.objectValue, fields.count == 2,
                  let id = fields["objectID"]?.stringValue.flatMap(ObjectID.init(uuidString:)), let object = objects[id],
                  let digest = fields["digest"]?.stringValue, isValidSHA256Hex(digest) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Malformed entry in the list of baked smoke.")
            }
            guard object.volume?.holdsCells == true, index.updateValue(digest, forKey: id) == nil else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Baked smoke is listed twice or has no smoke, fire or shaped fog on \(object.name).")
            }
        }
        return index
    }
}

extension PackageCodec.DecodedScenePayload {
    /// The bakes that match scene.json, and a warning that names each one that does not.
    func bakes(from members: [ObjectID: VolumeMember.Loaded]) -> (bakes: [ObjectID: VolumeBake], problems: [DiagnosticItem]) {
        var bakes = [ObjectID: VolumeBake](), problems = [DiagnosticItem](), bytes = 0
        for id in Set(members.keys).union(volumeDigests.keys).sorted() {
            let detail: String
            switch (volumeDigests[id], members[id]) {
            case (nil, _): detail = "The scene does not list this file."
            case (_, nil): detail = "The file is missing."
            case (_, .damaged(let reason)?): detail = reason
            case (let digest?, .bake(let bake)?):
                if bake.digest != digest {
                    detail = "Its contents differ from the saved scene."
                } else if bytes + bake.byteCount > VolumeBake.maximumBytes {
                    detail = "The project holds more than 1 GB of baked smoke and fire."
                } else {
                    bakes[id] = bake
                    bytes += bake.byteCount
                    continue
                }
            }
            let name = objects[id].map { "‘\($0.name)’" } ?? "an object that is not in the scene"
            let isFog = objects[id]?.volume?.kind == .fog
            problems.append(DiagnosticItem(
                code: "STORAGE_VOLUME_DAMAGED", severity: .warning,
                message: isFog ? "The shape of the fog \(name) could not be read, so it was left out. Everything else opened." : "The baked smoke or fire of \(name) could not be read, so it was left out. Everything else opened. Saving now drops this bake for good.",
                targetEntity: id.uuidString, suggestedAction: detail + (isFog ? " Make the fog from its mesh again." : " Bake it again.")))
        }
        return (bakes, problems)
    }
}
