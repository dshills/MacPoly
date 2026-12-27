import Foundation
import PolyCore
import PolyAutomation

/// Decides the one line of help at the bottom of the window: what to do next, given what the artist is doing now.
/// It has no interface code, so the unit tests can check every situation.
struct StudioGuide: Equatable {
    struct Step: Equatable {
        /// The key to press, when the active keymap has one.
        var key: String?
        var text: String
        /// A command from the registry, which makes the step a button.
        var command: String?

        init(_ text: String, key: String? = nil, command: String? = nil) {
            self.text = text
            self.key = key
            self.command = command
        }
    }

    enum Subject: Equatable { case nothing, mesh, curve, camera, light, picture, lockedPicture, joint, spring, fog, smoke, force(turns: Bool), other }

    enum Rig: Equatable { case pose(bones: Int), weights(gradient: Bool), area(gradient: Bool), human }

    enum Curve: Equatable { case pieces(name: String, holding: Bool), drawing(points: Int, freehand: Bool), adjusting, editing(CurveSituation) }

    struct Situation {
        var workspace: WorkspaceKind = .model
        var mode: InteractionMode = .object
        var domain: ComponentDomain = .face
        var componentCount = 0
        var subject: Subject = .nothing
        var sceneIsEmpty = false
        var toolPreview: String?
        /// False for a tool without a number to drag or type.
        var toolTakesValue = true
        /// What dragging in the canvas does, for tools that take no typed value.
        var toolDrag: String?
        /// The tool has choices in the panel.
        var toolHasChoices = false
        /// The number of points clicked while the knife is out.
        var knifePoints: Int?
        /// What releasing the outline does, while a sculpt outline tool is out.
        var sculptOutline: String?
        /// Dragging in the canvas draws locks of hair.
        var drawsLocks = false
        /// Dragging in the canvas bends locks of hair. True once one is chosen.
        var shapesLocks: Bool?
        /// The shape key being edited.
        var shapeKey: String?
        var hasFaceSliders = false
        /// What a click on a bone will do, while a bone is chosen for an object.
        var boneFor: String?
        /// Objects that wait for a click on what they should follow.
        var followerNames: String?
        /// The selected object can be put on a bone of a character in the scene.
        var canAttach = false
        /// The selected object is on a bone: true while the bone holds it at this frame.
        var isHeld: Bool?
        var frame = 0
        /// Set while the canvas works on a rig.
        var rig: Rig?
        /// Set while the canvas draws a curve or shows its points.
        var curve: Curve?
        var viewingCamera: String?
        /// Orbiting and panning move that camera.
        var movesCamera = false
        /// Set while a brush paints color onto the object.
        var isPainting = false
        var isUnwrapping = false
        /// The object whose breaking point the next click chooses.
        var breaking: String?
        var tool = "Move"
        /// What pressing Simulate would do for the scene. Nil when there is no need to.
        var physicsRun: String?
        /// The selected object takes part in physics.
        var hasPhysics = false
        /// What pressing Bake would do for the selected smoke or fire. Nil when there is no need to.
        var volumeRun: String?
        /// The finished bake of an agent waits for the person.
        var hasVolumeOffer = false
        /// The edited mesh is cloth or soft, so its points can be pinned.
        var canPin = false
        var shortcut: (String) -> String? = { _ in nil }
    }

    var steps: [Step]

    /// "1 edge" or "6 edges".
    static func count(_ number: Int, _ word: String) -> String { "\(number) \(word)\(number == 1 ? "" : "s")" }

    init(_ now: Situation) {
        func command(_ text: String, _ id: String) -> Step { Step(text, key: now.shortcut(id), command: id) }

        if let tool = now.toolPreview {
            steps = [Step(now.toolDrag ?? (now.toolTakesValue ? "Move the pointer or type a value to set \(tool)"
                : now.toolHasChoices ? "Choose what \(tool) does in the panel" : "This is what \(tool) does")), Step("Apply", key: "↩"), Step("Cancel", key: "⎋")]
        } else if let points = now.knifePoints {
            let text = points == 0 ? "Click a point, edge or face where the cut starts"
                : points < 3 ? "Click where the cut goes next" : "Click where the cut goes next, or the first point to close the loop"
            steps = [Step(text)] + (points > 1 ? [Step("Apply", key: "↩")] : [])
                + (points > 0 ? [Step("Remove Last", key: "⌫")] : []) + [Step("Cancel", key: "⎋")]
        } else if let object = now.breaking {
            steps = [Step("Click \(object) where it should break the most"), Step("Cancel", key: "⎋")]
        } else if let result = now.sculptOutline {
            steps = [Step("Draw an outline over the sculpt to \(result). Hold Option and drag to look around"), Step("Done", key: "⎋")]
        } else if now.drawsLocks {
            steps = [Step("Drag from the head to the tip of a lock. Undo takes the last one back"), Step("Done", key: "⎋")]
        } else if let isChosen = now.shapesLocks {
            steps = [Step("Drag a point to bend its lock")] + (isChosen ? [Step("Remove Lock", key: "⌫")] : []) + [Step("Done", key: "⎋")]
        } else if let names = now.followerNames {
            steps = [Step("Click what \(names) should follow"), Step("Cancel", key: "⎋")]
        } else if let names = now.boneFor {
            steps = [Step("Click the bone that should hold \(names)"), Step("Cancel", key: "⎋")]
        } else if let rig = now.rig {
            steps = Self.rigging(rig, now, command)
        } else if let curve = now.curve, now.workspace != .render {
            steps = Self.curving(curve, now, command)
        } else if now.workspace == .render {
            steps = [Step("Choose the shot, size and quality, then render")]
        } else if let camera = now.viewingCamera {
            steps = [Step(now.movesCamera ? "Drag the view to move \(camera). Turn off Shot View to look around without moving it"
                                          : "You are looking through \(camera). Turn off Shot View, or drag the view, to look around freely")]
        } else if let key = now.shapeKey {
            steps = now.mode == .sculpt ? [Step("Drag on the surface to shape \(key). Only this shape changes")]
                : now.componentCount == 0 ? [Step("Select points and move them to shape \(key), or switch to Sculpt for brushes")]
                : [command("Move", "transform.move")]
            steps.append(command("Done", "shapes.edit"))
        } else if now.workspace == .animate, now.hasFaceSliders {
            steps = [Step("Move the playhead, drag the sliders beside the face, then add keys with the diamonds"), command("Play", "animate.playPause")]
        } else if now.workspace == .animate, let run = now.physicsRun, now.hasPhysics || now.subject == .nothing {
            steps = [Step(run == "Update" ? "The physics motion is out of date" : "Physics is set up. Work out the motion to see it"),
                     command(run, "physics.simulate")]
        } else if now.workspace == .animate {
            steps = now.subject == .nothing
                ? [Step("Click an object to animate it")]
                : now.isHeld == true ? [Step("A bone holds this. Move the playhead to where it lets go"), command("Let Go at Frame \(now.frame)", "object.letGoHere")]
                : now.isHeld == false ? [Step("Nothing holds this now. Move the playhead to where a bone takes it"), command("Pick Up at Frame \(now.frame)", "object.pickUpHere")]
                : [Step("Move the playhead, pose the object, then add a key"), command("Add Key", "animate.insertKey"),
                   command("Play", "animate.playPause"), now.canAttach ? command("Attach to Bone", "object.attachToBone") : nil].compactMap { $0 }
        } else if now.isPainting {
            steps = [Step("Drag on the object to paint. Hold Option and drag to look around"), Step("Stop Painting", key: "⎋")]
        } else if now.mode == .sculpt {
            steps = [Step("Drag on the surface to sculpt. Choose a brush and its size on the right")]
        } else if now.mode == .edit {
            steps = Self.editing(now, command)
        } else if now.workspace == .uvMaterials, now.isUnwrapping, now.subject == .mesh {
            steps = [Step("Follow the steps on the right to lay the surface flat"), command("Edit Shape", "mode.toggleEdit")]
        } else if now.workspace == .uvMaterials, now.subject == .mesh {
            steps = [Step("Pick a material on the right to change how the object looks")]
        } else if now.sceneIsEmpty, now.subject == .nothing {
            steps = [Step("Your scene is empty. Choose Add in the toolbar to place your first shape")]
        } else {
            switch now.subject {
            case .nothing: steps = [Step("Click an object to select it, or choose Add in the toolbar")]
            case .mesh:
                let verb = ["Move": "Drag the arrows to move it", "Rotate": "Drag the rings to turn it",
                            "Scale": "Drag the handles to resize it"][now.tool] ?? "Choose Move, Rotate or Scale on the left"
                steps = [Step(verb), now.canAttach ? command("Attach to Bone", "object.attachToBone") : nil, command("Edit Shape", "mode.toggleEdit"),
                         now.hasPhysics ? now.physicsRun.map { command($0 == "Update" ? "Update Physics" : "Simulate Physics", "physics.simulate") } : nil,
                         command("Frame", "viewport.frameSelection")].compactMap { $0 }
            case .curve: steps = [Step("Edit the points to bend it, or set its thickness and profile on the right"), command("Edit Points", "mode.toggleEdit"),
                                  command("Frame", "viewport.frameSelection")]
            case .camera: steps = [Step("Move the camera here, or set its lens on the right"), command("Frame", "viewport.frameSelection")]
            case .light: steps = [Step("Move the light here, or set its brightness on the right"), command("Frame", "viewport.frameSelection")]
            case .picture:
                steps = [Step("Move or resize the picture here, or set its real size on the right"), command("Frame", "viewport.frameSelection")]
            case .lockedPicture: steps = [Step("This picture is locked. Unlock it on the right to change it"), command("Frame", "viewport.frameSelection")]
            case .joint:
                let verb = ["Move": "Drag the arrows to move the joint", "Rotate": "Drag the rings to turn its axis"][now.tool]
                    ?? "Choose Move or Rotate on the left to place the joint"
                steps = [Step(verb), Step("Remove Joint", key: "⌫"), Step("Done", key: "⎋")]
            case .spring:
                steps = [Step(now.tool == "Move" ? "Drag the arrows to move this end, or click the other end" : "Choose Move on the left to place its two ends"),
                         Step("Remove Joint", key: "⌫"), Step("Done", key: "⎋")]
            case .force(let turns):
                let verb = ["Move": "Drag the arrows to move the force", "Rotate": turns ? "Drag the rings to aim the force" : nil][now.tool] ?? nil
                steps = [Step(verb ?? (turns ? "Choose Move or Rotate on the left to place and aim the force" : "Choose Move on the left to place the force")),
                         Step("Set its strength and reach on the right"), command("Play", "animate.playPause")]
            case .fog: steps = [Step("Drag the dots to resize the fog, or set how thick it is on the right"), command("Frame", "viewport.frameSelection")]
            case .smoke:
                steps = now.hasVolumeOffer
                    ? [Step("A finished bake is waiting. Keep it or throw it away in the Object tab"), command("Frame", "viewport.frameSelection")]
                    : [Step(now.volumeRun == nil ? "Press Play, or drag the dots to resize the box" : now.volumeRun == "Update" ? "The bake is out of date"
                              : "Drag the dots to resize the box, then bake it to see it move"),
                         now.volumeRun.map { command($0, "volume.bake") } ?? command("Play", "animate.playPause"), command("Frame", "viewport.frameSelection")]
            case .other: steps = [Step("Move it here, or change its settings on the right"), command("Frame", "viewport.frameSelection")]
            }
        }
    }

    private static func curving(_ curve: Curve, _ now: Situation, _ command: (String, String) -> Step) -> [Step] {
        switch curve {
        case .adjusting: return [Step("Move the pointer, or type a number"), Step("Apply", key: "↩"), Step("Cancel", key: "⎋")]
        case .pieces(let name, true): return [Step("Lift to keep the \(name.lowercased())"), Step("Drop It", key: "⎋")]
        case .pieces(let name, false): return [Step("Drag across a model to draw a \(name.lowercased())"), Step("Done", key: "⎋")]
        case .drawing(_, true): return [Step("Drag to draw. Every line becomes a curve"), Step("Done", key: "⎋")]
        case .drawing(let points, false):
            if points == 0 { return [Step("Click where the curve starts. Drag while you click to bend it"), Step("Cancel", key: "⎋")] }
            let next = points < 3 ? "Click where the curve goes next" : "Click where the curve goes next, or the first point to close it"
            return [Step(next)] + (points > 1 ? [Step("Finish", key: "↩")] : []) + [Step("Cancel", key: "⎋")]
        case .editing(let curve):
            let done = command("Done Editing", "mode.toggleEdit")
            if curve.chosen.isEmpty { return [Step("Click a point of the curve. Hold Shift to choose more"), done] }
            let verb = ["Move": "Drag the arrows to move it", "Rotate": "Drag the rings to turn it", "Scale": "Drag the handles to resize it"][now.tool]
                ?? "Choose Move, Rotate or Scale on the left"
            // The step that fits the choice best comes first.
            let own: CurveCommand = curve.choseOnlyEnds ? .extend : .insert
            return [Step(verb), command(own == .extend ? "Extend" : "Insert Point", own.rawValue), done]
        }
    }

    private static func rigging(_ rig: Rig, _ now: Situation, _ command: (String, String) -> Step) -> [Step] {
        switch rig {
        case .pose(0): return [Step("Click a bone, or drag around several"), Step("Done", key: "⎋")]
        case .pose:
            let verb = ["Move": "Drag the arrows to move it", "Rotate": "Drag the rings to turn it",
                        "Scale": "Drag the handles to resize it"][now.tool] ?? "Choose Move, Rotate or Scale on the left"
            return [Step(verb), command("Add Key", "animate.insertKey"), Step("Done", key: "⎋")]
        case .weights(let gradient):
            return [Step(gradient ? "Drag from full weight to no weight" : "Drag on the skin to paint. Hold Command and click to choose a bone"), Step("Done", key: "⎋")]
        case .area(let gradient):
            return [Step(gradient ? "Drag from inside the area to outside it" : "Drag on the mesh to paint the area"), Step("Done", key: "⎋")]
        case .human: return [Step("Drag each dot into the middle of its joint, then choose Add Rig"), Step("Cancel", key: "⎋")]
        }
    }

    private static func editing(_ now: Situation, _ command: (String, String) -> Step) -> [Step] {
        let name: String = switch now.domain { case .vertex: "point"; case .edge: "edge"; case .face: "face" }
        let done = command("Done Editing", "mode.toggleEdit")
        guard now.componentCount > 0 else {
            return [Step("Click \(now.domain == .edge ? "an" : "a") \(name) to select it. Hold Shift to select more"), done]
        }
        switch now.domain {
        case .face: return [command("Extrude", "model.extrude"), command("Inset", "model.inset"), done]
        case .edge: return [command("Bevel", "model.bevel"), command("Loop Cut", "model.loopCut"), done]
        case .vertex:
            return [command("Move", "transform.move"), now.canPin ? command("Pin Selected Points", "physics.pin") : command("Connect", "model.connect"), done]
        }
    }

    /// `faces` are on screen. `edited` is what the artist modeled, before modifiers.
    static func countText(objects: Int, faces: Int, edited: Int? = nil) -> String {
        let text = "\(objects.formatted()) \(objects == 1 ? "object" : "objects"), \(faces.formatted()) \(faces == 1 ? "face" : "faces")"
        guard let edited, edited != faces else { return text }
        return text + " (\(edited.formatted()) before modifiers)"
    }

    static func problemText(errors: Int, warnings: Int) -> String {
        var parts: [String] = []
        if errors > 0 { parts.append("\(errors) \(errors == 1 ? "problem" : "problems")") }
        if warnings > 0 { parts.append("\(warnings) \(warnings == 1 ? "warning" : "warnings")") }
        return parts.isEmpty ? "No problems" : parts.joined(separator: ", ")
    }
}
