import AppKit
import Observation
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Puts objects on bones: choose the object, run the command, click a bone. Also draws the line from an object to the bone that holds it.
@MainActor @Observable
final class BoneAttachTool {
    static let commands: Set<String> = Set(["object.attachToBone", "object.pickUpHere", "object.letGoHere", "object.detachFromBone"] + ObjectRuleChoice.allCases.map(\.commandID))

    enum Purpose: Equatable {
        case attach, pickUp
        /// Chooses what a rule follows: a bone, or an object.
        case follow(UUID)
        /// The same for a rule that does not exist yet, and for one more part of a mix.
        case add(ObjectRuleChoice), addPart(UUID)
    }
    struct Choice: Identifiable, Equatable {
        let skeletonID: SkeletonID, jointID: JointID, name: String
        var id: JointID { jointID }
    }

    private(set) var purpose: Purpose?
    private(set) var objects = [ObjectID]()
    var place = BoneAttachmentMotion.Place.keep
    private(set) var hovered: JointID?
    private(set) var hoveredObject: ObjectID?
    /// A rule that was just made. The side panel brings its settings into view and then forgets it.
    var newRule: UUID?
    @ObservationIgnored private var held: (key: HeldKey, links: [ObjectID: BoneLink])?
    @ObservationIgnored private var frames = [ObjectID: (key: HeldKey, frame: simd_double4x4?)]()
    @ObservationIgnored private var shownNames: (revision: UInt64, rigs: [SkeletonID: [JointID: String]]) = (.max, [:])
    private struct HeldKey: Equatable { let revision: UInt64, clip: ClipID?, frame: Int, ids: [ObjectID] }

    // MARK: - Names

    /// What people read. The exact name stays in tooltips, files and answers.
    func name(of bone: JointID, in rig: SkeletonID, _ editor: DocumentEditorState) -> String {
        if shownNames.revision != editor.snapshot.revision { shownNames = (editor.snapshot.revision, [:]) }
        if shownNames.rigs[rig] == nil { shownNames.rigs[rig] = editor.snapshot.skeletons[rig].map(BoneDisplayName.names) }
        return shownNames.rigs[rig]?[bone] ?? editor.snapshot.boneName(BoneLink(skeletonID: rig, jointID: bone))
    }

    func name(of link: BoneLink, _ editor: DocumentEditorState) -> String { name(of: link.jointID, in: link.skeletonID, editor) }

    func title(_ editor: DocumentEditorState) -> String {
        switch purpose {
        case .pickUp: "Pick Up at Frame \(editor.currentFrame)"
        case .follow, .addPart: rule(editor)?.shownName ?? "Choose What to Follow"
        case .add(let choice): choice.title
        case .attach, nil: "Attach to Bone"
        }
    }

    /// Whether what it asks for can still be answered.
    private func stillAsks(_ editor: DocumentEditorState) -> Bool {
        switch purpose {
        case .follow, .addPart: rule(editor) != nil
        case .add: true
        case .attach, .pickUp, nil: !editor.snapshot.skeletons.isEmpty
        }
    }

    var choosesTarget: Bool {
        switch purpose {
        case .follow, .addPart, .add: true
        case .attach, .pickUp, nil: false
        }
    }

    /// A level floor needs no object.
    var canStandOnNothing: Bool { purpose == .add(.stayOnSurface) }

    func takesBones(_ editor: DocumentEditorState) -> Bool {
        switch purpose {
        case .attach, .pickUp, .addPart: true
        case .follow: rule(editor)?.kind.canTargetBone == true
        case .add(let choice): choice.target == .objectOrBone
        case nil: false
        }
    }

    /// The rule that waits for a click, as it is now.
    private func rule(_ editor: DocumentEditorState) -> ObjectConstraint? {
        let id: UUID
        switch purpose {
        case .follow(let rule), .addPart(let rule): id = rule
        default: return nil
        }
        guard let owner = objects.first else { return nil }
        return editor.snapshot.objects[owner]?.constraints.first { $0.id == id }
    }

    /// Letting go and picking up need a moment, and a still scene has none.
    func hasMoments(_ editor: DocumentEditorState) -> Bool { !editor.snapshot.clips.isEmpty }

    // MARK: - Commands

    func run(_ id: String, editor: DocumentEditorState) {
        switch id {
        case "object.attachToBone": start(.attach, editor: editor)
        case "object.pickUpHere": start(.pickUp, editor: editor)
        case "object.letGoHere": letGo(props(in: editor), editor: editor)
        case "object.detachFromBone": detach(props(in: editor), editor: editor)
        default:
            if let choice = ObjectRuleChoice(commandID: id), let owner = editor.selection.activeObjectID { add(choice, to: owner, editor: editor) }
        }
    }

    /// The selected objects that a bone can hold. A character is moved by its own bones.
    private func props(in editor: DocumentEditorState) -> [ObjectID] {
        editor.selection.selectedObjectIDs.filter { editor.snapshot.objects[$0].map { $0.kind.meshData?.skinBinding == nil } ?? false }
    }

    func start(_ next: Purpose, editor: DocumentEditorState) {
        guard editor.personMayEdit() else { return }
        guard !editor.hasActivePreview else { return editor.reportTransientError("Apply or cancel the active preview first.") }
        guard editor.snapshot.skeletons.values.contains(where: { !$0.joints.isEmpty }) else {
            return editor.reportTransientError("No character here has bones yet. Select its mesh and choose Add Human Rig, then attach this to a hand.")
        }
        let chosen = props(in: editor)
        guard !chosen.isEmpty else { return editor.reportTransientError("Select the object to attach first, such as a sword or a hat.") }
        // A bone that is chosen already, with the object beside its character, needs no second click.
        if editor.rig.isPosing(editor), let rig = editor.rig.skeletonID, editor.rig.bones.count == 1, let bone = editor.rig.bones.first {
            place = .keep
            return finish(next, chosen, rig, bone, editor)
        }
        if editor.selection.mode != .object { editor.setInteractionMode(.object) }
        guard editor.selection.mode == .object else { return }
        editor.rig.stop(editor: editor)
        if editor.quadDraw.isActive { editor.quadDraw.stop(editor: editor) }
        editor.setTexturePaintMode(false)
        if editor.workspace == .render { editor.setWorkspace(.animate) }
        editor.statusBannerMessage = nil
        (purpose, objects, hovered, place) = (next, chosen, nil, .keep)
        redraw(editor)
    }

    /// The next click in the canvas decides what this rule follows.
    func chooseTarget(of rule: UUID, on owner: ObjectID, editor: DocumentEditorState) { ask(.follow(rule), owner, editor) }

    func choosePart(of rule: UUID, on owner: ObjectID, editor: DocumentEditorState) { ask(.addPart(rule), owner, editor) }

    /// Rules that follow something wait for a click first, so that adding one is a single step.
    func add(_ choice: ObjectRuleChoice, to owner: ObjectID, editor: DocumentEditorState) {
        if choice.target == .nothing { return finish(choice, nil, owner, editor) }
        ask(.add(choice), owner, editor)
    }

    private func ask(_ wanted: Purpose, _ owner: ObjectID, _ editor: DocumentEditorState) {
        guard editor.personMayEdit() else { return }
        guard !editor.hasActivePreview else { return editor.reportTransientError("Apply or cancel the active preview first.") }
        if editor.selection.mode != .object { editor.setInteractionMode(.object) }
        guard editor.selection.mode == .object else { return }
        editor.rig.stop(editor: editor)
        if editor.quadDraw.isActive { editor.quadDraw.stop(editor: editor) }
        editor.setTexturePaintMode(false)
        if editor.workspace == .render { editor.setWorkspace(.animate) }
        editor.statusBannerMessage = nil
        (purpose, objects, hovered, hoveredObject) = (wanted, [owner], nil, nil)
        redraw(editor)
    }

    /// Objects that the rule can follow, for the list in the panel.
    func others(_ editor: DocumentEditorState) -> [SceneObject] {
        editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }.filter { takes($0.id, editor) }
    }

    private func takes(_ object: ObjectID, _ editor: DocumentEditorState) -> Bool {
        var needsCurve = purpose == .add(.followCurve)
        if case .followCurve? = rule(editor)?.kind { needsCurve = true }
        return !objects.contains(object) && (!needsCurve || editor.snapshot.curveSource(for: object) != nil)
    }

    func choose(_ object: ObjectID, editor: DocumentEditorState) {
        guard choosesTarget, owns(editor), takes(object, editor) else { return }
        follow(.object(object), editor)
    }

    func standOnNothing(editor: DocumentEditorState) {
        guard canStandOnNothing, let owner = objects.first else { return }
        finish(.stayOnSurface, nil, owner, editor)
    }

    private func follow(_ leader: ObjectRuleSetup.Leader, _ editor: DocumentEditorState) {
        guard editor.personMayEdit(), let owner = objects.first else { return }
        if case .add(let choice) = purpose { return finish(choice, leader, owner, editor) }
        guard let rule = rule(editor) else { return }
        do {
            let moment = Self.moment(editor)
            var changed = rule.following(leader)
            switch (purpose, rule.kind) {
            case (.addPart, .rule(.mix(let members))):
                changed.kind = .rule(.mix(members + [try ObjectRuleSetup.member(leader, of: owner, rule: rule.id, in: editor.snapshot, at: moment)]))
            // The positions of the former one say nothing about this one.
            case (.follow, .rule(.move)): changed = try ObjectRuleSetup.starting(changed, of: owner, in: editor.snapshot, at: moment)
            default: changed = try FootTilt.keepingHeight(changed, after: rule, owner, in: editor.snapshot, at: moment)
            }
            guard editor.commit(.updateConstraint(objectID: owner, constraint: changed)) else { return }
            cancel(editor: editor)
        } catch { editor.statusBannerMessage = error.localizedDescription }
    }

    private func finish(_ choice: ObjectRuleChoice, _ leader: ObjectRuleSetup.Leader?, _ owner: ObjectID, _ editor: DocumentEditorState) {
        guard editor.personMayEdit() else { return }
        do {
            var rule = try ObjectRuleSetup.make(choice, for: owner, following: leader, in: editor.snapshot, at: Self.moment(editor)), legs = [DocumentCommand]()
            if case .rule(.surface(let surface, let ground)) = rule.kind {
                // The goal of a foot: its sole touches the ground and tilts with it.
                let planted = try FootTilt.planting(surface, owner, on: ground, in: editor.snapshot, at: Self.moment(editor))
                rule.kind = .rule(.surface(planted.rule, on: ground))
                legs = planted.legs.map { .setIKConstraint(skeletonID: $0.rig, constraint: $0.goal) }
            }
            let add = DocumentCommand.addConstraint(objectID: owner, constraint: rule)
            guard editor.commit(legs.isEmpty ? add : .batch(commands: [add] + legs, label: "Add \(rule.shownName)")) else { return }
            newRule = rule.id
            if purpose != nil { cancel(editor: editor) }
        } catch { editor.statusBannerMessage = error.localizedDescription }
    }

    static func moment(_ editor: DocumentEditorState) -> ObjectRuleSetup.Moment { .init(clipID: editor.activeClip?.id, frame: editor.currentFrame) }

    func cancel(editor: DocumentEditorState) {
        (purpose, objects, hovered, hoveredObject) = (nil, [], nil, nil)
        redraw(editor)
    }

    /// True while a click in the canvas chooses a bone.
    func owns(_ editor: DocumentEditorState) -> Bool {
        purpose != nil && editor.selection.mode == .object && editor.workspace != .render
            && objects.contains { editor.snapshot.objects[$0] != nil } && stillAsks(editor)
    }

    func names(_ editor: DocumentEditorState) -> String {
        let known = objects.compactMap { editor.snapshot.objects[$0]?.name }
        return known.count == 1 ? "“\(known[0])”" : "\(known.count) objects"
    }

    /// Every bone by character, for the list in the panel. The canvas is not the only way to choose one.
    func choices(_ editor: DocumentEditorState) -> [(name: String, bones: [Choice])] {
        editor.snapshot.skeletons.values.filter { !$0.joints.isEmpty }.map { rig in
            (editor.snapshot.character(of: rig.id).flatMap { editor.snapshot.objects[$0]?.name } ?? rig.name,
             rig.joints.map { Choice(skeletonID: rig.id, jointID: $0.id, name: $0.name) })
        }.sorted { $0.0 < $1.0 }
    }

    func choose(_ choice: Choice, editor: DocumentEditorState) {
        guard let purpose, owns(editor) else { return }
        if choosesTarget {
            let link = BoneLink(skeletonID: choice.skeletonID, jointID: choice.jointID, characterID: editor.snapshot.character(of: choice.skeletonID))
            if takesBones(editor) { follow(.bone(link), editor) }
            return
        }
        finish(purpose, objects, choice.skeletonID, choice.jointID, editor)
    }

    private func finish(_ purpose: Purpose, _ ids: [ObjectID], _ rig: SkeletonID, _ joint: JointID, _ editor: DocumentEditorState) {
        let done = change(editor) { scene, moment in
            let link = try BoneAttachmentMotion.link(rig, joint, in: scene)
            return purpose == .attach
                ? try BoneAttachmentMotion.attach(ids, to: link, place: place, in: scene, at: moment)
                : try BoneAttachmentMotion.pickUp(ids, with: link, place: place, in: scene, at: moment)
        } onCue: { purpose == .pickUp }
        guard done else { return }
        cancel(editor: editor)
    }

    func pickUp(_ ids: [ObjectID], _ rig: SkeletonID, _ joint: JointID, editor: DocumentEditorState) {
        place = .keep
        finish(.pickUp, ids, rig, joint, editor)
    }

    func letGo(_ ids: [ObjectID], editor: DocumentEditorState) {
        change(editor) { try BoneAttachmentMotion.letGo(ids, in: $0, at: $1) } onCue: { true }
    }

    func detach(_ ids: [ObjectID], only constraints: Set<UUID>? = nil, editor: DocumentEditorState) {
        change(editor) { try BoneAttachmentMotion.detach(ids, only: constraints, in: $0, at: $1) } onCue: { false }
    }

    /// One undo step for everything, with the notes that a person should read.
    @discardableResult
    private func change(_ editor: DocumentEditorState, _ make: (DocumentSnapshot, BoneAttachmentMotion.Moment) throws -> BoneAttachmentChange,
                        onCue: () -> Bool) -> Bool {
        guard editor.personMayEdit() else { return false }
        do {
            var scene = editor.committedSnapshot, moment = editor.attachmentMoment, setup: DocumentCommand?
            if onCue() { (scene, moment, setup) = try BoneAttachmentMotion.withAnimation(scene, moment) }
            let change = try make(scene, moment)
            guard editor.commit(.batch(commands: [setup, .changeAttachments(change)].compactMap { $0 }, label: change.label)) else { return false }
            editor.statusBannerMessage = change.notes.isEmpty ? nil : change.notes.joined(separator: " ")
            return true
        } catch {
            editor.reportTransientError(error.localizedDescription)
            return false
        }
    }

    // MARK: - Canvas

    private func bone(at point: NSPoint, _ view: QuadDrawTool.Lens?, _ editor: DocumentEditorState) -> Choice? {
        guard let view, let rigs = editor.currentPacket?.skeletons else { return nil }
        guard takesBones(editor) else { return nil }
        let id = BonePicker(bones: rigs.flatMap(\.bones), viewProjection: view.viewProjection, viewport: view.size).bone(at: SIMD2(point.x, point.y))
        guard let id, let rig = rigs.first(where: { $0.bones.contains { $0.jointID == id } }), let name = rig.bones.first(where: { $0.jointID == id })?.name else { return nil }
        return Choice(skeletonID: rig.id, jointID: id, name: name)
    }

    func hover(_ point: NSPoint, view: QuadDrawTool.Lens?, surface: () -> ObjectID?, editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        let bone = bone(at: point, view, editor)?.jointID
        hover(bone, editor)
        let object = choosesTarget && bone == nil ? surface().flatMap { takes($0, editor) ? $0 : nil } : nil
        if object != hoveredObject {
            hoveredObject = object
            redraw(editor)
        }
        return true
    }

    func hover(_ id: JointID?, _ editor: DocumentEditorState) {
        guard hovered != id else { return }
        hovered = id
        redraw(editor)
    }

    func press(_ point: NSPoint, view: QuadDrawTool.Lens?, surface: () -> ObjectID?, editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        // A click beside every bone and object keeps asking, so a near miss costs nothing.
        if let choice = bone(at: point, view, editor) { choose(choice, editor: editor) } else if choosesTarget, let object = surface() { choose(object, editor: editor) }
        return true
    }

    func key(_ code: UInt16, editor: DocumentEditorState) -> Bool {
        guard code == 53, owns(editor) else { return false }
        cancel(editor: editor)
        return true
    }

    /// The one selected object that has an attachment, for the card on the canvas.
    func shownObject(_ editor: DocumentEditorState) -> (object: SceneObject, constraint: ObjectConstraint, attachment: BoneAttachment)? {
        guard purpose == nil, editor.selection.mode == .object, editor.workspace != .render, editor.selection.selectedObjectIDs.count == 1,
              editor.modalSession == nil, let object = editor.activeObject else { return nil }
        let own = object.constraints.filter { $0.enabled && $0.kind.attachment != nil }, now = holder(of: object.id, editor)
        guard let constraint = own.last(where: { $0.kind.attachment?.bone == now }) ?? own.last, let attachment = constraint.kind.attachment else { return nil }
        return (object, constraint, attachment)
    }

    /// True when the selected object could be put on a bone, and is not.
    func couldAttach(_ editor: DocumentEditorState) -> Bool {
        guard editor.selection.mode == .object, let object = editor.activeObject, editor.selection.selectedObjectIDs.contains(object.id), !object.isAttachedToBone else { return false }
        switch object.kind { case .mesh(let mesh) where mesh.skinBinding == nil: break; default: return false }
        return editor.snapshot.objects.values.contains { $0.kind.meshData?.skinBinding != nil }
    }

    /// Where the name of the bone under the pointer is written, in the points of the canvas.
    func label(_ editor: DocumentEditorState, in size: CGSize) -> (name: String, at: CGPoint)? {
        guard owns(editor), let hovered, let packet = editor.currentPacket, size.width > 1, size.height > 1,
              let rig = packet.skeletons.first(where: { $0.bones.contains { $0.jointID == hovered } }) else { return nil }
        let canvas = SIMD2<Double>(Double(size.width), Double(size.height)), matrix = packet.activeCamera.viewProjMatrix
        func point(_ world: SIMD3<Double>) -> SIMD2<Double>? {
            CameraMath.project(worldPoint: world, viewProjection: matrix, viewportSize: canvas).map { SIMD2($0.x, $0.y) }
        }
        func line(_ bone: EvaluatedBoneSegment) -> BoneLabelPlacement.Segment? {
            guard let a = point(bone.headWorld), let b = point(bone.tailWorld) else { return nil }
            return (a, b)
        }
        guard let bone = rig.bones.first(where: { $0.jointID == hovered }).flatMap(line) else { return nil }
        // The card in the corner stays free too.
        var taken: [BoneLabelPlacement.Segment] = [([0, 0], [250, 145])]
        for id in objects {
            let box = editor.evaluatedBounds([id])
            guard box.isValid else { continue }
            let corners = (0..<8).compactMap { i in point(SIMD3(i & 1 == 0 ? box.min.x : box.max.x, i & 2 == 0 ? box.min.y : box.max.y, i & 4 == 0 ? box.min.z : box.max.z)) }
            guard let first = corners.first else { continue }
            taken.append(corners.reduce((first, first)) { (pointwiseMin($0.0, $1), pointwiseMax($0.1, $1)) })
        }
        let name = name(of: hovered, in: rig.id, editor), room = SIMD2(Double(name.count) * 7.4 + 20, 24)
        let at = BoneLabelPlacement(bone: bone, others: rig.bones.filter { $0.jointID != hovered }.compactMap(line), objects: taken, canvas: canvas).center(for: room)
        return (name, CGPoint(x: at.x, y: at.y))
    }

    func hoveredName(_ editor: DocumentEditorState) -> String? {
        if let hoveredObject { return editor.snapshot.objects[hoveredObject]?.name }
        guard let hovered, let rig = editor.snapshot.skeletons.values.first(where: { $0.joints.contains { $0.id == hovered } }) else { return nil }
        return name(of: hovered, in: rig.id, editor)
    }

    /// The bones to choose from while picking, all quiet but the one a click would take.
    func overlay(editor: DocumentEditorState) -> SketchOverlayState? {
        guard owns(editor), let rigs = editor.currentPacket?.skeletons else { return nil }
        var overlay = SketchOverlayState()
        overlay.isOnTop = true
        let bones = takesBones(editor) ? rigs.flatMap(\.bones) : [], quiet = SIMD4<Float>(0.16, 0.55, 0.88, 0.85)
        overlay.lines = [.init(bones.flatMap { [$0.headWorld, $0.tailWorld] }, color: quiet)]
        overlay.points = [.init(bones.flatMap { [$0.headWorld, $0.tailWorld] }, color: quiet, size: 5)]
        if let bone = bones.first(where: { $0.jointID == hovered }) {
            RigTool.addBone(bone, fill: 0.95, to: &overlay)
            overlay.lines.append(.init(origins(objects, editor).flatMap { [$0, bone.headWorld] }, color: RigTool.highlight))
        }
        if let hoveredObject, let end = origins([hoveredObject], editor).first {
            overlay.lines.append(.init(origins(objects, editor).flatMap { [$0, end] }, color: RigTool.highlight))
            overlay.points.append(.init([end], color: RigTool.highlight, size: 9))
        }
        return overlay
    }

    /// A line from each selected object to the bone that holds it at this frame.
    func addLinks(to sketch: inout SketchOverlayState?, editor: DocumentEditorState) {
        guard !owns(editor), editor.selection.mode == .object, editor.workspace != .render else { return }
        ObjectRuleMarks.add(to: &sketch, editor: editor)
        guard editor.snapshot.usesBoneAttachments else { return }
        let links = holders(editor)
        guard !links.isEmpty, let bones = editor.currentPacket?.skeletons.flatMap(\.bones) else { return }
        var lines = [SIMD3<Double>](), ends = [SIMD3<Double>]()
        for (id, link) in links {
            guard let from = origins([id], editor).first, let bone = bones.first(where: { $0.jointID == link.jointID }) else { continue }
            lines += [from, bone.headWorld, bone.headWorld, bone.tailWorld]
            ends += [from, bone.headWorld]
        }
        var result = sketch ?? SketchOverlayState()
        result.isOnTop = true
        result.lines.append(.init(lines, color: RigTool.highlight))
        result.points.append(.init(ends, color: RigTool.highlight, size: 6))
        sketch = result
    }

    private func origins(_ ids: [ObjectID], _ editor: DocumentEditorState) -> [SIMD3<Double>] {
        ids.compactMap { editor.currentPacket?.worldMatrices[$0]?.transformPoint(.zero) }
    }

    /// Which bones hold the selected objects at the shown frame. Kept until something changes, because every drawing asks.
    private func holders(_ editor: DocumentEditorState) -> [ObjectID: BoneLink] {
        let ids = Array(editor.selection.selectedObjectIDs.filter { editor.snapshot.objects[$0]?.isAttachedToBone == true }.prefix(16))
        guard !ids.isEmpty else { return [:] }
        let moment = editor.attachmentMoment, key = HeldKey(revision: editor.snapshot.revision, clip: moment.clipID, frame: moment.frame, ids: ids)
        if let held, held.key == key { return held.links }
        // While a preview changes the scene, its revision stays the same.
        var links = [ObjectID: BoneLink]()
        for id in ids { links[id] = BoneAttachmentMotion.holder(of: id, in: editor.snapshot, at: moment) }
        held = (key, links)
        return links
    }

    func holder(of id: ObjectID, _ editor: DocumentEditorState) -> BoneLink? {
        let known = holders(editor)
        if held?.key.ids.contains(id) == true { return known[id] }
        return BoneAttachmentMotion.holder(of: id, in: editor.snapshot, at: editor.attachmentMoment)
    }

    /// The frame of the bone that carries an object, for moving it on its bone. Kept during a drag.
    func frame(of id: ObjectID, _ editor: DocumentEditorState) -> simd_double4x4? { frames(of: [id], editor)[id] }

    /// The same for several objects. The pose is worked out once for all of them.
    func frames(of ids: [ObjectID], _ editor: DocumentEditorState) -> [ObjectID: simd_double4x4] {
        let scene = editor.committedSnapshot, held = ids.filter { scene.objects[$0]?.isAttachedToBone == true }
        guard !held.isEmpty else { return [:] }
        let moment = editor.attachmentMoment
        func key(_ id: ObjectID) -> HeldKey { HeldKey(revision: scene.revision, clip: moment.clipID, frame: moment.frame, ids: [id]) }
        let new = held.filter { frames[$0]?.key != key($0) }
        if !new.isEmpty {
            let found = BoneAttachmentMotion.frames(of: new, in: scene, at: moment)
            frames = frames.filter { $0.value.key.revision == scene.revision }
            for id in new { frames[id] = (key(id), found[id]) }
        }
        return Dictionary(uniqueKeysWithValues: held.compactMap { id in frames[id]?.frame.map { (id, $0) } })
    }

    private func redraw(_ editor: DocumentEditorState) { editor.onRequestViewportRedraw?() }
}
