# Physics: collisions, joints, cloth and soft bodies

## Goal

An artist who knows Blender's rigid body, cloth and soft body tools can drop, stack, hang, hinge, break and drape things in MacPoly, play the result on the timeline and render it. The baseline is git commit `19aabc83`.

## Design

- The document stores settings (`SceneObject.physics`, `DocumentSnapshot.physics`) and one result: a clip with solved keys and `meshMotions` for deforming meshes. Types are in `Sources/PolyCore/Physics.swift` and `MeshMotion.swift`.
- `PhysicsRun` in PolyEvaluation is the only entry point for the app, MCP and CLI. The engine parts meet at `Sources/PolyEvaluation/Physics/PhysicsContracts.swift`.
- Each frame solves rigid bodies first, then cloth and soft bodies against the moving solids. Cloth does not push solids.
- The existing Simulation Cache window, `SolidSolver`, fluids and their MCP tools keep working and keep their results.

## Shared rules

- **Native data.** Feature name `physics.v1`, minimum reader `1.15.0`. A project without physics is written byte for byte as before. Every change is one document command and one undo step.
- **Deterministic.** The same document gives the same result on every run, whatever the number of threads.
- **No silent loss.** Exporters carry the result or name the loss.
- **Interface.** `INTERFACE_SPEC.md` applies: plain words, tooltips, accessibility labels and identifiers, shared Studio components. A control that cannot be used says why.
- **Automation.** What an artist can do is also available through MCP.
- **Limits.** Bound sizes and counts, check cancellation, stay off the main thread, and leave the document unchanged on failure.

## Requirements

### COL: collision shapes

- **COL-01** Box, sphere, capsule, cylinder and hull (at most 128 points) for moving bodies, exact triangles for obstacles, shapes joined from the Game Asset section, and an endless floor. Shapes follow the object's evaluated mesh and scale, including non-uniform and mirrored scale.
- **COL-02** Every pair gives contact manifolds with stable features, correct depth and a normal within 1 degree of the exact one on known cases.
- **COL-03** Center of mass, volume and inertia match the closed formulas for primitives within 0.1 % and for a joined body within 1 %.
- **COL-04** Closest point and moving sphere queries for cloth, on every shape. Meshes of 200,000 triangles answer through a tree.

### DYN: rigid bodies

- **DYN-01** A stack of ten boxes stands for ten seconds with less than 1 cm of drift. A box rests on a slope below its friction angle and slides above it.
- **DYN-02** A body moving at 100 m/s does not pass through a wall 2 cm thick at default settings.
- **DYN-03** Resting groups fall asleep and wake when touched. Bodies may start asleep.
- **DYN-04** Obstacles that move or turn with keys push and carry bodies. A body follows its keys until its release frame and keeps its velocity.
- **DYN-05** 500 boxes over 120 frames solve in at most 15 s in a Release build on this Mac.

### JNT: joints

- **JNT-01** Fixed, hinge, ball, slider, spring and distance joints between two bodies, or a body and the world. After five seconds under gravity a chain of ten links has drifted apart by less than 1 % of its length.
- **JNT-02** Limits on hinge, ball, slider and distance. Motors on hinge and slider, with a greatest torque or force.
- **JNT-03** A joint breaks for the rest of the run when its force passes the breaking force.
- **JNT-04** Joined bodies do not collide with each other unless that is switched on.

### SOFT: cloth and soft bodies

- **SOFT-01** Stretch, shear and bend stiffness that depend little on the number of steps, air drag with wind, and six fabric presets.
- **SOFT-02** Cloth collides with every collision shape, including moving and turning ones, with friction, and does not pass through a sheet or a corner at default settings on the test scenes.
- **SOFT-03** Self-collision between points and triangles keeps two folded layers apart.
- **SOFT-04** Pinned points hold still, follow the cloth's own keys, or follow another object.
- **SOFT-05** A soft body on a closed mesh keeps its volume within 5 % at rest on the floor and can be inflated. An open mesh gives a clear message.
- **SOFT-06** A cloth of 5,000 points over 120 frames solves in at most 20 s in a Release build on this Mac.

### RUN: running and playing

- **RUN-01** A run reads every enabled object, samples the source clip including parents and constraints, and gives one clip and the mesh motions. Tracks of the source clip that physics does not replace keep playing. Parented bodies are solved in world space and written in local space.
- **RUN-02** The evaluator plays mesh motion in the viewport, renders, movies and exports, at whole and fractional frames, before shape keys, skinning and modifiers. If the mesh was edited since, it shows the mesh as authored and gives a diagnostic.
- **RUN-03** Status tells an empty scene, one that was never run, a current result and one that is out of date. A change that cannot affect physics, such as a material, does not make the result out of date.
- **RUN-04** Runs report progress, stop within half a second of cancelling, and name the object and the remedy when they fail.

### FILE: saving and exchange

- **FILE-01** Settings, joints, result and mesh motions survive save, reopen, autosave recovery and copying between projects with a linked library. Damaged files are refused with a message.
- **FILE-02** GLB, FBX and USD carry the solved keys. Mesh motion is carried where the format and the present exporter allow, or named as a loss. `.blend` names what stays behind.

### UI: controls

- **UI-01** A Physics section on the inspector's Object tab. One click makes the selection fall, stay as an obstacle, become cloth or become soft. The settings that matter come first and the rest is one disclosure away. Several selected objects change together.
- **UI-02** Simulate, with progress and Cancel, is in the section and in the Animate workspace. Finishing plays the result. An out-of-date result says so and offers Update. Remove Result brings the authored animation back.
- **UI-03** Joints are added between the two selected objects, or one object and the world, listed, renamed and edited in the section.
- **UI-04** Selected bodies show their collision shape on the canvas. Joints show a symbol for their kind with axis and limits, can be clicked, and can be moved and turned with the Move and Rotate tools.
- **UI-05** Cloth points are pinned from the selection in Edit mode and shown on the canvas.
- **UI-06** Scene settings (gravity, wind, floor, frames, quality) have their own section.
- **UI-07** Overlays never appear in renders or exports.

### AUTO: automation

- **AUTO-01** MCP tools set object physics, joints and scene settings, run, inspect and remove a result. The two existing physics tools keep their arguments and results.
- **AUTO-02** The command line runs physics on a project and saves it.

## Out of scope

Fluids, shattering, vehicles and ragdoll generators, cloth pushing solids, tearing, GPU solving, and keyed joint or physics settings.

## Acceptance

1. Unit tests cover each requirement that can be tested without the screen, including a failure case.
2. All non-UI test bundles pass on the combined branch, and the UI test bundle compiles.
3. Off-screen pictures of the new controls are reviewed in dark and light.
4. All bundled examples render the same pixels as at the baseline with the raster renderer.
5. One project with a stack, a hinged door with a motor, a chain, a flag and a soft ball is simulated, saved, reopened, rendered as a movie and exported.
6. UI tests for the new controls run on a free Mac.
