import Foundation
import XCTest
import os
import PolyCore
@testable import PolyStorage

final class StoragePipelineTests: XCTestCase {
    private func packageURL() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("W04.macpoly", isDirectory: true)
    }

    func testQ10WindowRejectsOverflowAndPublishesBeforeNextBatch() throws {
        let outstanding = OSAllocatedUnfairLock(initialState: UInt64.zero)
        let inputs: [UInt64] = [.max, 1, 63, 64, 1, 2, 125, 3]
        var read: [UInt64] = []
        try StoragePipeline.process(inputs, memoryBudget: 128, bytes: { $0 }, work: { value in
            try outstanding.withLock { current in
                let (next, overflow) = current.addingReportingOverflow(value)
                guard !overflow, next <= 128 || current == 0 else {
                    throw StorageError.limitExceeded(kind: "batch", measured: next, limit: 128, member: "")
                }
                current = next
            }
            return value
        }) { _, value in
            outstanding.withLock { $0 -= value }
            read.append(value)
        }
        XCTAssertEqual(read, inputs)
        XCTAssertEqual(outstanding.withLock { $0 }, 0)
    }

    func testReadAheadOnlyExtendsSmallPrechargedBatches() throws {
        let cores = ProcessInfo.processInfo.activeProcessorCount
        guard cores > 1 else { throw XCTSkip("Needs parallel workers") }
        let inputs = Array(0..<(4 * cores + 1))
        func firstBatch(parallel: Bool = true, budget: UInt64 = .max,
                        eligible: ((Int) -> Bool)? = nil) throws -> Int {
            let done = OSAllocatedUnfairLock(initialState: 0)
            var first = 0
            try StoragePipeline.process(inputs, parallel: parallel, memoryBudget: budget, bytes: { _ in 1 },
                                        canReadAhead: eligible, work: { value in
                done.withLock { $0 += 1 }
                return value
            }) { index, value in
                XCTAssertEqual(value, index)
                if index == 0 { first = done.withLock { $0 } }
            }
            return first
        }
        let window = try firstBatch()
        XCTAssertEqual(try firstBatch(eligible: { _ in true }), 2 * window)
        XCTAssertEqual(try firstBatch(eligible: { $0 != window + 1 }), window + 1)
        XCTAssertEqual(try firstBatch(budget: 8 * UInt64(window + 1), eligible: { _ in true }), window + 1)
        XCTAssertEqual(try firstBatch(parallel: false, eligible: { _ in true }), 1)

        // A large prefetched member sorts ahead of the first window. Its
        // failure must never displace a failure earlier in manifest order.
        var published: [Int] = []
        XCTAssertThrowsError(try StoragePipeline.process(inputs, bytes: { $0 == window ? 1024 : 1 },
            canReadAhead: { _ in true }, work: { i in
                if i == window || i == 1 { throw StorageError.missingRequiredMember(member: String(i)) }
                return i
            }, consume: { _, value in published.append(value) })) { error in
            XCTAssertEqual(error as? StorageError, .missingRequiredMember(member: "1"))
        }
        XCTAssertEqual(published, [0])
    }

    func testReadAheadCancellationStopsAtPublicationBoundary() async throws {
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let window = min(2 * cores, max(16, cores))
        let task = Task.detached {
            var published = 0
            do {
                try StoragePipeline.process(Array(0...window), canReadAhead: { _ in true }, work: { $0 }) { _, _ in
                    published += 1
                    if published == window { withUnsafeCurrentTask { $0?.cancel() } }
                }
            } catch is CancellationError { return published }
            return -1
        }
        let published = try await task.value
        XCTAssertEqual(published, window)
    }

    func testQ10ParallelFailuresFollowInputOrder() throws {
        var published: [Int] = []
        XCTAssertThrowsError(try StoragePipeline.process(Array(0..<20), work: { index -> Int in
            if index == 1 { Thread.sleep(forTimeInterval: 0.01) }
            if index == 1 || index == 2 { throw StorageError.missingRequiredMember(member: String(index)) }
            return index
        }, consume: { _, value in published.append(value) })) { error in
            XCTAssertEqual(error as? StorageError, .missingRequiredMember(member: "1"))
        }
        XCTAssertEqual(published, [0])
    }

    func testQ10InvalidDocumentIDStopsBeforeInventoryReads() throws {
        let url = try packageURL()
        _ = try PackageWriter().write(snapshot: .makeDefault(), to: url)
        let manifest = url.appendingPathComponent("manifest.json")
        var values = try CanonicalJSONParser.parseObject(data: Data(contentsOf: manifest))
        values["documentUUID"] = .string("invalid")
        try CanonicalJSONEncoder.encode(.object(values)).write(to: manifest)
        let fs = FaultInjectingFileSystem(faults: [.truncateRead(pathSubstring: ".mpmesh", maxBytes: 1)])
        XCTAssertThrowsError(try PackageReader(fileSystem: fs).read(at: url)) { error in
            guard case StorageError.schemaValidationFailed(member: "manifest.json", detail: _) = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
        XCTAssertTrue(fs.recordedTriggeredFaults.isEmpty)
    }

    func testQ10RejectOversizeMeshBeforeReadingItsBytes() throws {
        let url = try packageURL()
        let saved = try PackageWriter().write(snapshot: .makeDefault(), to: url)
        let mesh = try XCTUnwrap(saved.manifest.inventory.first { $0.path.hasSuffix(".mpmesh") })
        let fs = FaultInjectingFileSystem(faults: [.truncateRead(pathSubstring: ".mpmesh", maxBytes: 1)])
        let limits = StorageLimits(maxWorkingMemoryBytes: mesh.bytes * 2 - 1)
        XCTAssertThrowsError(try PackageReader(fileSystem: fs, limits: limits).read(at: url)) { error in
            XCTAssertEqual(error as? StorageError, .limitExceeded(kind: "workingMemoryBytes",
                measured: mesh.bytes * 2, limit: mesh.bytes * 2 - 1, member: mesh.path))
        }
        XCTAssertTrue(fs.recordedTriggeredFaults.isEmpty)
    }

    func testQ10FiftyReopensVerifyReplacementAndReleaseDecodedMeshes() throws {
        let url = try packageURL()
        var snapshot = DocumentSnapshot.makeDefault()
        for index in 0..<12 {
            let mesh = MeshHandle.cube(size: SIMD3(repeating: Double(index + 1)))
            snapshot.meshes[mesh.meshID] = mesh
            snapshot.meshNames[mesh.meshID] = "Part \(index)"
        }
        let initial = try PackageWriter().write(snapshot: snapshot, to: url)
        snapshot.generation = initial.generation
        snapshot.name = "Replaced"
        let options = PackageWriteOptions(expectedGeneration: initial.generation,
                                          expectedFileIdentity: initial.fileIdentity)
        let saved = try PackageWriter().write(snapshot: snapshot, to: url, options: options)
        let hash = snapshot.semanticHash()
        for _ in 0..<50 {
            weak var decoded: MeshHandle?
            try autoreleasepool {
                let result = try PackageReader().read(at: url)
                XCTAssertEqual(result.snapshot.semanticHash(), hash)
                XCTAssertEqual(result.manifest.generation, 2)
                XCTAssertEqual(result.fileIdentity, saved.fileIdentity)
                decoded = try XCTUnwrap(result.snapshot.meshes.values.first)
            }
            XCTAssertNil(decoded)
        }
    }

    func testQ10TruncatedStagedReadAndSyncFailureNeverReplaceExistingPackage() throws {
        let url = try packageURL()
        let snapshot = DocumentSnapshot.makeDefault()
        let initial = try PackageWriter().write(snapshot: snapshot, to: url)
        let faults: [StorageFault] = [
            .truncateRead(pathSubstring: "scene.json", maxBytes: 1),
            .truncateRead(pathSubstring: ".mpmesh", maxBytes: 1),
            .truncateRead(pathSubstring: "preview.png", maxBytes: 1),
            .diskFullOnSync(pathSubstring: "preview.png"),
            .diskFullOnSync(pathSubstring: "manifest.json"),
            .diskFullOnPublish
        ]
        for fault in faults {
            var edit = snapshot
            edit.generation = initial.generation
            edit.name = "Incomplete"
            let fs = FaultInjectingFileSystem(faults: [fault])
            let options = PackageWriteOptions(previewPNGData: Data([0x89, 0x50, 0x4E, 0x47]))
            XCTAssertThrowsError(try PackageWriter(fileSystem: fs).write(snapshot: edit, to: url, options: options))
            XCTAssertTrue(fs.recordedTriggeredFaults.contains(fault))
            let reopened = try PackageReader().read(at: url)
            XCTAssertEqual(reopened.fileIdentity, initial.fileIdentity)
            XCTAssertEqual(reopened.snapshot.semanticHash(), snapshot.semanticHash())
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path), ["W04.macpoly"])
        }
    }

    func testQ10CancellationDuringStagePreservesExistingGeneration() async throws {
        let url = try packageURL()
        let snapshot = DocumentSnapshot.makeDefault()
        let initial = try PackageWriter().write(snapshot: snapshot, to: url)
        let fs = FaultInjectingFileSystem(faults: [.delayWrite(milliseconds: 80)])
        let pending = Task.detached {
            var edit = snapshot
            edit.generation = initial.generation
            edit.name = "Interrupted"
            return try PackageWriter(fileSystem: fs).write(snapshot: edit, to: url)
        }
        for _ in 0..<400 where fs.recordedTriggeredFaults.isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
        pending.cancel()
        do {
            _ = try await pending.value
            XCTFail("Canceled staged write published a package")
        } catch is CancellationError {}
        XCTAssertFalse(fs.recordedTriggeredFaults.isEmpty)
        let reopened = try PackageReader().read(at: url)
        XCTAssertEqual(reopened.fileIdentity, initial.fileIdentity)
        XCTAssertEqual(reopened.snapshot.semanticHash(), snapshot.semanticHash())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path), ["W04.macpoly"])
    }
}
