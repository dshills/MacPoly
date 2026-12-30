# MacPoly Compatibility, Format Policy & Supported Subset

**Baseline:** 2.0 · **Schema Version:** `1.0` (`com.macpoly.scene`, strictly backward-compatible)
**Spec References:** [SPEC.md](../specs/SPEC.md) · [ACCEPTANCE.md](../specs/ACCEPTANCE.md) · [MCP.md](MCP.md)

---

## 1. Supported Hardware & Operating System Matrix

| Dimension | Minimum Supported (1.0) | Reference Pro Tier | Notes |
| --- | --- | --- | --- |
| **Architecture** | Apple Silicon (`arm64`) | Apple Silicon (`arm64`) | Universal/Intel x86_64 binaries are not shipped in 1.0. |
| **macOS Version** | macOS 15.0 (Sequoia) | Current supported macOS | Verified on physical installations prior to release (`T21`). |
| **Unified Memory** | 16 GB (e.g. M1 16 GB) | 24 GB+ (e.g. M4 Pro) | Reference 1M-triangle workload targets ≤ 4 GiB peak footprint (`PERF-01`). |
| **GPU / Metal** | Apple GPU supporting Metal on macOS 15 | Apple GPU supporting Metal | Capabilities are feature-tested at runtime; hardware ray tracing is **not** required for 1.0 (`PLAT-01`). |
| **Displays** | Built-in Retina (2×) & external 1×/2× displays | Multi-display mixed scale | Hot-swapping displays preserves selection and recalculates logical-point picking (`UI-03`, `REND-01`). |
| **Input Devices** | Built-in/Magic Trackpad, 2-button mouse, keyboard-only | Graphics tablets (pressure) | No middle mouse button or numeric keypad is required (`UI-02`). Tablet pressure maps to sculpt brushes; trackpad/mouse use constant pressure (`GEO-04`). |
| **Runtime Dependencies** | None (fully offline, self-contained) | None | Requires no Xcode, Homebrew, Blender, Godot, cloud account, or network connection (`PLAT-02`, `SHIP-01`). |

### Metal Failure Behavior

If no valid Metal device is available (for example, a headless VM without GPU passthrough or simulated device loss):
- **GUI (`MacPoly.app`):** Menus, Recovery, and **Save Copy** remain accessible; viewport drawing and geometry editing are disabled with an actionable explanation (`PLAT-01`).
- **CLI (`macpoly`):** `validate`, `inspect`, and `export` run normally on CPU; `render` exits with code `6` and a structured JSON diagnostic (`AUTO-01`).

---

## 2. `.macpoly` Package Format v1.0 & Migration Policy

A `.macpoly` document is a self-contained, relocatable Finder package (UTI under publisher reverse-DNS namespace; internal manifest tag `format = "com.macpoly.scene"`).

### 2.1 Versioning & Compatibility Rules (`DOC-01`, `DOC-02`)

| Scenario | Reader Behavior |
| --- | --- |
| **Same major (`1.x`), `minor <= 0`, `minimumReaderVersion <= 1.0`, all `requiredFeatures` supported** | Opens natively for full editing and saving. |
| **Same major (`1.x`), newer `minor`, `minimumReaderVersion <= 1.0`, no unknown `requiredFeatures`** | Preserves unknown optional JSON fields losslessly, or opens **read-only** if lossless round-trip preservation is not possible. |
| **Unknown `major` version (e.g. `2.0`), `minimumReaderVersion > 1.0`, or unknown `requiredFeatures`** | **Refuses to open** with an explicit diagnostic naming the unsupported version/feature. Never modifies or rewrites the source package. |
| **Older supported schema version (future 1.x upgrades)** | Migrates through pure, tested in-memory transformations. Requires a fresh recovery backup before migrating the only saved copy and offers **Save Migrated Copy** first (`DOC-02`, `SHIP-01`). Never downgrades a newer package in place. |
| **Missing or corrupt image member (`images/<sha256>.<ext>`)** | Opens in explicit **Repair Mode** with a checker placeholder and **Relink / Replace** actions. Preserves original references; blocks normal Save and final renders using the broken texture until repaired. |
| **Structural corruption (`manifest.json`, `scene.json`, `.mpmesh`, traversal, bad digest)** | Blocks editable open without partial mutation and offers the most recent verified recovery checkpoint. Readable non-manifold triangles may be viewed in a labeled **read-only preview** with diagnostics (`GEO-01`). |

#### Dense shape keys

Fitted portraits that store both the wind and strand response controls require `portrait-breeze.v1` (reader 1.17.0 with this feature). Earlier readers would play the motion without bending the strands, so they must refuse these projects. Styling alone uses existing groom and material data.

A project can require `indexed-shape-deltas.v1` (reader 1.17.0 with support for that feature). Readers missing the feature must refuse the project. Unskinned shapes and older, explicit vertex records remain readable. The same rules apply to recovery checkpoints.

Unbound meshes retain explicit records whenever the scene fits. If the scene would exceed the JSON member limit, the writer retries with the same lossless indexing on eligible unbound shapes and requires both `indexed-shape-deltas.v1` and `standalone-indexed-shapes.v1`. This lets a dense portrait keep its editable shape keys before attachment to a skeleton. Readers that only support the bound form must refuse this package. Saving a smaller scene can return to explicit records.

A shape with at least 16,384 offsets can use a scalar table if the number of distinct component bit patterns is at most 65,536 and at most half the point count. Its `vertexDeltas` value is a base64 string. The little-endian payload starts with a UInt32 table length and that many Float64 bit patterns in first-use order. Records follow in ascending vertex ID order, each a UInt64 ID and three UInt16 table indices for X, Y and Z. The byte length determines the record count. The 64 MiB JSON limit still applies. There is no quantization.

If an indexed scene still exceeds the member limit, bound shapes whose original IDs all fit in UInt32 may use `compact-shape-ids.v1` alongside `indexed-shape-deltas.v1`. The value begins with `u32:` followed by base64. The only binary change is the width of each vertex ID, now a little-endian UInt32. No point is renumbered. A shape that needs even one wider ID keeps its entire UInt64 stream. Readers without this required feature refuse the document. The same checks apply to recovery and ordinary saves. A scene that fits with the earlier representation continues to use it.

### 2.2 Frozen Safety & Resource Limits (`DOC-02`, `GEO-03`, `EDIT-01`, `REND-02`)

Every untrusted package and import is checked against these hard bounds before allocation:

| Resource / Dimension | Hard Limit (v1.0) |
| --- | --- |
| Scene / collection hierarchy depth | `256` levels |
| Scene objects per project | `100,000` objects |
| Package manifest inventory entries | `100,000` entries |
| Single JSON member size | `64 MiB` (`67,108,864` bytes) |
| Total encoded required package payload | `8 GiB` (`8,589,934,592` bytes) |
| Texture image dimension (width or height) | `8,192 px` per axis |
| Decoded texture memory per document | `1 GiB` (plus device-aware working memory check) |
| Single evaluated modifier stack result | `5,000,000` triangles |
| Linear Array modifier count | No separate limit, within the triangle limit |
| Array along a curve | `100,000` copies, within the triangle limit |
| Catmull–Clark Subdivision modifier levels | `0..3` levels |
| Bevel segments | `1..8` segments |
| Loop cut count | `1..32` cuts |
| Offline render image dimensions | `16..4,096 px` per side (even or odd). Single path traced pictures: up to `16,384 px`, in tiles, with up to 1 GB of memory on top of the scene |
| Offline render spatial samples | `1×` or `4×` |
| Animation frame rate | `1..120` integer fps (clock: `27,720,000` ticks/sec) |
| Undo history memory budget | `512 MiB` (≥ 100 ordinary reference-prop edits) |

### 2.3 Features that need reader 1.13.0

A project that uses one of these asks for reader 1.13.0, and earlier versions of MacPoly refuse to open it. Projects without them are written as before.

| Required feature | Holds |
| --- | --- |
| `curve-modifiers.v1` | The Curve modifier and Array along a curve |
| `surface-wear.v1` | Wear settings and the original materials |
| `reference-pictures.v1` | Reference pictures. Exports leave them out and say so |

Bevel now accepts corners of any number of edges and edges that end on an open border. A project whose Bevel modifier relies on this has no feature mark, so earlier versions open it but cannot make that bevel.

### 2.4 Features that need reader 1.14.0

A project that uses one of these asks for reader 1.14.0, and earlier versions of MacPoly refuse to open it. Projects without them are written as before.

| Required feature | Holds |
| --- | --- |
| `geometry-scene.v1` | The curve, scene and field nodes added in 1.14, and settings shown on the object |
| `paint-layers.v1` | Paint layers. Exports contain the flattened maps, not the layers. USD leaves out painted bumps |
| `sculpt-tools.v1` | Face sets, folded detail levels, and saved brushes that use the new brushes, stamps or protection. Exports leave out face sets and include hidden faces |
| `bone-relations.v1` | The bone constraints added in 1.14, scale keys on bones, and saved poses with IK goals. GLB and FBX receive baked motion. `.blend` export names each constraint it cannot store |
| `material-nodes.v1` | Live [material nodes](MATERIAL_NODES.md), their pictures and the images made from them. Exports carry the images |
| `material-color-groups.v1` | Shared [color networks](MATERIAL_NODES.md#link-a-color-network) on live visual materials. Each member keeps its own finish and image settings |

UV editing stores no new file data, so it does not raise the reader version. Edits change only the active map, except that Stitch and Weld clear the cut marks on the edges they join.

### 2.5 Physics needs reader 1.15.0

A project with physics settings, joints or a solved motion has the required feature `physics.v1`, and earlier versions of MacPoly refuse to open it. Projects without physics are written as before.

- MacPoly has its own solver. The same project gives exactly the same motion each time, but not the motion that Blender would give.
- Moving objects collide as a hull of at most 128 corners, or as the simpler shape you choose. Only obstacles can use their exact surface.
- Joints cannot hold cloth or soft bodies. Released cloth and soft bodies push each other when their collision groups overlap. They cannot push solids.
- Falling and joined bodies export as keys to USD, GLB, glTF, FBX and Blender. The motion of cloth, soft bodies and motion caches exports to USD and Alembic. OBJ, STL, PLY and SVG hold one frame. Settings, joints, gravity and wind stay in MacPoly. See [Physics in files](PHYSICS_FILES.md).
- Collision outlines, joint symbols and pins appear only on the canvas, never in renders or exports.
- `macpoly physics` always writes a new project and leaves the original as it is.

### 2.6 Camera lenses and saved Realistic settings need reader 1.17.0

A project has the required feature `camera-optics.v1` when one of its cameras has its own sensor, lens shift, focus, guides or backgrounds, when one of those is animated, or when its Realistic settings were changed. Earlier versions of MacPoly refuse to open it. Other projects are written as before.

- Older projects look the same: their cameras keep a sensor 36 mm wide and no focus of their own.
- A camera's own focus wins over the f-stop and focus distance of the Realistic settings. The command line and MCP can still override both for one picture.
- Blur, guides and backgrounds in the camera view help you work. Blur also shows in Realistic pictures. Guides and backgrounds never show in renders.
- A background movie stays in its own file. MacPoly looks where it was, then next to the project.
- The number of aperture blades is stored, but does not change the picture yet.

| Format | Lens data |
| --- | --- |
| GLB, glTF | The field of view, and everything else in `extras.macpolyLens` for MacPoly. Other apps see no shift or blur, and the export report says so |
| USD | Sensor, shift, f-stop and focus distance as standard camera attributes, still or moving. USD has no squeeze, so MacPoly keeps it in `macpoly:squeeze` |
| Alembic | Sensor, squeeze, shift, f-stop and focus distance, still or moving. The file cannot say whether blur is on, so both reports name the focus. Imported cameras start with blur off. Files from Blender measure focus in scene units instead of centimetres, and MacPoly reads both |
| FBX | Place, direction, sensor, squeeze, shift, lens and focus distance, still or moving. FBX has no f-stop: MacPoly keeps it in a property of its own, and the export report says to set it again elsewhere. Cameras from other apps start at f/2.8 |
| Blender | The field of view. Shift, focus and sensor size stay in MacPoly |

Blender 5.3 frames cameras from MacPoly's FBX and Alembic files the same way, except that it has no squeeze and always fits the sensor by its longer side. It also reads three values in units of its own, so set them again there: a focus that moves in FBX, any focus in Alembic, and the width of orthographic cameras in FBX.

### 2.7 Motion caches, moving aims and large pictures need reader 1.17.0

A rig whose elbows or knees aim at an object that moves has the required feature `moving-poles.v1`. Flips and weapon moves use it. Earlier versions of MacPoly refuse to open such a project. Rigs without it are written as before.

A project where an object keeps a distance, stays on a surface, matches another object, follows a mix, moves in step with something or has a limit for its size has the required feature `object-rules.v1`. Orbiting a bone needs it too. Any object that follows or aims at a bone has `bone-attachments.v1`. A character whose feet tilt with the ground has `tilting-feet.v1`. All three need reader 1.17.0, and earlier versions of MacPoly refuse to open such a project. Characters posed earlier have no tilt until someone turns it on, and are written as before. In a `.blend` file, the keys of the foot hold the finished tilt, but it no longer follows its goal.

A project with key sets of its own has the required feature `key-sets.v1`, needs reader 1.17.0, and earlier versions of MacPoly refuse to open it. The ready-made key sets are part of MacPoly and are not saved, so projects without own sets are written as before.

A skeleton with a bone group that has a color or is hidden has the required feature `bone-groups.v1`, which needs reader 1.17.0. Earlier versions of MacPoly refuse to open such a project. New characters start with colored groups. Bone groups without a color that are all shown are written as before.

A project whose picture size is more than 4,096 pixels a side has the required feature `large-pictures.v1`. Earlier versions of MacPoly refuse to open it, because they cannot render that size. Projects with smaller pictures are written as before.

Realistic pictures show the glow of the scene, as the live view does. Projects with glow switched on therefore look different in new Realistic renders. Turn off **Scene glow** in **Render** to get the earlier look. Image sequences and deliveries of such a scene that were interrupted in an earlier version cannot be continued. Their finished frames stay where they are.

Sculpt levels that follow bones have the required feature `rigged-sculpts.v1`. The file keeps the bone weights of the cage only, and MacPoly works out the rest. GLB and FBX files get the fine surface with its own weights.

A figure that takes its bones along when it is moved, turned or resized has the required feature `carried-rigs.v1`. New characters and new human rigs have it. Earlier versions of MacPoly refuse to open such a project. Armatures made before stay where they are in the world, move as they did, and are written as before.

A figure also remembers the clip that was last shown for it, and plays it by itself while the scene shows a clip without a part for it. Such a project has the required feature `own-clips.v1`. Files for other programs hold each clip with its own keys only.

An animal keeps the settings that made it with its armature, and the project then has the required feature `animals.v1`. Earlier versions of MacPoly refuse to open such a project.

Hair made from a hairstyle keeps its settings, and the project then has the required feature `hair-styles.v1`. Groomed hair with curl, frizz or a braid has `groom-shape.v1`. Hair drawn in layers has `hair-layers.v1`, and so has a project with one of its light tones. Earlier versions of MacPoly refuse to open such a project. Groomed hair without them is written as before.

A project can remember whether its pictures use the light of the view. It then has the required feature `view-light.v1`, and earlier versions of MacPoly refuse to open it. New projects that start with a look have it. Projects made before are written as before, and their pictures look the same. A scene with lights or a sky of its own always keeps them.

A project whose Realistic pictures tame stray bright dots has the required feature `bounce-limit.v1`. Earlier versions of MacPoly refuse to open it. Projects without that setting are written as before.

Haze and fog of the air are saved with the project, which then has the required feature `haze.v1`. Earlier versions of MacPoly refuse to open such a project. They lost the haze on saving without a word, so it has to be set again in projects saved by them. Projects without haze are written as before.

A calculated sky set to a time at night shows stars and a moon, and the project then has the required feature `starry-night.v1`. Earlier versions of MacPoly refuse to open such a project. Projects that already had a calculated night sky keep their dark one until someone turns on Stars and Moon, or moves the sun up and down again, and are written as before. The glow of a starry night, and of the gentle northern lights, reaches objects much more strongly than its sky light setting says, so that shapes and colors can be made out. Mirrors and glass show the sky as it is. A setting of 0 stays 0.

Ripples draw lines of sunlight under water in new scenes. A project that uses them has the required feature `water-light.v1`, and earlier versions of MacPoly refuse to open it. Projects from before keep their look until you turn on **Sunlight Patterns Under Water**. A Mac that draws Realistic on its processor leaves the lines out.

In new scenes the sun draws beams in haze and fog. A project that has them switched on has the required feature `sun-shafts.v1`, and earlier versions of MacPoly refuse to open it. Projects from before keep their look until you turn up **Sunbeams** next to the fog. A Mac that draws Realistic on its processor leaves the beams out.

Northern lights chosen as a sky are gentle, so that their colors stay rich, and the project then has the required feature `soft-aurora.v1`. Earlier versions of MacPoly refuse to open such a project. Projects that already had northern lights keep the bright ones, look the same, and are written as before.

Realistic pictures of new projects get all the light of a sun in the sky, and the project then has the required feature `full-sky-light.v1`. Earlier versions of MacPoly refuse to open such a project. They lost a part of that light, more than half of it in bright snow under a sunny sky picture. Projects saved by them keep their darker look, with "Full sunlight from the sky" turned off, and are written as before. Loading a new sky picture into one of them turns it on. Undo takes back both together.

Clothes from the Outfit section keep their settings, and the project then has the required feature `outfits.v1`. With gloves it also has `gloves.v1`. Earlier versions of MacPoly refuse to open such a project. Projects with gloves that were saved without `gloves.v1` still open, and get it with the next save.
Boots with a block heel also need `boot-shapes.v1`. Soft boots are written as before.

Imported objects remember the name of their file and how they looked when they came in, so that a changed file can replace them. The project then has the required feature `import-sources.v1`, and earlier versions of MacPoly refuse to open it. The folder of the file is not saved. Projects without imports, and those with imports from earlier versions, are written as before. Imported characters also remember short digests of their bones, skin weights, shape keys and moves, and so do other imported objects with shape keys. The project then has the required feature `import-figures.v1` as well.

A motion cache holds the place of every point of a mesh for every frame, recorded from the object itself or read from a file. A project with one has the required feature `mesh-cache.v1`, and earlier versions of MacPoly refuse to open it. Projects without one are written as before.

- While a cache plays, it stands in for the object's bones and shape keys. Modifiers still run on top. Solved physics comes before a cache.
- A cache takes 6 bytes per point and frame: 10,000 points over 250 frames take about 15 MB. One mesh can have up to 1 GB and 10,000 frames.
- Changing the points or faces of the mesh stops its cache, and MacPoly says so.
- PC2 and MDD files can be read and written. They hold points only, so the mesh must have the same points in the same order.

### 2.8 Modeling choices need reader 1.17.0

A project where a Bevel modifier uses a profile, a corner shape, rounded corners or more than 8 segments, where edges have bevel weights, or with a [smooth surface](SMOOTH_SURFACES.md), has the required feature `modeling-tools.v1`, and earlier versions of MacPoly refuse to open it. Other projects, also those with plain bevels, are written as before and keep their exact result. Exports carry the finished shape.

### 2.9 Real size and weathered surfaces need reader 1.17.0

A project with a [material that keeps its real size](REAL_MATERIALS.md) has the required feature `real-size.v1`, and one with dust, drips, fingerprints or wetness has `surface-aging.v1`. Earlier versions of MacPoly refuse to open them. Projects without these are written as before.

- A rectangular tile also needs `rectangular-tiles.v1`. Its material stores the height divided by the width as `realSize.heightToWidth`. Older projects and square tiles omit this field and use equal sides.
- Exported files lay the pictures out by the UV map, and the report names those materials. Wear on top of them stays in MacPoly.

### 2.10 Vertex groups and newer modifiers need reader 1.17.0

A project with [baked light](BAKED_LIGHT.md) needs reader 1.17 with `baked-light.v1`. One with light or textures from detailed models that were baked in this version also has `bake-records.v1`, which lets MacPoly notice that a model changed after its bake. Other projects are written as before. Light in the points of a mesh needs `point-light.v1`, also with reader 1.17.

A project with vertex groups, with a modifier that works on a part of the mesh or is left out of the 3D view, Edit mode or final renders, or with one of the newer [modifiers](MODIFIERS.md) such as Waves, Picture Relief, Build Up and Follow, has the required feature `vertex-groups.v1`, and earlier versions of MacPoly refuse to open it. Other projects are written as before. Exports carry the finished shape.

### 2.11 Shape key settings need reader 1.17.0

| Required feature | Holds |
| --- | --- |
| `shape-key-tools.v1` | [Shape keys](SHAPE_KEYS.md) that are turned off, shown alone, built on another key, have a range other than 0 to 1 or move a mesh with sculpt levels, and face sliders. GLB and FBX receive names, order and weights, with slider motion baked into the keys |
| `blinking.v1` | Faces that [blink by themselves](SHAPE_KEYS.md#blinking-by-itself). New characters do. |

Projects with plain shape keys are written as before.

### 2.12 Links to deleted objects

Deleting an object also removes the constraints, modifiers and node settings that need it. This adds nothing to the file and does not raise the reader version.

- Projects saved earlier may still hold links to deleted objects. They open unchanged, and MacPoly does not clean them up. The inspector and the problem list name what is missing.
- Smoke and fire keep their links to deleted emitters and obstacles, and library items keep what they were saved with.
- For agents, `object_delete` also returns `notes`, plain sentences about what changed on other objects, and `changedLinks`, the same as a list. The existing fields stay as they were. The call now refuses to delete an object that something else is still carried by, moves along or reads, and says what to do first.

### 2.13 Smoke, fire and fog need reader 1.16.0

A project with smoke, fire or fog has the required feature `scene-volumes.v1`, and earlier versions of MacPoly refuse to open it. Projects without them are written as before. Smoke, fire and fog stay in MacPoly projects. Every export names them as left out.

### 2.14 Fog in the shape of a mesh needs reader 1.17.0

A project with [fog in the shape of a mesh](VOLUMES.md#a-mesh-to-fog) has the required feature `shaped-fog.v1`, and earlier versions of MacPoly refuse to open it. Other fog is written as before.

### 2.15 A project palette needs reader 1.17.0

A project in which a material is a shade of another one, such as the brows of a character, has the required feature `color-links.v1`.

A project with a palette has the required feature `project-palette.v1`, and earlier versions of MacPoly refuse to open it. Projects without one are written as before.

- Painted shapes that follow the palette carry one more color layer, which tells which palette colors went into each point. It counts toward the 8 color layers of a mesh, and MacPoly does not list it. Files for other programs leave it out and hold the colors of the look that shows.
- A blend of two palette colors is worked out exactly in every look. Three or more colors in one point are a close match when the shape uses more than five.
- Any painted shape, with or without a palette, may carry one more layer with the plain color its material had before the first stroke. **Erase** needs it. It also counts toward the 8 layers, and MacPoly does not list it.
- A shape that is pasted into another project, or linked from it, keeps its colors and no longer follows the palette.
- Color settings of geometry nodes, such as the walls of a building, can follow a palette color too. The color that shows is saved with them, so they look the same if the palette is taken away.

### 2.16 Particles, forces and shattered pieces need reader 1.17.0

A project with [particles](PARTICLES.md) or [force fields or shattered pieces](FORCES_AND_SHATTERING.md) has the required feature `particles.v1`, and earlier versions of MacPoly refuse to open it. Projects without them are written as before.

### 2.17 Realistic surfaces need reader 1.17.0

New projects have the field `realisticSurfaces` in `scene.json` and the required feature `realistic-surfaces.v1`, so earlier versions of MacPoly refuse to open them. Final pictures then use the same surface model as projects with real-world light units, while lamps keep their simple brightness. A project without the field keeps its older look, bit for bit. Turn it on or off in **Film** settings with **Realistic surfaces**, or with `realisticSurfaces` of the tool `configure_post_process`. A project saved with it off opens in earlier versions, unless it needs something else.

### 2.18 Collision with free openings needs reader 1.17.0

An object whose Game Asset collision was fitted with **Keep Openings Free** stores the corners of each convex hull, up to 64 per hull. The project then has the required feature `hollow-collision.v1`, and earlier versions of MacPoly refuse to open it. Projects without fitted hulls are written as before.

A box, sphere or capsule that follows its mesh adds the required feature `following-collision.v1`, also with reader 1.17.0. Shapes with a size set by hand, and those from earlier projects, are written as before and keep their size.

A Game Asset with its own value for **Closest on screen** adds the required feature `screen-size.v1`, also with reader 1.17.0. The default of 1080 pixels is not written.

A far-away picture adds the required feature `far-pictures.v1`, also with reader 1.17.0. It keeps how the cards were drawn. The cards themselves are an ordinary object that every version can show.

### 2.19 Color by depth needs reader 1.17.0

A project with a clear material whose [color depends on depth](REAL_MATERIALS.md#color-that-depends-on-depth), such as honey, has the required feature `tint-depth.v1`, and earlier versions of MacPoly refuse to open it. Other projects are written as before.

- Blender files tint the surface instead, and the export report says so.

### 2.20 Light settings need reader 1.17.0

A light with a size, warmth, exposure, reach, group or pattern, and a sky set by the place of the sun, need the feature `light-shaping.v1`. Earlier versions of MacPoly refuse to open a project with it. Projects without these settings are written as before.

- A lamp file (IES) is stored in the light itself as 181 rows of one degree. Its path is not kept.
- The sky is stored as angles, or as a place, date and time. MacPoly works out the sun from them, so sun and sky always agree.

### 2.21 A MacCad Live Link needs reader 1.17.0

A project with a [linked MacCad assembly](MCP.md#maccad-live-link) has the required feature `cad-link.v1`, and earlier versions of MacPoly refuse to open it. Projects without one are written as before. The project keeps the whole assembly, so it opens without the `.cadlink` file, and it never holds the path of that file. The saved link may take up to 48 MiB. MacPoly refuses a larger assembly when you link it.

### 2.22 Drawn materials and faces need reader 1.17.0

A project with a material that is drawn as [anime look](ANIME_LOOK.md) has the required feature `anime-look.v1`. One with a character whose anime face can still be shaped has `face-shapes.v1`. Earlier versions of MacPoly refuse to open either. Other projects are written as before.

### 2.23 The compositing canvas needs reader 1.17.0

A project whose [compositing](COMPOSITING.md) was made or changed on the canvas has the required feature `composite-canvas.v1`, and earlier versions of MacPoly refuse to open it. That covers arranged cards, the newer steps, steps that are turned off or not connected yet, a choice under **Reads**, the choice of colors and **Use in Renders**. Compositing from earlier projects is written as before until you change it there, and projects without compositing stay as they are.

- Exports to other formats do not carry the compositing steps, and the export report says so.


### 2.24 Copies that differ need reader 1.17.0

A project with a material that [varies its copies](REAL_MATERIALS.md#copies-that-differ) has the required feature `varied-copies.v1`, and earlier versions of MacPoly refuse to open it. Other projects are written as before.

---

## 3. glTF 2.0 (`.glb`) Supported Subset (`IO-01`)

MacPoly exchanges self-contained binary glTF 2.0 (`.glb`) conforming to the [Khronos glTF 2.0 Specification](https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html), targeting zero errors in `glTF-Validator` and verified import in **Godot** and **Blender**.

| Category | Supported profile | Unsupported / Deferred (Behavior) |
| --- | --- | --- |
| **Container** | Self-contained `.glb` with embedded buffers and PNG/JPEG images. External `.gltf` with local assets via [Exchange Profiles](PARITY_EXCHANGE.md). | Unauthorized external references. |
| **Scene & Hierarchy** | Active scene or selected subtrees (with ancestor empties), scene order, unique names, local TRS transforms, decomposable static matrices, compatible mesh sharing, meters, +Y up. | Shear matrices (rejected). |
| **Geometry** | `TRIANGLES` mode (indexed or non-indexed on import; indexed on export), `POSITION`, `NORMAL`, `TANGENT` (parity-aware `w`), `TEXCOORD_0` (top-left origin), material-partitioned primitives, negative-scale winding preservation, [optional sequential Draco](PARITY_EXCHANGE.md#draco-mesh-compression). Where faces share a point or an edge in a way that cannot be edited, points are doubled on import, and faces without area are left out. | `POINTS`, `LINES`, `TRIANGLE_STRIP`, `TRIANGLE_FAN`, Draco Edgebreaker and other compression profiles outside the [exchange matrix](PARITY_EXCHANGE.md). |
| **Materials** | Core metallic-roughness PBR (`baseColorFactor`, `metallicFactor`, `roughnessFactor`, `emissiveFactor`), embedded PNG/JPEG maps (`baseColorTexture`, `metallicRoughnessTexture` G=roughness/B=metallic (its red counts as occlusion only when the same image is also the `occlusionTexture`), `normalTexture` + scale, `occlusionTexture` R=occlusion + strength, `emissiveTexture`), `OPAQUE`, `BLEND` and `MASK` (`alphaCutoff`), `doubleSided` (kept for export; MacPoly itself always shows the backs of open shapes, with it on or off), wrap/filter samplers, plus PBR 2.0 properties (`clearcoat`, `transmission`, `ior`, `sheen`) in native `.macpoly` & Metal rendering. | `KHR_texture_transform`. |
| **Animation & Rigging** | Named clips, node `translation`, `rotation` (XYZW quaternion), `scale` tracks; `STEP` and `LINEAR`; cubic vector import; bounded linear baking for cubic/mixed export (≤ 0.1 mm, ≤ 0.1°, ≤ 0.0001 scale error, max 12 subdivision levels); terminal loop key preservation; **V1.5 glTF 2.0 `skins` (joints, `JOINTS_0`, `WEIGHTS_0`, `inverseBindMatrices`) and morph targets (`targets`, `weights`) import/export**. | Cubic quaternion (`CUBICSPLINE` rotation) import (rejected cleanly). |
| **Cameras & Lights** | Perspective and orthographic static cameras. Directional, point and spot lights through `KHR_lights_punctual`, both directions. | Rectangular area lights, studio environments, animated camera focal length, animated light intensity (omitted with explicit `lighting` / `optics` loss codes). |
| **Game Assets** | [Detail levels](PARITY_GAME_ASSETS.md) through `MSFT_lod` and collision through `OMI_physics_shape`/`OMI_physics_body` or engine names on export. | Reading either back (ignored on import). |
| **Authoring Data** | Evaluated meshes exported at full modifier settings; Current Pose export option freezes a single frame. | Base edit cages, modifier stacks, sculpt masks, UV pins, pivot helpers remain native to `.macpoly` (reported as informational conversions). |

### Frozen Conversion Loss Codes (`IO-01`, `IO-02`, `AUTO-01`)

| Loss Code | Meaning |
| --- | --- |
| `lighting` | Lights the target format cannot express (area lights in glTF) and/or studio environment lighting omitted from export. |
| `optics` | Animated camera focal length, animated light intensity, or camera-only properties omitted. |
| `materials` | Material definitions, `.mtl` libraries, or embedded textures omitted (e.g. OBJ export). |
| `animation` | Animation clips omitted (e.g. OBJ export or Current Pose export). |
| `hierarchy` | Scene parent-child hierarchy flattened or stripped (e.g. OBJ export), or detail levels and collision omitted. |

---

## 4. Wavefront `.obj` Supported Subset (`IO-02`)

Wavefront `.obj` provides static geometry exchange and mesh diagnostics.

| Feature | Supported in 1.0 | Notes / Restrictions |
| --- | --- | --- |
| **Geometry** | Single-file `.obj` with `v`, `vt`, `vn`, `f` (triangles, quads, simple planar n-gons), `g` / `o` groups, positive and negative relative indices. | Out-of-bounds or malformed indices rejected with exact 1-based line numbers. |
| **Coordinates & Units** | Interactive unit (`m`, `cm`, `mm`) and up-axis (`+Y`, `+Z`, etc.) selection with bounds preview (default: meters, `+Y` up). | Export bakes selected world transforms, reverses winding for negative-determinant transforms, and flattens hierarchy. |
| **UV Orientation** | Automatic V-flip between bottom-left OBJ `vt` and top-left MacPoly native UVs (`v_native = 1.0 - v_obj`). | Single UV set (`vt`). |
| **Materials / External Files** | Ignored safely. | MacPoly **never** follows `mtllib` paths on import (security boundary `DOC-02` / `IO-02`). Export reports `materials`, `animation`, `hierarchy`, `lighting`, and `optics` losses as applicable. |

---

## 5. Pixar USD (`.usda`) & Apple Quick Look / RealityKit (`.usdz`) Round-Trip (V1.7 / V2.0)

MacPoly natively **exports and imports** self-contained `.usda` text scenes and 64-byte-aligned uncompressed `.usdz` archives compatible with Apple Quick Look, RealityKit, visionOS, and USD pipelines:

- **Coordinate System & Units:** `upAxis = "Y"` (automatically converts `upAxis = "Z"` on import), `metersPerUnit = 1.0`, automatic V-flip of `primvars:st` (`v_usd = 1.0 - v_native`), `quatf` `(w, x, y, z)` orientation.
- **Materials & Textures:** `UsdPreviewSurface` shaders (`diffuseColor`, `metallic`, `roughness`, `clearcoat`, `ior`, `opacityThreshold`, `emissiveColor`) wired to embedded `UsdUVTexture` PNG/JPEG assets inside the `.usdz` archive.
- **Scene Graph & Animation:** Preserves full `Xform` hierarchy, `Camera`, `DistantLight`/`SphereLight`/`RectLight` (physical area light), and per-frame `timeSamples` for animated transforms.
- **Characters:** Skeleton, skin weights, bone motion and shape keys, once per frame, with one clip per file. What a skeleton cannot carry is written as a finished shape for each frame, or left out and named in the export report. See [Characters in USD](OPEN_MORE_FILES.md#characters-in-usd).
- **Import:** `.usdz`, `.usdc`, `.usda` and `.usd`, text or binary, with animation, skeletons, blend shapes, built-in shapes and a choice of variants. What is left out is named before import. Binary and layered files are read with the `/usr/bin/usdcat` tool in macOS. See [Open FBX and USD files](OPEN_MORE_FILES.md).
- **Archive Integrity:** Uncompressed ZIP (method `0`), 64-byte-aligned payload offsets via ZIP extra-field padding, and IEEE CRC-32 checksums.

### FBX import

Binary FBX 7.3 to 7.7, with hierarchy, materials, skeletons, shape keys and clips. Cameras and lights keep their settings. See [Open FBX and USD files](OPEN_MORE_FILES.md).

---

## 6. Roadmap Status (Delivered V1.1–V2.0)

| Track | Status | Scope |
| --- | --- | --- |
| **Character Animation** | **Delivered (V1.5 / V1.9)** | Skeletons, joints, inverse bind matrices, 2-Bone & FABRIK IK, LBS/DQS skinning, **3D Weight Painting + Vertex Weight Heatmap**, shape keys/morphs, and glTF 2.0 skin/morph exchange. |
| **Advanced Modeling & Sculpt** | **Delivered (V1.3 / V1.9)** | Exact CSG Booleans, plane bisect, curve sweeps, lathe, 3D extruded beveled text, SDF voxel remeshing, QEM decimation, **One-Click Mesh Auto-Repair**, **9 Pro Sculpt brushes** (Draw, Smooth, Grab, Inflate, Mask, Crease, Pinch, Clay Strips, Flatten), 3D texture painting, and BVH high-to-low map baking. |
| **Procedural Authoring** | **Delivered (V1.6)** | Interactive node-based geometry and shader graphs, deterministic surface scattering, 3D fBM noise displacement, live MSL compilation, and PBR map baking. |
| **Production Rendering & Cinema Viewport** | **Delivered (V1.4 / V1.7 / V1.8)** | Hardware Metal ray-traced path tracer 2.0 (4-map PBR texture arrays, tangent-space normal maps, Monte Carlo Rect Area Lights, camera shutter motion blur, DoF, 5-pass À-Trous denoiser, HDRI IBL, 32-bit HDR TIFF / AOVs) + real-time viewport SSAO, linear HDR Bloom, Vignette, and FXAA 3.11. |
| **Dynamics & Simulation** | **Delivered (V2.0)** | Rigid bodies that collide by their real shape, six kinds of joints, cloth and soft bodies, solved the same way each time and played on the timeline. See [Physics controls](PHYSICS_CONTROLS.md). |
| **Movie, USDZ Round-Trip & Asset Delivery** | **Delivered (V1.1 / V1.7 / V2.0)** | Direct `AVAssetWriter` MP4/HEVC/ProRes movie encoding, native `.usda`/`.usdz` import & export, curated Asset Library, and One-Click **Deliver Asset Package** (GLB + USDZ + OBJ + 2×2 Preview + SHA-256 Manifest). |
| **AI & Local Automation** | **Delivered (V1.2–V2.0)** | Native MCP 2025-03-26 JSON-RPC server (`macpoly mcp`) with **444 tools**, inline visual PNG verification, and live `0600` Unix-socket GUI bridge. |
| **Scripts** | **Delivered** | Scripts in any language, with libraries for Python and Go, from the app or the command line. They use the Python or Go on the Mac. See [Scripts](SCRIPTING.md). |
| **Explicit Non-Goals** | Permanent | Reading/writing Blender `.blend` files, embedding Blender, parametric CAD/STEP solid modeling, cloud-required sync, and iPad builds. |
