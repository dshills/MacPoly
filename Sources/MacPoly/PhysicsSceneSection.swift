import PolyCore
import SwiftUI

/// What all physics in the scene shares: gravity, wind, the floor, the frames and the quality.
struct PhysicsSceneSection: View {
    let editor: DocumentEditorState

    private var world: PhysicsWorld { editor.snapshot.physics?.world ?? PhysicsWorld() }

    private func change(_ edit: (inout PhysicsWorld) -> Void) { editor.setPhysicsWorld(edit) }

    var body: some View {
        let world = world, unit = editor.snapshot.displayUnit
        let isUsed = editor.snapshot.physics != nil || editor.physics.state != .empty
        StudioSection("Physics Scene", systemImage: "globe.desk", open: isUsed, identifier: "macpoly.inspector.physicsScene") {
            if isUsed { PhysicsRunCard(editor: editor) } else {
                StudioHint("To set things in motion, select a shape and choose Falls, Cloth or Soft in its Physics section.")
            }
            caption("Gravity")
            HStack(spacing: 6) {
                ForEach(PhysicsWorld.Pull.allCases, id: \.self) { pull in
                    PhysicsChip(title: pull.title, isChosen: world.pull == pull) { change { $0.gravity = [0, -pull.strength, 0] } }
                        .help(pull == .zero ? "Things float" : "\(pull.strength.formatted()) m/s², straight down")
                        .accessibilityLabel("\(pull.title) gravity")
                        .accessibilityIdentifier("macpoly.physics.gravity.\(pull.title.lowercased())")
                }
            }
            PhysicsRow(quantity: .init(name: "Gravity strength", unit: "m/s²", range: 0...1e4), value: world.gravityStrength, title: "Strength",
                       identifier: "macpoly.physics.gravityStrength") { value in change { $0.gravityStrength = value } }
            if !world.pullsStraightDown { StudioHint("Gravity pulls sideways here. Choose Earth to point it down again.") }
            Divider()
            PhysicsVectorRow(title: "Wind", quantity: .init(name: "Wind", unit: "m/s", range: -1e4...1e4), values: (0..<3).map { world.wind[$0] },
                             identifier: "macpoly.physics.wind") { axis, value in change { $0.wind[axis] = value } }
            StudioHint("Wind catches cloth most of all. 3 m/s is a breeze and 15 m/s is a storm.")
            Divider()
            PhysicsToggle(title: "Endless Floor", value: world.groundHeight != nil, help: "Catches everything that falls. Renders do not show it.",
                          identifier: "macpoly.physics.floor") { on in change { $0.groundHeight = on ? 0 : nil } }
            if let height = world.groundHeight {
                PhysicsRow(quantity: .length("Floor height", in: unit, range: -1e9...1e9), value: height, title: "Height",
                           identifier: "macpoly.physics.floorHeight") { value in change { $0.groundHeight = value } }
            }
            Divider()
            caption("Time")
            PhysicsRow(quantity: .init(name: "First frame", range: Double(max(-1_000_000, world.endFrame - PhysicsWorld.maximumFrames + 1))...Double(world.endFrame - 1), isWhole: true),
                       value: Double(world.startFrame), title: "First Frame", identifier: "macpoly.physics.startFrame") { value in change { $0.startFrame = Int(value) } }
            PhysicsRow(quantity: .init(name: "Last frame", range: Double(world.startFrame + 1)...Double(world.startFrame + PhysicsWorld.maximumFrames - 1), isWhole: true),
                       value: Double(world.endFrame), title: "Last Frame", identifier: "macpoly.physics.endFrame") { value in change { $0.endFrame = Int(value) } }
            PhysicsRow(quantity: .percent("Time scale", range: 0.001...100), value: world.timeScale, title: "Speed of Time",
                       identifier: "macpoly.physics.timeScale") { value in change { $0.timeScale = value } }
                .help("100% is real time. 25% is slow motion.")
            StudioHint(world.lengthText(fps: editor.physicsFPS))
            Divider()
            caption("Quality")
            HStack(spacing: 6) {
                ForEach(PhysicsWorld.Quality.allCases, id: \.self) { quality in
                    PhysicsChip(title: quality.title, isChosen: world.quality == quality) { change { $0.apply(quality) } }
                        .help(quality.line)
                        .accessibilityIdentifier("macpoly.physics.quality.\(quality.title.lowercased())")
                }
            }
            StudioHint(world.quality?.line ?? "Custom: \(world.substeps) steps a frame, \(world.iterations) passes a step.")
            if let joints = editor.snapshot.physics?.joints, !joints.isEmpty {
                Divider()
                caption("All Joints")
                PhysicsJointList(editor: editor, joints: joints)
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold))
    }
}
