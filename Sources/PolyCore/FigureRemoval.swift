import Foundation

/// What goes when characters are deleted: the points that hands and feet follow, hair and clothes that hang on them, their
/// armatures and their moves. A sword or anything else that somebody gave a character stays where it is.
public struct FigureRemoval: Sendable {
    /// The characters among the chosen objects.
    public let figures: Set<ObjectID>
    /// Objects that are part of them, without the characters themselves.
    public let parts: [ObjectID]
    public let skeletons: [SkeletonID]
    public let clips: [ClipID]
    private let shown: RenderSettings?

    public init(of chosen: [ObjectID], in scene: DocumentSnapshot) {
        let chosen = Set(chosen), quiet = scene.quietHelpers
        var figures = [SkeletonID: ObjectID]()
        for (id, rig) in scene.skeletons {
            // Without a carrier, the first object on the bones is the figure, as it is for the helpers.
            let wearers = scene.objectOrder.filter { scene.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == id }
            guard let figure = rig.carrier.map({ $0.objectID }) ?? wearers.first, chosen.contains(figure), wearers.contains(figure) else { continue }
            // Somebody else on the same bones still needs them.
            let below = scene.objectSubtrees(rootedAt: [figure])
            if wearers.allSatisfy({ chosen.contains($0) || below.contains($0) }) { figures[id] = figure }
        }
        var parts = Set<ObjectID>()
        for (id, figure) in figures {
            guard let rig = scene.skeletons[id] else { continue }
            for helper in rig.ikConstraints.flatMap(\.objectIDs) + rig.relations.compactMap(\.kind.objectID) {
                guard let object = scene.objects[helper], case .empty = object.kind else { continue }
                if object.parentID == figure || quiet[helper] == .some(figure) { parts.insert(helper) }
            }
            parts.formUnion(scene.objectOrder.filter { scene.objects[$0]?.kind.meshData?.skinBinding?.skeletonID == id })
        }
        let rigs = Set(figures.keys)
        // A helper that also moves another character stays with that one.
        for (id, rig) in scene.skeletons where !rigs.contains(id) { parts.subtract(rig.ikConstraints.flatMap(\.objectIDs) + rig.relations.compactMap(\.kind.objectID)) }
        let whole = chosen.union(parts)

        /// Moves that nothing else in the scene has a part in.
        func isOwn(_ target: TrackTarget) -> Bool {
            switch target {
            case .jointTranslation(let rig, _), .jointRotation(let rig, _), .jointScale(let rig, _): rigs.contains(rig)
            default: whole.contains(target.objectID)
            }
        }
        let owners = Set(whole.map(\.rawValue)).union(rigs.map(\.rawValue))
        let shared = Set((scene.propertyAnimation?.curves ?? []).filter { !owners.contains($0.target.owner) }.map(\.clipID))
        var gone = Set(scene.clips.values.filter { clip in
            !shared.contains(clip.id) && clip.tracks.allSatisfy { isOwn($0.target) } && rigs.contains { clip.moves($0, in: scene) }
        }.map(\.id))
        // A clip that plays others goes only with all of them, and what a clip that stays plays has to stay too.
        while true {
            let kept = scene.clips.values.filter { clip in
                let strips = clip.action?.layers.flatMap(\.strips).map(\.clipID) ?? []
                return !gone.contains(clip.id) || !strips.allSatisfy(gone.contains)
            }
            let needed = Set(kept.map(\.id) + kept.flatMap { $0.action?.layers.flatMap(\.strips).map(\.clipID) ?? [] })
            if gone.isDisjoint(with: needed) { break }
            gone.subtract(needed)
        }

        let whoGoes = Set(figures.values)
        self.figures = whoGoes
        self.parts = scene.objectOrder.filter { parts.contains($0) && !whoGoes.contains($0) }
        skeletons = rigs.sorted()
        clips = gone.sorted()
        // The timeline goes on with the move of a character that is still there, and does not jump to any other clip.
        if let active = scene.renderSettings.activeClipID, gone.contains(active) {
            var settings = scene.renderSettings
            settings.activeClipID = scene.objectOrder.lazy.compactMap { id in
                scene.skeletons.values.first { $0.carrier?.objectID == id && !rigs.contains($0.id) }?.carrier?.clipID
            }.first { scene.clips[$0] != nil && !gone.contains($0) }
            shown = settings
        } else { shown = nil }
    }

    public var isEmpty: Bool { figures.isEmpty }

    /// Deletes the chosen objects in one undo step, together with what belongs to the characters among them.
    public func command(deleting chosen: [ObjectID], keepChildren: Bool, in scene: DocumentSnapshot) -> DocumentCommand {
        guard !isEmpty else { return .deleteObjects(objectIDs: chosen, keepChildren: keepChildren) }
        let whole = chosen + parts.filter { !chosen.contains($0) }
        let names = scene.objectOrder.filter(figures.contains).compactMap { scene.objects[$0]?.name }
        let label = names.count == 1 && chosen.count == 1 ? "Delete \(names[0])" : names.count == chosen.count ? "Delete \(names.count) Characters" : "Delete Objects"
        return .batch(commands: [.deleteObjects(objectIDs: whole, keepChildren: keepChildren)] + skeletons.map { .deleteSkeleton(skeletonID: $0) }
            + (shown.map { [.updateRenderSettings($0)] } ?? []) + clips.map { .deleteClip(clipID: $0) }, label: label)
    }
}
