import Foundation
import XCTest
@testable import PolyCore

/// Fails when a document can hold an object in a new place, until someone decides what deleting that object does there.
final class ObjectReferenceCoverageTests: XCTestCase {
    /// What deleting an object does with each place that can name it. Add a new place here only together with its rule, and test that rule.
    /// Geometry nodes name objects in text. `GeometryNodeParameter.reference` describes those, and one walk follows all of them.
    private let rules: [String: [String]] = [
        "goes with the object (DocumentReducer)": [
            "SceneObject.id", "DocumentSnapshot.objects", "DocumentSnapshot.objectOrder", "DocumentSnapshot.grooms", "DocumentSnapshot.isolatedObjectIDs",
            "DocumentSnapshot.meshCaches", "DocumentSnapshot.meshMotions", "DocumentSnapshot.volumeBakes", "CollectionNode.objectIDs", "AnimatedPath.owner",
            "TrackTarget.objectTranslation", "TrackTarget.objectRotation", "TrackTarget.objectScale", "TrackTarget.lightIntensity",
            "TrackTarget.cameraFocalLength", "TrackTarget.shapeKeyWeight", "AssetTarget.id"],
        "the constraint goes too (removeLinks)": [
            "ObjectConstraintKind.trackTo", "ObjectConstraintKind.copyLocation", "ObjectConstraintKind.copyRotation", "ObjectConstraintKind.copyScale",
            "ObjectConstraintKind.orbitAround", "ObjectRule.distance", "ObjectRule.surface", "ObjectRule.match", "ObjectRule.move"],
        "this part of the mix goes, and the rule with the last one (removeLinks)": ["MixMember.objectID"],
        "the modifier goes too (removeLinks)": [
            "ModifierKind.boolean", "ShrinkwrapSettings.target", "AttributeTransferSettings.target", "CurveDeformSettings.target", "CurveArraySettings.target",
            "SpanSettings.from", "SpanSettings.to", "FollowSettings.target", "PictureProjectionSettings.source", "NearArea.object"],
        "the bone goal goes, or becomes a fixed point on a carried armature (removeLinks, releaseRigs)": ["IKConstraint.targetObjectID", "IKConstraint.poleObjectID"],
        "stays as the original goal for surviving foot keys or rebound keys (storedBlockHeels, HeelHeight)": ["BlockHeel.goal"],
        "only the link goes (removeLinks and DocumentReducer)": [
            "WaveSettings.center", "SceneObject.parentID", "CameraFocus.objectID", "RenderSettings.activeCameraID", "ActionMarker.camera",
            "CollisionGeometry.convexHull", "CollisionGeometry.mesh", "DetailLevel.Source.authored", "PhysicsFabric.pinTarget", "PhysicsJoint.first",
            "PhysicsJoint.second", "RigCarrier.objectID", "ParticleEmitter.Look.objects"],
        "the light forgets it, and an empty list stays empty (removeFromLightReach)": ["LightReach.only", "LightReach.except"],
        "the sky stays where it is, without a lamp for its sun (removeFromLightReach)": ["SunSky.sunLightID"],
        "the bond goes, and pieces without their original stay as they are (DocumentSnapshot.pruneEffects)": [
            "ShatterGroup.original", "ShatterGroup.Bond.a", "ShatterGroup.Bond.b"],
        "locked until the assembly refreshes (protectCADParts)": ["CADLink.Part.id", "CADLink.Pose.id"],
        "refuses the deletion": ["ObjectConstraintKind.childOf", "ObjectConstraintKind.followCurve", "ActionSlot.source", "ActionSlot.target",
                                 "BoneTarget.object", "BoneRelation.Kind.splineIK"],
        "stays on purpose, and the panel names what is gone": ["GasEmitter.objectID", "GasObstacle.objectID", "ShaderNodeMaps.Surface.objectID", "CompositeSource.render"],
        "stays, so that a bake knows what it was made from and says when that is gone (OldBake)": ["BakeRecord.Source.object"],
        "the rule goes too, or the object is let go first (removeLinks, BoneAttachmentMotion.releasing)": ["BoneLink.characterID"],
        "stays, so that the library link knows what it brought in": ["LibraryRecord.localID"],
        "holds something else than an object of this scene": [
            "CADLink.linkID", "CADLink.revision", "CADLink.acceptedRevision",
            "ActionSettings.tweakStripID", "AnimatedPath.element", "DrawingStroke.material", "LibraryRecord.remoteID", "ProjectPalette.activeLookID", "SequenceSource.asset",
            "SequenceSource.nested", "TrackingMask.markerIDs"]
    ]

    func testEveryPlaceThatCanHoldAnObjectHasARuleForDeleting() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let found = try ObjectReferenceScan(sources: root.appendingPathComponent("Sources/PolyCore")).references(from: "DocumentSnapshot")
        let known = Set(rules.values.joined())
        XCTAssertEqual(found.subtracting(known).sorted(), [], "These can hold an object. Decide what deleting it does, in DocumentSnapshot.removeLinks or beside it, and list them here.")
        XCTAssertEqual(known.subtracting(found).sorted(), [], "These are gone or have another name.")
    }

    func testDeletingAHeelGoalKeepsTheFootCorrectionAndUndoRestoresItsKeys() throws {
        for sameUUID in [false, true] {
            var scene = DocumentSnapshot.makeEmpty()
            let goal = SceneObject(name: "Goal", collectionID: scene.rootCollectionID, kind: .empty)
            scene.objects[goal.id] = goal
            scene.objectOrder.append(goal.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(goal.id)
            // The two kinds have separate IDs even if their UUIDs agree.
            let rig = sameUUID ? SkeletonID(rawValue: goal.id.rawValue) : SkeletonID()
            let foot = JointNode(name: "Foot")
            scene.skeletons[rig] = SkeletonResource(id: rig, name: "Rig", joints: [foot])
            let way = Keyframe(tick: 0, value: .vec3([0, 0.04, 0]))
            let turn = Keyframe(tick: 0, value: .quat(.identity))
            let lift = AnimationTrack(target: .objectTranslation(goal.id), keyframes: [way])
            let roll = AnimationTrack(target: .jointRotation(rig, foot.id), keyframes: [turn])
            let note = BlockHeel(rig: rig, foot: foot.id, goal: goal.id,
                                 ways: [.init(key: way.id, tick: 0, change: [0, 0.04, 0])],
                                 turns: [.init(key: turn.id, tick: 0, change: [0, 0, 0, 1])])
            var clip = AnimationClip(name: "Walk", tracks: [lift, roll])
            clip.setBlockHeels([note])
            scene.clips[clip.id] = clip
            try scene.validateLibraryClosure()

            let remove = DocumentCommand.deleteObjects(objectIDs: [goal.id], keepChildren: false)
            let history = TransactionHistory(initialSnapshot: scene)
            XCTAssertTrue(history.commit(command: remove).isCommitted)
            let after = history.currentSnapshot
            try after.validateLibraryClosure()
            XCTAssertNil(after.objects[goal.id])
            var walk = try XCTUnwrap(after.clips[clip.id])
            XCTAssertEqual(walk.tracks, [roll])
            XCTAssertEqual(walk.storedBlockHeels, [note])
            // Without either track only the original key can carry the lift to another goal.
            let other = ObjectID()
            walk.tracks = [AnimationTrack(target: .objectTranslation(other), keyframes: [.init(tick: 0, value: way.value)])]
            XCTAssertTrue(walk.storedBlockHeels.isEmpty)
            walk.tracks = [AnimationTrack(target: .objectTranslation(other), keyframes: [way])]
            XCTAssertEqual(walk.storedBlockHeels, [note])

            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.objects[goal.id], goal)
            XCTAssertEqual(history.currentSnapshot.clips[clip.id], clip)
            XCTAssertTrue(history.commit(command: .deleteSkeleton(skeletonID: rig)).isCommitted)
            let withoutRig = try XCTUnwrap(history.currentSnapshot.clips[clip.id])
            XCTAssertEqual(withoutRig.tracks, [lift])
            XCTAssertNil(withoutRig.blockHeels)

            scene.objects[goal.id]?.locked = true
            let locked = TransactionHistory(initialSnapshot: scene)
            guard case .failed(.invalidOperation(let message)) = locked.commit(command: remove) else {
                return XCTFail("Deleting a locked goal must fail")
            }
            XCTAssertTrue(message.contains("locked"))
            XCTAssertFalse(locked.canUndo)
            XCTAssertEqual(locked.currentSnapshot.objects[goal.id], scene.objects[goal.id])
            XCTAssertEqual(locked.currentSnapshot.clips[clip.id], clip)
        }
    }

    func testTheScanSeesNewPlaces() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try """
        public struct Root: Sendable {
            public var things: [Thing] = [] { didSet { count += 1 } }
            var count = 0
            public var first: ObjectID? { things.first?.owner }
            var selected: [ObjectID] { things.filter { $0.owner != nil }.compactMap { $0.owner } }
            var saved: ObjectID? = { nil }()
            var observed: ObjectID? { willSet { count += 1 } }
            func helper(_ id: ObjectID) { let local: ObjectID = id; print(local) }
        }
        struct Unused { var object: ObjectID }
        """.write(to: folder.appendingPathComponent("Root.swift"), atomically: true, encoding: .utf8)
        try """
        struct Thing: Identifiable {
            enum Kind { case plain, pull(strength: Double, toward: ObjectID?), other(Extra) }
            let id: UUID
            var a, b: ObjectID?, kind: Kind
        }
        extension Thing { struct Extra { var count = 0; var pairs: [ObjectID: Double] } }
        """.write(to: folder.appendingPathComponent("Thing.swift"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try ObjectReferenceScan(sources: folder).references(from: "Root"),
                       ["Root.saved", "Root.observed", "Thing.a", "Thing.b", "Thing.Kind.pull", "Thing.Extra.pairs"])
    }
}

/// Reads the declarations of the core module and lists every stored place in a document that can hold an object.
private struct ObjectReferenceScan {
    struct Member { let name: String, type: String }
    var members: [String: [Member]] = [:]
    /// Types whose `id` is their own.
    var identifiable = Set<String>()

    init(sources: URL) throws {
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        for file in files.sorted(by: { $0.path < $1.path }) { read(try String(contentsOf: file, encoding: .utf8)) }
    }

    private mutating func read(_ text: String) {
        let type = /\b(struct|enum|final class|class|actor|extension|protocol)\s+([\w.]+)[^{]*\{/
        let field = /^\s*(?:(?:public|internal|private|fileprivate|package|private\(set\)|public private\(set\)|public internal\(set\))\s+)*(?:var|let)\s+(.*)$/
        let option = /^\s*(?:indirect\s+)?case\s+(.*)$/
        var open: [(depth: Int, name: String)] = [], depth = 0
        var waiting = Array(text.split(separator: "\n", omittingEmptySubsequences: false).reversed())
        while let raw = waiting.popLast() {
            guard raw.contains("{") || raw.contains("}") || raw.contains("let ") || raw.contains("var ") || raw.contains("case ") else { continue }
            var line = String(raw).replacing(/"(?:\\.|[^"\\])*"/, with: "\"\"").replacing(/\/\/.*/, with: "")
            // Several declarations can share a line. Each gets a turn of its own.
            if let end = line.firstIndex(of: ";") {
                waiting.append(line[line.index(after: end)...])
                line = String(line[..<end])
            }
            var body = line[...]
            if let found = line.firstMatch(of: type) {
                open.append((depth, ((open.last.map { [$0.name] } ?? []) + [String(found.2)]).joined(separator: ".")))
                if members[open.last!.name] == nil { members[open.last!.name] = [] }
                if line[found.range].contains(/\b(Identifiable|EntityID)\b/) { identifiable.insert(open.last!.name) }
                waiting.append(line[found.range.upperBound...])
                line = String(line[..<found.range.upperBound])
                body = ""
            } else if let last = open.last, depth != last.depth + 1 { body = "" }
            if let owner = open.last?.name {
                if let found = body.wholeMatch(of: field) {
                    // Only an assignment before the body starts an initializer. A getter
                    // can contain comparisons or assignments of its own.
                    let declaration = found.1.prefix { $0 != "{" }
                    let isComputed = declaration.endIndex != found.1.endIndex && !declaration.contains("=")
                        && !found.1.contains(/\{\s*(didSet|willSet)/)
                    if !isComputed {
                        // “let a, b: X, c: Y” holds the names before each type.
                        var names = [String]()
                        for part in Self.split(declaration) {
                            let halves = part.split(separator: ":", maxSplits: 1)
                            names.append(String(halves[0].prefix { $0 != "=" }).trimmingCharacters(in: .whitespaces))
                            guard halves.count == 2 else { continue }
                            for name in names { members[owner]?.append(.init(name: name, type: String(halves[1].prefix { $0 != "=" }))) }
                            names = []
                        }
                    }
                } else if let found = body.wholeMatch(of: option) {
                    for part in Self.split(found.1[...]) where part.contains("(") {
                        members[owner]?.append(.init(name: String(part.prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces), type: String(part)))
                    }
                }
            }
            depth += line.count { $0 == "{" } - line.count { $0 == "}" }
            while let last = open.last, depth <= last.depth { open.removeLast() }
        }
    }

    /// Splits at commas that are not inside brackets.
    private static func split(_ text: Substring) -> [Substring] {
        var parts = [Substring](), start = text.startIndex, depth = 0
        for i in text.indices {
            switch text[i] {
            case "(", "[", "<": depth += 1
            case ")", "]", ">": depth -= 1
            case "," where depth == 0:
                parts.append(text[start..<i])
                start = text.index(after: i)
            default: break
            }
        }
        return parts + [text[start...]]
    }

    /// “Type.field” for everything that a value of this type can store with an object in it. A bare UUID counts too, unless it is the own ID of an `Identifiable` thing.
    func references(from root: String) -> Set<String> {
        var found = Set<String>(), seen: Set<String> = [root], waiting = [root]
        while let owner = waiting.popLast() {
            for member in members[owner] ?? [] {
                for match in member.type.matches(of: /[A-Z][\w.]*/) {
                    let name = String(match.output)
                    if name == "ObjectID" || name == "UUID" && member.name != "rawValue" && !(member.name == "id" && identifiable.contains(owner)) { found.insert("\(owner).\(member.name)") }
                    // The nearest declaration wins, as in Swift.
                    var scope = owner.split(separator: ".").map(String.init)
                    while true {
                        let full = (scope + [name]).joined(separator: ".")
                        if members[full] != nil {
                            if seen.insert(full).inserted { waiting.append(full) }
                            break
                        }
                        if scope.isEmpty { break }
                        scope.removeLast()
                    }
                }
            }
        }
        return found
    }
}
