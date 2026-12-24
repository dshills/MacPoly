import XCTest
@testable import PolyCore

/// Swift gives every set an order of its own, so two equal sets can be written differently.
/// A library must never take that for an edit.
final class LibraryOrderTests: XCTestCase {
    private let guides: [CameraGuide] = [.thirds, .center, .actionSafe, .titleSafe]

    /// An equal value with sets of its own, as after opening a file again.
    private func reopened<T: Codable>(_ value: T) throws -> T { try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value)) }

    private func lens(_ guides: [CameraGuide], far: Double = 1000) -> ObjectKind {
        var camera = CameraData(farClip: far)
        camera.viewfinder = CameraViewfinder(guides: Set(guides), surround: 0.7)
        return .camera(camera)
    }

    private func apply(_ plan: LibraryPlan, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: plan.command(), to: scene, selection: .init()).get().snapshot
    }

    private struct Linked {
        var source, shot: DocumentSnapshot
        let link: LibraryLink
        let remote, local: ObjectID
    }

    private func linked() throws -> Linked {
        var source = DocumentSnapshot.makeEmpty()
        let camera = SceneObject(name: "Hero Camera", collectionID: source.rootCollectionID, kind: lens(guides))
        source = try DocumentReducer.apply(command: .addObject(object: camera), to: source, selection: .init()).get().snapshot
        let empty = DocumentSnapshot.makeEmpty()
        let shot = try apply(LibraryService.prepare(.link, source: source, path: "Library.macpoly", destination: empty), to: empty)
        let link = try XCTUnwrap(shot.libraryLinks.first)
        return Linked(source: source, shot: shot, link: link, remote: camera.id, local: link.localID(camera.id))
    }

    private func update(_ source: DocumentSnapshot, _ shot: DocumentSnapshot, _ link: LibraryLink) throws -> LibraryPlan {
        try LibraryService.prepare(.resync(link.id), source: source, path: "Library.macpoly", destination: shot)
    }

    private func orders<T>(_ items: [T]) -> [[T]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { i -> [[T]] in
            var rest = items
            let first = rest.remove(at: i)
            return orders(rest).map { [first] + $0 }
        }
    }

    /// What a version before the fixed order could have stored for this camera.
    private func earlier(_ kind: ObjectKind, _ order: [CameraGuide]) throws -> String {
        guard case .camera(var camera) = kind else { throw LibraryError("Not a camera") }
        camera.viewfinder.guides = []
        let text = String(decoding: try LibraryCoding.data(ObjectKind.camera(camera)), as: UTF8.self)
        XCTAssertTrue(text.contains(#""guides":[]"#))
        let names = order.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
        return LibraryCoding.digest(Data(text.replacingOccurrences(of: #""guides":[]"#, with: "\"guides\":[\(names)]").utf8))
    }

    private func withBaseline(_ digest: String, _ linked: Linked) throws -> DocumentSnapshot {
        var shot = linked.shot
        let index = try XCTUnwrap(shot.libraryLinks.firstIndex { $0.id == linked.link.id })
        shot.libraryLinks[index].records = shot.libraryLinks[index].records.map { record in
            guard record.remoteID == linked.remote.rawValue else { return record }
            var fields = record.fields
            fields["data"] = digest
            return LibraryRecord(remoteID: record.remoteID, kind: record.kind, localID: record.localID, fields: fields)
        }
        return shot
    }

    func testAnUnchangedCameraNeverAsks() throws {
        var made = try linked()
        // Kept alive, so that every set has an address and with it an order of its own.
        var kept = [ObjectKind]()
        var asked = 0, changed = 0
        for _ in 0..<200 {
            let there = try reopened(lens(guides)), here = try reopened(lens(guides))
            kept += [there, here]
            made.source.objects[made.remote]?.kind = there
            made.shot.objects[made.local]?.kind = here
            let plan = try update(made.source, made.shot, made.link)
            asked += plan.conflicts.count
            changed += plan.changes.updated + plan.changes.retainedOverrides
        }
        XCTAssertEqual(asked, 0, "Nothing was edited, so there is nothing to ask.")
        XCTAssertEqual(changed, 0, "Nothing was edited, so nothing changes.")
        XCTAssertEqual(kept.count, 400)
    }

    func testABaselineInAnyEarlierOrderIsUnderstood() throws {
        let made = try linked()
        for order in orders(guides) {
            let old = try withBaseline(earlier(lens(guides), order), made)
            let same = try update(made.source, old, made.link)
            XCTAssertTrue(same.conflicts.isEmpty, "\(order)")
            XCTAssertEqual(same.changes.updated + same.changes.retainedOverrides, 0)

            var here = old
            here.objects[made.local]?.kind = lens(guides, far: 250)
            let mine = try update(made.source, here, made.link)
            XCTAssertTrue(mine.conflicts.isEmpty, "Only the shot changed: \(order)")
            if mine.conflicts.isEmpty { XCTAssertEqual(try apply(mine, to: here).objects[made.local]?.kind, lens(guides, far: 250)) }

            var there = made.source
            there.objects[made.remote]?.kind = lens(guides, far: 500)
            let theirs = try update(there, old, made.link)
            XCTAssertTrue(theirs.conflicts.isEmpty, "Only the library changed: \(order)")
            if theirs.conflicts.isEmpty { XCTAssertEqual(try apply(theirs, to: old).objects[made.local]?.kind, lens(guides, far: 500)) }

            let both = try update(there, here, made.link)
            XCTAssertEqual(both.conflicts.map(\.field), ["data"], "Two different edits need an answer: \(order)")

            var gone = old
            gone.objects[made.local] = nil
            gone.objectOrder.removeAll { $0 == made.local }
            XCTAssertTrue(try update(made.source, gone, made.link).conflicts.isEmpty, "A deleted camera stays deleted: \(order)")
        }
    }

    /// Guides that were really added or removed are an edit like any other.
    func testOtherGuidesAreStillAnEdit() throws {
        let made = try linked(), old = try withBaseline(earlier(lens(guides), guides.reversed()), made)
        var here = old, there = made.source
        here.objects[made.local]?.kind = lens(guides + [.diagonals])
        there.objects[made.remote]?.kind = lens(Array(guides.dropLast()))
        XCTAssertEqual(try update(there, here, made.link).conflicts.map(\.field), ["data"])
        XCTAssertTrue(try update(made.source, here, made.link).conflicts.isEmpty)
        XCTAssertTrue(try update(there, old, made.link).conflicts.isEmpty)
    }

    /// The expected text stands in the test, not in the running process. Every run orders its sets anew, so passing
    /// here means that all processes write the same.
    func testSetsAreWrittenInTheOrderOfTheirChoices() throws {
        var kept = [Any]()
        for _ in 0..<50 {
            let view = try reopened(CameraViewfinder(guides: Set(CameraGuide.allCases), surround: 0.5))
            XCTAssertEqual(String(decoding: try LibraryCoding.data(view), as: UTF8.self),
                           #"{"backdrops":[],"guides":["thirds","center","diagonals","actionSafe","titleSafe"],"surround":0.5}"#)
            let gas = try reopened(GasSettings(openSides: Set(GasSettings.Side.allCases)))
            let sides = GasSettings.Side.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
            XCTAssertTrue(String(decoding: try LibraryCoding.data(gas), as: UTF8.self).contains("\"openSides\":[\(sides)]"))
            kept += [view, gas] as [Any]
        }
    }
}
