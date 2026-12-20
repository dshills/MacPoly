// Q34 runs on private package replicas. Recovery never uses Application Support.
import Foundation
import PolyCore
import PolyStorage

private struct CheckFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

private func check(_ ok: Bool, _ message: String) throws {
    if !ok { throw CheckFailure(message) }
}

@main struct RecoveryProbe {
    static func main() async {
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            guard let mode = arguments.first, let path = arguments.last,
                  ["fixture", "reject", "prepare", "resume"].contains(mode), arguments.count == (mode == "fixture" ? 2 : 3)
            else { throw CheckFailure("Expected fixture <new dir> or prepare|reject|resume <package> <dir>") }
            let root = URL(fileURLWithPath: path, isDirectory: true)
            if mode != "resume" {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            }
            let report: [String: Any]
            if mode == "fixture" {
                report = try makeLinkedFixture(in: root)
            } else {
                let input = URL(fileURLWithPath: arguments[1], isDirectory: true)
                switch mode {
                case "prepare": report = try await prepare(input, in: root)
                case "resume": report = try await resume(input, in: root)
                default: report = try reject(input, in: root)
                }
            }
            let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
            FileHandle.standardOutput.write(data)
        } catch {
            FileHandle.standardError.write(Data("Recovery probe failed: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func makeLinkedFixture(in root: URL) throws -> [String: Any] {
        var library = DocumentSnapshot.makeEmpty()
        let material = MaterialResource(name: "Oxide", metallicFactor: 0.5, roughnessFactor: 0.3)
        library.materials[material.id] = material
        let writer = PackageWriter()
        _ = try writer.write(snapshot: library, to: root.appendingPathComponent("Library.macpoly"))
        let scene = DocumentSnapshot.makeEmpty()
        let link = try LibraryService.prepare(.link, source: library, path: "Library.macpoly", destination: scene)
        let result = try DocumentReducer.apply(command: link.command(), to: scene, selection: .init()).get()
        _ = try writer.write(snapshot: result.snapshot, to: root.appendingPathComponent("Linked.macpoly"))
        return ["reader": PolyStorageModule.currentReaderVersion, "links": result.snapshot.libraryLinks.count,
                "schema": [PolyStorageModule.currentSchemaMajor, PolyStorageModule.currentSchemaMinor],
                "version": PolyCoreModule.version, "build": PolyCoreModule.build]
    }

    private static func reject(_ input: URL, in root: URL) throws -> [String: Any] {
        let destination = root.appendingPathComponent("Unsafe.macpoly")
        do {
            try PackageMigration.migrateCopy(from: input, to: destination)
        } catch {
            try check(!FileManager.default.fileExists(atPath: destination.path), "Failed migration published output.")
            return ["blocked": true]
        }
        throw CheckFailure("Damaged or unsupported package was migrated.")
    }

    private static func prepare(_ input: URL, in root: URL) async throws -> [String: Any] {
        let source = try PackageReader().read(at: input)
        let original = source.snapshot
        let hash = original.semanticHash()
        let migrated = root.appendingPathComponent("Migrated.macpoly")
        try PackageMigration.migrateCopy(from: input, to: migrated)
        let copy = try PackageReader().read(at: migrated)
        try check(!copy.requiresRepair && copy.snapshot.documentID != original.documentID
                  && copy.snapshot.semanticHash() == hash, "Migration changed content or reused original identity.")
        let manager = RecoveryManager(baseDirectory: root.appendingPathComponent("Checkpoints"))
        var staged = copy.snapshot
        staged.revision = 1
        _ = try await manager.writeCheckpoint(for: staged)
        staged.revision = 2
        staged.name = "Saved draft"
        _ = try await manager.writeCheckpoint(for: staged)
        staged.revision = 3
        staged.name = "Interrupted draft"
        let newest = try await manager.writeCheckpoint(for: staged)
        let healthy = try await manager.discoverRecoverableDocuments()
        try check(healthy.count == 1 && healthy.first?.revision == 3, "Latest checkpoint missing.")
        let intact = try await manager.openRecoveredCopy(from: healthy[0])
        try check(intact.snapshot.semanticHash() == staged.semanticHash(), "Latest checkpoint changed content.")

        // Damage only a disposable checkpoint. The caller starts a new process for discovery.
        try Data("{".utf8).write(to: newest.checkpointURL.appendingPathComponent("scene.json"), options: .atomic)
        return ["latestRevision": intact.snapshot.revision, "sourceHash": hash]
    }

    private static func resume(_ input: URL, in root: URL) async throws -> [String: Any] {
        let source = try PackageReader().read(at: input)
        let original = source.snapshot
        let hash = original.semanticHash()
        var staged = try PackageReader().read(at: root.appendingPathComponent("Migrated.macpoly")).snapshot
        try check(staged.semanticHash() == hash, "Copy changed since checkpoint.")
        staged.name = "Saved draft"
        staged.revision = 2
        let expected = staged.semanticHash()
        let restart = RecoveryManager(baseDirectory: root.appendingPathComponent("Checkpoints"))
        let entries = try await restart.discoverRecoverableDocuments()
        guard entries.count == 1, let entry = entries.first, entry.fellBackFromCorruptCheckpoint,
              entry.revision == 2, entry.documentID == staged.documentID else {
            throw CheckFailure("Did not fall back to the last good draft.")
        }
        let recovered = try await restart.openRecoveredCopy(from: entry)
        let draft = recovered.snapshot
        try check(!recovered.requiresRepair && draft.revision == 2 && draft.generation == 0
                  && draft.name == "Saved draft" && draft.documentID != staged.documentID
                  && draft.documentID != original.documentID && draft.semanticHash() == expected,
                  "Recovery did not restore a fresh, unsaved copy of revision 2.")
        let target = root.appendingPathComponent("Recovered.macpoly")
        try check(!FileManager.default.fileExists(atPath: target.path), "Choose a new recovery destination.")
        _ = try PackageWriter().write(snapshot: draft, to: target)
        let saved = try PackageReader().read(at: target)
        try check(!saved.requiresRepair && saved.snapshot.semanticHash() == expected, "Recovery save changed content.")
        return ["sourceHash": hash, "recoveredHash": expected, "recoveredRevision": draft.revision,
                "fallback": entry.fellBackFromCorruptCheckpoint, "migration": source.migratedFromVersion ?? "none"]
    }
}
