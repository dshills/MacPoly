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

## Bakes and the timeline

`SceneFrames.swift` in `Sources/PolyCore` holds the one rule for which frames a scene plays. Playback, the timeline, new clips, tools and scripts all use it.

- Without a clip, a scene plays two seconds from frame 0, and all of its smoke and fire before and after them, baked or not.
- A new volume makes an untouched clip as long as its bake, in the same undo step. Untouched means two seconds, without keys, strips or markers.
- Any other clip stays as it is. The bake then begins and ends with it, and is never longer than usual. In the app, a button beside the message then makes both as long as usual, without moving a key. Someone who names frames in a tool or script gets those, and the answer says which part does not play.
- Particles are made as long as the timeline, or as long as a physics run when there is no clip, and playback then reaches their last birth. Named frames stay here too, with a note.
- A physics run writes a clip that covers the whole run, so it always fits.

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

These historical measurements cover 120 frames in a release build on an M4 Pro. The first 96³ smoke bake used an earlier build on a quieter machine. The other measurements include background work.

| Cells | Kind | Bake time | Stored size |
| --- | --- | --- | --- |
| 96 × 96 × 96 | smoke | 30 s | 126 MB |
| 64 × 64 × 64 | smoke | 20 s | 46 MB |
| 64 × 64 × 64 | fire | 26 s | 64 MB |
| 96 × 96 × 96 | smoke | 38 s | 127 MB |
| 128 × 128 × 128 | smoke | 136 s | 282 MB |

Peak memory was 436 MB for the 96³ bake and about 1.2 GB for the 128³ bake.

A mesh smaller than a cell still counts as one cell. Two walls closer than a cell leave no room for gas between them.

## The foot of small flames

Fine tongues are about as wide as the flame of a candle, so they would end it below in a row of stripes. `VolumeFoot` measures where the flames of a bake begin. When they come from one place less than 2.4 tongues wide to each side, they get a round foot: narrow at the bottom, widest a little above, and free further up. A tongue is a 44th of the longest side of the box wide.

The foot is made when a picture is drawn. So flames of candle size in older projects look closed at the bottom now, without a new bake. Wider fires, several flames in one box, sources that move about, and flames with a `flameDetail` of 0 stay as they were.

## Firelight

With `firelight` above 0, flames light what is around them in the quick views, in Golden Hour and in finished pictures of both engines. The flames keep their looks at any value. Nothing is stored for it: for the quick views, `FireLight` in `Sources/PolyMetal` adds up the light of the frame on screen.

- The flames are cut into three layers of equal light, and each becomes a soft lamp in the middle of its light. Place and strength follow from the bake, so the lamps move and flicker with it. Between two baked frames they are blended.
- What the flames and their smoke hide of their own light is taken off. Real flames are far brighter than a picture can show. So at 1 they throw eight times the light that they are drawn with (`FireLight.strength`), in the color of their hottest part. `glow` changes both. A campfire 1 m tall gives about 1.6 candela.
- Among the flames, light also reaches surfaces that face away from the middle of a lamp, such as the front of a log that leans into a fire. How much follows rays through the flames of a campfire.
- A frame takes about 10 ms to add up, once. The canvas does that for the frame it shows and prepares the rest of the bake in the background. The results stay in memory, never in the project.
- A picture has room for 16 lamps. Those of the scene go first. When fires share what is left, each gets fewer, at least one, and the last ones in the outliner get none. The choice never changes from frame to frame.
- The lamps cast no shadows, so the light also goes through walls. The smoke of the same fire does not see them, because it would show a bright spot.
- On smooth surfaces such as metal and varnish, a highlight of these lamps is as wide as the flames. Up to a roughness of 0.15 it has only the light that the flames are drawn with, and from 0.45 on all of it, as in Realistic rendering. So a polished pot shows a soft glow where Realistic shows a mirrored flame. At roughnesses around 0.3 the middle of that glow is a quarter to a third darker than in Realistic. The sun and other lamps keep their highlights.
- Realistic rendering leaves them out. Its rays meet the flames themselves, which gives soft shadows. Rays that a rough surface sends out find the stronger light. Rays from the camera, and those from mirrors and clear glass, find the flames as they are drawn. At 0 all rays do.
- Large, thick or wild fires light their surroundings too little in the quick views, because the lamps count the light that smoke scatters on only roughly. Around a flame 0.9 m tall the ground is 5 to 11 percent too dark, around one twice as large 12 to 24, and 27 at the worst spot found. Around a very wild campfire it is 21 to 35.
- Undersides near a fire are darker than in Realistic, because no light comes back from the ground. On the logs of a campfire at night, wood that faces up gains as much light as in Realistic. For wood that faces down that holds on average only: spots close to the flames are too bright, and most of the rest is too dark.

A new fire has 1. A fire from an older project has none, and looks as before.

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

## Smoke or fire to a mesh

**Make a Mesh** on the bake card, **Smoke or Fire to Mesh** in the command search, or the agent tool `volume_convert`. The frame on screen counts, also between two baked frames.

- **Keep** is the share of the smoke that ends up inside the mesh. The level that belongs to it is worked out from the smoke itself, so 85% means the same for thin and for thick smoke.
- **Smoothness** softens the smoke first, and **Detail** is the number of cells along the longest side.
- Fire uses its flames. If none are left at that frame, it uses its smoke.
- The mesh is always closed, also where the smoke touches its box. Parts smaller than a two-hundredth of the largest one are left out.

`pg_volume_surface` finds the level and uses the surface builder of Voxel Remesh. The smoke stays in the project, hidden.

## A mesh to fog

**Turn into Fog** beside Triangle Budget, **Mesh to Fog** in the command search, or `volume_convert`. All selected meshes become one fog, as they look at this frame, with their pose and modifiers.

`pg_volume_fill` counts along rays on three axes how often each goes in and out, and two of the three have to agree. So parts may overlap and have small gaps. Open sheets become a thin layer. **Softness** then blurs the outline.

The shape is stored in the format below, as one frame, and `FogShape.isShaped` says that it counts. It multiplies the height, patches and drift of the fog, which can still change at any time. **Fill the Box** lets go of the shape. Files with such fog need reader 1.17.0 and carry the feature `shaped-fog.v1`.
