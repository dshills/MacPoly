import Darwin
import Foundation
import os
import PolyCore

/// A portable recipe deliberately has no destination or permission to accept loss.
/// A name must match exactly once. The editor saves stable collection UUIDs.
public struct CollectionExportRecipe: Codable, Sendable, Equatable {
    public static let formats: [ExchangeFormat] = [.glb, .gltf, .fbx, .obj, .usda, .usdz]
    public static let maxBytes = 1 << 20
    public static let limit = 128

    public struct Job: Codable, Sendable, Equatable {
        public var collection: String
        public var stem: String
        public var format: ExchangeFormat
        public var descendants: Bool
        public var only: [ObjectID]?
        public var frame: Int?
        public var sidecars: Bool?

        public init(collection: String, stem: String, format: ExchangeFormat, descendants: Bool = true,
                    only: [ObjectID]? = nil, frame: Int? = nil, sidecars: Bool? = nil) {
            self.collection = collection
            self.stem = stem
            self.format = format
            self.descendants = descendants
            self.only = only
            self.frame = frame
            self.sidecars = sidecars
        }

        public var filename: String { stem + "." + format.rawValue }

        public func resolve(in snapshot: DocumentSnapshot) throws -> CollectionID {
            if let id = CollectionID(uuidString: collection) {
                guard snapshot.collections[id] != nil else {
                    throw ExchangeError.invalidInput("Missing collection \(collection) for \(filename).")
                }
                return id
            }
            let matches = snapshot.collections.values.filter { $0.name == collection }
            guard matches.count == 1, let id = matches.first?.id else {
                throw ExchangeError.invalidInput("Choose a unique collection or UUID. ‘\(collection)’ has \(matches.count) matches.")
            }
            return id
        }
    }

    public let version: Int
    public var jobs: [Job]
    public init(jobs: [Job]) { version = 1; self.jobs = jobs }

    public static func read(_ url: URL) throws -> Self {
        try decode(ExchangeFiles.read(url, limit: maxBytes))
    }

    public static func decode(_ data: Data) throws -> Self {
        let fields: Set<String> = ["collection", "format", "stem", "descendants", "only", "frame", "sidecars"]
        guard data.count <= maxBytes, let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(root.keys) == ["version", "jobs"], let rows = root["jobs"] as? [[String: Any]],
              rows.allSatisfy({ fields.isSuperset(of: $0.keys) && !$0.values.contains { $0 is NSNull } }) else {
            throw ExchangeError.invalidInput("Use a collection recipe up to 1 MiB with only supported job fields.")
        }
        let recipe = try JSONDecoder().decode(Self.self, from: data)
        try recipe.validate()
        return recipe
    }

    public func encoded() throws -> Data {
        try validate()
        let data = try encoder.encode(self)
        guard data.count <= Self.maxBytes else { throw ExchangeError.invalidInput("Recipe exceeds 1 MiB.") }
        return data
    }

    fileprivate var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    private func validate() throws {
        guard version == 1, (1...Self.limit).contains(jobs.count) else {
            throw ExchangeError.invalidInput("Use version 1 with 1 to \(Self.limit) collection exports.")
        }
        var files = Set<String>()
        for job in jobs {
            guard Self.formats.contains(job.format), job.format == .obj || job.sidecars == nil,
                  !job.collection.isEmpty, job.collection.utf8.count <= 1024,
                  job.frame.map({ (-10_000_000...10_000_000).contains($0) }) ?? true else {
                throw ExchangeError.invalidInput("Choose a collection and supported format and frame. Sidecars apply only to OBJ.")
            }
            guard (1...96).contains(job.stem.utf8.count),
                  job.stem.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                      (97...122).contains($0) || $0 == 45 || $0 == 95 }),
                  files.insert(job.filename.lowercased()).inserted else {
                throw ExchangeError.invalidInput("Use unique filenames with 1–96 letters A–Z, digits, hyphens or underscores.")
            }
            if let only = job.only, only.isEmpty || Set(only).count != only.count {
                throw ExchangeError.invalidInput("‘\(job.filename)’ needs a nonempty selection with unique object IDs.")
            }
        }
    }
}

public struct CollectionExportReport: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let filename: String
        public let collectionID: CollectionID
        public let collectionName: String
        public let members: [ObjectID]
        public let externalDependencies: [ObjectID]
        public let skippedHidden: Int
        public let conversion: ExchangeConversionReport
    }
    public let documentHash: String
    public let recipe: CollectionExportRecipe
    public let entries: [Entry]

    public var combined: ExchangeConversionReport {
        var losses = [ExchangeLossItem](), warnings = [DiagnosticItem](), errors = [DiagnosticItem]()
        var required = Set<ExchangeLossCode>()
        for entry in entries {
            required.formUnion(entry.conversion.requiredLossCodes)
            losses += entry.conversion.losses.map {
                .init(code: $0.code, message: entry.filename + " · " + $0.message, affectedEntities: $0.affectedEntities)
            }
            warnings += entry.conversion.warnings
            errors += entry.conversion.errors
        }
        var result = ExchangeConversionReport(losses: losses, warnings: warnings, errors: errors, requiredLossCodes: required,
                                              isBlocked: entries.contains { $0.conversion.isBlocked })
        // The longest one also covers files with a picture more.
        result.engineStep = entries.compactMap(\.conversion.engineStep).max { $0.count < $1.count }
        return result
    }
}

/// Freeze the evaluated input at review time. Mesh dependencies, parent transforms,
/// constraint targets and rigs remain available through the full snapshot. Only
/// collection members may contribute payloads, even across parent boundaries.
public struct CollectionExportPlan: Sendable {
    private let snapshot: DocumentSnapshot
    public let report: CollectionExportReport

    public init(snapshot: DocumentSnapshot, recipe: CollectionExportRecipe) throws {
        _ = try recipe.encoded()
        self.snapshot = snapshot
        var entries = [CollectionExportReport.Entry]()
        for job in recipe.jobs {
            try Task.checkCancellation()
            let id = try job.resolve(in: snapshot)
            let filter = job.only.map(Set.init)
            var members = [ObjectID](), hidden = 0
            for oid in snapshot.objectOrder {
                guard let object = snapshot.objects[oid], filter?.contains(oid) != false,
                      object.collectionID == id || (job.descendants && snapshot.isCollection(object.collectionID, inside: id)),
                      snapshot.belongsToSelectedScene(oid) else { continue }
                if snapshot.effectiveRenderVisible(objectID: oid) { members.append(oid) }
                else { hidden += 1 }
            }
            if let filter, Set(members) != filter {
                throw ExchangeError.invalidInput("Check the selection for \(job.filename). An object is missing, hidden or outside the collection.")
            }
            guard !members.isEmpty else {
                throw ExchangeError.invalidInput("No render-enabled members for \(job.filename) in the active scene.")
            }
            guard members.contains(where: { oid in
                guard let object = snapshot.objects[oid] else { return false }
                switch (job.format, object.kind) {
                case (.obj, .mesh), (.fbx, .mesh): return true
                case (.obj, _), (.fbx, _): return false
                case (.glb, .light(let light)), (.gltf, .light(let light)):
                    if case .area = light.kind { return false }
                    return true
                default: return true
                }
            }) else {
                throw ExchangeError.invalidInput("No member can be represented by \(job.filename). Choose another format.")
            }
            let dependencies = try Self.dependencies(snapshot, members: members)
            let conversion = ExchangeRegistry.preflight(job.format, snapshot: snapshot,
                selection: .init(selectedObjectIDs: members), frame: job.frame,
                sidecars: job.sidecars ?? false, expandObjectSelection: false)
            entries.append(.init(filename: job.filename, collectionID: id,
                collectionName: snapshot.collections[id]?.name ?? id.uuidString,
                members: members, externalDependencies: dependencies, skippedHidden: hidden, conversion: conversion))
        }
        try Task.checkCancellation()
        report = .init(documentHash: snapshot.semanticHash(), recipe: recipe, entries: entries)
    }

    private static func dependencies(_ snapshot: DocumentSnapshot, members: [ObjectID]) throws -> [ObjectID] {
        var stack = members, seen = Set<ObjectID>()
        let payload = Set(members)
        while let id = stack.popLast() {
            guard seen.insert(id).inserted else { continue }
            guard let object = snapshot.objects[id] else {
                throw ExchangeError.invalidInput("Missing object dependency \(id).")
            }
            if let parent = object.parentID { stack.append(parent) }
            for c in object.constraints where c.enabled {
                if let target = c.dependency { stack.append(target) }
            }
            guard let mesh = object.kind.meshData, payload.contains(id) else { continue }
            stack += object.gameAsset?.sourceObjectIDs ?? []
            for modifier in mesh.modifiers where modifier.enabled {
                stack += modifier.targetObjectIDs
            }
            if let graph = mesh.geometryGraph { stack += snapshot.geometryDependencies(of: graph).sorted() }
            if let binding = mesh.skinBinding {
                guard let rig = snapshot.skeletons[binding.skeletonID] else {
                    throw ExchangeError.invalidInput("Repair the missing skeleton on ‘\(object.name)’.")
                }
                stack += [rig.carrier?.objectID].compactMap { $0.flatMap { snapshot.objects[$0] == nil ? nil : $0 } } + rig.ikConstraints.flatMap(\.objectIDs) + rig.relations.compactMap(\.kind.objectID)
            }
            for mid in mesh.materialSlots.compactMap({ $0 }) {
                guard let mat = snapshot.materials[mid],
                      mat.withoutVisualNodes.referencedImageIDs.allSatisfy({ snapshot.images[$0]?.isMissingOrCorrupt == false }) else {
                    throw ExchangeError.invalidInput("Repair the material or texture on ‘\(object.name)’.")
                }
            }
        }
        return seen.subtracting(payload).sorted()
    }

    /// The only public commit point is an exclusive rename of a complete, fresh
    /// sibling directory. Writers may create sidecars but never see prior output.
    public func publish(to destination: URL, approved: Set<ExchangeLossCode> = [],
                        progress: (Int) throws -> Void = { _ in }) throws {
        try stage(for: destination, approved: approved, progress: progress).publish()
    }

    /// Write every file to a hidden sibling of the destination. Nothing appears
    /// there until the stage is published. An unpublished stage removes itself.
    public func stage(for destination: URL, approved: Set<ExchangeLossCode> = [],
                      progress: (Int) throws -> Void = { _ in }) throws -> CollectionExportStage {
        try Task.checkCancellation()
        let combined = report.combined
        guard !combined.isBlocked else { throw ExchangeError.blocked(combined) }
        let missing = combined.requiredLossCodes.subtracting(approved)
        guard missing.isEmpty else { throw ExchangeError.unapprovedLosses(missing, combined) }
        let manager = FileManager.default
        let parent = destination.deletingLastPathComponent().resolvingSymlinksInPath()
        let name = destination.lastPathComponent
        guard destination.isFileURL, !["", "/", ".", ".."].contains(name),
              !destination.path.utf8.contains(0), !name.lowercased().hasSuffix(".macpoly"),
              !parent.pathComponents.contains(where: { $0.lowercased().hasSuffix(".macpoly") }) else {
            throw ExchangeError.invalidInput("Choose a new local directory outside the native package.")
        }
        let target = parent.appendingPathComponent(name, isDirectory: true)
        guard !manager.fileExists(atPath: target.path) else {
            throw ExchangeError.ioFailure("‘\(name)’ already exists. Choose a new directory.")
        }
        let stage = parent.appendingPathComponent(".macpoly-batch-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let staged = CollectionExportStage(directory: stage, target: target)
        for (index, job) in report.recipe.jobs.enumerated() {
            try Task.checkCancellation()
            let entry = report.entries[index]
            let allowed = entry.conversion.requiredLossCodes.intersection(approved)
            try ExchangeRegistry.write(job.format, snapshot: snapshot, to: stage.appendingPathComponent(entry.filename),
                selection: .init(selectedObjectIDs: entry.members), frame: job.frame,
                approved: allowed, sidecars: job.sidecars ?? false, expandObjectSelection: false)
            try progress(index + 1)
        }
        try report.recipe.encoder.encode(report).write(to: stage.appendingPathComponent("manifest.json"), options: .withoutOverwriting)
        try Task.checkCancellation()
        return staged
    }
}

/// A complete export that is not visible yet. Publishing is one exclusive
/// rename, so it never replaces an existing item.
public final class CollectionExportStage: ExtensionPublication {
    private let directory: URL
    public let target: URL
    private let published = OSAllocatedUnfairLock(initialState: false)
    private let identity: Identity?

    private struct Identity: Equatable {
        let device: dev_t, inode: ino_t
        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            (device, inode) = (info.st_dev, info.st_ino)
        }
    }

    fileprivate init(directory: URL, target: URL) {
        self.directory = directory
        self.target = target
        identity = Identity(directory)
    }

    deinit {
        if !published.withLock({ $0 }) { try? FileManager.default.removeItem(at: directory) }
    }

    public func publish() throws {
        try published.withLock { published in
            guard !published, renamex_np(directory.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
                throw ExchangeError.ioFailure("Could not publish \(target.lastPathComponent). \(String(cString: strerror(errno)))")
            }
            published = true
        }
    }

    /// Takes back a published export and deletes it. Anything else that has
    /// since taken its place is left alone.
    public func withdraw() {
        published.withLock { published in
            guard published, let identity, Identity(target) == identity,
                  renamex_np(target.path, directory.path, UInt32(RENAME_EXCL)) == 0 else { return }
            // The target may have been swapped between the check and the rename.
            guard Identity(directory) == identity else {
                _ = renamex_np(directory.path, target.path, UInt32(RENAME_EXCL))
                return
            }
            published = false
            try? FileManager.default.removeItem(at: directory)
        }
    }
}

public extension CollectionExportRecipe {
    /// An extension's exports as a batch over the whole scene collection. The
    /// caller supplies the destination and the approved losses, as for any batch.
    init(_ exports: [ExtensionExport], in snapshot: DocumentSnapshot) throws {
        self.init(jobs: try exports.map { item in
            guard let format = ExchangeFormat(rawValue: item.format) else {
                throw ExchangeError.invalidInput("Unsupported export format.")
            }
            return Job(collection: snapshot.rootCollectionID.uuidString, stem: item.stem, format: format,
                       only: item.objects, frame: item.frame, sidecars: format == .obj ? item.sidecars : nil)
        })
    }
}
