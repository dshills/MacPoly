import PolyCore
import PolyEvaluation
import SwiftUI

extension DocumentEditorState: PhysicsHost {
    var physicsDocument: DocumentSnapshot { committedSnapshot }
    var isPhysicsBlocked: Bool { hasActivePreview || activePaintStroke != nil }

    func applyPhysics(_ command: DocumentCommand) -> Bool {
        stopPlayback()
        return commit(command)
    }

    func playPhysics(_ clip: ClipID, from frame: Int) {
        stopPlayback()
        if snapshot.renderSettings.activeClipID != clip {
            var settings = snapshot.renderSettings
            settings.activeClipID = clip
            guard commit(.updateRenderSettings(settings)) else { return }
        }
        currentFrame = frame
        startPlayback()
    }

    var physicsSelection: PhysicsSelection {
        PhysicsSelection(snapshot, selected: selection.selectedObjectIDs, active: selection.activeObjectID)
    }

    /// Frames a second that a run would use.
    var physicsFPS: Double { activeClip?.preciseFPS ?? 24 }

    @discardableResult
    func setPhysics(_ settings: [ObjectID: ObjectPhysics?]) -> Bool {
        settings.isEmpty ? true : commit(.setObjectPhysics(settings: settings))
    }

    @discardableResult
    func choosePhysics(_ kind: ObjectPhysics.Kind) -> Bool {
        let chosen = physicsSelection
        return chosen.objects.isEmpty ? true : commit(chosen.command(choosing: kind, in: snapshot))
    }

    func refineForPhysics() {
        do {
            if let command = try physicsSelection.refining(in: snapshot) { commit(command) }
        } catch { reportTransientError(error.localizedDescription) }
    }

    @discardableResult
    func setPhysicsWorld(_ change: (inout PhysicsWorld) -> Void) -> Bool {
        let old = snapshot.physics ?? ScenePhysics()
        var world = old.world
        change(&world)
        return world == old.world ? true : commit(.setScenePhysics(world: world, joints: old.joints))
    }

    @discardableResult
    func setPhysicsJoints(_ change: (inout [PhysicsJoint]) -> Void) -> Bool {
        let old = snapshot.physics ?? ScenePhysics()
        var joints = old.joints
        change(&joints)
        return joints == old.joints ? true : commit(.setScenePhysics(world: old.world, joints: joints))
    }

    /// Joins the selection and gives both ends the settings they still lack, in one undo step.
    func addPhysicsJoint(_ kind: PhysicsJoint.Kind) {
        let placement = PhysicsJointPlacement(snapshot: snapshot)
        switch placement.ends(of: physicsSelection, active: selection.activeObjectID) {
        case .failure(let problem): reportTransientError(problem.message)
        case .success(let ends):
            let joint = placement.make(kind, first: ends.first, second: ends.second)
            let missing = placement.missingSettings(first: ends.first, second: ends.second)
            let old = snapshot.physics ?? ScenePhysics()
            let add = DocumentCommand.setScenePhysics(world: old.world, joints: old.joints + [joint])
            if commit(.batch(commands: (missing.isEmpty ? [] : [.setObjectPhysics(settings: missing)]) + [add], label: "Add \(kind.title) Joint")) {
                selectedPhysicsJointID = joint.id
            }
        }
    }

    func setPhysicsPins(_ pin: Bool) {
        guard physicsSelection.settings.contains(where: \.isDeformable) else {
            return reportTransientError("Only cloth and soft bodies have pinned points. Choose Cloth or Soft in Physics first.")
        }
        let edits = PhysicsPins.edits(pin: pin, selection: selection, in: snapshot)
        guard !edits.isEmpty else {
            return reportTransientError(pin ? "These points are pinned already." : "None of these points is pinned.")
        }
        setPhysics(edits)
    }

    func removePhysicsResult() { _ = applyPhysics(.setPhysicsResult(nil)) }

    func selectForPhysics(_ id: ObjectID) {
        guard snapshot.objects[id] != nil else { return }
        if selection.mode != .object { setInteractionMode(.object) }
        updateSelection { $0.selectSingleObject(id) }
        frameSelection()
    }

    /// Commands from the palette, without the "physics." in front.
    func runPhysicsCommand(_ name: String) {
        let chosen = physicsSelection
        if let kind = ObjectPhysics.Kind(rawValue: name) {
            guard !chosen.objects.isEmpty else { return reportTransientError("Physics needs a shape. Lights and cameras cannot take part.") }
            showInspector = true
            choosePhysics(kind)
        } else if name.hasPrefix("join."), let kind = PhysicsJoint.Kind(rawValue: String(name.dropFirst(5))) {
            addPhysicsJoint(kind)
        } else {
            switch name {
            case "remove":
                guard chosen.hasPhysics else { return reportTransientError("The selected objects take no part in physics.") }
                setPhysics(chosen.removing)
            case "pin": setPhysicsPins(true)
            case "unpin": setPhysicsPins(false)
            case "simulate":
                guard snapshot.objects.values.contains(where: { $0.physics != nil }) else {
                    return reportTransientError("Nothing can move yet. Select a shape and choose Falls, Cloth or Soft in Physics.")
                }
                physics.simulate(in: self)
            case "removeResult":
                guard snapshot.physics?.result != nil else { return reportTransientError("There is no physics result to remove.") }
                removePhysicsResult()
            default: break
            }
        }
    }
}
