# Smoke and fire: baking

This page covers the bake: what goes in, how the gas is solved, and how the result is stored. The box, its look and fog are part of the scene model in `Sources/PolyCore/SceneVolume.swift`.

## What a bake reads

- The gas settings, the size of the box and its place on each frame.
- Up to 16 emitters and 16 obstacles that are switched on. They must be mesh objects of the selected scene. Their shape is the evaluated one, after modifiers, bones, shape keys and solved cloth. Hidden objects count as well.
- The active clip, which also sets the frame rate. Without a clip a bake runs at 24 frames per second.

A mesh whose edges all join up fills its inside. Any other mesh is a thin shell: an open emitter gives off smoke at its surface, and an open obstacle is a wall one cell thick that nothing passes. If a mesh gets other faces from one frame to the next, it has no speed during that frame.

`VolumeRun.problems` names what stops a bake, including a missing emitter or obstacle by its last name.

## When a bake is out of date

A bake keeps a SHA-256 digest of its inputs. Objects count by their place in the two lists, their shape and their motion as seen from the box. IDs, names, the place of the box in the world and everything about its look are left out. So a duplicate, a library copy, a renamed emitter or a new color keeps the bake, and a moved emitter, another mesh or another gas setting makes it out of date. An old bake still plays until a new one replaces it.

## Solver

`pg_gas.cpp` holds the grid and `VolumeSolver.swift` drives it on the CPU.

- Speeds sit on cell faces, in metres per second along the axes of the box. Cells need not be cubes. The size of a cell comes from the scale of the box on the first frame.
- A frame is cut into 1 to 32 steps, so that gas crosses about two cells per step and moving meshes about one. Fast gas is held to 16 steps.
- One step adds smoke, heat and fuel, applies rise, weight, swirl and turbulence, makes the flow free of divergence, then carries speeds and gas along with a corrected two-way trace. Traces stop in front of obstacles.
- Pressure is solved by red-black over-relaxation until no cell gains or loses more than a thousandth of its gas in the step, or for 160 rounds.
- An open side has no pressure and lets clean air in. Nothing crosses a closed side. A pocket with no way out gets as much gas as it loses.
- Fuel burns where the heat is above 0.05. It turns into heat, flame and a little smoke. Heat, fuel and flame run from 0 to 1, density to 64.

Each pass writes only its own cells and reads only what an earlier pass finished. The result has the same bytes for every number of threads. Cancel is checked before every slice of work, and a cancelled bake leaves the previous one in place.

Frame *k* of a bake shows the gas after *k* frames, so the first frame is empty.

## Room at the sides

Gas that leaves the box is gone, and it fades out in front of open sides. When much of it is cut off there, the panel offers a larger box. It asks only when gas at an open side, other than the top, stays denser than 35 percent of what the densest gas of the bake usually is, for half a second on end.

This is a cautious guess. It stays quiet for ordinary boxes, so it also misses some that are too narrow, above all thin smoke from a flat, wide source. If smoke or fire looks cut off, make the box larger yourself.

## Limits

2,097,152 cells, 256 along a side, 2,000 frames, 480 MiB for one bake and 1 GiB for all bakes of a project. One bake has to fit into the undo history, which holds 512 MiB. `VolumeRun.estimate` gives the largest size a bake can have before it starts. Empty blocks are not stored, so most bakes are far smaller. A bake that outgrows the room left in the project stops with a message.

On an M4 Pro a bake of 96 × 96 × 96 cells and 120 frames took 30 seconds in a release build and used 436 MB of memory at most.

A mesh smaller than a cell still counts as one cell. Two walls closer than a cell leave no room for gas between them.

## Format

All numbers are little-endian.

| Offset | Type | Content |
| --- | --- | --- |
| 0 | 4 bytes | `MPVB` |
| 4 | u16 | version, 1 |
| 6 | u16 | 0 |
| 8 | 3 × u32 | cells along x, y and z |
| 20 | u32 | number of frames |
| 24 | i64 | first frame |
| 32 | f64 | frames per second |
| 40 | u64 | size of the whole bake |
| 48 | 32 bytes | digest of the inputs |
| 80 | 2 × u64 per frame | offset and size of each frame |

The frames follow without gaps. A frame is a bit mask with one bit for each block of 8 × 8 × 8 cells, then 2,048 bytes for each block whose bit is set. Blocks and cells run along x, then y, then z. A cell has 4 bytes: density as a half float, heat and flame as bytes from 0 to 1. Cells beyond the edge of the grid are 0.

Reading checks every size, offset, mask and density before anything is used. A damaged bake is refused with a reason.
