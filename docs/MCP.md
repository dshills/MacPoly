# MacPoly Native MCP Server (`macpoly mcp`)

**Module:** `PolyMCP` v3.7.0 (**306 Native MCP Tools!**) · **Protocol:** Model Context Protocol (`2025-03-26`, JSON-RPC 2.0 over stdio)
**CLI Helper:** `MacPoly.app/Contents/Helpers/macpoly`

MacPoly ships with a first-party, native Swift/Metal Model Context Protocol (MCP) server built directly on the same `PolyCore`, `PolyGeometry`, `PolyEvaluation`, `PolyStorage`, `PolyExchange`, and `PolyMetal` engines as the desktop app. AI coding and design agents (Claude Desktop, Cursor, Antigravity, or any MCP-compliant client) can create, inspect, edit, render, and export 3D scenes either **headlessly** or **live inside an open MacPoly studio window**.

---

## 1. Two Operating Modes

| Mode | Command | GUI Required | Live Metal Viewport | `Cmd-Z` Undo | Best For |
| --- | --- | --- | --- | --- | --- |
| **Live Studio Bridge** | `macpoly mcp --live` | Running `MacPoly.app` | Real-time updates | Full `NSUndoManager` | Interactive AI co-modeling, visual review, iterative sculpting/staging |
| **Headless Server** | `macpoly mcp [--file <path.macpoly>]` | None (zero `NSApplication`) | Offscreen Metal `OffscreenRenderer` | In-memory `TransactionHistory` | CI pipelines, automated prop generation, batch scene edits & renders |

### CLI Usage

```bash
# Headless MCP server starting with a fresh default scene
macpoly mcp

# Headless MCP server preloaded with an existing .macpoly package
macpoly mcp --file Examples/Windmill.macpoly

# Live bridge connected to the frontmost open MacPoly.app document
macpoly mcp --live

# Live bridge targeting a custom Unix domain socket path
macpoly mcp --live --socket /path/to/macpoly.sock
```

> **Note:** In `--live` mode, if `MacPoly.app` is not running (or the Live MCP Bridge is disabled in **Settings → MCP Control**), `macpoly mcp --live` prints a diagnostic message to `stderr` and exits with code **5**. Standard output (`stdout`) is strictly reserved for newline-delimited JSON-RPC 2.0 MCP frames.

---

## 2. Client Setup (Claude Desktop, Cursor, Antigravity)

The fastest way to configure your MCP client is inside **MacPoly → Settings (`⌘,`) → MCP Control** (or by clicking the **`MCP` status pill** in the bottom status strip of any studio window):

- Click **Copy Live MCP Config** for real-time viewport co-editing.
- Click **Copy Headless MCP Config** for standalone headless automation.

### Live Studio Bridge Configuration (`--live`)

Paste into your client's MCP server configuration file:
- **Claude Desktop:** `~/Library/Application Support/Claude/claude_desktop_config.json`
- **Cursor:** `~/.cursor/mcp.json` (or `.cursor/mcp.json` per workspace)
- **Antigravity:** `~/.gemini/antigravity/mcp_config.json`

```json
{
  "mcpServers": {
    "macpoly": {
      "command": "/Applications/MacPoly.app/Contents/Helpers/macpoly",
      "args": [
        "mcp",
        "--live"
      ]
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

MCP clients automatically discover full JSON input schemas via `tools/list`. Tools are organized across the full MacPoly authoring pipeline:

### Document, History & Selection
- **Document lifecycle:** Create new default or empty documents, open existing `.macpoly` packages, inspect full scene hierarchy/counts/world bounds/diagnostics, and save packages atomically to disk.
- **Undo / Redo:** Query undo/redo stack summary (`canUndo`, `canRedo`, action labels, dirty state) and invoke `undo` / `redo`. In `--live` mode, every tool mutation registers as a discrete `NSUndoManager` step.
- **Selection:** Query and update object or component (`vertex`, `edge`, `face`) selection state without dirtying the document.

### Scene Graph, Primitives & Transforms
- **Primitives, hard-surface, architectural, product-design, structural, gemstone, organic, maritime & terrain generators (V2.2–V3.3):** Add procedural primitives (`cube`, `plane`, `uvSphere`, `cylinder`, `cone`, `torus`), manifold filleted enclosures (`object_add_rounded_box`), involute-style mechanical spur gears (`object_add_gear`), 3D helical coil springs (`object_add_helix`), classical fluted columns (`object_add_fluted_column`), helical spiral staircases (`object_add_spiral_staircase`), deterministic branching courtyard trees (`object_add_procedural_tree`), multi-biome eroded 3D landscapes (`object_add_terrain`: `alpinePeaks`, `canyonMesa`, `rollingHills`, `volcanicCrater`), razor-faceted Round Brilliant & Emerald Cut Gemstones (`object_add_gemstone`), watertight Classical Semicircular & Pointed Gothic Archways (`object_add_archway`), icosahedral Geodesic Spheres & Thin-Walled Crystal Geodesic Cloche Domes (`object_add_geodesic_dome`), Venetian Arched Stone Footbridges (`object_add_arched_bridge`), smooth-lofted Gondola Boat Hulls (`object_add_boat_hull`), multi-material Ornate Canal Lantern Posts (`object_add_lantern_post`), **thin-walled hollow Crystal Wine Goblets (`object_add_wine_glass`)**, **sculpted Mid-Century Modern Lounge Chairs (`object_add_midcentury_chair`)**, **Spun-Metal Dome Pendant Lamps (`object_add_pendant_lamp`)**, empties, collections, and linked/unlinked duplicates.
- **Hierarchy, transforms, precision layout & batch scene automation (V2.7–V3.3):** Reparent objects, organize collections, toggle viewport/render visibility or locks, rename objects, set local/world translation, Euler/quaternion rotation, scale, apply transforms, run atomic multi-object alignment/distribution (`scene_align_and_distribute`), **deterministically scatter linked object instances onto any surface in 1 undoable transaction (`scene_scatter_objects`)**, and **atomically swap materials across every object in the scene (`scene_batch_material_replace`)**.

### Mesh Topology, Booleans, Curves, Remesh, Baking & Modifiers
- **Half-edge mesh operations:** Inspect mesh topology statistics and bounds, run deterministic `PolyGeometry` modeling operations (extrude, inset, bevel, loop cut, merge/weld, triangulate, recalculate/flip normals, join/separate).
- **Advanced V1.3–V1.9 modeling, sculpting & repair:** Exact CSG Booleans (`mesh_boolean`), plane bisect (`mesh_bisect`), curve sweep & lathe (`object_add_curve_sweep`, `object_add_lathe`), 3D extruded beveled text (`object_add_3d_text`), SDF voxel remesh (`mesh_voxel_remesh`), quad remesh that follows edge flow (`mesh_quad_remesh`, see [Retopology](RETOPOLOGY.md)), worn edges and crevice dirt baked from the shape (`object_wear`, see [Wear and Dirt](WEAR_AND_DIRT.md)), layered texture painting on the surface (`object_paint`, see [Texture Painting](TEXTURE_PAINTING.md)), QEM decimation (`mesh_decimate`), **One-Click Mesh Auto-Repair (`mesh_auto_repair`)**, sculpt strokes with stamps and automatic protection (`mesh_sculpt_stroke`), face sets (`mesh_face_sets`), mask tools and extraction (`mesh_sculpt_mask`), trimming with an outline (`mesh_sculpt_trim`, see [Sculpt Tools](SCULPT_TOOLS.md)), and BVH high-to-low map baking (`bake_maps`).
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
- **Skeletons, skinning, 1-click IK characters & weight paint:** Create hierarchical skeletons (`rig_create_skeleton`), spawn a complete 15-joint Dual-Quaternion-skinned Studio Robot with 2-Bone Analytic IK in one call (**`rig_add_articulated_character`**), bind meshes with automatic weights (`rig_bind_automatic_weights`), **3D spherical vertex weight painting (`rig_paint_weights`)**, pose joints (`rig_pose_joint`), add 2-Bone Analytic or FABRIK IK constraints (`rig_add_ik`), bind by the shape of the mesh (`rig_shape_weights`), smooth, sharpen, limit, clean, mirror or grade weights (`rig_weight_tool`), paint along a path (`rig_weight_stroke`), pose several bones with optional keys (`rig_pose_edit`), make bones follow curves, objects or other bones (`rig_bone_relation`), place a human rig in a mesh (`rig_add_human`), read motion paths (`motion_trails`), and author/animate Shape Keys (`shape_key_add`, `shape_key_set_weight`).
- **Deterministic physics simulation (V2.0):** Fixed-step rigid-body dynamics baked to undoable animation clips (`physics_simulate_rigid_bodies`) and XPBD cloth draping with wind & obstacle collisions (`physics_simulate_cloth`).
- **Collisions, joints, cloth and soft bodies:** Set up objects (`object_physics`), join them (`physics_joint`), choose gravity, wind, floor and frames (`physics_scene`), then solve, check or remove the result (`physics_simulate`). See [Physics from Tools and the Command Line](PHYSICS_AUTOMATION.md).

### Procedural Geometry & Shader Node Graphs (V1.6)
- **Geometry nodes:** Create procedural node graphs (`create_geometry_node_graph`), add/connect typed generator, transform, noise displace, and deterministic scatter nodes (`add_geometry_node`, `connect_geometry_nodes`), and attach graphs to scene objects (`attach_geometry_node_graph`).
- **Shader nodes:** Create procedural shader graphs (`create_shader_node_graph`), author noise/voronoi/gradient/ramp/PBR nodes with live Metal MSL compilation, and bake procedural PBR textures (`bake_shader_graph`).
- **[Material nodes](MATERIAL_NODES.md):** List every node (`material_nodes_catalog`), read, build and edit graphs that keep a material up to date (`material_nodes_get`, `material_nodes_set`, `material_nodes_edit`), apply a ready material (`material_nodes_apply_ready`), make outdated images again (`material_nodes_update`) and remove the nodes while keeping the look (`material_nodes_remove`).

### Materials, UVs, Cameras, Lighting & Animation
- **PBR 2.0 materials & Smart UVs (V2.4):** Create/edit PBR materials (base color, metallic, roughness, clearcoat, transmission, IOR, sheen, emissive, opacity), assign material slots, run UV projection/unwrap/packing, or run one-click **Smart UV Auto-Seam, LSCM Unwrap & Texel Density Equalizer (`uv_smart_unwrap`)**. Edit a map in place with `uv_edit` and save it as a picture with `uv_layout_image`, see [Editing UVs](UV_EDITING.md).
- **Cameras, Auto Studio Stage, Volumetric Atmosphere & cinema post-FX (V2.2–V2.9):** Create/position perspective and orthographic cameras, auto-frame any subject at exact azimuth/elevation/focal length with calibrated DoF `focusDistance` (**`camera_frame_subject`**), configure directional/point/spot/**physical rectangular softbox area lights (`add_area_light`)**, stage an entire scene in one atomic step with **Auto Studio Stage (`studio_stage_scene`: seamless cyclorama + 3-point softboxes + 50mm Hero Camera + Cinema Post-FX)**, select HDRI IBL environments, configure **Physically-Based Analytical Exponential Height Fog & Atmospheric Haze (`configure_atmosphere`: `clear`, `goldenMist`, `blueHourHaze`, `alpineFog`)** shared identically across Raster and Path Tracer, and control real-time SSAO, HDR Bloom, FXAA 3.11, Vignette, and Exposure EV (`configure_post_process`).
- **Animation & 360° Turntables (V2.3):** Inspect/create animation clips, set/delete keyframes on transform tracks, evaluate posed frames deterministically, or generate a seamless looping 360° orbital camera or object spin clip in one step (**`animation_create_turntable`**).

### Visual Feedback Loop (Raster + Hardware Metal Ray-Traced Path Tracer)
- **`render_frame`:** Evaluates the scene at full quality for a chosen frame, camera, render engine (`raster` or hardware ray-traced `pathtracer` with À-Trous wavelet denoising, textured PBR, and thin-lens DoF), shading mode (`wireframe`, `solid`, `materialPreview`, `sceneLit`, `pathTraced`), resolution (`16..4096`), sampling, and optional straight-alpha transparency. Returns structured render metadata **and** an inline base64 PNG MCP image block so multimodal agents can directly inspect their own 3D work.
- **`render_multiview_contact_sheet`:** Computes exact evaluated world bounds and renders a single 2×2 auto-framed contact sheet via Metal `OffscreenRenderer` containing four labeled views:
  1. **Top-Left (`FRONT +Z`)** — Orthographic front elevation
  2. **Top-Right (`RIGHT +X`)** — Orthographic right profile
  3. **Bottom-Left (`TOP +Y`)** — Orthographic plan view
  4. **Bottom-Right (`3/4 PERSPECTIVE`)** — Auto-framed 50 mm perspective hero angle

  Returning all four views in one compact image lets vision-capable AI agents immediately verify silhouette, proportions, alignment, floating parts, and lighting in a single round-trip.

### Interchange, 3D Printing (STL), Round-Trip USDZ & One-Click Asset Delivery (V1.7–V2.8)
- **STL approvals**. Pass `allowLoss` to `export_stl` only for the omissions you accept. A missing approval returns `UNAPPROVED_EXCHANGE_LOSS` with the required codes before output changes. Existing files require `overwrite: true`. An unstyled triangle mesh in an empty transparent scene requires no loss approval. See [exchange profiles](PARITY_ADDITIONAL_FORMATS.md).
- **Export, Import & 3D Print Prep:** Export `.glb` (with skins & morph targets), `.obj`, **Binary/ASCII millimeter `.stl` (`export_stl`)**, or 64-byte-aligned Apple Quick Look / RealityKit `.usdz` / `.usda` (`export_usdz`), **round-trip import `.stl` with automatic spatial vertex welding (`import_stl`)** USD scenes in text or binary form (`import_usdz`) and binary FBX with skeletons, shape keys and clips (`import_fbx`), look at or add several files of any kind at once, Alembic included (`import_scene`), record a mesh's motion or play and save PC2 and MDD files (`motion_cache`), run **`scene_print_prep_check`** to inspect watertightness, build-plate fit (mm), exact volume (cm³), and estimated PLA filament weight (g), or invoke **`deliver_asset_package`** to atomically produce `.glb`, `.usdz`, `.obj`, a 2×2 multiview contact sheet PNG (with inline base64 preview), and a SHA-256 checksummed `delivery-manifest.json` in one call!

---

## 4. Live Status & Controls in `MacPoly.app`

- **Bottom Status Strip Pill:** Displays a green indicator when the live bridge is listening, shows the most recently invoked MCP tool name (e.g., `MCP · render_multiview_contact_sheet`), and opens **Settings → MCP Control** on click.
- **Settings → MCP Control:**
  - **Enable Live MCP Bridge** toggle (persisted in `UserPreferences`; starts automatically on launch when enabled).
  - Live connection status, Unix domain socket path, total requests served, and last tool invoked.
  - 1-click **Copy Live MCP Config** and **Copy Headless MCP Config** buttons.

---

## 5. Security & Undo Safety Model

MacPoly's MCP architecture is designed to be **local-first, zero-network, and non-destructive**:

1. **Owner-Only Local Unix Domain Socket (`0600`):** The live bridge listens exclusively on a per-user local Unix domain socket protected with POSIX `0600` permissions. No TCP or UDP ports are ever opened, and no remote network connections are accepted.
2. **Zero Cloud / Zero Telemetry:** All geometry evaluation, Metal rendering, and JSON-RPC handling execute strictly offline on your Mac.
3. **Full `NSUndoManager` Integration:** Every AI edit in `--live` mode executes through `DocumentEditorState.executeCommand` on `@MainActor`, creating an individual undo group so `⌘Z` cleanly undoes any AI action step-by-step.
4. **Live Preview Protection:** If you are mid-drag in an interactive modal tool preview (Move, Extrude, Inset, Bevel, Loop Cut), incoming conflicting MCP mutations are rejected cleanly rather than corrupting your in-progress edit.
5. **No Silent Overwrites:** Scene mutations happen in memory; saving to disk uses MacPoly's atomic, generation-checked `PackageWriter` and never silently overwrites external changes.
6. **Test Isolation:** When `MACPOLY_ISOLATED_DEFAULTS=1` is set (such as during automated UI test runs), the live MCP bridge auto-start is skipped so test runs remain fully isolated from active user sessions.

---

## 6. Example Agent Workflows

### A. Iterative Prop Modeling with Visual Self-Critique (Live Mode)
1. Launch `MacPoly.app` (verify the green **MCP** pill in the status strip).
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
