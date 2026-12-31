# MacPoly Native MCP Server (`macpoly mcp`)

**Module:** `PolyMCP` v3.7.0 (465 Native MCP Tools) · **Protocol:** Model Context Protocol (`2025-03-26`, JSON-RPC 2.0 over stdio)
**CLI Helper:** `MacPoly.app/Contents/Helpers/macpoly`

Browse **Library → Examples** with `scene_examples` in MCP or
`scene.tools.scene_examples(collection="learn")` in a regular Python script
with `tools.run`. Confined scripts cannot list the gallery because it checks
for projects on disk. See [Explore the gallery](HELP.md#explore-the-gallery).

The [Render Network guide](DISTRIBUTED_RENDERING.md) covers `render_workers`, `render_dispatch` and `render_jobs`, including owner approval and queue recovery.

Use [Character Studio](CHARACTER_STUDIO_MCP.md) to build a draft, [compare portrait previews](CHARACTER_STUDIO_MCP.md#preview-and-measure-before-insertion) and [review a rigged GLB](CHARACTER_STUDIO_MCP.md#review-a-rigged-glb) before saving. You can also measure, edit and photograph a character already in the scene.

MacPoly ships with a first-party, native Swift/Metal Model Context Protocol (MCP) server built directly on the same `PolyCore`, `PolyGeometry`, `PolyEvaluation`, `PolyStorage`, `PolyExchange`, and `PolyMetal` engines as the desktop app. AI coding and design agents (Claude Desktop, Cursor, Antigravity, or any MCP-compliant client) can create, inspect, edit, render, and export 3D scenes either **headlessly** or **live inside an open MacPoly studio window**.

---

## Make it look realistic

Ask the agent to “make it look realistic”. Call `make_realistic` with no arguments for the scene, or pass `objects` for a selection. First use `{"preview":true}` for a dry run. The full scene keeps lamp positions and custom render settings. It softens hard default shadows, adds contact shading and gives a bare studio a soft key light. Plain surfaces get procedural color, normal and roughness maps where appropriate. Try Honey for scattering, Polished Floor for angle-dependent reflections and Water for moving caustics. Sunlight can reveal haze. Emission can trigger bloom. The scene uses ACES tone mapping. Repeating the same request leaves finished surfaces alone. Use `render_frame` with `engine` set to `pathtracer` to see the result. Undo reverts the treatment in one step.

For a rainy shot, call `make_realistic` with `{"weather":"rain"}`. Snow works the same way. The separate `weather` tool takes `kind` of `inspect`, `rain`, `snow`, `storm` or `stop`. It can change the wind, wetness or amount without changing any materials.

## Inspect a Blender project

Find `inspect_blend` with `tools_find` and call it with `{"path":"/path/to/Study.blend"}`. Review the source digest, resources, editable controls and conversion losses before opening the file in the app. Inspection leaves the scene unchanged. See [native, CLI and scripting examples](PARITY_BLEND_INSPECT.md#automation-coverage).

## Convert a Blender project

After reviewing the losses, use **File → Inspect Blender Project… → Convert to MacPoly…**. To include linked material values and armature rest data, choose **Choose Library Folder…** and authorize the folder containing the project and its direct libraries. Without access, linked slots can be empty.

Call `convert_blend` with `{"path":"/work/Study.blend","destination":"/work/Study.macpoly","acceptLosses":true,"libraryRoot":"/work"}` or use `scene.tools.convert_blend(path="/work/Study.blend", destination="/work/Study.macpoly", accept_losses=True, library_root="/work").result` in Python. Omit the library folder to leave linked files closed. Losses and library access each require explicit approval. The new package is verified before publication. The tool returns the source inventory and leaves the source, open document and undo history unchanged.

Scripts need `tools.run` and folder access for the source, destination and any library root. Preview and confined scripts cannot convert. For CLI script runs use a separate `--output` path for the script’s own project. See [Blender project conversion](PARITY_BLEND.md).

## Save a Blender scene copy

Find `export_blend` with `tools_find` and call it with `{}` first. Review `errors`, `losses` and `notes` with the artist. If they approve, repeat with `{"outputPath":"/path/to/Study.blend","acceptLosses":true}`. For live IK and compatible strips, set `editableMotion` to true on both calls. Repeat the review if the scene changes. See [native and scripting examples](PARITY_BLEND.md#save-a-new-blender-scene).

## Check a modeling step

After `build_steps`, `automation_run`, mesh edits, primitive creation, transforms, copies and modifier changes, a successful reply may include `stepNotes`. Each note gives a `kind`, a short `summary`, plain-language `advice` and the relevant `objectIDs`. MacPoly evaluates the finished batch once and leaves the project and its undo history alone. Review the advice against the artist’s intent before making a correction.

For example, a 10 cm gap between a shelf and a stand can produce advice to move the shelf by `[0, -0.1, 0]` in world meters. For an unparented shelf, call `object_transform` with `{"object":"Shelf","relative":true,"translation":[0,-0.1,0]}`. A rotated or scaled parent requires conversion to its local space. Check the next picture.

The checks cover near misses, floating or half-buried parts, tiny or disproportionately large objects, coincident copies, openings in solids, reversed components and missed Boolean cuts. A warning is normally shown once until a later edit clears it. Replies show at most six new notes. Checks are best effort on visible static geometry, with a short time budget, a limit of 2,048 scene objects and a limit of 50,000 faces per mesh. Complex modifier stacks and deformed geometry can be skipped. Use `scene_validate` and visual checks before delivery.

## 1. Two Operating Modes

| Mode | Command | GUI Required | Live Metal Viewport | `Cmd-Z` Undo | Best For |
| --- | --- | --- | --- | --- | --- |
| **Live in the app** | `macpoly mcp --live` | MacPoly opens by itself | You watch each step | One step per tool call | Building with an agent while you watch or help |
| **Headless Server** | `macpoly mcp [--file <path.macpoly>]` | None (zero `NSApplication`) | Offscreen Metal `OffscreenRenderer` | In-memory `TransactionHistory` | CI pipelines, automated prop generation, batch scene edits & renders |

### CLI Usage

```bash
# Headless MCP server starting with a fresh default scene
macpoly mcp

# Headless MCP server preloaded with an existing .macpoly package
macpoly mcp --file Examples/Windmill.macpoly

# Build in the MacPoly app while the person watches
macpoly mcp --live

# List every tool instead of the everyday ones
macpoly mcp --live --all-tools

# Live bridge targeting a custom Unix domain socket path
macpoly mcp --live --socket /path/to/macpoly.sock
```

> **Note:** `--live` opens the MacPoly app that the helper came with when it is not running, without bringing it to the front. With `--socket`, or when the helper is outside the app, MacPoly must already be running; otherwise the command explains this on `stderr` and exits with code **5**. `stdout` only carries MCP messages.

---

## 2. Connect an Agent

Open **MacPoly → Settings (`⌘,`) → Agents** and use the button beside your agent:

| Agent | What the button does |
| --- | --- |
| Claude Code, Codex | Copies one command to paste in Terminal |
| Claude desktop app, Antigravity | Asks first, then adds MacPoly to the agent's settings file. Other settings stay, and a copy of the old file is kept beside it |
| Cursor | Opens Cursor, which asks you to confirm |
| Another agent | Copies the settings below |

Then ask for something, such as "Build me a small cabin at sunset in MacPoly."

### Settings for another agent

```json
{
  "mcpServers": {
    "macpoly": {
      "command": "/Applications/MacPoly.app/Contents/Helpers/macpoly",
      "args": ["mcp", "--live"]
    }
  }
}
```

### Headless Configuration

```json
{
  "mcpServers": {
    "macpoly": {
      "command": "/Applications/MacPoly.app/Contents/Helpers/macpoly",
      "args": [
        "mcp"
      ]
    }
  }
}
```

---

## 3. Tool Catalog

Agents see a short list of everyday tools first. Ask `tools_find` in plain words, for example "turn the lamp down" or "open Chess by Candlelight". The first search includes the map of all tools, grouped by area. An uncertain search also returns the map. Request `map` to see it again, or `map: lighting` to see just the matching areas. A topic search leaves the full map available for the first ordinary search.

Copy any tool name from the map into `query` to get just its schema. A precise name skips the map. You can call it by name or pass its name and settings to `tools_run`. MacPoly refuses unknown settings and suggests the nearest valid name.

Run `python3 Scripts/Parity/tool_discovery.py /path/to/macpoly` from the repository root to check the first three suggestions and measure response times for 40 requests. Add `--render /path/to/new.png` to find, open and render a bundled example through the same connection.

`build_steps` runs many steps in one call, with the same commands as [scripts](SCRIPTING.md). They become one undo step, and if one is refused, nothing changes. Agents can write names wherever a command wants an ID. A refused step is named with its number, its command and the object it was about. `build_commands` describes the commands. If one name is unknown, it still describes the others and says what may have been meant. `objects_join` joins several objects into one mesh.

MCP clients automatically discover full JSON input schemas via `tools/list`. Tools are organized across the full MacPoly authoring pipeline:

### Document, History & Selection
- **Document lifecycle:** Create new default or empty documents, open existing `.macpoly` packages, inspect full scene hierarchy/counts/world bounds/diagnostics, and save packages atomically to disk.
- **Undo / Redo:** Query undo/redo stack summary (`canUndo`, `canRedo`, action labels, dirty state) and invoke `undo` / `redo`. In `--live` mode, every tool mutation registers as a discrete `NSUndoManager` step.
- **Selection:** Query and update object or component (`vertex`, `edge`, `face`) selection state without dirtying the document.

### Scene Graph, Primitives & Transforms
- **Primitives, hard-surface, architectural, product-design, structural, gemstone, organic, maritime & terrain generators (V2.2–V3.3):** Add procedural primitives (`cube`, `plane`, `uvSphere`, `cylinder`, `cone`, `torus`), manifold filleted enclosures (`object_add_rounded_box`), involute-style mechanical spur gears (`object_add_gear`), 3D helical coil springs (`object_add_helix`), classical fluted columns (`object_add_fluted_column`), helical spiral staircases (`object_add_spiral_staircase`), deterministic branching courtyard trees (`object_add_procedural_tree`), multi-biome eroded 3D landscapes (`object_add_terrain`: `alpinePeaks`, `canyonMesa`, `rollingHills`, `volcanicCrater`), razor-faceted Round Brilliant & Emerald Cut Gemstones (`object_add_gemstone`), watertight Classical Semicircular & Pointed Gothic Archways (`object_add_archway`), icosahedral Geodesic Spheres & Thin-Walled Crystal Geodesic Cloche Domes (`object_add_geodesic_dome`), Venetian Arched Stone Footbridges (`object_add_arched_bridge`), smooth-lofted Gondola Boat Hulls (`object_add_boat_hull`), multi-material Ornate Canal Lantern Posts (`object_add_lantern_post`), **thin-walled hollow Crystal Wine Goblets (`object_add_wine_glass`)**, **sculpted Mid-Century Modern Lounge Chairs (`object_add_midcentury_chair`)**, **Spun-Metal Dome Pendant Lamps (`object_add_pendant_lamp`)**, empties, collections, and linked/unlinked duplicates.
- **Hierarchy, transforms, precision layout & batch scene automation (V2.7–V3.3):** Reparent objects, organize collections, toggle viewport/render visibility or locks, rename objects, set local/world translation, Euler/quaternion rotation, scale, apply transforms, run atomic multi-object alignment/distribution (`scene_align_and_distribute`), **deterministically scatter linked object instances onto any surface in 1 undoable transaction (`scene_scatter_objects`)**, and **atomically swap materials across every object in the scene (`scene_batch_material_replace`)**.

### Draw on a surface

Use `draw_piece` for a rope, vine or wooden fence that follows an existing model. Use `curve_draw` for a plain path. For a four-metre cube named Wall centered at the origin, this stroke runs across the top.

```json
{"piece":"vine","on":["Wall"],"points":[[-1.5,2,0],[0,2,0.3],[1.5,2,0]],"maxTriangles":3000}
```

Give 2 to 1,000 world coordinates in metres. Limit the target with `on` to keep the stroke on the intended surface. The reply reports the measured length, point count and evaluated triangles. Undo removes the stroke as one edit.

### Mesh Topology, Booleans, Curves, Remesh, Baking & Modifiers
- **Parts in words:** `mesh_extrude`, `mesh_inset`, `mesh_bevel`, `mesh_reshape`, `mesh_open`, `mesh_simplify`, `edge_set_values` and the build step `mesh.edit` take a `part`, such as `"top rim"` or `"vertical edges on the left"`. See [Parts of a mesh in words](SCRIPTING.md#parts-of-a-mesh-in-words). Words with more than one meaning change nothing, and the answer lists the choices with how much each would pick. `mesh_select_faces` finds a part, tells its IDs and selects it in the app, so the person sees what is meant.
- **Materials:** `scene_inspect_material_usage` lists every material with its ID, main values and the objects that use it, for the whole scene or one object with its children.
- **Points of one part:** `mesh_points` reads where the points of one mesh are, up to 5000 per call, in world or object coordinates. With `frame` they follow the pose and modifiers at that frame. `export_obj` with `object` writes its children too, unless `children` is false.
- **Half-edge mesh operations:** Inspect mesh topology statistics and bounds, run deterministic `PolyGeometry` modeling operations (extrude, inset, bevel, loop cut, merge/weld, triangulate, recalculate/flip normals, join/separate).
- **Advanced V1.3–V1.9 modeling, sculpting & repair:** Exact CSG Booleans (`mesh_boolean`), plane bisect (`mesh_bisect`), curve sweep & lathe (`object_add_curve_sweep`, `object_add_lathe`), drawing and editing curve objects (`curve_draw`, `curve_edit`, see [Editing Curves](CURVE_EDITING.md)), 3D extruded beveled text (`object_add_3d_text`), SDF voxel remesh (`mesh_voxel_remesh`), quad remesh that follows edge flow (`mesh_quad_remesh`, see [Retopology](RETOPOLOGY.md)), worn edges and crevice dirt baked from the shape (`object_wear`, see [Wear and Dirt](WEAR_AND_DIRT.md)), layered texture painting on the surface (`object_paint`, see [Texture Painting](TEXTURE_PAINTING.md)), QEM decimation (`mesh_decimate`), **One-Click Mesh Auto-Repair (`mesh_auto_repair`)**, sculpt strokes with stamps and automatic protection (`mesh_sculpt_stroke`), face sets (`mesh_face_sets`), mask tools and extraction (`mesh_sculpt_mask`), trimming with an outline (`mesh_sculpt_trim`, see [Sculpt Tools](SCULPT_TOOLS.md)), and BVH high-to-low map baking (`bake_maps`).
- **Colors on points and faces (`mesh_paint_colors`):** `fill` colors whole meshes or the given `faceIDs`, `stroke` paints along world points with `radius`, and `inspect` reports layers and common colors. `wholeFaces` gives each face one flat color. No image or UV map is needed. The first paint moves the plain color of the material into the mesh and turns the material white, so new paint has exactly the given color. Shapes that share the material keep theirs. `color` is sRGB here, and `paletteColor` names a color of the palette instead. The script commands `mesh.paintColors` and `mesh.fillColors` take linear colors, as other script commands do.
- **One palette for the project (`project_palette`):** named colors with looks such as Summer, Winter and Night. One call can make the palette, add looks and colors, link materials, paint objects and choose the look, all in one undo step. Without settings it reports the palette. `collect` makes one from what the project shows. New figures from `character_add` take the colors named Skin, Hair, Top, Bottom, Shoes and Eyes, swatches from `game_asset_palette` made of linked materials follow along, and `mesh_paint_colors` takes `paletteColor`. The script commands are `palette.get` and `palette.edit`.
- **Paint strokes (`object_paint`, action `stroke`):** Besides `radius`, `strength`, `hardness`, `spacing`, `scatter` and `angle`, a brush takes these switches:
  - `buildUp`: passing a place again in the same stroke adds paint. Off by default.
  - `randomAngle`: turns every dab at random. Off by default.
  - `pressureSize`: light pressure paints narrower. On by default.
  - `pressureStrength`: light pressure paints fainter. Off by default.

  A stroke with too many dabs for its fine brush is refused as a whole. `fill` with `faces` paints those faces of the edited shape and everything that sculpt levels and modifiers make of them. It refuses faces that the edited shape does not have, and `faces`, `points` or `tolerance` that do not fit the `region`.

  Values of the wrong type are refused before anything changes. So are a `size` or `separateTiles` that existing paint layers cannot follow. A stroke that left something out lists it under `warnings`: it reached its memory limit, or met faces without a place in the UV map.
- **Non-destructive modifier stack:** Add, configure, reorder, toggle, remove, or apply modifiers (Mirror, Subdivision, Solidify, Bevel, Array, **SimpleDeform Twist/Bend/Taper**, **3D fBM Noise Displace**) with deterministic evaluation diagnostics.
- `modifier_shape`: Add or change picture relief, waves, bend between two objects, build up, follow, body from edges, projected pictures, hide part and triangulate.
- `modifier_limit`: Limit a modifier to a vertex group, bone, sculpt mask, height, distance or picture, and choose where it is shown.
- `modifier_copy`: Copy modifiers to other objects and report what could not come along.
- `group_edit`: List, assign, fill, rename and remove vertex groups. See [Modifiers and groups](MODIFIERS.md).

### Character Rigging, Weight Painting, IK, Shape Keys & Physics (V1.5–V2.0)
- **Skeletons, skinning, 1-click IK characters & weight paint:** Create hierarchical skeletons (`rig_create_skeleton`), spawn a complete 15-joint Dual-Quaternion-skinned Studio Robot with 2-Bone Analytic IK in one call (**`rig_add_articulated_character`**), bind meshes with automatic weights (`rig_bind_automatic_weights`), **3D spherical vertex weight painting (`rig_paint_weights`)**, pose joints (`rig_pose_joint`), add 2-Bone Analytic or FABRIK IK constraints (`rig_add_ik`), bind by the shape of the mesh (`rig_shape_weights`), smooth, sharpen, limit, clean, mirror or grade weights (`rig_weight_tool`), read or set exact weights point by point (`rig_get_weights`, `rig_set_weights`), take bones away for a game and hear how far the surface moves (`rig_reduce_bones`), paint along a path (`rig_weight_stroke`), pose several bones with optional keys (`rig_pose_edit`), make bones follow curves, objects or other bones (`rig_bone_relation`), place a human rig in a mesh (`rig_add_human`), read motion paths (`motion_trails`), and author/animate Shape Keys (`shape_key_add`, `shape_key_set_weight`).
- **Shape keys and faces:** Add a key (`shape_key_add`), then move its points, rename, reorder, mute, solo, mirror, blend, copy, limit its range or let it work in one area only (`shape_key_edit`). Put sliders beside a face and write their keyframes (`face_slider_edit`). `shape_key_set_weight` stays inside the range of the key. See [Shape keys and faces](SHAPE_KEYS.md).
- **Deterministic physics simulation (V2.0):** Fixed-step rigid-body dynamics baked to undoable animation clips (`physics_simulate_rigid_bodies`) and XPBD cloth draping with wind & obstacle collisions (`physics_simulate_cloth`).
- **Asset library:** Find, add, link and offer models, materials, worlds, poses and geometry nodes across projects (`asset_library`). See [Asset library](ASSET_LIBRARY.md).
- **Collisions, joints, cloth and soft bodies:** Set up objects (`object_physics`), join them (`physics_joint`), choose gravity, wind, floor and frames (`physics_scene`), then solve, check or remove the result (`physics_simulate`). See [Physics from Tools and the Command Line](PHYSICS_AUTOMATION.md).
- **Particles, forces and shattering:** Let meshes give off particles (`object_particles`), add and aim wind, a vortex, an attraction or turbulence (`force_field`), and break a closed mesh into pieces that hold together until something hits them (`object_shatter`). Omit `strength` for an automatic stability check. An explicit weak strength is kept. Check `warning` and, when available, use `neededStrength` to keep the pieces together at rest. `starter` sets everything at once, such as `sparks` or `snow`. Forces also move falling objects, cloth and soft bodies. The commands `particles.set`, `force.add`, `shatter.break` and the ones beside them change the same settings, and there colors and sizes over life are one flat list of numbers. See [Particles](PARTICLES.md) and [Forces and Shattering](FORCES_AND_SHATTERING.md).
- **Smoke, fire and fog:** Add, change, inspect or remove a volume (`scene_volume`), then bake, check, cancel or clear smoke and fire (`volume_bake`). Fog needs no bake. With `fit` a new box is placed as **Add** places it in the app. `flameDetail` adds fine tongues when fire is drawn; 0 shows only the simulation. A new fire lights its surroundings in the quick views, and `firelight` sets how strongly; 0 turns it off. With `wait: false` a bake runs in the background. In the app the person sees it with your name and can cancel it. While they have paused you or edit by hand, a finished bake waits (`waitsForPerson`) and is stored when you may build again. If you disconnect before that, the person decides whether to use it. Checking and cancelling your own bake always works. Bakes of the person or of another agent are not yours to cancel. `volume_convert` turns one frame of baked smoke or fire into a closed mesh, or meshes into fog of the same shape.

### Procedural Geometry & Shader Node Graphs (V1.6)
- **Geometry nodes:** Create procedural node graphs (`create_geometry_node_graph`), add/connect typed generator, transform, noise displace, and deterministic scatter nodes (`add_geometry_node`, `connect_geometry_nodes`), and attach graphs to scene objects (`attach_geometry_node_graph`).
- **Shader nodes:** Create procedural shader graphs (`create_shader_node_graph`), author noise/voronoi/gradient/ramp/PBR nodes with live Metal MSL compilation, and bake procedural PBR textures (`bake_shader_graph`).
- **[Material nodes](MATERIAL_NODES.md):** List every node (`material_nodes_catalog`), read, build and edit graphs that keep a material up to date (`material_nodes_get`, `material_nodes_set`, `material_nodes_edit`), apply a ready material (`material_nodes_apply_ready`), make outdated images again (`material_nodes_update`) and remove the nodes while keeping the look (`material_nodes_remove`).

### Materials, UVs, Cameras, Lighting & Animation
- **PBR 2.0 materials & Smart UVs (V2.4):** Create/edit PBR materials (base color, metallic, roughness, clearcoat, transmission, IOR, sheen, emissive, opacity), assign material slots, run UV projection/unwrap/packing, or run one-click **Smart UV Auto-Seam, LSCM Unwrap & Texel Density Equalizer (`uv_smart_unwrap`)**. Edit a map in place with `uv_edit` and save it as a picture with `uv_layout_image`, see [Editing UVs](UV_EDITING.md). Set how large a material's pictures are in the real world with `material_real_size`, see [Real materials](REAL_MATERIALS.md), give plain materials the surface their names speak of with one call of `make_realistic` (`preview` reports first), and age an object with edges, dirt, dust, drips, fingerprints and wetness in one step with `object_wear`, see [Wear and dirt](WEAR_AND_DIRT.md).
- **Light layers (`light_layers`):** Use `light_mix` with `action: groupEach` to give each ungrouped lamp a separate control in a single undo step. Use `light_layers` to render a ray traced picture and split its light. `matte`, `reflections`, `throughGlass`, `glow` and `fog` add up to the picture, and so do `direct` and `bounced` with `glow` and `fog`. `shadow` is the light that something blocks. Save one EXR file with `outputPath`, PNG files with `outputDirectory`, or look at a few layers with `includeImages`. The reply gives each layer's share of the light, which tells you quickly whether a scene lives from reflections or from bounced light. The scene's glow is only in the whole PNG picture, not in the layers or the EXR file.
- **[Shared textures](TEXTURE_SETS.md):** Give several textured objects one material and one set of images (`texture_set`), bake light and shadow into a second UV map (`light_bake`), or draw color, roughness, metal, glow, normal, occlusion, curvature and height from detailed models onto their low-poly copies (`detail_bake`).
- **[Anime look](ANIME_LOOK.md):** Draw materials with clean tones and ink lines, the same in the working view and in final pictures (`material_anime`). Start with a `preset`, then change single settings: tones, shade in folds (`foldShade`) and in gaps (`contact`, above 1 for the dark gaps between strands of hair), shine, ink lines (`line`, `innerLine`, `frame` for faces), flecks as in stone (`speckle`) and worn edges (`wear`). Sizes are in meters. `figures` draws a whole character in one step.
- **Cameras, Auto Studio Stage, Volumetric Atmosphere & cinema post-FX (V2.2–V2.9):** Create/position perspective and orthographic cameras, auto-frame any subject at exact azimuth/elevation/focal length with calibrated DoF `focusDistance` (**`camera_frame_subject`**), configure directional/point/spot/**physical rectangular softbox area lights (`add_area_light`)**, stage an entire scene in one atomic step with **Auto Studio Stage (`studio_stage_scene`: seamless cyclorama + 3-point softboxes + 50mm Hero Camera + Cinema Post-FX)**, select HDRI IBL environments, configure **Physically-Based Analytical Exponential Height Fog & Atmospheric Haze (`configure_atmosphere`: `clear`, `goldenMist`, `blueHourHaze`, `alpineFog`)** shared identically across Raster and Path Tracer, and control real-time SSAO, HDR Bloom, FXAA 3.11, Vignette, and Exposure EV (`configure_post_process`).
- **Animation & 360° Turntables (V2.3):** Inspect/create animation clips, set/delete keyframes on transform tracks, evaluate posed frames deterministically, or generate a seamless looping 360° orbital camera or object spin clip in one step (**`animation_create_turntable`**).
- **Motion into keys:** `motion_to_keys` turns constraints, bone attachments, drivers, goals and physics into plain keys that look the same on every frame. `preview` says how many keys and how far off, and changes nothing.
- **Pose tools:** `rig_pose_shape` relaxes a keyed pose toward the keys around it, pushes it to exaggerate it, or carries it forward to later keys. `preview` says how many keys change.
- **Key sets:** `key_set` keys position, rotation or scale only, a whole pose, a face, or only what has keys, and keeps own sets in the project.
- **Objects on bones:** `object_attach_to_bone` puts a sword in a hand or a hat on a head, picks it up and lets it go at a frame, and lists who holds what. `constraint_add` with `targetBone` lets a light or camera look at a bone, or copies its place, turn or size.

### Visual Feedback Loop (Raster + Hardware Metal Ray-Traced Path Tracer)
- **`composite_graph`:** Everything the compositing canvas does: ready looks, adding, connecting, setting, muting and removing steps, picking mask objects by a point in the picture, sources, use in renders, and pictures of any step. The commands `composite.get`, `composite.look`, `composite.add`, `composite.set`, `composite.source` and `composite.edit` do the same edits in scripts and `build_steps`, and accept and refuse the same values.
- **`deliver_shots`:** Makes a shot list with a copy of the project, and renders or resumes one.
- **`render_frame`:** Evaluates the scene at full quality for a chosen frame, camera, render engine (`raster` or hardware ray-traced `pathtracer` with a noise filter that keeps fine detail, textured PBR, and thin-lens DoF), shading mode (`wireframe`, `solid`, `materialPreview`, `sceneLit`, `pathTraced`), resolution (`16..4096`, or up to 16,384 a side with `pathtracer` and an `outputPath`; `size` takes `HD`, `4K`, `8K` or `16K`, and `estimateOnly` tells the time and memory first), sampling, optional straight-alpha transparency, and optionally the light of one of the app's looks (`viewLight`, such as `goldenHour` or `goldenHourNight`) for a scene without lights or a sky of its own. Returns structured render metadata **and** an inline base64 PNG MCP image block so multimodal agents can directly inspect their own 3D work.
- For a path-traced picture without denoising, set `tameDots` to 2 to limit stray bright pixels. This caps each indirect contribution at twice white after exposure. Choose 0 to disable the limit. Leave it off with denoising to retain the most light.
- **`render_multiview_contact_sheet`:** Computes exact evaluated world bounds and renders a single 2×2 auto-framed contact sheet via Metal `OffscreenRenderer` containing four labeled views:
  1. **Top-Left (`FRONT +Z`)** — Orthographic front elevation
  2. **Top-Right (`RIGHT +X`)** — Orthographic right profile
  3. **Bottom-Left (`TOP +Y`)** — Orthographic plan view
  4. **Bottom-Right (`3/4 PERSPECTIVE`)** — Auto-framed 50 mm perspective hero angle

  Returning all four views in one compact image lets vision-capable AI agents immediately verify silhouette, proportions, alignment, floating parts, and lighting in a single round-trip.

### Interchange, 3D Printing (STL), Round-Trip USDZ & One-Click Asset Delivery (V1.7–V2.8)
- **What an export leaves behind.** Every export names it in `lost`. Anything that is not approved in `allowLoss` stops the export with `UNAPPROVED_EXCHANGE_LOSS` before a file changes, and the answer says what to allow.
- **Same words everywhere.** `position` and `translation`, `object` and `objects`, `search` and `query` and other pairs with one meaning are accepted by every tool that has one of them. `scene_undo` with `steps` takes back a whole wish at once, or nothing.
- **STL approvals**. Pass `allowLoss` to `export_stl` only for the omissions you accept. A missing approval returns `UNAPPROVED_EXCHANGE_LOSS` with the required codes before output changes. Existing files require `overwrite: true`. An unstyled triangle mesh in an empty transparent scene requires no loss approval. See [exchange profiles](PARITY_ADDITIONAL_FORMATS.md).
- **Matching game sets:** `game_set_looks` takes a game in one sentence and draws the same five pieces in three looks to choose from. `game_set_build` puts the chosen set into the project, with shared materials, a palette, detail levels and collision, and replies with the game check. Call it with only `look` to change the whole set later. `game_set_check` gives the rules of the look (materials, thickness, edge widths, triangle budget) and names the pieces that don't fit. For a theme without ready pieces, give `style` your own colors and proportions and build pieces that follow the rules. See [Game Sets](GAME_SETS.md).
- **Inside Out Parts:** `mesh_turn_right_side_out` turns parts whose faces look inward, closed or open only at a small end, with their detail levels. `render_frame`, `scene_validate` and `game_asset_check` name them, because lamps can't light them in final pictures.
- **Game Assets:** Give props detail levels and collision (`game_asset_set`), let characters walk through arches and into huts with collision that keeps openings free (`game_asset_hollow`), see what the engine will read and what the file would lose (`game_asset_check`), bring down images that are too big for the size on screen (`game_asset_textures`), draw flat cards that replace a prop far away (`game_asset_far_picture`), then write FBX, GLB or glTF for Unreal, Unity or Godot, one file per object (`game_asset_export`). `joinColors` lets all plain colors in a file share one material, so the game has fewer draw calls, and the check tells how many it would save. An object that can't be exported is listed with its reason and the others are still written, unless the agent asks for all or nothing. Choose which clips go in, such as only Idle and Walk. Each call takes a list of objects.
- **Fit a character from a picture.** Add one upright, front-facing, full-length illustration or photo with `scene_reference_picture`. Pass the returned `pictureID` as `picture` to `character_add`, or use a unique reference name, e.g. `{"name":"Alice","picture":"Atelier","hair":"twinBraids","skirt":"cardSkirt","bareLegs":true,"colors":{"lips":"#ac182f"}}`. Local pose detection estimates head size, leg length and shoulder width. The result includes `pictureFit` with the chosen proportions. Explicit settings override the estimates and sampled colors. Defaults are 1.72 m, anime and medium detail. The body uses preset geometry. Set `skirt` to `layeredSkirt` or `cardSkirt` for a swinging skirt. The bottom swatch colors the fabric. Follow with `character_ruffle` or `character_dress` for clothing and `character_moves` for motion.
- **Placing figures** — With no `translation`, `character_add` and `animal_add` look for space near the origin using visible meshes at rest. The reply includes the chosen `translation`. For precise staging or a set that surrounds the actor, give the coordinates explicitly, including `[0,0,0]` for the origin. This is a placement estimate and does not check motion or evaluated modifiers.
- **Characters that move:** `character_add` makes a body with bones, weights, colors and clips for idle, walk, run, jump and attack in one call and one undo step. Choose a build (hero, tall, small, stocky, realistic), sizes, colors, a feel (natural, bouncy, heavy) and a pace. `detail` goes from `lowPoly`, about 820 triangles, to `highest`, with folds in the clothes, separate fingers and about 250,000 triangles. Every detail has the same skeleton and takes the same moves. The face has shape keys with ARKit names, such as `eyeBlinkLeft`, `jawOpen` and `mouthSmileLeft`, and four sliders for them; set `expressions` to false to leave them out. `character_moves` gives the same moves to any human armature, also an imported one with common bone names. Each move is worked out from the legs and shoes at hand, so feet stay flat and do not slide, and the reply gives the speed at which the game has to move the character. It also has front, back and side flips that fall at real gravity, and a stance and a blow each for a one-handed and a two-handed sword. For those, the hands close and the reply says where the handle goes. `motion_check` finds sliding or sunken feet, flights that fall too fast or too slowly, loops that jump, sudden jumps and gaps between parts, with the frame and what helps. `move_transfer` brings any move to another armature in one call: name the target and either a clip or a motion file (BVH, FBX, GLB, USD). It matches the bones, keeps planted feet and two-handed grips, fits the pace to the legs, checks the result and replies with the matches, the speed and what looks wrong. `dryRun` shows all that first, `matches` corrects a bone. Scripts have `character.add`, `character.moves`, `motion.transfer` and `motion.check`.
- **Everyday gestures** — With `character_moves`, use `wave`, `nod`, `shakeHead`, `point`, `cheer`, `sitDown`, `talk` or `dance`. The character stays seated after `sitDown`, while `talk` and `dance` loop.
- **Animals that move:** `animal_add` makes a four-legged animal with bones, weights, colors and clips for standing, walking, trotting, galloping and quarter turns in one call and one undo step. The dog, the horse and the deer are one low-poly body of about 860 to 910 triangles with other numbers. Start from the closest one and change lengths, angles, `hooves`, `mane`, `antlers` and colors to get a fox, a cow or a donkey. `animal_shape` changes an animal later. It keeps its place, bones, materials and clips, and the moves are made again for the new legs. `animal_moves` makes the moves at another pace. Feet stay where they step, and the reply gives the speed at which the game has to move the animal. `motion_check` checks animals too. In the app, animals are in the Add panel, and the inspector has the same settings as sliders. Scripts have `animal.add`, `animal.shape` and `animal.moves`.
- **Hair:** `character_hair` puts a hairstyle on a character, fitted to its head and skinned to its bones, as solid locks, cards or fine strands. Drawn styles such as `twin_braids` have layers of pointed locks and braids, which `layers` changes. Call it again with only the settings that should change. The reply gives the triangle count. Curl, fray or braid hand-groomed hair with `configure` in `mesh_groom`. Scripts have `character.hair`. See [Hair](HAIR.md).
- **Clothes:** `character_dress` puts a whole outfit or single pieces on a character: trousers, shirt, boots, jacket, hat. They fit any build and detail, bend with the bones and go out with the character. Call it again with only the settings that should change. `triangles` limits all clothes together. The reply lists the pieces, their triangles, and the moments in the clips of the character where something shows through. Scripts have `character.dress`. See [Outfits](OUTFITS.md).
- **Ruffles:** `character_ruffle` gathers cloth around a figure: a layered skirt or an overskirt at the `waist`, a collar at the `neck`, puffed `sleeves`, and cuffs at the `wrists`. The cloth is fitted to the body and to what it wears, falls in folds and follows the bones. Under every skirt are short `bloomers`, cut from the body, so hips and upper thighs stay covered in every pose. Set `bloomers` to false when the character already wears some. `add` makes a ruffle, `change` keeps every setting that you leave out, and `list` returns the ruffles with their settings. Numbers without a unit are shares, and `facing` is in degrees, positive to the wearer's left. `triangles` limits one ruffle. If the limit is too small, the reply names the smallest one that works. Examples, each with `"action": "add"` and the `skeleton`:
  - A skirt with a long smooth layer, four short ones and a slit: `{"place": "waist", "layers": 5, "length": 1.4, "top": 0.46, "rise": 0.35, "spread": 0.45, "opening": 0.12, "slit": 0.45, "facing": 24, "fullness": 2, "depth": 0.3, "flare": 0.12, "print": "cardSuits"}`
  - An overskirt in deep folds that is open in front: `{"place": "waist", "layers": 1, "length": 1.45, "opening": 0.36, "rise": 0.7, "spread": 1, "points": 0.7, "depth": 0.8, "fullness": 2.8, "edge": "plain", "color": [0.13, 0.01, 0.018, 1]}`
  - Sleeves with two puffs and a tight band between them: `{"place": "sleeves", "layers": 2, "length": 1.35, "flare": 0.32, "depth": 0.5}`
  - A skirt in a turn takes `lift` and `swirl`. `waves` curls its hems, also when it does not fly, and `gathers` sets the fine folds below the belt. Of two ruffles at the waist the newer one lies over the other, or the one with the higher `over`. When the lower one changes, the upper one is fitted again. With `swing` above 0 a skirt swings in every move and makes way for a leg that comes forward, and `stiffness` sets how springy it is. New skirts have it off. The swing is written into the clips as ordinary keys. After you change a clip by hand, change the skirt once more to write it again. `symbolSize` and `symbolRows` set how large the hearts and clubs of a print are and whether they stand in two rows. `symbols` gives each one a place of its own: `["heart 1 -20 0.5 0.8", "club 2 35"]` is a heart on the first tier, 20 degrees to the right of the wearer, half way down and a little smaller, and a club on the second. They always stay whole. An overskirt with `opening` near 0.86 and `lift` flies as a ribbon.
- **Guns:** `character_gun` gives a character a rifle or a pistol in one call: a simple gun that fits its hands and arms, held by the right hand, with clips for ready, aim, fire, reload and run. The bolt or slide and the magazine are objects of their own that move in the clips. `hitFrame` tells when a shot leaves. Call it again to change the moves of a gun that is there. A hand shows one gun, so the other kind is hidden.
- **Characters:** Put bones in a standing figure (`rig_add_human`), then animate it with a list of whole poses measured from rest (`rig_animate`). Cycles can mirror a step and loop. Feet can stay flat however the leg bends. One color palette for a whole set (`game_asset_palette`) lets all assets share a material, and changing a swatch recolors them all. Bring in a picture with `image_add`. `mesh.add` in `build_steps` takes plain lists of points and faces.
- **Export, Import & 3D Print Prep:** Export `.glb` (with skins & morph targets), `.obj`, **Binary/ASCII millimeter `.stl` (`export_stl`)**, or 64-byte-aligned Apple Quick Look / RealityKit `.usdz` / `.usda` (`export_usdz`), **round-trip import `.stl` with automatic spatial vertex welding (`import_stl`)** USD scenes in text or binary form (`import_usdz`) and binary FBX with skeletons, shape keys and clips (`import_fbx`), look at or add several files of any kind at once, Alembic included (`import_scene`), record a mesh's motion or play and save PC2 and MDD files (`motion_cache`), run **`scene_print_prep_check`** to inspect watertightness, build-plate fit (mm), exact volume (cm³), and estimated PLA filament weight (g), or invoke **`deliver_asset_package`** to atomically produce `.glb`, `.usdz`, `.obj`, a 2×2 multiview contact sheet PNG (with inline base64 preview), and a SHA-256 checksummed `delivery-manifest.json` in one call!

---

## 4. Watch, Pause, Take Over, Hand Back

When an agent starts, its project opens in a window that shows only the work. A caption lists what it is doing.

- **Pause** stops the agent before its next change. It can still look at the scene.
- **Take Over** brings back all tools for you, and the agent waits.
- **Hand Back** lets the agent go on. It is told what you changed and asked to keep it.
- **Build Together** lets you and the agent both make changes.
- Each tool call is one undo step, marked with the agent's name. The agent can only undo its own latest step, never yours.

Agents use three tools for this: `session_status` says whether they may build and what changed, `session_say` shows the person one line, and `session_wait` waits for the person.

**Settings → Agents** turns this on or off and lists the connected agents.

### Cancelled calls, timeouts and lost connections

- **Cancel:** `notifications/cancelled` ends a call. When nothing of it is in the project yet, nothing will be, and the person sees it as stopped. When part of a change is in already, MacPoly finishes it, so that no half is left.
- **Timeout or lost connection:** The work goes on. Send the same call again to get its answer, marked with a note. Nothing is done twice. Programs send the same notice for a cancel and for a timeout, so MacPoly goes by its `reason`: one that speaks of a timeout does not end the work.
- **What counts as a repeat:** The same tool and settings, as the agent's next change, within five minutes of the end of the work, in the same project with no change since. After a restart MacPoly knows an agent only by the name its program gives, which is why the note is always there.
- **One more on purpose:** An answer that arrived is never handed out again, so the same call makes a second copy.

### Scripts from agents

An agent can also write a script for work with loops and math. This is off until you turn on **Let agents run scripts** in **Settings → Agents**.

1. MacPoly shows you the whole script and what it asks to do, such as looking at objects or changing materials, each with its line. The script gets that and nothing else. Nothing happens until you choose **Run Once** or **Always Allow This Script**. An allowed script runs without a question until anything about it changes, or until MacPoly finds that it asks for more than you allowed. MacPoly then asks again and shows what changed.
2. The script works on a copy, and the view shows it growing. **Pause** holds it, and **Stop** or **Take Over** ends it. A script that you ended asks again next time, even when you allowed it.
3. When it finishes, its work becomes one undo step with the agent's name. After an error or a stop, the project stays as it was.

An allowed script has the same limits as any other. **Settings → Agents** lists the scripts you allowed, and you can remove them there. The list stays on this Mac and is never part of a project, and agents cannot read or change it.

A script runs in a macOS sandbox. It has no access to your files, the internet or other programs, and it has two minutes. If MacPoly cannot tell from the text what a script will ask for, it refuses the script without asking you and tells the agent how to write the list. Agents use `script_guide` to learn how to write one, `script_run` to send it, and `script_wait` for the result.

---

## 5. Security & Undo Safety Model

MacPoly's MCP architecture is designed to be **local-first, zero-network, and non-destructive**:

1. **Owner-Only Local Unix Domain Socket (`0600`):** The live bridge listens exclusively on a per-user local Unix domain socket protected with POSIX `0600` permissions, and the app refuses connections from other users. No TCP or UDP ports are ever opened, and no remote network connections are accepted.
2. **Zero Cloud / Zero Telemetry:** All geometry evaluation, Metal rendering, and JSON-RPC handling execute strictly offline on your Mac.
3. **Undo:** Every tool call in `--live` mode is one undo step, so `⌘Z` takes back an agent's work step by step.
4. **Live Preview Protection:** If you are mid-drag in an interactive modal tool preview (Move, Extrude, Inset, Bevel, Loop Cut), incoming conflicting MCP mutations are rejected cleanly rather than corrupting your in-progress edit.
5. **No Silent Overwrites:** Scene mutations happen in memory; saving to disk uses MacPoly's atomic, generation-checked `PackageWriter` and never silently overwrites external changes.
6. **Test Isolation:** When `MACPOLY_ISOLATED_DEFAULTS=1` is set (such as during automated UI test runs), the live MCP bridge auto-start is skipped so test runs remain fully isolated from active user sessions.

---

## 6. Example Agent Workflows

### A. Iterative Prop Modeling with Visual Self-Critique (Live Mode)
1. Connect your agent in **Settings → Agents**. MacPoly opens when the agent starts.
2. Prompt your MCP-connected agent:
   > *"Build a stylized lantern prop centered on the origin with a beveled base, four corner struts, glass core, and warm point light inside. Inspect the proportions after blocking it out and refine before saving to `Lantern.macpoly`."*
3. The agent:
   - Inspects the active document and adds primitives + modifiers + PBR materials while you watch each step appear live in the Metal viewport.
   - Calls `render_multiview_contact_sheet` to visually verify `FRONT +Z`, `RIGHT +X`, `TOP +Y`, and `3/4 PERSPECTIVE` alignment.
   - Adjusts strut spacing or material roughness based on the rendered contact sheet, re-verifies with `render_frame`, and saves the package.
   - If you dislike any step, press `⌘Z` in MacPoly to undo it instantly.

### B. Headless Batch Inspection & Turntable Preview (CI / Scripted)
1. Start `macpoly mcp --file Examples/Windmill.macpoly` from an MCP client or automation harness without launching the GUI.
2. Inspect scene bounds, cameras, and animation clips, render diagnostic `render_frame` or `render_multiview_contact_sheet` PNGs via Apple Silicon Metal, and export a validated `.glb` artifact.

## MacCad Live Link

Run `macpoly mcp --all-tools` over stdio. For a new headless session, start with
`scene_new` and `{"template":"empty"}`. Skip that step when editing a project.
Use absolute local paths. Each document holds one assembly.

| Tool | Arguments | Result |
| --- | --- | --- |
| `cad_link_load` | `path` to a .cadlink | Import parts and an active motion clip when poses are available. |
| `cad_link_status` | None | Inspect the revision, part UUIDs, finishes, offsets and limits. |
| `cad_link_studio` | Optional `view` of `hero`, `square` or `profile` | Set up calibrated product lighting, surface detail, backdrop and camera in one undoable step. |
| `cad_link_finish` | `id` and any of `color`, `metallic`, `roughness`, `opacity` | Set only the supplied values, each in 0–1. Color is an sRGB triple. |
| `cad_link_sculpt` | `id`, `amountMM` or `controlsMM` | Set the signed offset in the authorized region. Zero restores the base. |
| `cad_link_return` | New .cadreturn `path` | Write the current edits for review. Existing files are protected. |
| `cad_link_refresh` | `path` to a .cadlink | Update the assembly. Repeating the same snapshot returns `changed: false`. |

If a part reports `controlsMM`, pass four signed offsets in lower left, lower
right, upper left, upper right order. Each must be within ±`limitMM`.
A single `amountMM` resets all four to that value. Omit `amountMM` when
sending independent offsets. Fixed vertices always stay put.

Send the returned bytes to MacCad unchanged. A new snapshot can acknowledge
the review with `acceptedRevision` and `acceptedSHA256` (lowercase hex).
MacPoly checks the receipt against its current edits before dropping overrides.
If the review differs, refresh stops and the current document stays intact.
Unacknowledged revisions retain local finish channels and compatible offsets.
Use `scene_save` to keep that state across sessions.

To verify a disposable Argento II snapshot after a Debug build, run
`python3 Scripts/Parity/cad_link_mcp.py /path/to/Argento.cadlink /tmp/new-review-directory`.
The probe chooses the first fixed part and the first region permitting a 1.5 mm
offset. With `--accepted /path/to/approved.cadlink` it also checks that accepting
that exact review leaves no edits behind. For a four-corner grip, add
`--controls-mm -1.25 0.75 1.5 -0.5`. To reproduce a review of a specific
fixed part, add `--finish-part "Magnesium deck"`.

Use `--studio hero` in the probe to compare reviews before and after studio setup.
To create a photograph from a fresh session call `scene_new` with the empty
template, `cad_link_load`, then `cad_link_studio`. Existing lights stay active, so combining
this preset with `studio_stage_scene` or other lights can overexpose the render. For the large landscape shot
pass these arguments to `render_frame` and choose a local output path.

```json
{"engine":"pathtracer","width":3000,"height":2000,"spp":80,"bounces":5,"denoise":true,
 "frame":0,"shadingMode":"pathTraced","outputPath":"/absolute/path/Hero.png","includeBase64Image":false}
```

For square and profile shots use 1800 × 1800 and 48 samples. Save the staged
scene with `scene_save` to retain the lighting. Begin each composition from the
original link or undo the previous setup first. Staging older flat-shaded
projects also upgrades their CAD normals without changing review geometry.

## Online asset placement

Use `asset_library` with `onlineSearch` to discover registered providers and models. Search reads the local catalog and cache. It never fetches a thumbnail or a model. Results include source credit, license, download bytes, width × height × depth in metres and whether the model is cached.

```json
{"action":"onlineSearch","provider":"simready","search":"crate","category":"Storage","maxSize":0.7,"limit":10}
```

The default provider is `simready`. Select `polyhaven` for models, materials or environments, or `ambientcg` for surface materials. The `tileSizeMeters` array gives the physical width and height for measured materials. Use the returned provider IDs for other catalogs. Filter by `assetType` or `resolutionK`. The recommended resolution is usually 2K. A null byte count means the transfer list is fetched on demand. Unknown sizes reserve 256 MiB of the batch budget. A cached size is independent of other resolutions.

Use `discover` to rank related assets across local provider catalogs. For a layout, use `planScene` to inspect matches, positions, license credits, notes and omissions before downloading. To accept the plan, pass the returned `planID` with the same `search` and `license` to `buildScene`. An outdated plan is rejected. A null byte count indicates an on-demand file list. New transfers are capped at 512 MiB. Building adds a single undoable edit and leaves existing objects in place. Set `frameScene` to false to preserve the current active camera. For an image, render the resulting camera with `render_frame`.

```json
{"action":"discover","search":"low poly vehicles","assetType":"model","limit":8}
{"action":"planScene","search":"two plants, oak floor and an afternoon sky","license":"cc0"}
{"action":"buildScene","search":"two plants, oak floor and an afternoon sky","license":"cc0","planID":"<reviewed plan ID>","download":true}
```

Use `license` with `onlineSearch` and `onlineUse` to limit eligible results and enforce that choice when placing assets. The values are `all`, `commercial`, `cc0` and `attribution`. Always carry the returned credits into shared work. The `credits` action lists the open project's imported model credits.

```json
{"action":"onlineSearch","provider":"smithsonian","search":"Wright Flyer","license":"cc0"}
{"action":"onlineSearch","provider":"sketchfab","live":true,"search":"vase","license":"commercial"}
{"action":"credits"}
```

Sketchfab uses the local index by default. Only `live:true` sends a search to Sketchfab. Finish a page using `nextOffset`, then use `nextCursor` as `cursor` with the same search and reset the offset. Connect in **Library > Online > Sketchfab** before downloading. For a new Sketchfab model, use one exact ID per `onlineUse` with `download:true` after reviewing the author and license. Never send a credential through a tool call or script.

Select `kenney` or `quaternius` and use a name from `packs` to filter by kit. Use an animation with a target `skeleton` name or ID to retarget just the motion. Omit the target to add its mannequin and clip together.

```json
{"action":"onlineSearch","provider":"quaternius","assetType":"animation","pack":"Universal Animation Library 1"}
{"action":"onlineUse","provider":"quaternius","asset":"ual1/Walk_Loop","skeleton":"My Armature","download":true}
```

Apply one material to an unlocked mesh (optional zero-based `slot`) or set an HDR environment with a single `onlineUse`. For example, the following calls explicitly allow downloads.

```json
{"action":"onlineSearch","provider":"polyhaven","assetType":"material","search":"concrete","resolutionK":1}
{"action":"onlineUse","provider":"polyhaven","asset":"concrete_floor_01","object":"Cube","resolutionK":1,"download":true}
{"action":"onlineUse","provider":"polyhaven","asset":"sunset_jhbcentral","resolutionK":2,"download":true}
```

Use the returned `nextOffset` as `offset` for more results. Add `"downloadedOnly":true` to restrict results to this Mac.

Use `onlineUse` with a returned asset ID to add a model at a world point in metres. Its base rests on the point and its up axis follows the optional surface normal. Omit `download` to use the cache only. Set it to true to fetch missing models after reviewing size and license. For example, these placements make one undoable edit.

```json
{
  "action": "onlineUse",
  "provider": "simready",
  "download": true,
  "placements": [
    {"asset": "storage_crate_plasticBlack_a01", "position": [0.3, 0, 0]},
    {"asset": "warehouse_box_cube_a07", "position": [-0.3, 0, 0], "normal": [0, 1, 0]}
  ]
}
```

A single model can instead use top-level `asset`, `position` and `normal`. Inputs accept catalog IDs only. A batch allows 16 placements and 512 MiB of distinct source files, subject to geometry and project limits. Repeated models reuse compatible meshes and materials. The result includes the new root IDs, physical body counts and IDs, credits and conversion notes. Downloaded models can remain cached if a later step fails. A failed batch leaves the scene unchanged.

See [Asset library](ASSET_LIBRARY.md) for attribution, conversion limits and the local cache.
