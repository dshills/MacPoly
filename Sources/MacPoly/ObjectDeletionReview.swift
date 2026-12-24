import Foundation
import PolyCore

/// Both Delete and the tree's row menu use the same review. Capture the
/// history token so a later edit or selection change invalidates the sheet.
struct ObjectDeletion: Identifiable {
    let id = UUID()
    let stamp: HistoryRequest
    let targets: [ObjectID]
    let descendants: [ObjectID]
    let hidden: Set<ObjectID>
    let tracked: Set<ObjectID>
    let camera: ObjectID?
    /// What changes on objects that stay, without and with the descendants.
    private let links: [Bool: [LostObjectLink]]
    /// Why the project itself refuses, in its own words.
    private var refusals = [Bool: String]()

    init(scene: DocumentSnapshot, stamp: HistoryRequest, ids: [ObjectID]) {
        self.stamp = stamp
        let requested = Set(ids)
        targets = scene.objectOrder.filter(requested.contains)
        let included = scene.objectSubtrees(rootedAt: requested)
        descendants = scene.objectOrder.filter { included.contains($0) && !requested.contains($0) }
        hidden = Set(included.filter { !scene.effectiveViewportVisible(objectID: $0) })
        let settings = scene.propertyAnimation.map { $0.curves.map(\.target.owner) + $0.drivers.map(\.target.owner) } ?? []
        tracked = Set(scene.clips.values.flatMap { $0.tracks.map(\.target.objectID) } + settings.map(ObjectID.init(rawValue:))).intersection(included)
        camera = scene.renderSettings.activeCameraID.flatMap { included.contains($0) ? $0 : nil }
        let choices = descendants.isEmpty ? [false] : [false, true]
        links = Dictionary(uniqueKeysWithValues: choices.map { ($0, scene.linksLost(deleting: $0 ? included : requested)) })
        // Without a sheet, the deletion itself says why it refuses.
        guard needsReview else { return }
        for whole in choices {
            if case .failure(let error) = DocumentReducer.apply(command: .deleteObjects(objectIDs: targets, keepChildren: !whole), to: scene, selection: .init()) {
                refusals[whole] = error.localizedDescription
            }
        }
    }

    func consequences(includeDescendants: Bool) -> [String] { DocumentSnapshot.sentences(about: links[includeDescendants] ?? []) }

    var needsReview: Bool {
        targets.count > 1 || !descendants.isEmpty || !hidden.isEmpty || !tracked.isEmpty || camera != nil || links.values.contains { !$0.isEmpty }
    }

    func affected(includeDescendants: Bool) -> [ObjectID] {
        includeDescendants ? targets + descendants : targets
    }

    func blocker(in scene: DocumentSnapshot, includeDescendants: Bool) -> String? {
        let removing = Set(affected(includeDescendants: includeDescendants))
        for id in removing {
            guard let object = scene.objects[id], scene.belongsToSelectedScene(id) else {
                return "Deletion would affect an object outside the active scene."
            }
            if scene.effectiveLocked(objectID: id) { return "Unlock “\(object.name)” before deleting it." }
        }
        if !includeDescendants {
            for id in descendants {
                guard let obj = scene.objects[id], let parent = obj.parentID, removing.contains(parent) else { continue }
                if !scene.belongsToSelectedScene(id) || scene.effectiveLocked(objectID: id) {
                    return "“\(obj.name)” cannot stay without its parent. Check its scene and lock."
                }
            }
        }
        return refusals[includeDescendants]
    }
}
