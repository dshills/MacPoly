# Motion and effects: animation editing, volumes, curves, particles, compositing

## Goal

An artist who knows Blender can do these jobs in MacPoly without going back: shape motion by dragging keys and curves, put smoke, fire and fog in a shot, draw and edit curves, emit and break things, and finish the picture with nodes. The baseline is the commit on main that this branch starts building from, after the artist tools, physics and material nodes have merged. Record its hash here when building starts.

## Shared rules

The shared rules of `ARTIST_TOOLS_SPEC.md` apply, with these changes and additions.

- **Native data.** Each feature has its own name in `PackageFeatures.swift` with minimum reader `1.16.0`: `animation-editing.v1`, `scene-volumes.v1`, `curve-tools.v1`, `particles.v1`, `composite-canvas.v1`. A project without it is written byte for byte as before.
- **Same pixels.** A project that uses none of this renders the same raster pixels as the baseline, and varies no more than the baseline does with the path tracer.
- **Targets are not measurements.** Report the measured time, the asset and the build for each timing rule, also when it misses.

## Where the features meet

- **Names.** The animation editor's edit type is `KeyCurveEdit` in `AnimationCurveEditing.swift`. `CurveEdit` and `CurveEditing.swift` belong to curve objects.
- **Shot camera.** `shotCamera(clipID:tick:)` from ANIM decides the camera everywhere. Compositing sources without a chosen camera use it.
- **Motion blur.** COMP-09 brings blur of cameras and objects to images, movies and delivery through `TemporalTransport`. COMP owns that file. ANIM needs a camera argument there and PART a faster lookup, and both hand those small changes to COMP.
- **Path tracer.** VOL owns the shaders, `TracerPipelines` and `CPUPathTracer`. COMP owns the resolve step and tile reading in `MetalPathTracer.swift`.
- **Smoke in passes.** The depth, normal and mask passes describe surfaces and ignore volumes. The interface says so.
- **Forces.** `ForceField` belongs to PART. Smoke does not react to force fields in this round.
- **Physics digest.** ANIM leaves markers out of it. PART adds fields and bonds only when a scene has them. PART makes both edits.
- **Scene evaluation.** `SceneEvaluator.swift` gets one separate block each from ANIM, VOL and PART.

## Requirements

### ANIM: hands-on animation editing

- **ANIM-01 Keys.** Click, Shift-click and box select across rows. Drag to move, or drag a selection edge to scale time. Snaps to frames; Command allows subframes. Escape restores. One drag is one undo step. Collisions are shown before release and replace only unselected keys. At 200 rows and 20,000 keys, a drag step takes at most 16 ms CPU at p95.
- **ANIM-02 Curves.** Show and edit up to 64 tracks together, with per-axis visibility, zoom, pan, frame all/selected, and optional normalized view. Drag keys in time and value, and both tangent handles per axis. Handles stay aligned; Option breaks them. Rotation shows as degrees: keys drag, handles are absent, and the editor says why.
- **ANIM-03 Camera markers.** Add, name, drag and delete markers on the ruler. A marker can hold a camera. From its tick that camera is used in shot view, preview, stills, sequences, movies, delivery, tiles and CLI. An explicitly chosen camera or delivery cut wins. Before the first camera marker, the active camera is used. A shutter never mixes two cameras. Deleting a camera clears its markers.
- **ANIM-04 Clipboard.** Copy, cut, paste at playhead, duplicate and delete keys, up to 20,000. Paste goes to the same channels, or to one selected object with matching channels. Skipped channels are named.
- **ANIM-05 Every channel.** Object, light, camera, bone, shape weight and property curves use the same editors. Pose mode can show only selected bones. Locked objects refuse edits.
- **ANIM-06 Strips.** Drag strips in time and between layers, trim, set fades on corners, split, duplicate, mute and solo. Overlaps are allowed. Edit Keys opens the source, maps the playhead, and shows a "Only this strip plays" banner with Done.
- **ANIM-07 Easing.** Per segment: Sine, Cubic, Back, Bounce, Elastic; in, out or both. Works on rotation, including overshoot.
- **ANIM-08 Modifiers.** Editable, reorderable list: scale/offset, limit, wave, plus seeded noise and stepped time. Extrapolation adds Continue Slope and Cycle with Offset. Rotation takes only stepped time, Constant, Cycle and Ping-Pong.
- **ANIM-09 Physics results.** Solved clips are read-only in the key editors, because a new run replaces them. Offer Edit Source Animation and Make Editable Copy. The copy says cloth motion stays with the original. Marker edits on a result also update its source.
- **ANIM-10 Exchange and automation.** GLB, FBX and USD bake new curves. GLB, FBX, USD and `.blend` name lost camera switching. Plain markers no longer force `.blend` sampling. MCP covers every edit.

### VOL: smoke, fire and fog

- **VOL-01 Object.** Add offers Smoke, Fire and Fog. Each is a scene object with a box of 0.1–100 m per side. Six face handles resize it on the canvas, with exact fields in the inspector. Clicking its outline selects it. One undo step per drag.
- **VOL-02 Rendering.** Viewport, raster, both path tracers and movies show scattering, absorption and fire glow, hidden correctly behind opaque surfaces. Up to 8 visible volumes. In a uniform box, transmittance matches exp(−σd) within 1 % in raster and within 3 standard errors in both tracers.
- **VOL-03 Light.** Volumes shadow themselves and surfaces, and objects cut shafts through them. Path tracers do this for every light kind. Raster does it for the shadow-casting directional light; other lights scatter without shafts, and the inspector says so.
- **VOL-04 No change without volumes.** Bundled examples give identical raster pixels. Path tracer variation stays within the baseline's. The unmodified pipelines run, and median frame time stays within 2 %.
- **VOL-05 Emitters and obstacles.** Up to 16 of each, picked on the canvas or from a list. Moving, turning and deforming meshes work. Open meshes act as thin shells. A missing object is named.
- **VOL-06 Bake.** Runs off the main thread with progress, and stops within 0.5 s of Cancel, keeping the previous result. Two runs, with 1 or many threads, give identical bytes. Target: 96³, 120 frames in 60 s in Release on this Mac.
- **VOL-07 Playback.** Follows the timeline at whole and fractional frames, holding the end frames. Status is never baked, current or out of date. Look changes (density, color, glow) need no new bake.
- **VOL-08 Fog.** Needs no bake: uniform or height falloff, soft edges, optional drifting noise.
- **VOL-09 Storage and limits.** At most 2,097,152 cells, 256 per side, 2,000 frames and 1 GiB of baked data per project. The estimate shows before baking. Results survive save, reopen, recovery and library copy. Damaged data is refused without losing the scene.
- **VOL-10 Automation and exchange.** MCP adds, edits, bakes, inspects and clears volumes. Every exporter names the loss.

### CURVE: drawing and editing curves

- **CURVE-01 Edit mode.** Tab on a curve shows its points, handles and path instead of the tube cage. Click, Shift-click, box and Select All work. Move, Rotate, Scale, G/R/S, axis locks, typed numbers, snapping, Soft Select and pivots act on points and handles. One drag is one undo step. Escape restores the exact source.
- **CURVE-02 Draw.** Draw by clicking points (drag pulls handles) or freehand, on the surface under the pointer with an offset, or on the ground, view or a chosen axis plane. Freehand is fitted to Bézier within a set tolerance (default 4 screen points), keeps corners, and can map pen pressure to radius. Return finishes, Escape cancels, clicking the first point closes. The result is a new object or continues the selected end.
- **CURVE-03 Point edits.** Extrude an end, insert on a segment, delete, split, join two ends (also of two curves), close, open and reverse. Inserting into a poly or Bézier curve moves its path by at most 1e-9 m. Split makes a second object, because one source is one spline. Refusals state a reason.
- **CURVE-04 Handles.** Free, Aligned, Smooth and Straight, per handle. Smooth and Straight follow when neighbours move. Existing curves keep their shape.
- **CURVE-05 Radius and tilt.** A ring on the active point changes radius when its edge is dragged and tilt when its knob is dragged, for all selected points. Option-S and Control-T do the same by key. Exact fields remain.
- **CURVE-06 Profile and taper.** Round, ready-made shapes, a shape drawn on a small pad, or another curve object. Start and end taper drag on the canvas. A linked profile updates its users within the same command. Deleting its source keeps the last shape.
- **CURVE-07 Live users.** Modifiers, arrays, nodes, Spline IK and Follow Curve update during a drag. Text can link to a curve object. A user that cannot rebuild keeps its last good mesh and is named.
- **CURVE-08 Speed.** At most 16 ms CPU at p95 per drag step in Release, on a 200-point Bézier with resolution 12 and 12 sides (about 29,000 vertices). Above a measured size the preview uses fewer samples. Release commits full detail.
- **CURVE-09 Files and MCP.** Save and reopen is exact, and unused features leave bytes unchanged. `curve_edit` and `curve_draw` cover the above.
- **CURVE-10 Lattice (small).** Lattice points drag on the canvas with the same tools.

### PART: particles, forces and shattering

- **PART-01 Emit.** Any mesh emits from faces, points or volume (closed meshes), by rate or burst, between two frames. Birth places follow the moving, deforming evaluated surface, weighted by area. Up to 100,000 alive per emitter, 250,000 per scene.
- **PART-02 Look.** Particles are a built-in ball, chosen objects or a collection (at most 64 sources), with their materials. Speed, spread, inherited motion, life, size and turn each have a variation. Size, color and opacity have curves over life. Changing one setting does not reshuffle the others.
- **PART-03 Deterministic.** Frame N is bit-identical whether played, scrubbed, rendered alone or solved on any thread count. Whole and fractional frames work.
- **PART-04 Forces.** Wind, vortex, attraction and turbulence are scene objects with strength, radius and falloff, placed with Move and Rotate and drawn on the canvas, never in renders. They affect particles, rigid bodies, cloth and soft bodies, each switchable. Without fields, physics results and digests are unchanged.
- **PART-05 Bounce.** Particles bounce, slide, stick or die on physics obstacles, solved rigid bodies and the floor, with friction. None pass a 2 cm wall at 50 m/s. Particles push nothing.
- **PART-06 Shatter.** A closed mesh of up to 200,000 triangles becomes 2 to 500 closed pieces, evenly or denser around a picked point, with an inside material. Volumes sum within 0.1 %. Open meshes are refused with a remedy. One undo step; the original is hidden, not deleted.
- **PART-07 Hold until hit.** Pieces are rigid bodies bonded to their neighbours, asleep until touched. One Strength slider sets breaking force per shared area. Bonded pieces fall as one.
- **PART-08 Speed (Release).**
  - 20,000 particles, 240 frames: 1 s free, 10 s bouncing on 50,000 triangles.
  - 100,000 free: 6 s.
  - Showing a solved frame, p95: 4 ms at 20,000, 16 ms at 100,000.
  - 100 pieces from 20,000 triangles: 2 s. 200 bonded pieces over 120 frames: 15 s.
  - Cache at most 512 MB. Cancel within 0.5 s.
- **PART-09 Output.** Raster and path tracer use instancing. Blur and vectors work through `TemporalTransport`. USD carries motion as a time-sampled PointInstancer up to 10,000 particles. Other formats carry the chosen frame where they support placements and name the lost motion. Pieces export as ordinary keyed objects.
- **PART-10 Controls.** Particles, Force and Shatter sections, Add panel entries and MCP tools. The canvas shows solving progress.

### COMP: compositing canvas

- **COMP-01 Same picture everywhere.** A graph has a "Use in renders" switch, off for existing projects. When on, image, PNG sequence, movie, Render Preview, delivery and CLI use it. The graph runs on linear light before the existing resolve step. Render → Output gives the same bytes as no graph, in Quick and Realistic. Off gives baseline bytes.
- **COMP-02 Canvas.** Render has a Compositing button that opens the shared canvas under the picture, or with the picture behind it. Add, search, wire, drop on empty space, duplicate, mute, tidy and list mode work as in material nodes. Each edit is one undo step. Unconnected inputs are allowed: an effect passes its image through, and a missing mask means everywhere. Moving a card recomputes nothing.
- **COMP-03 Controls.** Every operation has plain names, sliders, color wells, curves and pickers. No JSON on screen. Old graphs open and stay editable.
- **COMP-04 Live result.** Any output can be shown, including depth, normals and masks in readable colors. On a 10-node graph at 960 × 540, a slider step shows in at most 50 ms at p95, and the main thread uses at most 16 ms. Full size follows after 350 ms. Rendering repeats only when the scene or a source changes.
- **COMP-05 Sources.** Render (scene, view layer, camera, frame offset), its passes and custom passes, project pictures, and object or material masks picked by name or by clicking the picture. Masks follow renames and use at least 8 coverage samples. At most 8 render sources. Quick offers color and depth; other passes say "Needs Realistic".
- **COMP-06 Operations this round.** Color Balance, Hue and Saturation, Brightness and Contrast, Curves, Color Ramp, Blend with mask (PaintBlend modes), Sharpen, Vignette, Lens (distortion and fringing), Glare (bloom, streaks, star), Defocus from depth (round, radius to 64), Green Screen and Brightness Key, Combine Masks, Grow/Shrink/Soften Mask, Separate and Combine Channels, Film Grain. CPU and Metal agree within 1e-4 relative error, except grain, which is seeded per frame.
- **COMP-07 Ready looks.** At least 8, shown on the user's own render: Soft Glow, Cinema, Crisp, Noir, Dreamy, Depth Haze, Shallow Focus, Object in Color. Each is an ordinary graph.
- **COMP-08 Any size.** Pixel settings scale with render size. A look at 960 × 540 and 1920 × 1080 matches within 2% mean difference after downsampling.
- **COMP-09 Render extras.** Motion blur (off, or shutter 0.1 to 1) works for camera and objects in images, movies and delivery. Render Region applies to preview and stills. Quick explains why blur is unavailable.
- **COMP-10 Automation and files.** MCP can list operations, build, edit, apply a look, switch on and render a node. Export names the graph as not carried, as today.

The compositing graph becomes the only compositing editor. The seven-effect sheet leaves the screen, while its pipeline, both MCP tools and the `legacyGrade` operation keep working and keep their results.

## Out of scope

- **ANIM** sculpting into shape keys, sound on the animation timeline, separate key times for X, Y and Z, `.blend` camera markers (named as a loss).
- **VOL** liquids beyond the existing tank, GPU solving, smoke pushing objects, keyed volume settings, blur of volumes, VDB import into the scene.
- **CURVE** several splines in one object, profiles with holes, animated points, live loft sections, curve objects in `.blend`.
- **PART** particles pushing bodies or each other, trails, keyed emitter settings, bouncing on cloth, shattering during a run, converting the old presets.
- **COMP** tracking nodes, lens dirt, inpainting, node groups, movie files as sources, a noise threshold, storing Realistic settings in the project.

The CPU path tracer ignores height fog at the baseline. Correcting that would change existing pictures, so it is not part of this round.

## Acceptance

1. Unit tests cover each requirement that can be tested without the screen, including a failure case for each.
2. All non-UI test bundles pass on the combined branch, and the UI test bundle compiles.
3. Off-screen interface pictures of each new control are reviewed in dark and light.
4. All bundled examples meet the "Same pixels" rule.
5. One combined project uses all five features, survives save and reopen, renders as a movie, and exports.
6. UI tests for the new tools run on the laptop, not on this Mac.
