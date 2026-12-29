# Blender 5.3 project migration

This profile covers the 64-bit little-endian Blender 5.3 block layout 01 observed in build `02f0899d78e3`. The reader checks the file header, block lengths, schema digest, SDNA field sizes and scoped address references. Unknown layouts and versions stop with an explicit diagnostic. MacPoly uses no Blender runtime or Python code for this route.

Choose **Inspect Blender Project** to examine the first 1,000 resources and any known conversion losses. The original stays read-only. Save a separate native document or edit one of the first 2,000 supported controls in a sibling or explicitly remapped Blender copy. The CLI reports the complete inventory within the file budget and accepts multiple changes at once. Relative links remain in the Blender copy, as do scripts and other unsupported content. Use an isolated Blender session with auto-execution disabled when inspecting an untrusted copy.

## Linked objects and meshes

[Inspect the Blender project](PARITY_BLEND_INSPECT.md) before converting. The native review, CLI, MCP and Python read link names from the source file without opening the referenced library. A library folder grant covers direct armature rest data and supported static material values. It does not import linked geometry.

| What Blender links | What happens on conversion |
| --- | --- |
| An entire object | The review names the object and its library when available. Linked geometry and any custom normals stay in Blender. With other local content, an approved conversion can succeed without the linked object. A linked armature can supply rest data with a folder grant. |
| A collection instanced by a local object | The review names the object, collection and available library ID. An empty that displays the collection converts to an empty. Its instanced geometry and any custom normals stay in Blender, even with a folder grant. |
| Mesh data used by a local object | The review names the local user and linked mesh. Conversion stops even with loss approval and a folder grant. Make the mesh local in Blender and inspect the new file before converting again. |

An external object reference can identify the object without revealing its type, mesh name or normal data. A warning about possible omitted geometry does not mean inspection found custom normals inside the library.

## Custom split normals

When Blender 5.3 stores custom split normals on a mesh, the [inspection and conversion routes](PARITY_BLEND_INSPECT.md) now name that mesh once, even if several objects share it. Conversion needs loss approval. MacPoly recalculates shading normals from the geometry, smooth faces and sharp edges. Keep the original Blender file to preserve artist-authored corner directions. A UV layer named `custom_normal` does not trigger the warning.

The [shared-slot probe](#editing-a-shared-material-after-export) also tests an animated two-triangle panel with two linked materials, one local material and explicit empty overrides. It assigns the first triangle the unit direction (0, 0.6, 0.8) and the other (0.6, 0, 0.8). Blender 5.3.0 reopened the source within 0.000033 of those directions. After approved conversion and export, all six corners pointed along (0, 0, 1), a 36.87° difference from the intended directions. Repainting and reopening preserved each object's expected assignment and motion. The largest position error against the specified linear motion was below 0.00000004 m across 25 samples. A separate smooth panel converted without approval. Adding only custom split normals required approval and refusal left no package.

## Materials and packed images

Every material becomes a Principled node tree, and the same patterns are read back:

| MacPoly | Blender nodes |
|---|---|
| Base color image × tint | Image Texture → Mix (Multiply) → Base Color |
| Occlusion (red) with strength | Mix (Multiply, Factor = strength) on Base Color, labeled Occlusion |
| Roughness (green) and metallic (blue) × factors | Image Texture → Separate Color → Math (Multiply). An ORM image stays one image. |
| Normal map and strength | Normal Map (tangent space, named UV map, DirectX convention, Strength) |
| Emission image × color | Mix (Multiply) → Emission Color. Values above 1 go to Emission Strength. |
| Opacity | Image Alpha → Math → Alpha, with a threshold for cutouts and Blended rendering for transparency |

Color images use sRGB. All others use Non-Color. Separate UV maps, repeat, mirror and extend, nearest or linear filtering, UDIM tiles, backface culling and the coat, sheen, transmission, subsurface, anisotropy, IOR and thin film factors also transfer.

MacPoly reads green in a normal map as pointing down the image, which Blender calls DirectX. The writer sets that convention. On import an OpenGL normal map has its green channel inverted, so it looks the same in both programs. Separate roughness and metallic images combine into one PNG on import, and a color image on a scalar input is read by luminance as in Blender. Both changes are reported.

The other formats convert it too. glTF and USD point green up, so MacPoly turns the picture on import and export. A USD file that turns it with a negative scale is read as it is, and so is a GLB whose tangents run down the picture, as in earlier versions of MacPoly. FBX has no rule: MacPoly reads the direction from the relief itself and takes green up when the picture does not show it. FBX files for Unreal point green down, and all others up. A turned picture can be larger than the JPEG it came from.

Pictures with 8 or 16 bits per color keep their depth when they are turned. They are saved as PNG, because saving a JPEG again would roughen the relief.

Projects made with earlier versions, and pictures added by hand, may still hold relief that points up. MacPoly never changes them by itself. When a picture clearly shows it, the Bumps controls say “These bumps look inside out.” with a Turn Around button, which can be undone. Agents check and turn bumps with `material_relief`, and `scene_audit_materials` mentions them. Faint, flat or straight grooved relief does not show its direction, so nothing is said there. Materials made with paint layers or nodes are always right.

**File → Save Blender Scene Copy** and `macpoly blend save` embed the encoded PNG or JPEG bytes unchanged and share identical images across materials. Blender and Python are unnecessary for writing. Each unpack path uses the digest and extension relative to the Blender file. The writer never stores the original image path or fetches external data.

MacPoly names each material setting that has no Principled counterpart: surface patterns, volume density, node programs (their baked maps transfer instead), HDR images, UDIM sets with mixed formats and samplers with different horizontal and vertical wrapping. A Mapping node with a transform is reported on import, because MacPoly materials have no texture transform. Missing or damaged image data prevents publication. Encoded images count toward the 256 MiB file limit. The writer enforces the document's decoded texture memory limit, verifies that each packed image decodes and compares material bindings and image digests after native readback.

`python3 Scripts/Parity/blend_materials.py --output .build/parity/materials.json` bakes each Principled input in Blender and compares it with MacPoly's value at every texel. The largest difference was 0.0043 over 14 channels of four materials, including normals, tint, occlusion, cutout alpha and UDIMs. A copy saved again by Blender read back identically.

`Scripts/packed_blend.py` remains available for stricter verification of the original UV0 profile. Supply `--blender` for an additional independent check of the native stream in background mode. The parity script creates paired images in Blender, verifies shared packed PNG and JPEG bytes, shader links, roughness, metallic, unlinked external images and deterministic output, and runs the direct save with an empty executable search path.

```sh
macpoly blend preflight Study.macpoly
macpoly blend save Study.macpoly Painted.blend --accept-losses
python3 Scripts/packed_blend.py Study.macpoly Checked.blend --accept-losses --blender /Applications/Blender.app/Contents/MacOS/Blender
Scripts/Parity/blend_packed.sh .build/packed-check
```

### Packed texture results

On the local M4 Pro the optimized native save of a single 8 × 8 PNG on the Glaze fixture measured 0.703 ms at `829b896` with no image in the output, then 1.122 ms with the exact PNG and a linked shader. The file grew from 13,691 to 23,782 bytes. Each median covers nine saves after one warmup, including native readback and publication, excluding package load and launch. The prior writer needed an additional Blender process to deliver that texture. That process is outside these timings.

Blender 5.3.0 also reopened the two-material PNG and JPEG fixtures. Each file contained one copy of the original image, connected to both shaders. The external-only input imported without images. The isolated native writer and verification wrapper produced identical bytes.

## Save a new Blender scene

Choose **File → Save Blender Scene Copy** for the open native document. Review the exact blockers or losses before selecting a new filename. This path writes an editable static or animated scene directly. It leaves the MacPoly package untouched.

```sh
macpoly blend preflight Study.macpoly
macpoly blend save Study.macpoly Study.blend --accept-losses
macpoly blend inspect Study.blend
```

For MCP, use `export_blend` with `{}` to review the current scene. A Python script with `tools.run` gets the same report from `scene.tools.export_blend().result`. Inspect the errors, losses and notes with the artist before saving. If the scene changes, repeat the review.

| File → Save Blender Scene Copy | MCP arguments for `export_blend` | Python inside a script |
| --- | --- | --- |
| Review with Keep Poses | `{}` | `scene.tools.export_blend()` |
| Review with Edit Motion | `{"editableMotion":true}` | `scene.tools.export_blend(editable_motion=True)` |
| Accept Losses and Save with Keep Poses | `{"outputPath":"/path/to/Study.blend","acceptLosses":true}` | `scene.tools.export_blend(output_path="Study.blend", accept_losses=True)` |

For Edit Motion, keep the editable option enabled on the save call too. A confined script or a script running with `--preview` can only preflight. Choose a destination outside any MacPoly package. Other scripts need access to the destination folder. The copy is a separate file outside document undo.

After a Debug app build, run `python3 -B Scripts/Parity/blend_surfaces.py`. The probe supplies the native controller's review and filename responses in process. It checks cancellation, loss refusal, the six faces of a cube, identical file bytes through AppKit, stdio MCP and the Python binding, and unchanged package contents. It does not drive the system file picker.

Preflight and save report the same JSON inventory of object, mesh, polygon and material counts, errors, losses and notes. Errors block publication even with `--accept-losses`. Scene settings always differ, so save needs explicit loss acceptance. MacPoly parses the generated stream, rebuilds its meshes and checks correspondence before exclusive publication. Existing destinations are never replaced.

| Authored data | What the new file contains |
| --- | --- |
| Objects | One local scene and collection, empties, parenting, shared meshes with equal slot counts and object-specific material overrides, local translation, quaternion rotation, scale and object visibility. Positions in meters convert from Y-up to Z-up at single precision. |
| Editable meshes | Polygon cages, edges, corner indices, smooth or flat faces, sharp edges, seams, weighted creases, up to eight UV sets including pins and independent active and render links, face slot indices. Ordered stacks can retain boundary-preserving Catmull–Clark, local Mirror and translation-only Array. See [supported settings](#editable-edge-marks-and-uv-pins). |
| Appearance | Principled materials with all five image slots and their factors. See [materials](#materials-and-packed-images). Perspective and orthographic cameras, an active camera, four lamp types and render dimensions. Light energy numbers transfer directly. Photometry, shadow rules and sensor fitting can differ. |
| Losses requiring review | Collection grouping, detail levels, collision shapes, locks, workspace, environment, other render settings, split normals, sculpt masks, unmapped UV flags, color layers, custom shader graphs, drawing, tracking, compositing and editing timelines. |
| Characters | Armatures, skins, poses, shape keys, constraints and their actions. See [characters and constraints](#characters-and-constraints). |
| Animation | The active clip as editable actions for objects, perspective focal lengths, lamp power, rigs and shape weights. Other clips become unassigned actions. See the [motion profile](#object-action-round-trips). |
| Blockers | Evaluation errors, zero or negative animated scale, procedural sources, grooms, live sculpts, linked data, scene layouts, geometry graphs and unsupported modifier stacks. Apply or convert explicitly in a separate document first. There is no implicit evaluated-mesh fallback. |

New files state Blender 5.3's factory values for render, color, bake, EEVEE and tool settings. Files saved by earlier versions left these at zero: opening them worked, but rendering crashed Cycles (missing motion blur shutter curve) and EEVEE (empty light probe pool), and saving them again in Blender did not help. Save such a scene from MacPoly again. Run `python3 Scripts/Parity/blend_render.py --output .build/parity/render.json` after building the tests. It renders the starter scene and a textured scene in Cycles, EEVEE and Workbench with motion blur, bakes, saves from Blender and repeats every step on the saved copy. A factory Blender scene is the control. Each step is its own process and any nonzero exit fails.

The profile limits a scene to 4,096 objects, 1,024 materials, 256 slots per mesh, 500,000 vertices per mesh, 1,000,000 total cage corners and 16 million estimated corners after instancing and subdivision. Object, mesh and material names must be unique within each category and fit 255 UTF-8 bytes. Blender's editable scene retains more data than the current MacPoly import route. Keep the native package for exact archival.

### Editing a shared material after export

A Blender **DATA** slot follows the mesh when you replace its material. An **OBJECT** slot keeps the individual object's assignment, even when it is empty or initially matches the mesh. Within the export limits, converting a Blender file and using **File → Save Blender Scene Copy** or `macpoly blend save` retains these links and the underlying local defaults. The [conversion routes](#inspect-convert-or-edit-an-existing-file) all store the same optional `blendSlotLinksV1` record in the native scene when overrides exist.

Native edits take precedence. Reassigning a slot to a different material from the imported mesh default gives the object its own override. Changes to mesh identity or slot count invalidate that object's stored links and trigger a save warning. A removed default becomes empty. For new scenes and older packages without link records, the first user's assignments supply the mesh defaults and differences on later users become overrides.

Before conversion, `macpoly blend inspect` warns when relative shape keys or imported skin weights can split a shared mesh. After a split, editing one mesh affects only that copy. Inspection lists up to eight unavailable assignments per object with one-based slot numbers, the original DATA or OBJECT link and the material name, then counts any others. An unresolved reference without a name appears as “unknown material”. Deliberately empty slots do not count as unavailable. Without library access the missing assignments become empty and their link flags survive. If every object overrides an unavailable mesh default, inspection lists it once on the mesh. An authorized library folder lets conversion retain that default even while it is hidden. Without the grant, switching an override back to DATA in Blender reveals an empty slot. Review these changes before using `macpoly blend convert` with `--accept-losses`. Without approval a conversion with reported losses leaves no package.

Run `python3 Scripts/Parity/blend_shared_slots.py --output .build/parity/shared-slots.json` after building the Debug CLI, or supply `--cli` for another build. The probe creates a Blender scene with an animated parent, two users of one mesh, three Principled materials and an Array followed by Subdivision on one user. It converts through a saved MacPoly package, rejects a save without approval and reopens the approved copy in Blender. It replaces the first mesh material in both the original and returned scenes, saves separate copies and reopens them. The checks compare both objects' slot links, face assignments, colors and evaluated world positions at 25 times before and after the edit.

With Blender 5.3.0 (`02f0899d78e3`) and the Debug CLI at `1c7252926`, the second object kept Enamel after replacing it with Repaint on the mesh. With per-slot overrides, both users picked up Repaint and the second kept its separate Accent trim. All 1,500 sampled world positions matched exactly before the edit and all 1,500 matched after reopening the edit. Refusing loss approval left no file. This run exercised the CLI and Blender in background mode. The native sheet shares the writer but was not exercised. For current automation coverage see [Save a new Blender scene](#save-a-new-blender-scene).

In the static control on Blender 5.3.0 (`02f0899d78e3`), the earlier writer changed three links. The corrected conversion reported no losses and needed no approval. After repaint and reopen, Left kept its Accent override and took the new Border trim. Right took the new Repaint material and kept its Trim override, which had originally matched the mesh. The probe checks those expected results on the source and returned copy, plus both objects' flags and the two defaults in the saved native package.

The library case uses six faces with distinct slot indices on one mesh. Inspection gave the same three warnings with the library present and offline. It named Left's Green mesh slot 1 and Right's Border and Green object slots 2 and 4. Conversion required approval. Without a library grant, those three assignments became empty. Repainting all six mesh slots changed only Left. Right kept five empty overrides and one local override. The previous writer incorrectly repainted three of those empty slots.

With an explicit `--library-root`, the same test recovered all three missing assignments. The saved package had one shared mesh, twelve correct slots and the exact linear colors for Green (0.125, 0.5, 0.25), Border (0.5, 0.125, 0.75) and Local (0.5, 0.25, 0.125). Both uses of Green shared a single native material. All six Right overrides survived the repaint, including the third slot where the mesh and override were both empty. A separate test kept three different colors for three materials named Green, one local and two from different libraries. Seven refused conversions left no destination, covering missing approval, paths outside the root, absolute paths, a missing file, a symbolic link, a missing material and a procedural shader.

The hidden-default control gives both users OBJECT overrides. Left uses a local Green material and Right has an explicit empty slot. The mesh default is a different Green from a linked library. The probe switches Left to DATA, saves and reopens the edit. On Blender 5.3.0, that edit revealed the library's Green (0.125, 0.5, 0.25) with a folder grant. Without one, the slot stayed empty both with the library present and offline. Right stayed empty in all three cases. Four refusals left no package. They covered an unapproved loss, an authorized but missing library, a missing material and a procedural shader.

### File format and independent evidence

The Swift writer generates a compact SDNA table from its own field declarations and assigns deterministic file-local handles. It ships no Blender startup file, workspace, Blender source code, project template, Python runtime or third-party assets. The native reader accepts the original compact schema and the optics, animation, modifier stack and packed texture revisions alongside the previously qualified full schema and rejects unknown layouts. The verification scripts run Blender separately. Blender 5.3.1 warns **Library file, loading empty scene** for the file without workspace UI. In the tested background reopen with UI loading enabled the active scene and its objects were present and editable. Interactive workspace behavior and other Blender versions remain unqualified.

```sh
python3 Scripts/Parity/blend_save.py --output .build/parity/blend-save.json
```

The Q32 fixture creates a native document with no source Blender project. With executable search disabled, two CLI saves produced identical 15,556-byte files. The probe checks refusal without approval, a mirror modifier with bisect and an existing destination. Only then does it start Blender 5.3.1 build `6dba84d904e6`. Blender found five objects, one six-quad cage shared by two objects, an active UV set, a named material, a camera and a sun. Mesh validation made no repairs. The largest measured vector error across parent placement, transformed point, camera location and camera direction was below 1.4 × 10⁻⁷. Blender translated the shared mesh in Edit Mode, edited a UV, material roughness and the live subdivision level, saved and reopened. Evaluated vertex count changed from 26 to 98. MacPoly inspected and converted both the compact output and Blender's subsequent full-schema save.

## Characters and constraints

MacPoly's skeletons, bindings, shape keys and constraints stay the source of truth. The writer translates them by fixed rules and names every part that has no Blender form.

| MacPoly | Blender | Notes |
| --- | --- | --- |
| Skeleton | Armature object at the origin and armature data | The object folds away again on import unless something uses it. |
| Bind pose | Bone rest matrices | A uniform bind scale moves into the pose. |
| Current rest and pose overrides | Pose channels | |
| Connected joints, collections | Connected bones, bone collections | |
| Skin weights | Vertex groups and an Armature modifier placed first | Dual quaternion skinning maps to Preserve Volume. |
| Locked joints | Locked vertex groups | Not read back. |
| Shape keys | Relative shape keys | Correctives become sampled weights. |
| Child Of, Copy Location, Copy Rotation, Copy Scale, Track To, Limit Location, Limit Rotation | The same constraint | Muted state and influence transfer, including animated Child Of influence. |
| Copy Location with an offset, Orbit, Follow Path, Track To axes that Blender lacks | Sampled motion or a fixed placement | Named per object. |
| Bone constraints with a constant target | The same constraint aimed at an empty named `… (target)` | The empty folds away on import. |
| Inverse kinematics | Solved keys by default, live constraints in Edit Motion | See below. |
| Other clips | Unassigned actions except for sources used by editable strips | The active clip and its editable strip sources read back. |

With **Keep Poses**, the bones carry MacPoly's solution at every frame. Blender's solver moves the tail of the parent bone to the goal. When the parent points at the end joint, the constraint also works live after its sampled keys are deleted. The report says for each constraint whether that holds. The studio robot's arm bones do not point along its arms, so leave IK off there.

These parts do not transfer and the report names them: pose libraries and material animation, bone scale or non-uniform object scale under dual quaternion skinning (the deformation differs), and constraints without a target. A mesh shared by objects with different weights or shape keys is split into one mesh per object.

Before publishing, MacPoly reopens the new bytes and compares placements, skin matrices, shape weights, vertex weights and constraints with the source. A difference stops the save.

```sh
python3 Scripts/Parity/blend_character.py --output .build/parity/character.json
```

The probe writes a constrained, skinned and animated scene. Blender 5.3.0 measures it, saves it again, and MacPoly reopens both files and writes a second copy. It also starts from a character authored in Blender with mixed rotation modes, eased keys, a scaled armature object and one action shared by a mesh and its shape keys. Every value must agree within 2 × 10⁻⁴.

| Largest difference | MacPoly file in Blender | Reopened after a Blender save | Blender-authored character in MacPoly |
| --- | ---: | ---: | ---: |
| Object matrices | 5.9 × 10⁻⁷ | 1.0 × 10⁻⁷ | 2.2 × 10⁻⁸ |
| Deformed vertices | 6.2 × 10⁻⁷ | 9.1 × 10⁻⁸ | 1.8 × 10⁻⁶ |
| Bone matrices | 4.4 × 10⁻⁷ | 1.8 × 10⁻⁷ | 1.7 × 10⁻⁶ |
| Shape key values | 1.7 × 10⁻⁸ | 1.1 × 10⁻⁸ | 3.7 × 10⁻⁸ |
| Vertex weights | 0 | 6.0 × 10⁻⁸ | 0 |

## Edit motion in Blender

Choose **Save Blender Scene Copy → Edit Motion** on a scene with IK or action layers. Use **Keep Poses** for a shot that needs the MacPoly solve. The command line offers the same choice.

```sh
macpoly blend preflight Hand.macpoly --editable-motion
macpoly blend save Hand.macpoly Hand.blend --editable-motion --accept-losses
macpoly blend convert Revised.blend Revised.macpoly --accept-losses
```

- **Reach for a new target.** Move the goal in Blender or move the pole to steer the bend. Full-strength two-bone IK stays live when both bones point at the next joint and there is no tilt, carrier or second solver on the armature. Named goal and pole objects remain linked on return. For a straight chain, a small initial bend lets Blender begin solving. The constraint name includes `[MP bend]`. MacPoly removes the unchanged starting bend on import. An edited joint rotation survives.
- **Retime a move.** Use the active clip's layer editor. Each source action should drive the same armature or the same object's location. In Blender, change a strip's time scale, reverse it or give it a whole number of repeats. Reused actions stay shared. Put overlapping moves on different layers and set the blend-in and blend-out times. Blender's rotation blend and solver can twist the chain differently. Review the shot in both apps.
- **Bring the strips back.** In Blender, push the actions down to enabled NLA tracks, set extrapolation to **Nothing** and leave the active action empty. Use full influence and ordinary fades. Key all three location axes together for an object. Bone channels can use location and quaternion rotation with Replace blending. Keep to one animated owner, an integer frame rate and up to 256 layers and 4,096 strips. Bake drivers, animated influence, other channels, multiple animated actors or unsupported constraints before exchanging the scene.

### Repeat the live-control test

```sh
python3 Scripts/Parity/editable_motion.py --products .build/dd/Build/Products/Debug --output .build/parity/live-reach
```

Point `--products` at the built `PolyExchangeTests.xctest` directory's parent. Choose a fresh output path. The test writes a short animated arm to `Rig.blend`, opens the file in Blender, retimes a strip, moves a key and saves `Edited.blend`. Both scenes become editable MacPoly packages and reopen before measurement. The two tracks share one of their actions between forward and reverse strips. The hand moved 227.4 mm in the Blender 5.3.0 test. Across 49 frames the largest difference between Blender and MacPoly was 0.201 mm at the hand before editing and 0.192 mm after editing. This measures the target and hand positions, without testing skin deformation or bone roll.

Add `--edit-walk` to the same command on Apple silicon with matching Debug libraries and Blender 5.3. A second scene exercises a skinned character with four live hand and foot goals. Blender moves one interior left-hand key 20 mm toward the shoulder along one axis, saves the walk and reads it back. MacPoly imports the original and edited files, then saves and reopens each as an editable package. The comparison checks the key times and values, the four IK bindings and all four endpoint positions over frames 0 through 24 including the closing key. See `edited-walk/summary.json` for per-joint errors and import warnings. The limits are 0.001 mm for goals and 0.5 mm for endpoints.

The prepared walk uses a world-space rig without blinking or shape keys. The comparison covers the four endpoints. Pole angles and stretch settings do not transfer, so knees and elbows may bend differently even when the hands and feet agree.

## Object action round trips

[Open the animated Pendulum scene](milestones/Pendulum.blend) or [inspect the verified matrix errors](milestones/Pendulum-Verification.json). The Blender actions are editable. The native file retains materials, the embedded script and the original clip structure.

```sh
macpoly blend preflight docs/milestones/Pendulum.macpoly
macpoly blend save docs/milestones/Pendulum.macpoly Swing.blend --accept-losses
macpoly blend convert Swing.blend Reopened.macpoly --accept-losses
python3 Scripts/Parity/blend_motion.py --output .build/parity/blend-motion.json
```

The writer accepts integer 1–120 fps with scene bounds between frames 0 and 1,048,574. Each animated object gets a single-slot Blender action with a full-length strip. Its editable curves store local translation, positive scale and quaternion rotation. Translation and scale support constant, linear and cubic keys. Native property curves can carry weighted handles. Group names, clip names and the original rotation key count can change. Native linear rotation follows the shortest spherical arc. Blender normalizes linearly interpolated components, so the writer adds component keys at intervals of at most two degrees. Constant segments keep the jump at the key.

Motion that these curves cannot hold (cycles, layers, drivers, keys closer than Blender stores) is sampled at every frame. The report names the object and the reason. Positions between frames can then differ.

Native conversion resolves each assigned slot, layer, strip and channel bag on the active scene clock. Objects with separate actions play together, including animated children of animated parents. All six Blender Euler orders and fixed-axis angle channels can use constant, linear or Bézier interpolation. Changing the axis itself requires a quaternion bake. The motion probe checks each order against 193 Blender world transforms per object, including a rotated parent and unkeyed components. Quaternion channels must have four normalized components keyed together, with linear segments in one hemisphere or constant jumps. Euler components can have independent key times. The sampler uses the union of their times and holds each component outside its keyed range. Bake simultaneous jumps and smooth movement. Quaternion and axis-angle components still need aligned keys and matching step intervals. The reader tests quarter, half and three-quarter positions against shortest arcs and subdivides above 0.000002 radians of sampled error. This is an approximation with measured sample errors. It does not certify arbitrary trajectories.

For the older single-strip workflow, push the action onto one enabled track with one Replace strip, Hold extrapolation, no active action and no blending. A start offset, positive time scale and reverse playback become editable keys on the scene timeline. Reversal swaps incoming and outgoing Bézier handles. A fractional repeat can end within the first pass or after whole loops. The last pose holds from the exact strip cutoff. Weighted Bézier keys split in time and value so the earlier motion stays intact. For repeats past one full traversal, the first and last values must match on each channel. Key both action bounds on each moving curve. Single-key channels stay constant. MacPoly flattens the track to editable keys, sharing each join and preserving its incoming and outgoing handles. Each copy counts toward the key limits, including the final traversal before clipping. Bake jumps at loop boundaries, trimming, reversed constant jumps, animated strip controls, shape key strips and layered motion first.

For import, use constant extrapolation and positive base scale. Animated children of ordinary object parents can keep their Blender parent inverse. MacPoly inserts a named Parent offset empty above the keyed object. A rotated parent with uneven scale can require two empties so the scale and rotation apply in the right order. The empties stay in the exported hierarchy. Leave them in place while editing the child’s local keys. Bake arbitrary shear and bone or vertex parenting first. Active unsupported object channels, layered strips, drivers, curve modifiers, and animated optical parents with animated children can block conversion. Standalone inactive actions stay in Blender. A perspective camera can have its own [lens action](#animated-zoom). The profile limits source or output motion to 16,384 F-curves, 100,000 keys per curve and 1,000,000 keys total. Resampling stops at 100,000 native rotation keys, depth 18 or insufficient time precision. Compact outputs remain subject to the project-wide file, control count and path budgets.

### Independent motion measurements

The Q32 probe gives the native CLI no executable search path. A separate Blender 5.3.1 process (build `6dba84d904e6`) checks hierarchy, object material assignments, interpolation and world matrices. The scene-only warning described below remains visible. Each error is the maximum over the listed frames and objects.

| Direction | Samples | Largest absolute matrix component difference | Largest world origin distance |
| --- | --- | ---: | ---: |
| [Pendulum](milestones/Pendulum.macpoly) → Blender | 12 bobs × 287 half-frame samples | 4.30 × 10⁻⁷ | 0.46 μm |
| Blender → reopened Pendulum package | 12 × 287 | 4.93 × 10⁻⁷ | 0.51 μm |
| Native cubic parent, rotating hinge and stepped child → Blender | 4 objects × 193 eighth-frame samples | 5.61 × 10⁻⁷ | 0.63 μm |
| Blender-authored Euler and quaternion actions → native | 4 × 193 | 3.35 × 10⁻⁶ | 3.75 μm |
| Same Blender actions → native → Blender | 4 × 193 | 3.16 × 10⁻⁶ | 3.58 μm |

The 109-object Pendulum scene retained the 144-frame sequence, 12 hinge actions, 48 curves and 10,592 scalar keys. In the smaller scene Blender shifted the parent curve by 0.125 m, saved and reopened the file, and MacPoly recovered the shifted motion. Two native writes of the same package were byte-identical. Missing approval and an unsupported Cycles F-curve modifier each left no destination file.

## Animated light power

Animate **Power** on a Blender lamp, convert to MacPoly and edit the light intensity curve. Saving a scene copy writes the power action separately from object motion. Point, sun, spot and rectangular area lights accept step, linear and weighted Bézier keys. Fixed exposure scales both values and tangents. A shared light becomes independent curves.

Use one active unblended lamp action. Bake animated exposure into power and bake light data drivers and NLA strips before converting. Keep power keys and active Bézier handles nonnegative. Color animation, shader nodes and physical falloff differences are outside this comparison.

Run `bash Scripts/Parity/light_power.sh <fresh-directory> <built-products-directory>` on Apple silicon to compare five animated lights through native conversion, Blender export and reimport.

## Animated zoom

Key **Focal Length** on a Blender perspective camera and convert the project. Edit the resulting scalar curve in MacPoly, then save a Blender scene copy. Object transforms and lens keys have separate actions. Key values and Bézier slopes account for sensor fit and aspect ratio, so the numbers can change to retain the same framing. Shared camera data becomes independent curves.

Use one active unblended camera data action with one lens curve, fixed sensor settings and constant extrapolation. Keep lens values and active Bézier handles above 0.1 mm in equivalent horizontal framing. Bake camera drivers or lens NLA strips first. Animated sensor settings, orthographic zoom and other camera data channels are outside the profile.

Run `bash Scripts/Parity/zoom.sh <fresh-directory> <built-products-directory>` on Apple silicon. This measures projection in Blender and compares the imported, saved and reopened versions every eighth of a frame. The compact file has no window layout and can trigger the library warning discussed below.

## Camera and lamp round trips

```sh
python3 Scripts/Parity/blend_optics.py --output .build/parity/blend-optics.json
```

The Q32 probe uses Blender 5.3.1 build `6dba84d904e6` to author a 720 × 1280 scene with three cameras and four lights under a rotated parent. MacPoly converts the file to a native package, saves a new Blender project and converts it again with executable search disabled. The probe reads both native packages. Blender independently measures the original and new scenes with world transforms and `calc_matrix_camera`. Maximum absolute matrix differences were 1.94 × 10⁻⁷ for placement and 4.77 × 10⁻⁷ for projection. RGB, clipping, cone and area dimensions had zero measured differences. Active camera, exposure-adjusted energy, cutoff and shadow flags matched. Conversion refused disk lights, panoramas and missing loss approval.

Blender's own scene-only control, written by `bpy.data.libraries.write`, emitted the same library warning as MacPoly. The probe checks the active camera and seven optical objects in that control too. Neither file carries a window layout.

* MacPoly preserves the local −Z viewing axis and +Y up. Perspective lenses use an equivalent 36 mm horizontal sensor. The 42 mm vertical-fit lens on a 24 mm tall sensor becomes 112 mm in the portrait scene. A 42 mm horizontal-fit lens on a 32 mm wide sensor becomes 47.25 mm. Automatic orthographic scale 7.5 becomes width 4.21875. Output uses explicit horizontal fit. Resolution percentage and pixel aspect convert to square pixels within 16–4096 per dimension. Rounding or clamping can change framing.
* Native intensity folds exposure into energy with `energy × 2^exposure`. Blender spot size maps to twice the outer half-angle and blend to the fractional difference between outer and inner angles. These are parameter comparisons. Rendered illumination, falloff and shadows can differ.
* Lens shift, depth of field, animated data parameters other than perspective focal length and light power, lamp nodes and shared optical data relationships remain outside the profile. Linked optical data can import as placeholders. Use the source file to preserve those details.

## Inspect, convert or edit an existing file

```sh
macpoly blend inspect Stage.blend > stage-inventory.json
macpoly blend convert Stage.blend Stage.macpoly --accept-losses
macpoly blend convert Stage.blend WithRig.macpoly --accept-losses --library-root .
macpoly blend edit Stage.blend changes.json Stage-variation.blend
```

### Convert a linked project

Review the source inventory before accepting losses. In the app use **File → Inspect Blender Project…**. In MCP call `inspect_blend` with the source path. In Python use `scene.tools.inspect_blend(path="Library.blend").result`. These checks leave the project and its libraries untouched.

| Route | Save a separate package with linked material values |
| --- | --- |
| Native | Choose **Convert to MacPoly… → Choose Library Folder…**. Select the folder containing the source and libraries, then **Allow Access**. Choose a fresh `Converted.macpoly` and **Accept Losses and Save**. |
| MCP | Call `convert_blend` with `{"path":"/work/Library.blend","destination":"/work/Converted.macpoly","acceptLosses":true,"libraryRoot":"/work"}`. |
| Python | Call `scene.tools.convert_blend(path="Library.blend", destination="Converted.macpoly", accept_losses=True, library_root=".").result`. |

A script needs `tools.run`, a folder grant covering these paths and a separate script output. Confined scripts and previews cannot publish a conversion. The app opens the new package after a successful save. Cancelling the library decision, folder picker or destination picker stops conversion. For a copy without library access, select **Continue Without Libraries** or omit the library root in automation. Linked material assignments then become empty slots.

Convert to a fresh `.macpoly` package. Omit `--accept-losses` for a conversion that refuses declared losses. Inspection never resolves external links. With `--library-root`, conversion reads up to eight direct relative Blender libraries inside the chosen directory, each at most 64 MiB. It copies matching armature rest data and the values of assigned static materials into the new package, including retained mesh defaults hidden by object overrides. A missing file, symlink, absolute library path or path outside the chosen root aborts the authorized conversion.

Linked materials must be direct ID references to local material records in that library. The reader matches the library and material name together and assigns a unique local name on collision. It accepts constant material factors or a single Principled surface with constant inputs. Missing materials, animation, additional shader links and unsupported surfaces abort the authorized conversion. The copy has no live link to the library. The returned inventory describes the original source without library access. Its slot warnings predict the result **without** a root.

### Edit a Blender copy

For copy edits, use the exact `sourceSHA256` and control paths returned by inspection. This example corresponds to the Q32 generated project.

```json
{
  "sourceSHA256": "<replace with the inspected digest>",
  "values": {
    "OBController/modifier/Refine/levels": 2,
    "OBController/modifier/Refine/renderLevels": 2,
    "ACTravel/location[0]@11.0": 5,
    "NTSignal/node/Drive/value": 0.75,
    "SCAlternate/frameEnd": 55
  }
}
```

Copy edits use Blender's axes and units. The scalar inventory covers object and pose-channel locations and scales, viewport and render subdivision levels, scene end frames, action curve key values and Shader Value node outputs. Moving a curve key vertically moves both handles by the same amount. Every write requires an unchanged source digest, a fresh destination, finite values in range and distinct typed data ranges. Reopening verifies resource identities and all control values before exclusive publication. An existing destination or stale plan fails. Copy output is uncompressed. It preserves unrelated decoded bytes in place. This fixed-field edit path cannot add or remove blocks or replace topology. Use the separate scene writer to author a new file.

## Copy to another folder

Choose **Inspect Blender Project → Save Blender Copy** and enable **Remap relative links in a project directory**. Pick a real directory containing the source, new destination and all referenced files. Leave the number field empty to copy without a control edit. The project root authorizes checking file locations. MacPoly does not import external file contents, copy assets or remove the source during this operation.

The CLI accepts the same option on `blend edit`. Use the digest from `inspect` in the changes file. An empty `values` object is allowed with remapping. Without this flag, edits still require a new sibling filename and at least one control change.

```sh
macpoly blend inspect Project/Author/Stage.blend
macpoly blend edit Project/Author/Stage.blend changes.json Project/Review/Take.blend --relative-remap Project
```

The returned inventory includes `remappedPaths` entries with the resource ID and its `before` and `after` paths. For example, `//assets/Grain.png` becomes `//../Author/assets/Grain.png`. Percent signs are literal. MacPoly restricts edits to the 1,024-byte SDNA path fields of local single-file images and direct Blender libraries. It zeroes unused bytes in those fields. Bare scene render and bake output defaults (`//`) stay unchanged. Before exclusive publication it parses the result and verifies both paths against the original target under the authorized directory.

The profile accepts up to 4,096 direct references and 128 components per path. Use local Blender-relative links. Missing files, symbolic links, root escapes, overlong names, absolute or network references, packed data, multiview or tiled images and unclassified `//` markers can block remapping. This conservative check can also reject an unrelated marker in text or binary data. Use a sibling copy in those cases. Indirect dependencies inside referenced libraries and filenames synthesized by scripts are outside this check. External files can still change after verification. Keep auto-execution disabled when opening untrusted copies.

Reproduce the two-folder check with Blender 5.3.1 and the Release CLI.

```sh
python3 Scripts/Parity/blend_remap.py --output .build/parity/blend-remap.json
```

The Q32 probe starts with a Blender-authored project. An independent Blender process saves an oracle copy with `relative_remap=True` and another reopens the original, oracle, native copy, edited Zstandard-source copy and return trip. Build `6dba84d904e6` reported matching paths, 4×4 image pixels, linked rig, action and inert script. The edited scene end frame changed from 40 to 55. The plain copy changed only the two path fields. Seventeen refusals including stale plans, existing destinations and unknown output links preserved the destination state. These checks cover the supported references only.

## Conversion coverage

| Area | Native conversion | Open limits |
| --- | --- | --- |
| Storage | Uncompressed, gzip and Zstandard. | 256 MiB source, 512 MiB expanded, 500,000 blocks, 250,000 controls. Copy output must fit the 256 MiB reader budget. |
| Objects | Shared mesh data, local Euler, axis-angle or quaternion transforms, supported parent inverses, metres, right-handed Y up | Shear, delta transforms, linked object hierarchies and unsupported rotations can block conversion. |
| Cameras and lights | Active scene camera, perspective and orthographic projection, clip planes, point, sun, spot and rectangular or square area lamps | Panorama, custom projection, disk and ellipse shapes block conversion. See the [optics profile](#camera-and-lamp-round-trips) for framing and energy limits. |
| Meshes | Direct position and polygon arrays, material slots, sharp edges, seams, weighted creases, up to eight UV sets and their pins, live Catmull–Clark levels 0–6, local Mirror and fixed-count constant and relative Array | Unsupported topology, attributes, subdivision limit-surface settings and other stacks require review. MacPoly caps viewport levels at render levels. |
| Scenes | Active scene, names and shared object membership grouped into native collections | Per-scene frame ranges, layer restrictions and original nested collection structure remain in Blender. |
| Materials | Principled factors, packed images on base color, metallic, roughness, normal, emission and alpha, occlusion multiplied into base color, and simple scalar value groups | Other node patterns and external images stay in Blender and are named per material. Native groups are local to their material. |
| Motion | A shared integer-rate timeline for local actions on objects, pose bones and shape keys, including actions with several slots. Constant, linear and weighted cubic location and scale controls survive conversion. Rotation is sampled. | One untrimmed Replace strip with Hold per object, including seamless repeats and partial final cycles, becomes timed keys. The [editable motion workflow](#edit-motion-in-blender) retains compatible layers on one animated owner. Bake other NLA, drivers and unsupported channels before conversion. |
| Rigs | Rest hierarchy, bind transforms, connected bones, bone collections, poses, direct authorized linked armatures, up to eight strongest normalized vertex weights, shape keys and the constraints [listed here](#characters-and-constraints) | Unsupported constraints are named. IK defaults to solved poses with zero influence. Edit Motion retains supported live chains. Live external resync stays in Blender. |
| Bundled scripts | Text stays inert on import. Native conversion preserves local embedded text as [document blocks](PARITY_TEXT.md). It ignores module flags and never resolves external script paths. | No Python execution or third-party add-on compatibility is inferred. |

## Native Zstandard decoding

The application and command line link the decompression-only C implementation of [Zstandard 1.6.0](https://github.com/meta/zstd/tree/v1.6.0) through PolyGeometry. No library lookup, runtime package manager or external converter is required. The sizing pass checks up to 4,096 frames, including Blender's skippable seek table, before allocating the exact output size. Unknown expansion sizes, excessive declared sizes, incomplete frames, invalid checksums and trailing junk fail closed. Copy edits always use the digest of the original packed file and write a separate uncompressed file.

The vendored file is the unchanged single-file decoder generated from the upstream tag, renamed to `Sources/PolyGeometry/src/vendor/zstd/zstddeclib.h` for inclusion by `pg_zstd.c`. Its SHA-256 is `4cfed1bbf0c884e2974c6a1229f22f9ed9e9181254bae6208e3844c579437b6c`. To reproduce in an empty scratch directory, use the following commands.

```sh
curl -fL -o zstd.tar.gz https://github.com/meta/zstd/archive/refs/tags/v1.6.0.tar.gz
echo '289bb207935e5b4f241239f9832e665fa6b9636c3f87f479e125371e13842b8e  zstd.tar.gz' | shasum -a 256 --check
tar -xzf zstd.tar.gz
cd zstd-1.6.0/build/single_file_libs
python3 combine.py -r ../../lib -x legacy/zstd_legacy.h -o zstddeclib.c zstddeclib-in.c
shasum -a 256 zstddeclib.c
```

## Independent verification

```sh
python3 Scripts/Parity/migration.py --output .build/parity/migration.json
```

The independent test author creates local linked rig data, two scenes sharing one mesh, a live subdivision modifier, an action, a connected shader group and an embedded script with an execution marker. Only the test author and external reader run Blender. Native commands run with no executable search path. The test compares compressed and plain inventories, edits a compressed source, verifies its digest is unchanged and reopens the sibling. It also simulates broken references, symlink substitution, malformed archives, stale plans, unknown controls, existing destinations and unapproved losses.

| Measurement | Original | MacPoly copy | Blender re-edit |
| --- | ---: | ---: | ---: |
| Native cage vertices | 8 | 8 | 8 |
| Evaluated vertices in both apps | 26 | 98 | 386 |
| End translation in metres | 2 | 5 | 5 |
| Group-driven roughness | 0.25 | 0.75 | 0.375 |
| Alternate Blender scene end | 40 | 55 | 55 |

The merged native probe preserved the source, edited eight bytes in the decoded sibling copy, kept one linked joint and two shared scenes, and showed at most 1.41 × 10⁻⁷ m translation discrepancy across five samples per project. No script marker appeared. The bundled decoder also read the P00 rig fixture with 120 joints and 80,000 weighted vertices. The fixture is synthetic. A production migration, broader graph and rig editing, a clean machine without Blender, and additional version layouts remain unqualified.


## Zstandard license

MacPoly redistributes the upstream decoder under BSD-3-Clause. The following notice from the upstream LICENSE file is also retained in linked executables.

```text
BSD License

For Zstandard software

Copyright (c) Meta Platforms, Inc. and affiliates. All rights reserved.

Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the following conditions are met:

 * Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

 * Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

 * Neither the name Facebook, nor Meta, nor the names of its contributors may
   be used to endorse or promote products derived from this software without
   specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR
ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

### Iris rangefinder

[View the native render](milestones/Iris.png), [open the scene](milestones/Iris.macpoly) or [inspect the Blender file](milestones/Iris.blend). Run `bash Scripts/Parity/iris.sh .build/parity/iris-new` on a Release build. This constructs an original 396-object model using 52 native meshes, four area lights and a 56 mm camera. The lettering, controls and barrel markings are geometry. The beauty frame uses 192 samples per pixel and eight bounces.

Blender 5.3.0 and 5.3.1 reported a maximum absolute matrix component discrepancy of 4.77 × 10⁻⁷. The Blender process checks the active camera, framing, lighting, mesh count and material assignments and writes a compressed copy. The comparison restores the native world and display transform explicitly on reimport, then renders both versions in MacPoly with 96 samples per pixel at 640 × 448. This measures file exchange through Blender. A Cycles image comparison is a separate test.

The [first replay](milestones/Iris-Initial.json) through Blender 5.3.1 had 1.71% linear RGB error and display SSIM 0.99624. The importer at that point omitted per-face smoothing.

### Editable edge marks and UV pins

The reader preserves Blender’s per-face smooth state and linked sharp edges. A missing `sharp_face` attribute means smooth. Uniform and array Boolean storage are supported. Sharp edges, UV seams and creases follow the corner-to-edge table. Changing the order of the edge buffer keeps each mark on the intended edge. The writer emits each attribute independently, so an edge can carry any combination of the three.

MacPoly preserves finite Blender Float32 edge crease weights from 0 to 1. Select edges and use the subdivision inspector’s Weight menu for 25%, 50% or 75%. Crease and Clear Crease set the endpoints. The native subdivision evaluator interpolates smooth, ridge and corner masks at each level. Blender copies use finite subdivision. Export turns off Use Limit Surface, which can change the evaluated positions.

Live stacks retain names, order and enabled state. Use boundary-preserving Catmull–Clark with separate viewport and render levels from 0 to 6, Mirror about one or more local axes with no bisect and merge tolerance from 0 to 1, or fixed-count Array with constant or relative spacing (or both) and 1 to 1,000 copies. Mirror and Array require matching viewport and render visibility. Multi-axis Mirror imports as a sequence of named, editable planes in Blender evaluation order (MacPoly X, Z, Y). Export retains the separate modifiers. The 256-entry limit applies after expansion. Object offsets, caps and array welding stay in Blender. Merge behavior and vertex ordering can differ. Conversion and saving check a maximum of 256 modifiers per object and a conservative limit of 16 million evaluated corners across the scene.

UV pin masks belong to individual maps, including inactive maps. Active and render map choices can differ. Custom split normals remain outside this profile.

Run `bash Scripts/Parity/blend_shading.sh .build/parity/shading-new` after building Release. Blender 5.3.0 and 5.3.1 each authored flat, smooth and mixed meshes. The probe checks all 18 faces and 36 edges after native conversion and export. Its mixed mesh carries overlapping edge marks, different pins in two UV sets and separate edit and render maps. The extended check in Blender 5.3.0 also matched six nonzero crease weights, including three fractional values, and the settings of an Array, a Mirror and two Catmull–Clark modifiers, one disabled. With Use Limit Surface off, Blender evaluated the same 144 faces and 156 vertex positions to five decimal places before and after the round trip.

The [second Iris replay](milestones/Iris-Shading.json) reused the same compressed Blender file, original EXR and sample settings. Debug and Release both reduced the relative RGB error from 1.71% to 0.39%. Display SSIM rose to 0.99997 and 99.98% of pixels were within two display levels in every channel. Alpha and silhouette disagreement stayed zero.

### Clockwork planetary gears

[Watch the movie](milestones/Clockwork.mp4), [inspect a full frame](milestones/Clockwork.png) or edit the [native document](milestones/Clockwork.macpoly) and [Blender actions](milestones/Clockwork.blend). Run `bash Scripts/Parity/clockwork.sh .build/parity/new-clockwork` to author the project, validate the motion in Blender and render it on MacPoly.

The assembly has a stationary internal ring with 60 teeth, a central gear with 24 teeth and three 18-tooth planets. Each planet sits 2.1 scene units from the drive axis. The carrier rotates at 2/7 of the drive speed. Every planet turns at −2/3 of drive speed in the world, with its local rotation relative to the carrier. The profiles sample a 20° involute and include clearance. The animation prescribes these rotations. It does not simulate transmitted torque, friction or a loaded gear contact.

The [Blender check](../Scripts/Parity/clockwork_blender.py) uses the saved geometry and animated parent transforms at every frame and half-frame. Both reference builds measured a maximum residual below 0.000001 across origin positions and unit directions. Their 1,722 polygon-pair checks per build found zero intersections between the planets and either the sun or ring at the sampled times. The native author checked all 144 integer frames after package reopen. The 24 fps H.264 file contained 144 distinct decoded frames. MacPoly used 32 samples per pixel for the motion and 144 for the still.
