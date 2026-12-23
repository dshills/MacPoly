import PolyCore
import PolyEvaluation
import PolyGeometry
import SwiftUI

extension DocumentEditorState: EffectsHost {
    var effectsDocument: DocumentSnapshot { committedSnapshot }
    var isEffectsBlocked: Bool { hasActivePreview || activePaintStroke != nil }

    func applyEffects(_ command: DocumentCommand) -> Bool {
        stopPlayback()
        return commit(command)
    }

    func askForParticles() {
        // Playback asks for frames by itself, and a stroke must not be interrupted.
        guard !isPlaying, activePaintStroke == nil else { return }
        reevaluateScene()
    }

    var particleSelection: EffectSelection<ParticleEmitter> {
        EffectSelection(particles: snapshot, selected: selection.selectedObjectIDs, active: selection.activeObjectID)
    }

    var forceSelection: EffectSelection<ForceField> {
        EffectSelection(forces: snapshot, selected: selection.selectedObjectIDs, active: selection.activeObjectID)
    }

    /// The frames that playing shows. Without a clip that is the length a physics run would have.
    var effectFrames: ClosedRange<Int> {
        if let clip = activeClip, clip.startFrame <= clip.endFrame { return clip.startFrame...clip.endFrame }
        let world = snapshot.physics?.world ?? PhysicsWorld()
        return world.startFrame...max(world.startFrame, world.endFrame)
    }

    // MARK: - Particles

    @discardableResult
    func setParticles(_ settings: [ObjectID: ParticleEmitter?]) -> Bool {
        settings.isEmpty ? true : commit(.setParticles(settings: settings))
    }

    /// The first choice also plays, because particles are nothing without motion.
    func chooseParticles(_ starter: ParticleStarter) {
        let chosen = particleSelection, isNew = !chosen.isUsed
        guard !chosen.objects.isEmpty else { return reportTransientError("Particles come from a shape. Select one first.") }
        let settings = chosen.choosing(starter, in: snapshot, frames: effectFrames, fps: physicsFPS)
        if isNew { stopPlayback() }
        if setParticles(settings), isNew { playEffects() }
    }

    func playEffects() {
        stopPlayback()
        currentFrame = effectFrames.lowerBound
        startPlayback()
    }

    func addEmitter(_ starter: ParticleStarter) {
        stopPlayback()
        let made = EffectPlacement.emitter(starter, name: uniqueObjectName(starter.title), in: snapshot, frames: effectFrames, fps: physicsFPS)
        if commit(.batch(commands: [.addObject(object: made.object, mesh: made.mesh, meshName: "\(made.object.name)Mesh"), .selectObjects(ids: [made.object.id])],
                         label: "Add \(starter.title)")) { playEffects() }
    }

    // MARK: - Forces

    @discardableResult
    func setForces(_ settings: [ObjectID: ForceField?]) -> Bool {
        settings.isEmpty ? true : commit(.setForceField(settings: settings))
    }

    func addForce(_ kind: ForceField.Kind) {
        let target = activeObject.flatMap { $0.kind.meshData == nil ? nil : $0.id }
        let object = EffectPlacement.force(kind, name: uniqueObjectName(kind.title), near: target, in: snapshot)
        commit(.batch(commands: [.addObject(object: object), .selectObjects(ids: [object.id])], label: "Add \(kind.title)"))
    }

    // MARK: - Shattering

    func shatterSelected() {
        guard let object = activeObject, object.kind.meshData != nil else { return reportTransientError("Select a shape to shatter first.") }
        if let locked = [object].first(where: { snapshot.effectiveLocked(objectID: $0.id) }) {
            return reportTransientError("‘\(locked.name)’ is locked. Unlock it in the scene panel first.")
        }
        effects.shatter(object.id, in: self)
    }

    func selectPieces(of group: ShatterGroup) {
        let pieces = group.pieces.filter { snapshot.objects[$0] != nil }
        updateSelection { $0.selectedObjectIDs = pieces; $0.activeObjectID = pieces.last }
    }

    /// Deletes the pieces and shows the original again, in one undo step.
    func putBackTogether(_ group: ShatterGroup) {
        guard let original = snapshot.objects[group.original] else { return reportTransientError("The original object was deleted.") }
        stopPlayback()
        // Shattering turned its physics off.
        var physics = [DocumentCommand]()
        if var settings = original.physics, !settings.isEnabled {
            settings.isEnabled = true
            physics.append(.setObjectPhysics(settings: [group.original: settings]))
        }
        commit(.batch(commands: physics + [.deleteObjects(objectIDs: group.pieces, keepChildren: true),
                                 .setVisibility(objectIDs: [group.original], viewportVisible: true),
                                 .setRenderIncluded(objectIDs: [group.original], renderVisible: true),
                                 .selectObjects(ids: [group.original])], label: "Put Back Together"))
    }

    /// Commands from the palette, without the "effects." in front.
    func runEffectCommand(_ name: String) {
        if name.hasPrefix("emit."), let starter = ParticleStarter(rawValue: String(name.dropFirst(5))) {
            showInspector = true
            chooseParticles(starter)
        } else if name.hasPrefix("force."), let kind = ForceField.Kind(rawValue: String(name.dropFirst(6))) {
            showInspector = true
            addForce(kind)
        } else if name == "removeParticles" {
            let chosen = particleSelection
            guard chosen.isUsed else { return reportTransientError("The selected objects give off no particles.") }
            setParticles(chosen.removing)
        } else if name == "shatter" {
            showInspector = true
            shatterSelected()
        }
    }
}

extension ShatterGroup {
    /// The pieces that hold on to each other, in a steady order.
    var pieces: [ObjectID] { Set(bonds.flatMap { [$0.a, $0.b] }).sorted() }
}
