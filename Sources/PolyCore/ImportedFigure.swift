import Foundation
import simd

public extension ImportSource {
    /// How a figure came in: its skin weights, its bones and its moves, each as a short digest.
    struct Figure: Codable, Hashable, Sendable {
        /// Which bones pull on which points.
        public var skin: String
        /// The rest of every bone, by its name.
        public var bones: [String: String]
        public var moves: [String: String]

        public static let maximumBones = 4096, maximumMoves = 4096

        public init(skin: String, bones: [String: String], moves: [String: String]) {
            self.skin = skin
            self.bones = bones
            self.moves = moves
        }

        var isInRange: Bool {
            bones.count <= Self.maximumBones && moves.count <= Self.maximumMoves && skin.count <= ImportSource.maximumText
                && (Array(bones) + Array(moves)).allSatisfy { $0.key.count <= ImportSource.maximumText && $0.value.count <= ImportSource.maximumText }
        }
    }
}

/// Collects values for a digest. Minus zero counts as zero, because files do not always keep the sign.
private struct Digest {
    private var data = Data()
    mutating func add(_ text: String) { data.append(contentsOf: text.utf8); data.append(0) }
    mutating func add(_ value: Int64) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    mutating func add(_ value: Double) { withUnsafeBytes(of: (value + 0).bitPattern.littleEndian) { data.append(contentsOf: $0) } }
    mutating func add(_ value: SIMD3<Double>) { add(value.x); add(value.y); add(value.z) }
    mutating func add(_ value: Quatd) { add(value.x); add(value.y); add(value.z); add(value.w) }
    var text: String { String(ImageResource.computeSHA256Hex(data).prefix(20)) }
}

/// Gives names that occur more than once a number.
private func numbered<Value>(_ list: [(String, Value)]) -> [(String, Value)] {
    var used = [String: Int]()
    return list.map { name, value in
        let name = String(name.suffix(ImportSource.maximumText - 12))
        used[name, default: 0] += 1
        let count = used[name] ?? 1
        return (count > 1 ? "\(name) (\(count))" : name, value)
    }
}

extension SkeletonResource {
    /// One name for each bone. Where a name occurs twice, the name of the parent comes first.
    var importNames: [JointID: String] {
        let count = Dictionary(joints.map { ($0.name, 1) }, uniquingKeysWith: +), own = Dictionary(joints.map { ($0.id, $0.name) }) { a, _ in a }
        return Dictionary(numbered(joints.map { joint in
            let isShared = (count[joint.name] ?? 0) > 1
            return (isShared ? (joint.parentJointID.flatMap { own[$0] } ?? "") + "/" + joint.name : joint.name, joint.id)
        }).map { ($0.1, $0.0) }) { a, _ in a }
    }
}

extension JointNode {
    var importHash: String {
        var digest = Digest()
        digest.add(restLocalTransform.translation)
        digest.add(restLocalTransform.rotation)
        digest.add(restLocalTransform.scale)
        digest.add(boneLength)
        return digest.text
    }
}

extension MeshSkinBinding {
    func importHash(_ rig: SkeletonResource, names: [JointID: String]) -> String {
        let bones = rig.joints.map { names[$0.id] ?? $0.name }
        var digest = Digest()
        for (vertex, skin) in vertexWeights.sorted(by: { $0.key < $1.key }) {
            digest.add(Int64(bitPattern: vertex))
            let pulls = skin.shares.map { (bones.indices.contains(Int($0.bone)) ? bones[Int($0.bone)] : "", $0.share) }
            for (bone, weight) in pulls.sorted(by: { $0 < $1 }) {
                digest.add(bone)
                digest.add(Double(weight))
            }
        }
        return digest.text
    }
}

extension TrackTarget {
    var joint: (rig: SkeletonID, bone: JointID, channel: String)? {
        switch self {
        case .jointTranslation(let rig, let bone): (rig, bone, "t")
        case .jointRotation(let rig, let bone): (rig, bone, "r")
        case .jointScale(let rig, let bone): (rig, bone, "s")
        default: nil
        }
    }

    func onBone(_ rig: SkeletonID, _ bone: JointID) -> TrackTarget {
        switch self {
        case .jointTranslation: .jointTranslation(rig, bone)
        case .jointRotation: .jointRotation(rig, bone)
        case .jointScale: .jointScale(rig, bone)
        default: self
        }
    }
}

/// What belongs to a figure when it moves: its bones, and the shape keys of its skins.
struct FigureScope {
    var rig: SkeletonID
    var bones: [JointID: String]
    /// The name of a skin in its file, and the names of its shape keys.
    var shapes: [ObjectID: (part: String, keys: [ShapeKeyID: String])]

    /// The same for the same bone or shape, whichever IDs it has. Nil for everything else.
    func label(_ target: TrackTarget) -> String? {
        if let part = target.joint { return part.rig == rig ? "b\u{1}" + (bones[part.bone] ?? "") + "\u{1}" + part.channel : nil }
        if case .shapeKeyWeight(let id, let key) = target, let skin = shapes[id] { return "k\u{1}" + skin.part + "\u{1}" + (skin.keys[key] ?? "") }
        return nil
    }

    func moves(_ clip: AnimationClip) -> Bool { clip.tracks.contains { label($0.target) != nil } }
}

extension [ShapeKey] {
    var importNames: [ShapeKeyID: String] { Dictionary(numbered(map { ($0.name, $0.id) }).map { ($0.1, $0.0) }) { a, _ in a } }
}

extension ShapeKey {
    /// How the key bends the mesh. Its slider belongs to the scene.
    var importHash: String {
        var digest = Digest()
        for (vertex, way) in vertexDeltas.sorted(by: { $0.key < $1.key }) where way != .zero {
            digest.add(Int64(bitPattern: vertex))
            digest.add(way)
        }
        return digest.text
    }
}

extension AnimationClip {
    /// The part of a clip that moves one figure.
    func importHash(_ scope: FigureScope) -> String {
        var digest = Digest()
        for value in [fps, startFrame, endFrame, terminalKeyFrame ?? Int.min, action?.frameRate?.numerator ?? 0, action?.frameRate?.denominator ?? 0] { digest.add(Int64(value)) }
        let own = tracks.compactMap { track in scope.label(track.target).map { ($0, track) } }
        for (name, track) in own.sorted(by: { $0.0 < $1.0 }) {
            digest.add(name)
            digest.add(track.extrapolation.rawValue)
            for key in track.keyframes {
                digest.add(key.tick)
                digest.add(key.interpolation.rawValue)
                switch key.value {
                case .scalar(let value): digest.add(value)
                case .vec3(let value): digest.add(value)
                case .quat(let value): digest.add(value)
                }
                for list in [key.inTangent, key.outTangent] {
                    digest.add(Int64(list?.count ?? -1))
                    list?.forEach { digest.add($0) }
                }
            }
            guard let channel = action?.channels.first(where: { $0.trackID == track.id }) else { continue }
            let place = Dictionary(track.keyframes.enumerated().map { ($1.id, Int64($0)) }) { a, _ in a }, coder = JSONEncoder()
            coder.outputFormatting = .sortedKeys
            for handle in channel.handles { digest.add(place[handle.keyID] ?? -1); digest.add(handle.incoming); digest.add(handle.outgoing) }
            for ease in channel.eases ?? [] { digest.add(place[ease.keyID] ?? -1); digest.add((try? coder.encode(ease.curve)).map { String(decoding: $0, as: UTF8.self) } ?? "") }
            digest.add((try? coder.encode(channel.modifiers)).map { String(decoding: $0, as: UTF8.self) } ?? "")
        }
        return digest.text
    }
}

extension DocumentSnapshot {
    /// The clips that move a figure, in an order that does not depend on their IDs alone.
    func importedMoves(_ scope: FigureScope) -> [(name: String, clip: AnimationClip)] {
        let list = clips.values.filter(scope.moves).sorted { ($0.name, $0.startFrame, $0.endFrame, $0.id.uuidString) < ($1.name, $1.startFrame, $1.endFrame, $1.id.uuidString) }
        return numbered(list.map { ($0.name, $0) }).map { (name: $0.0, clip: $0.1) }
    }

    func figureScope(_ rig: SkeletonID, bones: [JointID: String], skins: [ObjectID]) -> FigureScope {
        FigureScope(rig: rig, bones: bones, shapes: Dictionary(skins.compactMap { id in
            guard let object = objects[id], let keys = object.kind.meshData?.shapeKeys, !keys.isEmpty else { return nil }
            return (id, (object.importSource?.part ?? object.name, keys.importNames))
        }) { a, _ in a })
    }

    /// One note for every object that bends with bones. The objects need their other notes first.
    func importedFigures() -> [ObjectID: ImportSource.Figure] {
        let skins = Dictionary(grouping: objectOrder.filter { objects[$0]?.kind.meshData?.skinBinding != nil }) { objects[$0]?.kind.meshData?.skinBinding?.skeletonID }
        var rigs = [SkeletonID: (names: [JointID: String], bones: [String: String], moves: [String: String])](), result = [ObjectID: ImportSource.Figure]()
        for (id, object) in objects {
            guard let binding = object.kind.meshData?.skinBinding, let rig = skeletons[binding.skeletonID] else { continue }
            if rigs[rig.id] == nil {
                let names = rig.importNames, scope = figureScope(rig.id, bones: names, skins: skins[rig.id] ?? [])
                rigs[rig.id] = (names, Dictionary(rig.joints.map { (names[$0.id] ?? $0.name, $0.importHash) }) { a, _ in a },
                                Dictionary(importedMoves(scope).map { ($0.name, $0.clip.importHash(scope)) }) { a, _ in a })
            }
            guard let known = rigs[rig.id] else { continue }
            let note = ImportSource.Figure(skin: binding.importHash(rig, names: known.names), bones: known.bones, moves: known.moves)
            if note.isInRange { result[id] = note }
        }
        return result
    }
}

/// A skeleton of the scene and the one of the file that stands for it.
struct ImportedRig {
    enum Verdict: Equatable {
        /// The file has nothing new for the body.
        case same
        case take
        /// Changed on both sides, and the version of the scene stays.
        case keep
        /// Cannot change, because of this object, for this reason.
        case held(ObjectID, String)
    }

    let mine: SkeletonResource, theirs: SkeletonResource
    let members: [ObjectID]
    /// From bones of the file to bones of the scene. New ones already have the ID they get.
    let joints: [JointID: JointID]
    let new: Set<JointID>
    /// The skeleton with the rest of the file, the new bones at the end, and every bone the file no longer has.
    let merged: SkeletonResource
    /// From places in the bone list of the file to places in the merged one.
    let places: [UInt16]
    var verdict = Verdict.same
    var isEdited = false

    var matched: Int { joints.count - new.count }
    var fits: Bool { matched * 2 >= min(mine.joints.count, theirs.joints.count) && matched > 0 }
    /// Bones that came with the file once and are gone from it now.
    func gone(_ note: ImportSource.Figure?) -> [String] {
        let known = Set(joints.values), names = mine.importNames
        return mine.joints.filter { !known.contains($0.id) && note?.bones[names[$0.id] ?? $0.name] != nil }.map(\.name)
    }

    init(mine: SkeletonResource, theirs: SkeletonResource, members: [ObjectID]) throws {
        self.mine = mine
        self.theirs = theirs
        self.members = members
        let myNames = mine.importNames, names = theirs.importNames
        let byName = Dictionary(myNames.map { ($0.value, $0.key) }) { a, _ in a }, own = Dictionary(uniqueKeysWithValues: mine.joints.map { ($0.id, $0) })
        var joints = [JointID: JointID](), new = Set<JointID>(), taken = Set<JointID>()
        for joint in theirs.joints { if let same = names[joint.id].flatMap({ byName[$0] }) { joints[joint.id] = same; taken.insert(same) } }
        // A bone that rests in the same place below the same parent was only renamed.
        for i in try theirs.jointOrder() {
            let joint = theirs.joints[i]
            guard joints[joint.id] == nil else { continue }
            let above = joint.parentJointID.flatMap { joints[$0] }
            let same = mine.joints.filter { !taken.contains($0.id) && $0.parentJointID == above && $0.importHash == joint.importHash }
            if same.count == 1 { joints[joint.id] = same[0].id; taken.insert(same[0].id) } else {
                let id = JointID()
                joints[joint.id] = id
                new.insert(id)
            }
        }
        self.joints = joints
        self.new = new
        var fresh = [JointID: JointNode]()
        for joint in theirs.joints {
            guard let id = joints[joint.id] else { continue }
            fresh[id] = JointNode(id: id, name: own[id]?.name ?? joint.name, parentJointID: joint.parentJointID.flatMap { joints[$0] }, restLocalTransform: joint.restLocalTransform,
                                  inverseBindMatrix: joint.inverseBindMatrix, boneLength: joint.boneLength)
        }
        var merged = mine
        merged.joints = mine.joints.map { fresh[$0.id] ?? $0 } + theirs.joints.compactMap { joints[$0.id].flatMap { new.contains($0) ? fresh[$0] : nil } }
        let kept = merged.joints.indices.filter { fresh[merged.joints[$0].id] == nil }
        if !kept.isEmpty {
            // Bones that only the scene has hang on their parent as before.
            let turns = try RestCarry(from: mine, to: merged)
            for i in kept {
                guard let turn = merged.joints[i].parentJointID.map(turns.turn), turn != .identity else { continue }
                let rest = merged.joints[i].restLocalTransform
                merged.joints[i].restLocalTransform = Transform(translation: turn.rotate(rest.translation), rotation: (turn * rest.rotation).normalized() ?? rest.rotation, scale: rest.scale)
            }
            let rest = merged.restWorldMatrices()
            for i in kept { if let place = rest[merged.joints[i].id] { merged.joints[i].inverseBindMatrix = place.inverse } }
        }
        self.merged = merged
        let order = Dictionary(uniqueKeysWithValues: merged.joints.enumerated().map { ($1.id, $0) })
        places = theirs.joints.map { UInt16(clamping: joints[$0.id].flatMap { order[$0] } ?? 0) }
    }

    /// Weights of the file, counted by the bones of the scene.
    func binding(_ skin: MeshSkinBinding, like old: MeshSkinBinding?) -> MeshSkinBinding {
        let weights = skin.vertexWeights.mapValues { pull in
            pull.renumbered { places.indices.contains(Int($0)) ? places[Int($0)] : 0 }
        }
        return MeshSkinBinding(skeletonID: mine.id, vertexWeights: weights, useDualQuaternion: old?.useDualQuaternion ?? skin.useDualQuaternion)
    }

    /// The new skeleton with everything that was set up on the old one.
    func finished(_ carry: RestCarry) throws -> SkeletonResource {
        var rig = merged
        let old = Dictionary(uniqueKeysWithValues: mine.joints.map { ($0.id, $0) }), now = Dictionary(uniqueKeysWithValues: merged.joints.map { ($0.id, $0) })
        rig.poseOverrides = Dictionary(uniqueKeysWithValues: mine.poseOverrides.map { ($0.key, carry.pose($0.value, of: $0.key)) })
        if var setup = rig.rigAuthoring {
            setup.bindRevision &+= 1
            setup.poses = setup.poses.map { pose in
                var pose = pose
                pose.joints = pose.joints.map { part in
                    guard let a = old[part.jointID], let b = now[part.jointID] else { return part }
                    return RigJointPose(carry.pose(part.applied(to: a), of: a.id), relativeTo: b)
                }
                return pose
            }
            for i in setup.correctives.indices { setup.correctives[i].rotation = carry.rotation(setup.correctives[i].rotation, of: setup.correctives[i].jointID) }
            let joined = setup.connectedJoints?.filter { id in
                guard let bone = now[id], let parent = bone.parentJointID.flatMap({ now[$0] }) else { return false }
                return bone.restLocalTransform.translation == SIMD3(0, parent.boneLength, 0)
            }
            setup.connectedJoints = joined?.isEmpty == true ? nil : joined
            rig.rigAuthoring = setup
        }
        try rig.validateRig()
        return rig
    }

    /// The tracks that a clip of the file has for this skeleton, with their settings. Bones the scene does not have are left out.
    func tracks(of clip: AnimationClip, carry: RestCarry, isAdded: Bool, hasNewBones: Bool, shapes: [TrackTarget: TrackTarget], reusing old: AnimationClip? = nil) -> (tracks: [AnimationTrack], channels: [ActionChannel], keys: [TrackTarget: [KeyID: KeyID]]) {
        let known = Dictionary((old?.tracks ?? []).map { ($0.target, $0.id) }) { a, _ in a }
        var tracks = [AnimationTrack](), channels = [ActionChannel](), all = [TrackTarget: [KeyID: KeyID]]()
        for track in clip.tracks {
            let target: TrackTarget
            if let part = track.target.joint {
                guard part.rig == theirs.id, let bone = joints[part.bone], hasNewBones || !new.contains(bone) else { continue }
                target = track.target.onBone(mine.id, bone)
            } else if let shape = shapes[track.target] { target = shape } else { continue }
            var ids = [KeyID: KeyID]()
            let keys = track.keyframes.map { key in
                let id = KeyID()
                ids[key.id] = id
                return Keyframe(id: id, tick: key.tick, value: key.value, interpolation: key.interpolation, inTangent: key.inTangent, outTangent: key.outTangent)
            }
            all[target] = ids
            let made = AnimationTrack(id: known[target] ?? TrackID(), target: target, keyframes: keys, extrapolation: track.extrapolation)
            tracks.append(carry.track(made, isAdded: isAdded))
            if var channel = clip.action?.channels.first(where: { $0.trackID == track.id }) {
                channel.trackID = made.id
                channel.handles = channel.handles.compactMap { handle in ids[handle.keyID].map { ActionHandle(keyID: $0, incoming: handle.incoming, outgoing: handle.outgoing) } }
                channel.eases = channel.eases?.compactMap { ease in ids[ease.keyID].map { KeyEase(keyID: $0, curve: ease.curve) } }
                channels.append(channel)
            }
        }
        return (tracks, channels, all)
    }
}

public extension ImportReplacement {
    /// What happens to a figure with bones.
    struct Figure: Sendable, Hashable {
        /// The object that stands for the whole figure.
        public internal(set) var id: ObjectID
        /// Bones that the file has, and how many of them the scene knows.
        public internal(set) var bones = 0, matched = 0
        public internal(set) var hasNewBody = false
        /// Whether bones rest elsewhere now, so that moves had to be carried over.
        public internal(set) var hasNewRest = false
        public internal(set) var newBones = [String](), goneBones = [String]()
        public internal(set) var updatedMoves = [String](), newMoves = [String]()
        /// Moves that changed in the file and in the scene. Those of the scene stay.
        public internal(set) var keptMoves = [String]()
        /// Moves that the file no longer has. They stay.
        public internal(set) var goneMoves = [String]()

        /// Clothes and hair that were made again for the new body.
        public internal(set) var refitted = [String]()
        /// Things on the same bones that were shaped by hand, and that were only moved along.
        public internal(set) var movedAlong = [String]()

        public var changesAnything: Bool { hasNewBody || !updatedMoves.isEmpty || !newMoves.isEmpty }
    }
}

extension DocumentSnapshot {
    /// The skeletons of the scene whose skins came from this file, and what is to happen to each.
    func importedRigs(_ pairs: [ObjectID: ObjectID], in file: DocumentSnapshot, _ choice: ImportReplacement.Edited, hash: (MeshHandle) -> String,
                      why: (ObjectID) -> String?) throws -> [ImportedRig] {
        var members = [SkeletonID: [ObjectID]](), order = [SkeletonID]()
        for id in objectOrder {
            guard let rig = objects[id]?.kind.meshData?.skinBinding?.skeletonID, pairs[id].flatMap({ file.objects[$0]?.kind.meshData?.skinBinding }) != nil else { continue }
            if members[rig] == nil { order.append(rig) }
            members[rig, default: []].append(id)
        }
        return try order.compactMap { id in
            guard let mine = skeletons[id], let list = members[id] else { return nil }
            // A skin of another skeleton of the file cannot follow this one.
            let owners = list.map { id in pairs[id].flatMap { file.objects[$0]?.kind.meshData?.skinBinding?.skeletonID } }
            guard let first = owners.first.flatMap({ $0 }), let theirs = file.skeletons[first] else { return nil }
            var rig = try ImportedRig(mine: mine, theirs: theirs, members: list)
            guard owners.allSatisfy({ $0 == first }) else {
                rig.verdict = .held(list[0], "shares its bones with a shape that has other bones in the file.")
                return rig
            }
            guard rig.fits else {
                rig.verdict = .held(list[0], "has different bones in the file. Import the file as another copy, and use Transfer Motion to bring your moves over.")
                return rig
            }
            let (changed, touched) = changes(rig, pairs, file, hash)
            guard changed else { return rig }
            if let reason = whyFigureStays(rig, why) { rig.verdict = .held(reason.0, reason.1); return rig }
            rig.isEdited = touched
            rig.verdict = touched && choice != .replace ? .keep : .take
            return rig
        }
    }

    /// Whether the body changed in the file, and whether it also changed in the scene.
    private func changes(_ rig: ImportedRig, _ pairs: [ObjectID: ObjectID], _ file: DocumentSnapshot, _ hash: (MeshHandle) -> String) -> (file: Bool, scene: Bool) {
        var inFile = false, inScene = false
        func compare(_ now: String, _ next: String, _ then: String?, alsoNow: String? = nil) {
            if now != next, next != then { inFile = true }
            if now != then, alsoNow == nil || alsoNow != then, now != next { inScene = true }
        }
        let myNames = rig.mine.importNames, names = rig.theirs.importNames, back = Dictionary(rig.joints.map { ($0.value, $0.key) }) { a, _ in a }
        // Bones under the names they have in the file, so that a bone that was renamed here is still the same.
        let asInFile = Dictionary(uniqueKeysWithValues: rig.mine.joints.map { ($0.id, back[$0.id].flatMap { names[$0] } ?? myNames[$0.id] ?? $0.name) })
        for id in rig.members {
            guard let data = objects[id]?.kind.meshData, let mesh = meshes[data.meshID], let skin = data.skinBinding,
                  let next = pairs[id].flatMap({ file.objects[$0]?.kind.meshData }), let newMesh = file.meshes[next.meshID], let newSkin = next.skinBinding else { continue }
            let source = objects[id]?.importSource
            compare(hash(mesh), hash(newMesh), source?.mesh)
            if sculpts[data.meshID] != nil { inScene = true }
            let shapes = shapeChanges(data.shapeKeys, next.shapeKeys, source?.shapes)
            if shapes.file { inFile = true }
            if shapes.scene { inScene = true }
            compare(skin.importHash(rig.mine, names: asInFile), newSkin.importHash(rig.theirs, names: names), source?.figure?.skin, alsoNow: skin.importHash(rig.mine, names: myNames))
        }
        let own = Dictionary(uniqueKeysWithValues: rig.mine.joints.map { ($0.id, $0) }), note = rig.members.lazy.compactMap { objects[$0]?.importSource?.figure }.first
        for joint in rig.theirs.joints {
            guard let id = rig.joints[joint.id], let mine = own[id] else { inFile = true; continue }
            compare(mine.importHash, joint.importHash, note?.bones[names[joint.id] ?? joint.name] ?? note?.bones[myNames[id] ?? mine.name])
            if mine.parentJointID != joint.parentJointID.flatMap({ rig.joints[$0] }) {
                inFile = true
                // Something was put between two bones here.
                if let above = mine.parentJointID, back[above] == nil, note?.bones[myNames[above] ?? ""] == nil { inScene = true }
            }
        }
        return (inFile, inScene)
    }

    /// Whether shape keys changed in the file, and whether keys that came from it changed here.
    func shapeChanges(_ mine: [ShapeKey], _ theirs: [ShapeKey], _ note: [String: String]?) -> (file: Bool, scene: Bool) {
        let pairs = ShapeKey.pairs(mine, theirs), names = theirs.importNames
        var inFile = false, inScene = false
        for key in theirs {
            let next = key.importHash, then = note?[names[key.id] ?? key.name]
            guard let same = pairs[key.id].flatMap({ id in mine.first { $0.id == id } }) else {
                // One that was deleted here stays away.
                if then == nil { inFile = true }
                continue
            }
            let now = same.importHash
            guard now != next else { continue }
            if next != then { inFile = true }
            if now != then { inScene = true }
        }
        return (inFile, inScene)
    }

    private func whyFigureStays(_ rig: ImportedRig, _ why: (ObjectID) -> String?) -> (ObjectID, String)? {
        for id in rig.members { if let reason = why(id) { return (id, reason) } }
        let known = Set(rig.members), others = objectOrder.filter { !known.contains($0) && objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig.mine.id }.compactMap { objects[$0] }
        // Clothes, hair and other things on the same bones go along with the new body.
        for other in others {
            if effectiveLocked(objectID: other.id) { return (rig.members[0], "wears “\(other.name)”, which is locked.") }
            guard let mesh = other.kind.meshData?.meshID else { continue }
            if sculpts[mesh] != nil || geometrySources[mesh] != nil || meshCaches[other.id] != nil { return (rig.members[0], "wears “\(other.name)”, which has sculpted detail, curves or recorded motion of its own.") }
        }
        return nil
    }

    /// Gives the skeleton its new rest, and carries over everything that hangs on it or moves it. Returns what changed.
    mutating func replaceRig(_ rig: ImportedRig, from file: DocumentSnapshot, before: DocumentSnapshot, pairs: [ObjectID: ObjectID], addsMoves: Bool) throws -> ImportReplacement.Figure {
        let note = rig.members.lazy.compactMap { before.objects[$0]?.importSource?.figure }.first
        var figure = ImportReplacement.Figure(id: rig.members[0], bones: rig.theirs.joints.count, matched: rig.matched)
        let isNew = rig.verdict == .take, carry = try RestCarry(from: rig.mine, to: rig.merged)
        figure.hasNewBody = isNew
        if isNew {
            figure.hasNewRest = carry.isNeeded
            figure.newBones = rig.merged.joints.filter { rig.new.contains($0.id) }.map(\.name)
            figure.goneBones = rig.gone(note)
            skeletons[rig.mine.id] = try rig.finished(carry)
            for id in rig.members {
                guard var data = objects[id]?.kind.meshData, let skin = pairs[id].flatMap({ file.objects[$0]?.kind.meshData?.skinBinding }) else { continue }
                data.skinBinding = rig.binding(skin, like: data.skinBinding)
                objects[id]?.kind = .mesh(data)
            }
            for (id, object) in objects where object.constraints.contains(where: { $0.kind.attachment?.bone.skeletonID == rig.mine.id }) {
                for i in object.constraints.indices {
                    guard var held = object.constraints[i].kind.attachment, held.bone.skeletonID == rig.mine.id else { continue }
                    held.offset = try carry.offset(held.offset, on: held.bone.jointID)
                    objects[id]?.constraints[i].kind = .attachToBone(held)
                }
            }
        }

        // Moves. Those of the file hold places for the rest of the file, which the scene may not have taken.
        var asFile = rig.merged
        let fromFile = Set(rig.joints.values)
        if !isNew {
            asFile.joints = rig.merged.joints.filter { fromFile.contains($0.id) && !rig.new.contains($0.id) }
            let present = Set(asFile.joints.map(\.id))
            for i in asFile.joints.indices { if let parent = asFile.joints[i].parentJointID, !present.contains(parent) { asFile.joints[i].parentJointID = nil } }
        }
        let incoming = try RestCarry(from: asFile, to: isNew ? asFile : rig.mine)
        let names = rig.theirs.importNames, myNames = rig.mine.importNames, back = Dictionary(rig.joints.map { ($0.value, $0.key) }) { a, _ in a }
        let asInFile = Dictionary(uniqueKeysWithValues: rig.mine.joints.map { ($0.id, back[$0.id].flatMap { names[$0] } ?? myNames[$0.id] ?? $0.name) })
        let ownScope = before.figureScope(rig.mine.id, bones: myNames, skins: rig.members)
        var fileScope = ownScope
        for id in rig.members {
            // Keys that were renamed here count under the name they have in the file.
            guard let known = fileScope.shapes[id], let keys = pairs[id].flatMap({ file.objects[$0]?.kind.meshData?.shapeKeys }), let own = before.objects[id]?.kind.meshData?.shapeKeys else { continue }
            let names = keys.importNames
            for (key, same) in ShapeKey.pairs(own, keys) { fileScope.shapes[id]?.keys[same] = names[key] ?? known.keys[same] }
        }
        fileScope.bones = asInFile
        let scopes = [ownScope, fileScope], skins = file.objectOrder.filter { file.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig.theirs.id }
        let theirScope = file.figureScope(rig.theirs.id, bones: names, skins: skins)
        let mine = before.importedMoves(ownScope).map { move in (name: move.name, clip: move.clip, hashes: Set(scopes.map(move.clip.importHash))) }
        let theirs = file.importedMoves(theirScope).map { (name: $0.name, clip: $0.clip, hash: $0.clip.importHash(theirScope)) }
        let laidOver = Set(before.clips.values.flatMap { $0.action?.layers ?? [] }.flatMap(\.strips).filter { $0.mix != .replace }.map(\.clipID))
        var settled = Set<ClipID>()
        // A heel turns a foot before its own turn, as its shin sees it. When the keys of the foot go to other axes, that goes along.
        let parents = Dictionary(uniqueKeysWithValues: (isNew ? rig.merged : rig.mine).joints.map { ($0.id, $0.parentJointID) })
        func carried(_ turns: [BlockHeel.Shift], of foot: JointID, by carry: RestCarry, isAdded: Bool) -> [BlockHeel.Shift] {
            // The same side that `RestCarry.track` puts before a key.
            let before = isAdded ? carry.turn(foot) : (parents[foot] ?? nil).map(carry.turn) ?? .identity
            guard before != .identity else { return turns }
            return turns.map { turn in
                guard turn.change.count == 4 else { return turn }
                let was = Quatd(x: turn.change[0], y: turn.change[1], z: turn.change[2], w: turn.change[3])
                guard let q = (before * was * before.inverse).normalized() else { return turn }
                return .init(key: turn.key, tick: turn.tick, change: [q.x, q.y, q.z, q.w], slope: turn.slope)
            }
        }
        func put(_ clip: AnimationClip, over old: AnimationClip) {
            var next = clips[old.id] ?? old
            let made = rig.tracks(of: clip, carry: incoming, isAdded: laidOver.contains(old.id), hasNewBones: isNew, shapes: shapes, reusing: old), gone = Set(next.tracks.filter { ownScope.label($0.target) != nil }.map(\.id))
            // The new keys of a foot were turned for a heel only if the file says so. Its goal belongs to this scene and stays as it is.
            let turned = Set(next.tracks.filter { gone.contains($0.id) }.map(\.target))
            next.setBlockHeels((next.blockHeels ?? []).map { heel in
                var heel = heel
                let foot = TrackTarget.jointRotation(heel.rig, heel.foot)
                if turned.contains(foot) {
                    // Each new key owns what the file says about the key that it was. Of a key that the file took out, the time is left.
                    let turns = clip.blockHeels?.first { $0.rig == rig.theirs.id && rig.joints[$0.foot] == heel.foot }?.turns ?? []
                    heel.turns = carried(turns, of: heel.foot, by: incoming, isAdded: laidOver.contains(old.id)).map { .init(key: made.keys[foot]?[$0.key] ?? $0.key, tick: $0.tick, change: $0.change, slope: $0.slope) }
                }
                return heel
            })
            next.tracks = next.tracks.filter { !gone.contains($0.id) } + made.tracks
            next.fps = clip.fps
            next.startFrame = clip.startFrame
            next.endFrame = clip.endFrame
            next.terminalKeyFrame = clip.terminalKeyFrame
            let channels = (next.action?.channels ?? []).filter { !gone.contains($0.trackID) } + made.channels
            if next.action != nil || clip.action?.frameRate != nil || !channels.isEmpty {
                var action = next.action ?? ActionSettings()
                action.frameRate = clip.action?.frameRate
                action.channels = channels
                next.action = action
            }
            clips[old.id] = next
            settled.insert(old.id)
        }
        // Shape keys of the file and what stands for them here.
        var shapes = [TrackTarget: TrackTarget]()
        for id in rig.members {
            guard let part = pairs[id], let keys = file.objects[part]?.kind.meshData?.shapeKeys, let own = objects[id]?.kind.meshData?.shapeKeys else { continue }
            for (key, same) in ShapeKey.pairs(own, keys) { shapes[.shapeKeyWeight(part, key)] = .shapeKeyWeight(id, same) }
        }
        for move in theirs {
            try Task.checkCancellation()
            let then = note?.moves[move.name]
            if let same = mine.first(where: { $0.hashes.contains(move.hash) }) {
                // The same keys, which fit the rest of the file, and that of the scene if it stays.
                settled.insert(same.clip.id)
            } else if let then, then != move.hash, let old = mine.first(where: { $0.hashes.contains(then) }) {
                put(move.clip, over: old.clip)
                figure.updatedMoves.append(old.clip.name)
            } else if let old = mine.first(where: { $0.name == move.name }) {
                if then != move.hash { figure.keptMoves.append(old.clip.name) }
            } else if then == nil, addsMoves {
                let made = rig.tracks(of: move.clip, carry: incoming, isAdded: false, hasNewBones: isNew, shapes: shapes)
                guard !made.tracks.isEmpty else { continue }
                let action = move.clip.action?.frameRate == nil && made.channels.isEmpty ? nil : ActionSettings(frameRate: move.clip.action?.frameRate, channels: made.channels)
                let clip = AnimationClip(name: move.clip.name, fps: move.clip.fps, startFrame: move.clip.startFrame, endFrame: move.clip.endFrame,
                                         terminalKeyFrame: move.clip.terminalKeyFrame, tracks: made.tracks, action: action)
                clips[clip.id] = clip
                figure.newMoves.append(clip.name)
            }
        }
        let offered = Set(theirs.map(\.name))
        figure.goneMoves = (note?.moves.keys.filter { !offered.contains($0) } ?? []).sorted().filter { name in mine.contains { $0.name == name && !settled.contains($0.clip.id) } }
        if isNew, carry.isNeeded {
            for move in mine where !settled.contains(move.clip.id) {
                guard var clip = clips[move.clip.id] else { continue }
                clip.tracks = clip.tracks.map { $0.target.joint?.rig == rig.mine.id ? carry.track($0, isAdded: laidOver.contains(clip.id)) : $0 }
                clip.setBlockHeels((clip.blockHeels ?? []).map { heel in
                    guard heel.rig == rig.mine.id else { return heel }
                    var heel = heel
                    heel.turns = carried(heel.turns, of: heel.foot, by: carry, isAdded: laidOver.contains(clip.id))
                    return heel
                })
                clips[clip.id] = clip
            }
        }
        // The note tells next time which moves are still as the file had them.
        let skipped = Set(addsMoves ? [] : theirs.filter { note?.moves[$0.name] == nil }.map(\.name))
        for id in rig.members {
            guard let moves = pairs[id].flatMap({ file.objects[$0]?.importSource?.figure?.moves }) else { continue }
            objects[id]?.importSource?.figure?.moves = moves.filter { !skipped.contains($0.key) }
        }
        return figure
    }
}
