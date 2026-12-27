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

    /// A mesh or area light can arrive with its own group or folded into it.
    /// Replacement preserves scene parenting, so present the incoming pose
    /// in the saved layout. Never change the source notes of held copies.
    static func replacement(_ input: ExchangeImportResult, from origin: ImportSource, in scene: DocumentSnapshot,
                            choice: SceneImportReplace) throws -> ImportReplacement? {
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
        func foldedLeaf(_ part: String) -> (group: String, path: String)? {
            guard part.hasSuffix("\""), let pair = part.range(of: "\".\"", options: [.literal, .backwards]) else { return nil }
            let dot = part.index(after: pair.lowerBound)
            let group = String(part[..<dot]), child = part[part.index(after: dot)...]
            guard !child.contains("/") else { return nil }
            return (group, group + "/" + child)
        }
        let savedMotion = Set(scene.clips.values.flatMap { $0.tracks.map(\.target.objectID) })
        let targets = (scene.propertyAnimation?.curves.map(\.target) ?? [])
            + (scene.propertyAnimation?.drivers.map(\.target) ?? [])
        let driven = Set(targets.map(\.owner))
        let drivenPlacement = Set(targets.compactMap { path -> ObjectID? in
            switch path.channel {
            case .locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ: ObjectID(rawValue: path.owner)
            default: nil
            }
        })
        func retained(_ object: SceneObject) -> Bool {
            scene.effectiveLocked(objectID: object.id) || object.transform != object.importSource?.transform
                || savedMotion.contains(object.id) || drivenPlacement.contains(object.id)
                || !object.constraints.isEmpty || object.physics != nil
        }
        let incoming = Set(file.objects.values.compactMap { $0.importSource.map { key($0.part) } })
        var saved = [Data: [ObjectID]](), missing = Set<Data>(), retainedFolds = Set<Data>()
        for id in previous {
            guard let object = scene.objects[id], let part = object.importSource?.part else { continue }
            // Earlier imports could fold an entire branch. Descendants of
            // that branch have no record of which prim was their parent.
            if part.hasSuffix("\""), let slash = part.lastIndex(of: "/"), part[..<slash].contains("\".\"") {
                throw PolyCoreError.invalidOperation("The saved USD parent of “\(part)” in “\(origin.file)” is ambiguous. Import the file as a new copy instead.")
            }
            if let folded = foldedLeaf(part), retained(object) { retainedFolds.insert(key(folded.group)) }
            let path = key(part)
            saved[path, default: []].append(id)
            if !incoming.contains(path) { missing.insert(leaf(part)) }
        }
        var childCounts = [ObjectID: Int]()
        for object in file.objects.values {
            if let parent = object.parentID { childCounts[parent, default: 0] += 1 }
        }
        let requiredParents = Set(input.authoredParents.values).union(file.skeletons.values.compactMap { $0.carrier?.objectID })
        func isArea(_ object: SceneObject) -> Bool {
            if case .area? = object.kind.lightData?.kind { return true }
            return false
        }
        let animated = Set(file.clips.values.flatMap { $0.tracks.map(\.target.objectID) })
        func unsafe(_ object: SceneObject) -> PolyCoreError {
            .invalidOperation("Cannot replace “\(object.name)” from “\(origin.file)” safely because its USD group and contents cannot share the saved placement. Import the file as a new copy instead.")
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
            case expand(ObjectID, group: String, path: String)
            case fold(ObjectID, under: ObjectID, path: String, transform: PolyCore.Transform)
        }
        var changes = [Change]()
        var heldGroups = [ObjectID]()
        for id in file.objectOrder {
            guard let item = file.objects[id], let source = item.importSource else { continue }
            let ids = saved[key(source.part)] ?? []
            let old = ids.first.flatMap { scene.objects[$0]?.importSource }
            let folded = foldedLeaf(source.part)
            let light = isArea(item)
            if let old {
                // A moving camera can stop folding into its group. Core
                // sees different paths and would keep the old camera plus
                // an unanimated copy, or keep only the stale one.
                if item.kind.cameraData != nil, ids.contains(where: { id in
                    guard let copy = scene.objects[id], copy.kind.cameraData != nil,
                          let path = copy.importSource?.part else { return false }
                    return !source.part.utf8.elementsEqual(path.utf8)
                }) { throw unsafe(item) }
                guard item.kind.meshData != nil || light else {
                    if !source.part.utf8.elementsEqual(old.part.utf8),
                       ids.contains(where: { scene.objects[$0].map(isArea) == true }) { throw unsafe(item) }
                    continue
                }
                guard ids.allSatisfy({ scene.objects[$0]?.importSource?.part.utf8.elementsEqual(old.part.utf8) == true }) else { throw unsafe(item) }
                // A prior expansion may have left the folded object beside a
                // separate group. It cannot inherit that group's local edits.
                if let prior = foldedLeaf(old.part), let owners = saved[key(prior.group)] {
                    guard owners.count == 1, let owner = owners.first.flatMap({ scene.objects[$0] }),
                          case .empty = owner.kind, !retained(owner),
                          ids.allSatisfy({ scene.objects[$0]?.parentID == owner.parentID }) else { throw unsafe(item) }
                }
                if source.part.utf8.elementsEqual(old.part.utf8) { continue }
            } else {
                // Core retains the full path privately when the label is
                // truncated. A shortened label cannot identify a saved group.
                if source.part.count == ImportSource.maximumText, input.authoredNames?[id]?.contains("\".\"") == true {
                    throw PolyCoreError.invalidOperation("The USD path of “\(item.name)” is too long to identify its group safely. Import the file as a new copy instead.")
                }
                if missing.contains(leaf(source.part)) || folded.map({ missing.contains(leaf($0.path)) }) == true {
                    throw PolyCoreError.invalidOperation("“\(item.name)” in “\(origin.file)” has a different USD parent. Import the file as a new copy instead.")
                }
                // A new sole child still belongs to the existing group. The
                // normal append path can attach it only if the group matches.
                let group = key(folded?.group ?? source.part)
                // A held leaf can take the same source path again only if
                // the new group is entirely absorbed into that leaf.
                if retainedFolds.contains(group), saved[group] == nil { heldGroups.append(id) }
                guard folded != nil, let groups = saved[group] else { continue }
                guard groups.count == 1, item.kind.meshData != nil || light else { throw unsafe(item) }
            }
            let copies = ids.compactMap { scene.objects[$0] }
            // Replacement updates placement and keeps the authored light dimensions.
            // If those differ there is no unambiguous way to reconcile them.
            func canProject(_ copy: SceneObject) -> Bool {
                guard plain(copy), !savedMotion.contains(copy.id), !drivenPlacement.contains(copy.id),
                      scene.meshCaches[copy.id] == nil, scene.meshMotions[copy.id] == nil else { return false }
                if light { return copy.kind.lightData?.kind == item.kind.lightData?.kind && !driven.contains(copy.id.rawValue) }
                return copy.kind.meshData != nil
            }

            // Only an unambiguous, untruncated final group/leaf pair can
            // change representation. Leave animated and detached spaces alone.
            guard source.part.count < ImportSource.maximumText, (old?.part.count ?? 0) < ImportSource.maximumText,
                  !source.part.contains("\\"), !source.part.unicodeScalars.contains("∕"), plain(item),
                  item.transform == source.transform,
                  source.file == origin.file, source.place == origin.place,
                  childCounts[id] == nil, !requiredParents.contains(id), !animated.contains(id), input.authoredParents[id] == nil,
                  file.meshCaches[id] == nil, file.meshMotions[id] == nil,
                  copies.allSatisfy(canProject) else {
                throw unsafe(item)
            }
            if let folded {
                guard let groups = saved[key(folded.group)] else { throw unsafe(item) }
                if let old, !old.part.utf8.elementsEqual(folded.path.utf8) { throw unsafe(item) }
                let valid = Set(groups)
                guard copies.allSatisfy({ $0.parentID.map(valid.contains) == true }) else { throw unsafe(item) }
                for group in groups {
                    guard let parent = scene.objects[group], case .empty = parent.kind,
                          !savedMotion.contains(group), !drivenPlacement.contains(group), !light || !driven.contains(group.rawValue),
                          parent.importSource?.place == place,
                          parent.importSource?.part.utf8.elementsEqual(folded.group.utf8) == true,
                          sameParent(parent.parentID, item.parentID), plain(parent) else { throw unsafe(item) }
                }
                changes.append(.expand(id, group: folded.group, path: folded.path))
            } else {
                guard let old, let parent = item.parentID.flatMap({ file.objects[$0] }), case .empty = parent.kind,
                      parent.importSource?.file == origin.file, parent.importSource?.place == origin.place,
                      let group = parent.importSource?.part, let leaf = input.authoredNames?[id],
                      (group + "." + leaf).utf8.elementsEqual(old.part.utf8),
                      (group + "/" + leaf).utf8.elementsEqual(source.part.utf8),
                      parent.transform == parent.importSource?.transform,
                      plain(parent), !animated.contains(parent.id),
                      copies.allSatisfy({ sameParent($0.parentID, parent.parentID) }) else { throw unsafe(item) }
                var transform = parent.transform
                if light {
                    // A scale on the light acts along the group's local axes.
                    // Compose it exactly, including reflections and custom scale.
                    // Decomposing the matrix could move signs into the rotation.
                    guard item.transform.translation == .zero, item.transform.rotation == .identity else { throw unsafe(item) }
                    transform.scale *= item.transform.scale
                    guard transform.isValid else { throw unsafe(item) }
                } else if item.transform != .identity { throw unsafe(item) }
                changes.append(.fold(id, under: parent.id, path: old.part, transform: transform))
            }
        }

        // Previously imported sole leaves can return as siblings. Count
        // all folds, including meshes, before adding an owner for the rest.
        // Existing groups, authored skin parents and carriers still match.
        var foldedGroups = Set<ObjectID>()
        for case let .fold(_, parent, _, _) in changes {
            childCounts[parent, default: 0] -= 1
            if childCounts[parent] == 0, !requiredParents.contains(parent),
               let part = file.objects[parent]?.importSource?.part, saved[key(part)] == nil {
                foldedGroups.insert(parent)
            }
        }
        for id in heldGroups where !foldedGroups.contains(id) { throw unsafe(file.objects[id]!) }

        // Project only into a private copy. The scene and input stay untouched.
        var result = file
        for change in changes {
            switch change {
            case let .expand(id, group, path):
                let item = file.objects[id]!
                let parent = SceneObject(name: item.name, collectionID: item.collectionID, parentID: item.parentID,
                                         childOrder: item.childOrder, transform: item.transform, kind: .empty,
                                         importSource: ImportSource(file: origin.file, place: origin.place, part: group, transform: item.transform))
                result.objects[parent.id] = parent
                result.objectOrder.append(parent.id)
                result.collections[parent.collectionID]?.objectIDs.append(parent.id)
                result.objects[id]?.parentID = parent.id
                result.objects[id]?.transform = .identity
                result.objects[id]?.importSource?.part = path
                result.objects[id]?.importSource?.transform = .identity
            case let .fold(id, parent, path, transform):
                let group = file.objects[parent]!
                result.objects[id]?.parentID = group.parentID
                result.objects[id]?.transform = transform
                result.objects[id]?.importSource?.part = path
                result.objects[id]?.importSource?.transform = transform
            }
        }
        if !foldedGroups.isEmpty {
            for id in foldedGroups { result.objects[id] = nil }
            result.objectOrder.removeAll { foldedGroups.contains($0) }
            for id in result.collections.keys {
                result.collections[id]?.objectIDs.removeAll { foldedGroups.contains($0) }
            }
        }
        // Ask Core once, before applying any command. Its plan knows which
        // copies really match, which edits stay and which parents actually move.
        guard let plan = try scene.replacingImport(with: result, edited: choice.edited, addsNew: choice.addsNew,
                                                   requiresUniquePaths: true) else { return nil }
        let verified = try checkMotion(in: result, against: scene, previous: previous, plan: plan) {
            saved[key($0)] ?? []
        }
        guard !plan.moved.isEmpty else { return plan }
        let moving = Set(plan.moved)

        // A matching USD take can follow its static parent. Local and foreign
        // animation, including targets assigned through slots, stays here.
        var held = Set<ObjectID>()
        for clip in scene.clips.values {
            let layered = clip.action?.layers.isEmpty == false
            for target in clip.actionTargets(in: scene) where target.isTransformChannel {
                if layered || !verified.contains(target) { held.insert(target.objectID) }
            }
        }
        // Walk the saved hierarchy, including local objects, duplicates and
        // missing parts. Each ancestor and its chain need checking only once.
        var visited = Set<ObjectID>()
        for id in scene.objectOrder {
            guard let child = scene.objects[id], var parent = child.parentID else { continue }
            let reason: String
            if scene.effectiveLocked(objectID: id) { reason = "locked" }
            else if drivenPlacement.contains(id) { reason = "driven" }
            else if held.contains(id) { reason = "animated" }
            else { continue }
            while visited.insert(parent).inserted {
                if moving.contains(parent), let name = scene.objects[parent]?.name {
                    throw PolyCoreError.invalidOperation("Changing the placement of “\(name)” in “\(origin.file)” could move its \(reason) descendant “\(child.name)”. Import the file as a new copy instead.")
                }
                guard let next = scene.objects[parent]?.parentID else { break }
                parent = next
            }
        }
        return plan
    }

    /// Replacement retains scene clips and appends new objects without their
    /// clips. A static parent can move safely only if the saved child tracks
    /// still describe the incoming motion in that space.
    private static func checkMotion(in file: DocumentSnapshot, against scene: DocumentSnapshot,
                                    previous: [ObjectID], plan: ImportReplacement,
                                    copies: (String) -> [ObjectID]) throws -> Set<TrackTarget> {
        // Core retains camera settings, even on a file with no clips. A
        // change of the untimed lens would otherwise report no change at all.
        let matched = Set(plan.matched)
        for item in file.objects.values {
            guard let camera = item.kind.cameraData, let source = item.importSource else { continue }
            for old in copies(source.part) where matched.contains(old) {
                guard let prior = scene.objects[old]?.kind.cameraData else { continue }
                guard prior.projection == camera.projection, prior.optics == camera.optics else {
                    throw PolyCoreError.invalidOperation("Cannot replace “\(item.name)” safely. Replacement keeps the scene’s camera settings, which differ from the file’s optics. Import the file as a new copy instead.")
                }
            }
        }
        guard !file.clips.isEmpty || !scene.clips.isEmpty else { return [] }
        func owners(in snapshot: DocumentSnapshot, among ids: [ObjectID]) -> Set<ObjectID> {
            var result = Set<ObjectID>()
            for id in ids {
                var next: ObjectID? = id
                while let owner = next, result.insert(owner).inserted {
                    next = snapshot.objects[owner]?.parentID
                }
            }
            return result
        }
        func unsafe(_ object: SceneObject) -> PolyCoreError {
            let change: String
            if object.kind.cameraData != nil { change = "the camera’s motion or optics" }
            else if object.kind.lightData != nil { change = "the light’s motion or intensity" }
            else { change = "the motion of a camera or light under this group" }
            return .invalidOperation("Cannot replace “\(object.name)” safely. Replacement keeps the scene’s animation, which would change \(change) from the file. Import the file as a new copy instead.")
        }
        func channel(_ target: TrackTarget, on id: ObjectID) -> TrackTarget? {
            switch target {
            case .objectTranslation: .objectTranslation(id)
            case .objectRotation: .objectRotation(id)
            case .objectScale: .objectScale(id)
            case .lightIntensity: .lightIntensity(id)
            case .cameraFocalLength: .cameraFocalLength(id)
            default: nil
            }
        }

        // Skipped additions cannot inherit motion. Start only at cameras
        // and lights Core will actually match or append.
        func relevant(_ object: SceneObject) -> Bool {
            object.kind.lightData != nil || object.kind.cameraData != nil
        }
        var paths = Set<Data>()
        for id in plan.matched + plan.added {
            guard let object = plan.snapshot.objects[id], relevant(object), let note = object.importSource else { continue }
            paths.insert(Data(note.part.utf8))
        }
        let incoming = owners(in: file, among: file.objectOrder.filter {
            guard let object = file.objects[$0], relevant(object), let note = object.importSource else { return false }
            return paths.contains(Data(note.part.utf8))
        })
        var saved = owners(in: scene, among: previous.filter { scene.objects[$0]?.kind.lightData != nil }).intersection(previous)
        guard !incoming.isEmpty || !saved.isEmpty else { return [] }
        // USD imports one timeline. Compare ticks, including keys between
        // frames, so changes of time-code units alone are harmless.
        let timeline = file.clips.values.first
        let tracks = Dictionary(grouping: timeline?.tracks ?? []) { $0.target.objectID }
        let lenses = Dictionary(grouping: file.propertyAnimation?.curves ?? []) { ObjectID(rawValue: $0.target.owner) }
        var expected = [TrackTarget: AnimationTrack](), optics = [AnimatedPath: PropertyCurve]()
        var required = Set<TrackID>()
        for id in file.objectOrder where incoming.contains(id) {
            guard let item = file.objects[id], let source = item.importSource else { continue }
            let matches = copies(source.part).filter(matched.contains)
            // New children would also inherit any keys left on a saved
            // group after its last child was deleted.
            saved.formUnion(matches)
            for track in tracks[id] ?? [] where channel(track.target, on: id) != nil {
                guard !matches.isEmpty, source.part.count < ImportSource.maximumText else { throw unsafe(item) }
                required.insert(track.id)
                for old in matches {
                    // Even a focal length or intensity track holds the entire placement.
                    guard let object = scene.objects[old], let note = object.importSource,
                          note.part.utf8.elementsEqual(source.part.utf8), note.transform == source.transform,
                          let target = channel(track.target, on: old) else { throw unsafe(item) }
                    expected[target] = track
                }
            }
            // Lens shift and depth of field are property curves. Unlike a
            // track they do not prevent Core from moving the camera itself.
            for curve in lenses[id] ?? [] where curve.target.channel.isCameraLens {
                guard !matches.isEmpty, source.part.count < ImportSource.maximumText else { throw unsafe(item) }
                required.insert(curve.id)
                for old in matches {
                    guard scene.objects[old]?.importSource?.part.utf8.elementsEqual(source.part.utf8) == true else { throw unsafe(item) }
                    optics[AnimatedPath(old.rawValue, curve.target.channel)] = curve
                }
            }
        }
        func sameKeys(_ a: [Keyframe], _ b: [Keyframe]) -> Bool {
            a.elementsEqual(b) { a, b in
                a.tick == b.tick && a.value == b.value && a.interpolation == b.interpolation
                    && a.inTangent == b.inTangent && a.outTangent == b.outTangent
            }
        }
        // Ignore unrelated modifiers. Layers affect the entire action.
        func needsBake(_ clip: AnimationClip) -> Bool {
            guard clip.requiresActionBake else { return false }
            var motion = clip
            motion.tracks.removeAll { expected[$0.target] == nil }
            let ids = Set(motion.tracks.map(\.id))
            motion.action?.channels.removeAll { !ids.contains($0.trackID) }
            return motion.requiresActionBake
        }
        let curves = Dictionary(grouping: scene.propertyAnimation?.curves ?? [], by: \.clipID)
        var found = Set<TrackTarget>(), foundOptics = Set<AnimatedPath>()
        for clip in scene.clips.values {
            var covered = Set<TrackID>()
            var owner: ObjectID?
            for track in clip.tracks {
                let id = track.target.objectID
                guard saved.contains(id), channel(track.target, on: id) != nil else { continue }
                guard let other = expected[track.target], track.extrapolation == other.extrapolation,
                      sameKeys(track.keyframes, other.keyframes) else { throw unsafe(scene.objects[id]!) }
                owner = id
                covered.insert(other.id)
                found.insert(track.target)
            }
            for curve in curves[clip.id] ?? [] where curve.target.channel.isCameraLens {
                let id = ObjectID(rawValue: curve.target.owner)
                guard saved.contains(id) else { continue }
                guard let other = optics[curve.target], curve.extrapolation == other.extrapolation,
                      curve.channel?.handles.isEmpty != false, curve.channel?.modifiers.isEmpty != false,
                      curve.channel?.eases == nil, sameKeys(curve.keys, other.keys) else { throw unsafe(scene.objects[id]!) }
                owner = id
                covered.insert(other.id)
                foundOptics.insert(curve.target)
            }
            // Separate actions cannot supply different pieces of one take.
            guard let owner else { continue }
            guard let timeline, clip.startTick == timeline.startTick, clip.endTick == timeline.endTick,
                  clip.terminalKeyTick == timeline.terminalKeyTick, covered == required,
                  !needsBake(clip) else { throw unsafe(scene.objects[owner]!) }
        }
        if let missing = expected.keys.first(where: { !found.contains($0) }) {
            throw unsafe(scene.objects[missing.objectID]!)
        }
        if let missing = optics.keys.first(where: { !foundOptics.contains($0) }) {
            throw unsafe(scene.objects[ObjectID(rawValue: missing.owner)]!)
        }
        return found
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
