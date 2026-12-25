# MacPoly product and engineering specification

**Proposed baseline 1.0 · 18 December 2026 · macOS**

[Implementation plan](PLAN.md) · [Acceptance tests and release gates](ACCEPTANCE.md)

## 1. Purpose and release goals

MacPoly is a native 3D studio for individual artists, game developers and small creative teams on a Mac. A person must be able to start with a cube, shape a prop, assign materials, animate its parts, light a shot and deliver both an editable project and a game asset. The app must do this offline, on a trackpad, without a separate rendering application.

The first release is optimized for **hard-surface props, stylized environments and short mechanical animations**. An artist who makes a working windmill must be able to revise the blade profile, see the revision on all four blades, scrub a seamless turn, export to Godot and return to the editable model a month later. That workflow governs scope when two features compete for time.

### Make beautiful things

MacPoly shares this design principle with MacCad. Give the work the largest, clearest space in the window. Put common actions where a beginner can see them and keep shortcuts and precise controls within reach for experienced artists. Show the effect of a change while the artist works, with a clear indication when a draft is still refining.

Apply the same care to the objects MacPoly creates. Check the silhouette and proportions at a glance, then inspect edge highlights, material transitions and surface detail at full size. Judge the interface and the object together in a real scene, from the smallest supported window to a high-resolution display.

### 1.1 Release boundaries

| Delivery | Delivered workflow | Explicit boundary |
| --- | --- | --- |
| Prototype | Open two documents, navigate, select and transform a cube, undo, save and reopen | Internal build. No format stability promise |
| Modeling preview | Build an editable prop from primitives, use a modifier stack and transfer static geometry to another tool | Geometry and material factors only. No claim of finished texture or animation transfer |
| Studio beta | UV map, texture, sculpt, animate and render the windmill, exchange its animated GLB and reproduce a shot from the command line | Candidate file format. Only fixture-tested operations count |
| 1.0 | Deliver the beta workflow reliably on the supported Macs with recovery, accessibility, documentation and signed distribution | All requirements in sections 2–11 and all release gates apply |
| Later releases | Character work, procedural systems, physically based final rendering and simulation | Separate qualification in section 12 and the plan |

### Non-goals for 1.0

The [Blender manual](https://docs.blender.org/manual/en/5.0/) defines the breadth of the comparison. MacPoly has its own interaction model, scene format and implementation. No Blender installation, embedded Blender runtime, Python compatibility or ability to read and write `.blend` files is implied. Engineering solids, parametric constraints and STEP authoring belong in a computer-aided design (CAD) tool such as MacCad. Exchange tessellated geometry with CAD tools through an agreed mesh format.

### 1.2 Three workflows that must work together

1. **Make a reusable asset.** Add a cube with exact dimensions, inset and extrude panels, bevel selected edges, preview a mirror, mark seams and apply an image. Export selected objects. Reopen the native file and change the original mesh without reconstructing the stack.
2. **Art direct a shot.** Place linked objects in collections, set pivots, add a camera and lights, key a parent rotation, edit timing, preview in real time and render an image sequence while continuing to edit a later revision.
3. **Automate delivery.** An artist saves a scene. A local build script validates it, exports a GLB and renders a known frame using the same evaluation rules as the editor. The recipient needs only the delivered file. Missing resources or unsupported conversions produce an actionable report.

## 2. Native Mac requirements

Sections 2–11 define required behavior for 1.0. The release table describes which portions become available earlier. The associated [verification matrix](ACCEPTANCE.md) assigns every numbered requirement to one or more tests.

**PLAT-01 — Platform.** Target Apple Silicon, macOS 15.0 or later, 16 GB unified memory for the reference workload. Support the system appearance, Retina and external displays, trackpads, two-button mice and graphics tablets. Feature-test GPU capabilities. Do not require a particular ray tracing tier. Keep menus and recovery available if Metal initialization fails. Explain how to reopen or save a copy. Disable rendering and geometry editing until a valid device exists.

**PLAT-02 — Ownership.** A native document window owns one editable project. Use AppKit document services, native Open and Save panels, Finder package association, Open Recent, Duplicate, Revert, undo labels, macOS window restoration and a standard Settings window. Focus an existing document on repeat open within a process. Never route commands to a background document. No login, telemetry, required cloud storage or network service. Distribution is a Developer ID signed, hardened, notarized direct download with a self-contained app and bundled command-line tool.

**UI-01 — Workspace.** Begin in a perspective view with a selected 2 m cube at the origin, a camera framing it and a directional key light. Offer an Empty template. The viewport occupies the center. A resizable left sidebar holds the scene tree, a trailing inspector holds selection properties and tool parameters, and a collapsible timeline runs along the bottom. The toolbar shows mode, current tool, transform space, snapping, shading and Render. A status strip shows selection counts, active constraints, job progress and errors. Hide secondary panes before reducing the center below 480 × 320 points at a 1024 × 700 point content size. Full Screen and a viewport-only toggle preserve pane sizes.

| Workspace | Default surfaces | Shared state |
| --- | --- | --- |
| Model | Object or component editing, tree, modifier inspector | Active object, component selections and view |
| Sculpt | Brush shelf, radius and strength controls, symmetry and mask | Same base mesh, view and undo history |
| UV & Materials | Linked UV and 3D views, image well and material slots | Face selection, UV layer and assigned resources |
| Animate | Camera preview, timeline, dope sheet and value curves | Scene time, active clip, channel selection |
| Render | Camera frame, output settings, job list and prior results | Scene, current time and chosen output preset |

Changing workspaces preserves the model and undo stack. If an operation is live, require Apply or Cancel before switching mode, changing selection or running a conflicting edit. Switching documents suspends that preview. Save and render always consume the last committed revision and disclose an excluded preview. On close resolve a pending preview before the dirty-document prompt. Store layout, last editor view and keymap per user, separately from authored cameras.

**UI-02 — Input.** Every task in the first workflow must be possible without a middle mouse button or number pad. Provide menu equivalents with shortcut labels, a searchable command palette (Command-Shift-P), contextual actions, tooltips and a resettable keymap. Reject duplicate bindings in the same scope. Focused text editing, sheets and system shortcuts take priority over viewport keys.

| Intent | Default input | Result |
| --- | --- | --- |
| Orbit, pan, zoom | Option-drag, two-finger scroll or Shift-Option-drag, pinch or wheel | Orbit about focus, pan in view plane, zoom about cursor. Middle drag and Shift-middle drag also orbit and pan |
| Frame and align | F for selection, Shift-F for visible scene, orientation widget | Fit with 10% margin, six axis views, perspective/orthographic toggle and camera view |
| Select | Click, Shift-click, drag empty space, double-click edit edge | Replace, toggle, box select, traverse a quad loop until a pole or boundary |
| Edit | Tab then 1, 2 or 3 | Toggle Object/Edit, then vertex, edge or face domain |
| Transform | G, R, S then optional X, Y or Z and a number | Move, rotate or scale. Show editable value, unit and axis. Return commits, Escape cancels |
| Model | E, I, Command-B in Edit | Extrude, inset or bevel with a live inspector. Disable tools for an invalid selection and explain why |
| Animate | Space and K with viewport or timeline focus | Play/pause and insert keys for selected channels |
| History | Command-Z, Command-Shift-Z | Undo or redo the named edit in the active document |

**UI-03 — Picking and access.** Use logical points for hit tolerance, drawable pixels for rendering. Filter out hidden, locked and wrong-domain targets. Select the nearest visible edge or vertex within 6 points, breaking equal screen distances by depth then persistent ID. Face and object picks use the frontmost visible surface. Box select uses projected vertex positions, edge midpoints or face centers in component mode and intersecting visible silhouettes in object mode. X-ray explicitly includes occluded components. Empty click clears selection. Show hover, active and selected states with shape or line weight as well as color. Expose names, counts, mode, validation and progress to VoiceOver. Allow keyboard navigation of the tree, a searchable component list by ID, inspector, timeline, dialogs, camera commands and tool actions. Respect Reduce Motion and Increase Contrast.

**UI-04 — Discovery.** Ship an editable starter scene, a five-minute guided prop build and a shortcut overlay. A selected error must reveal the offending object, node, file or frame and offer the next valid action. Keep raw diagnostics available for copying. A novice must be able to recover from selecting a generated face, opening a missing texture or trying to bevel an unsupported junction without losing work.

## 3. Scene and editing model

**SCN-01 — Coordinates.** Use a right-handed system, meters, +Y up, asset front +Z, cameras looking along local −Z with +Y up. The ground plane is XZ. Column vectors use `world = parentWorld × T × R × S`. Store normalized XYZW quaternions, show degrees and allow local or world controls. Author with Double precision and upload Float camera-relative draw data. Use counterclockwise front faces, inverse-transpose normals and parity-aware tangent signs. Display meters, centimeters or millimeters without rescaling authored data. Reject nonfinite values, scale magnitudes below 0.000001 and edits that require unrepresentable shear. Explain how to apply transforms before reparenting.

**SCN-02 — Scene tree.** A project holds one scene, nested collections, an ordered acyclic transform hierarchy and a resource library. Objects are mesh instances, empties, cameras or lights. Each object belongs to one collection and has at most one transform parent. Collection nesting affects visibility and locking only. Give each entity a stable UUID independent of name, order or array index. Show effective visibility, render inclusion and edit lock separately. Hidden in viewport and excluded from render are independent. Duplicating copies mesh data by default. Duplicate Linked shares it. Editing shared data displays the affected instance count and offers Make Unique. Allow independent material sharing.

**SCN-03 — Manipulation.** Provide add, rename, search, duplicate, instance, delete, move to collection, parent, unparent, isolate, hide and lock. Reparent and unparent preserve world transforms at rest. Reject cycles and animated reparenting that would change motion until explicitly baked in a later release. Deleting a parent offers subtree deletion or keeping children in place. Block deletion of a referenced resource until references are reassigned or removed. Support local/world gizmos, individual origins, selection median and 3D cursor pivots. Set Origin moves a mesh relative to its frame while preserving world shape and child placement, with Make Unique when needed. Apply scale or rotation bakes into editable geometry, preserving normals and winding. Reject animated or stack-dependent operations whose shape cannot be preserved.

**SCN-04 — Precision.** Snap to grid, visible vertices, edge midpoints and face surfaces, with an optional surface-normal alignment. A 10-point snap radius and on-canvas target marker precede commit. Axis constraints project the target onto the allowed motion. Default increments are 0.1 m, 5° and 0.1 scale. Provide editable increments, distance between two points, edge length, face area and evaluated world bounds. Numeric input accepts signed decimals and explicit length units. Invalid input leaves the last valid result intact.

**EDIT-01 — Transactions.** Every authored operation, including a multi-object transform, brush stroke, import or key drag, is one named undo step. Beginning an operation captures the committed revision and affected selection. Every preview is recomputed from that base. Commit only the latest valid result against the same revision. Cancel or failure restores selection, authored bytes and dirty state. Undo restores IDs, resource links, topology, attributes and prior selection. Redo reproduces the result. A new commit clears redo. Camera navigation, scrubbing, isolation and selection alone never mark a project dirty. Keep at least 100 ordinary edits on the reference prop within a 512 MiB history budget. Evict oldest entries first and warn before accepting an oversized operation that cannot be undone under that budget. Offer Cancel, Save Copy and Continue, or Continue Without Undo. What an import adds is part of the scene and does not count against the budget, only what it replaces does. Never drop undo silently.

## 4. Geometry

**GEO-01 — Editable mesh.** Support disconnected parts, open boundaries and orientable two-manifold surfaces with triangles, quads and simple planar n-gons. Use indexed half-edges with stable per-mesh, nonreused 64-bit element IDs for vertices, edges, faces and corners. A corner is a face's use of a vertex. Positions and masks live on vertices, seams and sharp flags on edges, material slots and smoothing on faces, UVs and optional split normals on corners. One boundary loop per face. A twin reverses directed endpoints. Require consistent winding, closed face cycles, one fan per vertex, valid attributes and finite positions. Permit geometric intersections between distinct faces and report them on inspection. Do not imply watertightness.

Reject zero-length edges, repeated face vertices, self-crossing face outlines, zero-area triangles, duplicate faces and three-face edges. Use a mesh length tolerance of `max(1e-9 m, boundsDiagonal × 1e-10)` and its square for area. Split warped polygons into triangles deterministically when a deformation moves vertices off plane beyond tolerance. Preserve corner values and remap affected selection to descendants. Triangulate concave outlines in a dominant-axis projection with stable ear ordering. Display triangulation is derived unless the user commits Triangulate or a required split. For readable triangles that fail manifold validation, offer a labeled, read-only triangle preview and a diagnostic report. Reject malformed binary records before preview. Editing requires a validated mesh.

**GEO-02 — Creation and topology.** Primitive controls include dimensions, radius, segments, caps and placement for plane, cube, UV sphere, cylinder, cone and torus. Show dimensions before creation. Provide proportional move with radius and smooth falloff, selection grow/shrink, connected selection, loop and ring selection, invert and selection by material. Edit one mesh at a time.

| Operation | Required behavior | Failure or edge case |
| --- | --- | --- |
| Extrude region | Move shared cap vertices once, bridge perimeter only, select new cap, allow signed normal distance | Reject zero distance and closed selection without perimeter |
| Inset | Offset planar simple regions in plane by a uniform distance, build rim and reuse the interior material | Reject holes, collapses and intersecting offsets before applying |
| Loop cut and slide | Preview cut path, allow 1–32 cuts and slide within neighboring edges | Stop before non-quads and poles, never cross a broken fan |
| Bevel | Width and 1–8 segments on manifold edges, miter supported two-edge and three-edge corners | Mark unsupported junctions and report maximum feasible width on collision |
| Bridge and fill | Join two disjoint boundary loops with equal counts and adjustable twist, or cap a simple planar loop | Reject unequal counts, bow ties and invalid winding |
| Merge, weld and split | Merge to active or center, weld by distance, split along selected edges | Display merge count, preserve seams, reject invalid fans |
| Delete, dissolve, separate and join | Delete chosen domain with incidence cleanup, dissolve compatible coplanar edges, split selected faces into a new object, join in active local frame | Preserve slots and UVs. Reject unresolved stack or animation conflicts |
| Shading and repair | Flip or recalculate orientation, mark sharp, flat or smooth faces, select boundaries, degeneracy and non-manifold candidates | Show counts and IDs. Repairs require preview and explicit acceptance |

Interpolate new UVs within each face independently, including at seams. Side walls inherit adjacent material and use perimeter distance versus extrusion distance for UVs. Propagate split-edge flags to descendants. Recompute affected derived normals and tangents. Flag newly created unmapped corners for UV editing. Report any discarded authored split normals before a topology change.

**GEO-03 — Modifier stack.** Each mesh object owns an ordered stack evaluated in object space against the shared base mesh. Provide add, rename, reorder, duplicate, enable, remove, preview and Apply Through Here. Support Mirror about a chosen local plane with optional center weld, linear Array with count and offset, Bevel with angle or marked-edge filter, Solidify on open sheets with rim faces, and Catmull–Clark subdivision with 0–3 levels and boundary preservation. Use the same settings for full display, render and export. Optional reduced viewport levels carry a visible badge.

Keep the edit cage selectable over the evaluated result. Generated components with ambiguous source ancestry cannot be edited directly. Explain Apply Through Here. Applying replaces the selected object's base with a unique evaluated prefix and retains the suffix. Undo restores sharing. Preflight estimated growth before allocation. Cap a single evaluated result at 5 million triangles and 256 array copies. On invalid evaluation, identify the first failing modifier, show a clearly marked last valid result or base cage and block final outputs depending on it. Never export stale geometry.

**GEO-04 — Sculpt.** Provide fixed-resolution Draw, Smooth, Grab, Inflate and Mask, adjustable screen radius, strength, soft falloff, pressure mapping, X symmetry, back-face exclusion, mask invert/clear and an explicit stroke cursor. Resample by arc length at no more than a quarter brush radius. Use the same initial patch for Grab, update normals and bounds during the stroke, and evaluate the stack on release. Preserve vertex count and connectivity. Require a triangulated base before sculpting, offer an undoable triangulation step and warn about shared instances. Reject an invalid stroke as a unit. Dynamic remeshing and multiresolution subdivision painting are later work.

## 5. Surface authoring and lighting

**SURF-01 — UVs.** Store one UV set per mesh, normalized with (0,0) at image top left. Label axes in the UV editor and convert at file boundaries. Synchronize face and corner selection between views. Support mark/clear seams, planar, box and cylindrical projection, seam-based angle-preserving unwrap, island selection, pin/unpin, cut/stitch, move/rotate/scale, texel-density equalization and packing into the unit tile. Show a checkerboard, overlap highlighting and flipped or collapsed faces. Permit intentional overlaps and wrapping. Default pack padding is 4 pixels at 2048². Keep pinned islands fixed. Report insufficient room instead of scaling pins or discarding islands. Require a cut on a closed chart, detect singular solves, and leave prior coordinates unchanged on failure.

**SURF-02 — Materials.** Create, rename, duplicate, assign by face, select users and remove unused resources with confirmation. Provide a metal/roughness physically based material with linear base factor RGBA, metallic and roughness in [0,1], tangent-space normal strength, occlusion strength, emissive color, double-sided flag, opaque or alpha-mask coverage and cutoff. Defaults are neutral gray, metallic 0, roughness 0.5 and opaque. Support embedded PNG/JPEG maps, repeat or clamp and nearest or linear filtering. Base color and emissive textures decode as sRGB, other maps as linear data. Use R for occlusion, G for roughness and B for metallic. Use a consistent indexed tangent basis for viewport and export and identify missing or degenerate UVs. A fallback checker and a resource warning must remain visible until resolved. Provide a preview sphere and immediate feedback in the scene. A general shader graph is deferred.

**SURF-03 — Camera and light.** Offer perspective focal length with a 36 mm horizontal sensor, orthographic width, near/far clipping, aspect guides, safe frame, active camera, lock-to-view and create-camera-from-view. Keep editor and shot cameras independent until explicitly linked. Provide directional, point and spot lights with position or orientation as applicable, linear color, intensity in lux for directional and candela for punctual lights, optional range and ordered inner/outer spot angles. Include a neutral studio environment, adjustable background and exposure in stops. Render daylight, key/fill/rim and transparent-background presets. Preserve the authored setup when switching to a studio preview.

## 6. Motion and output

**ANIM-01 — Time.** Use named clips with an inclusive first and last frame, integer frame rate 1–120 fps, start at frame 0 by default. Use signed integer ticks at 27,720,000 ticks per second internally for common rates. For rates not dividing this clock exactly, round the absolute rational frame time to the nearest tick, ties to even, without accumulating deltas. Clip-local export time starts at zero. Allow a terminal key one frame beyond the last displayed frame for seamless cycling. Define an imported clip’s source end as its last sample. When that end lands exactly on a frame boundary and spans at least one frame, retain the end sample as the terminal key and use the preceding frame as the playback end. Use the selected import rate, default 24 fps. Store translation, rotation and scale tracks relative to the parent plus local light intensity and camera focal length tracks. Unkeyed channels use authored rest values. One value per channel per tick. Reject colliding moved keys unless the user chooses Replace.

**ANIM-02 — Authoring.** Insert, delete, copy, paste, duplicate, scale and move keys. Show a dope sheet, value curves with tangent handles for scalar and vector channels, frame stepping, scrubbing, loop range and playback with actual fps. Support step, linear and cubic Hermite for scalar and vector channels. Use normalized shortest-arc spherical interpolation for linear quaternion keys and hold for step. Expose rotation as angle fields and a sequence of orientation keys. A full revolution requires intermediate orientations less than 180° apart. Hold endpoints outside their keys. Auto Key starts off. When changing a keyed property with Auto Key off, require a key insertion or cancel the temporary pose. Show the affected tracks before overwriting keys. Reject scales that cross zero, including between keys. Interactive playback skips late frames to stay on time. Offline output evaluates every frame independently.

**REND-01 — Viewport.** Implement wireframe, solid, material studio preview and scene-lit modes. Display grid, axes, normals, outlines, origin, gizmos, camera and light icons as independent overlays excluded from final pixels. Use Metal depth-tested rasterization, frustum culling, shared geometry for linked instances, shadow maps, a linear HDR intermediate, GGX specular response and environment diffuse/specular lighting. Provide consistent exposure, tone mapping and sRGB output. Draw only on invalidation while idle. Support resizing, monitor changes and drawable loss without resetting selection. Discard stale pick results if the camera, viewport or scene changed.

**REND-02 — Final images.** Version 1 uses the same full-quality raster pipeline offscreen. Render the active camera to color-tagged 8-bit sRGB PNG, optionally with straight alpha, or a numbered PNG sequence. Support even or odd dimensions from 16 to 4096 per side, 1× and 4× spatial sampling, a 1920 × 1080 default and 3840 × 2160 preset. Resolve color in linear light before tone mapping. For the 4× mode combine four deterministic subpixel samples per pixel. Output excludes every editor aid. Match the full-quality camera preview under identical settings. Label approximate reflections and shadow limits. A path tracer is a separate release.

**REND-03 — Jobs.** Freeze revision, resources, active clip, camera and settings at submission. Validate missing assets, folder access, collisions and free-space estimate first. Show completed frames, elapsed time, destination and a cancel control. A queued job survives closing its document. Confirm quitting with unfinished jobs. Write each frame to a sibling temporary file and rename on success. Default to refusing existing targets. A sequence manifest records a canonical content/settings hash, renderer build, frame numbers, dimensions and file digests. Resume only matching verified frames. A changed source, renderer or setting requires a new output set. Cancellation preserves finished files and removes partial files. Report GPU failures against the affected frame. Permit opening results in Finder. Movie encoding follows the reliable frame sequence path in a later release.

## 7. Native file and recovery

**DOC-01 — Package.** Register `.macpoly` as a Finder document package. Choose the exported type identifier under the publisher's verified reverse-DNS namespace before signing. Each ordinary Save is a self-contained, relocatable project. No absolute asset paths, executable code, saved clipboard, undo history, device handles or derived acceleration structures are required to open it.

```text
Windmill.macpoly/
  manifest.json                 format, version, document UUID, generation, inventory
  scene.json                    objects, collections, references, units, active camera
  meshes/<uuid>.mpmesh          base topology and attributes
  materials/<uuid>.json         surface definitions and image references
  images/<sha256>.<png|jpg>     original encoded bytes, deduplicated by content
  clips/<uuid>.json             timebase, channels, key values and tangents
  render.json                   output settings without an absolute destination
  preview.png                   optional Finder preview, safe to regenerate
```

For example, a small release package will contain a scene, its mesh, render settings and a manifest. Omit unused resource directories. The manifest declares `format = "com.macpoly.scene"` as an internal format tag, `major = 1`, `minor = 0`, a minimum reader version and required feature names. For every required member record its relative path, byte count and SHA-256 digest. Exclude the manifest itself and optional preview from the inventory. Encode JSON as UTF-8 with sorted object keys, stable array ordering, UUID strings, decimal strings for 64-bit element IDs and ticks, and round-trippable finite numbers. Use deterministic ordering by ID for unordered sets. Preserve the authored ordering of siblings, stacks, slots and keys. Separate storage generation and document identity from the semantic hash used for rendering. Save Copy creates a distinct document UUID while retaining internal IDs.

The binary mesh header includes magic `MPMS`, little-endian schema version, mesh UUID, next unused element ID, section count and a directory of typed sections with offsets, counts and strides. Use Float64 positions, UInt64 IDs, Float32 masks, UVs and optional normals, UInt32 material slot indices and explicit flags. Store edge IDs with endpoint IDs and sharp/seam flags, ordered face corner ranges with face IDs, and corners with vertex and outgoing edge IDs. Rebuild twins, derived normals and render buffers on load. Freeze byte offsets, enum tags, alignment, test vectors and a versioned JSON schema before the preview format is published.

**DOC-02 — Validation and compatibility.** Treat every project and import as untrusted. Before allocation, check lengths with overflow-safe arithmetic, unique IDs and case-folded paths, bounded depth and counts, section alignment and non-overlap, valid index ranges and topology. Reject symlinks, absolute paths, traversal, duplicate keys and unexpected external reads. Restrict project hierarchy to 256 levels, 100,000 objects, 100,000 inventory entries, 64 MiB per JSON member, 8 GiB total encoded required payload, 8192 pixels per texture axis and 1 GiB of decoded textures per document. Also enforce device-aware working memory estimates. Fail early with the measured value and limit. Load required data into a temporary model before replacing a window.

Reject unknown major versions, unsupported minimum readers and required features without rewriting the source. Preserve unknown optional fields in a supported schema or open read-only if lossless preservation is impossible. Migrate older supported packages through tested pure transformations in memory. Offer Save Migrated Copy first. Open a project with a missing or corrupt image in explicit repair mode with a placeholder and Relink/Replace. Preserve original references, block normal save and final outputs using it until repaired. Structural corruption stops editable open. Offer the most recent verified recovery copy.

**DOC-03 — Durable writes.** Use coordinated document reads and safe replacement. Capture an immutable committed revision, write a complete sibling package, verify inventory and flush before coordinated replacement. Recheck prior file identity and generation. If another process saved first, present Reload, Save Copy and Cancel. Never silently overwrite. Mark only the written revision saved if further edits occurred. On failed save keep the previous package and all unsaved changes. Exclude pending previews. Avoid in-place mutation of shared image files.

**DOC-04 — Recovery.** Keep independent local recovery checkpoints for untitled and edited documents. Schedule within 30 seconds of the first unprotected commit and immediately on backgrounding when possible. Coalesce work while a write runs, then schedule the newest dirty revision. Retain two verified checkpoints per open document, with resource reuse by digest. Show a persistent warning if storage or permissions prevent protection. On abnormal exit present document name, revision and time, allow preview and open recovered content as an unsaved copy. Explicit discard or a verified clean close retires its checkpoints. Never silently replace a newer original.

## 8. File exchange and automation

**IO-01 — Primary interchange.** Read and write self-contained glTF 2.0 binary (`.glb`) using the [Khronos specification](https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html). Favor this path for [Godot](https://docs.godotengine.org/en/stable/tutorials/assets_pipeline/importing_3d_scenes/available_formats.html). Export the active scene or selected subtrees with required transform ancestors as empty nodes. Preserve scene order, unique readable names, local transforms, compatible mesh sharing and units. Honor render exclusion. Warn before including a hidden but render-enabled object. Export rest geometry plus named transform clips by default. A separate Current Pose command freezes the chosen frame without animation.

| Data | Input and output contract |
| --- | --- |
| Geometry | `TRIANGLES`, indexed or sequential on import, indexed on export. Split vertices on normal, UV and tangent discontinuities. Partition by material. Preserve winding and validate negative-scale instances. Do not weld coincident input positions by guesswork |
| Materials | Core metal/roughness, base color, normal, occlusion and emissive maps, one UV set, opaque or mask, embedded PNG/JPEG. Preserve color roles and sampler settings. Report texture transforms and unsupported extensions |
| Motion | Translation/rotation/scale with `STEP` and `LINEAR`. Import supported cubic vector tracks. Bake mixed or cubic export channels to bounded linear samples with documented error. Reject unsupported cubic quaternion import. Preserve the terminal loop key |
| Cameras and lights | Exchange perspective and orthographic cameras. Use an explicit report for omitted lighting, studio environments, animated optics, intensity curves and scene-only properties |
| Authoring data | Export evaluated mesh at full settings. Keep original cage, pivot helpers, stacks and UV pins in the native project. Create explicit transform nodes for needed pivots |
| Unsupported inputs | Reject missing required extensions, skins, morph targets, compressed geometry, external URIs, invalid accessors and unsupported primitives as a whole with named causes. Offer a clearly labeled partial preview only on request |

Honor accessor byte offsets, strides, component types and normalized attributes. Reject unsupported sparse accessors explicitly. Support decomposable static matrices. Refuse shear. For track baking sample every source frame and key and subdivide until deviations at quarter points are within 0.1 mm for translation, 0.1° for orientation and 0.0001 per scale component. Limit recursion to 12 levels per interval, reject on failure, and flag any conversion of discontinuities that cannot be represented. Verify sampled results in an independent consumer. Report losses before writing. An interactive user must approve each class of loss. Use stable loss codes for omitted lighting (including the studio environment), animated optics, material libraries, animation and hierarchy. The codes are `lighting`, `optics`, `materials`, `animation` and `hierarchy`. Report ordinary stack evaluation and UV pin removal as informational conversions. Block unsupported required content instead of assigning a generic loss code. Keep partial imports isolated from the current document.

**IO-02 — Secondary exchange.** Read and write single-file Wavefront OBJ geometry, groups, UVs and normals. Accept valid positive and negative indices and simple polygon faces. Reject out-of-bounds indices with line numbers. Ask for source units and up-axis with a bounds preview, default meters and Y-up. Flip V between bottom-left OBJ and top-left native UVs. Bake selected world transforms, reverse winding for a negative determinant and flatten hierarchy on output. Warn about omitted material libraries, images, animation and cameras. Never follow an untrusted material path. OBJ supplies the early static handoff and a geometry diagnostic.

**AUTO-01 — Local automation.** Ship a bundled `macpoly` executable using the same decoders, evaluator, renderer and export services. No GUI, scene-supplied code, network call or running editor is required. Render requires a usable Metal device. The tool operates on saved packages, never mutates the source and refuses existing output unless explicitly overridden.

```sh
macpoly validate Windmill.macpoly --json
macpoly inspect Windmill.macpoly --json
macpoly export Windmill.macpoly --format glb --output Windmill.glb --allow-loss lighting
macpoly render Windmill.macpoly --clip Turn --frame 12 --output Turn-0012.png
macpoly render Windmill.macpoly --clip Turn --range 0:47 --output Frames --resume
```

Inspect reports version, counts, bounds, clips, cameras, resource health and semantic hash. Validate checks full graph, resources and evaluation. Use the active camera unless the caller passes `--camera` with a unique name or UUID. Ambiguous names are errors. Accept inclusive ranges, `--overwrite` for explicit replacement and repeatable `--allow-loss` codes for approved export omissions. `--resume` and `--overwrite` are mutually exclusive. With `--json`, stdout is one UTF-8 object with `schemaVersion`, `status`, `documentHash`, `outputs`, `warnings`, `errors` and command-specific `result`. Use null for an unavailable hash. Diagnostics include stable code, message, member or entity and suggested action. Route progress to stderr. Exit 0 success, 2 usage, 3 invalid input, 4 unsupported operation or unapproved loss, 5 I/O or permission error, 6 device or render failure, 130 interruption. Interrupted output follows the same publication rules as the editor.

## 9. Architecture and ownership

**ARCH-01 — Native modules.** Use Swift 6 with strict concurrency for application code, AppKit with SwiftUI panels, MetalKit for the viewport and Metal Shading Language for GPU work. Use a C++20 geometry library behind a narrow C interface with opaque handles, explicit destruction, error codes and borrowed buffer lifetimes. Keep templates, exceptions and allocator ownership inside the library. Favor a small independently tested kernel and evaluated third-party libraries for numerically difficult tasks such as sparse solving. Pin versions, verify licensing, maintain notices and test equivalent output before adopting a dependency.

| Proposed target | Owns | Permitted dependencies |
| --- | --- | --- |
| `PolyGeometry` | Half-edges, spatial queries, topology validation, editing, modifier and UV algorithms | C++ standard library and reviewed math dependencies |
| `PolyCore` | Typed IDs, document values, resource handles, transaction reducer, history and schema types | Foundation, SIMD, geometry bridge |
| `PolyEvaluation` | Dependency graph, modifier evaluation, animation sampling, triangulation and immutable render packets | Core and geometry |
| `PolyStorage` | Package codecs, migrations, limits, hashes, checkpoints and coordinated writes | Core, geometry codecs, CryptoKit, Image I/O |
| `PolyExchange` | GLB and OBJ translation, conversion diagnostics and preflight | Core and evaluation |
| `PolyMetal` | Viewport, pick buffers, offscreen rendering, shader library and GPU caches | Evaluation, Metal, MetalKit, Core Graphics |
| `PolyJobs` | Progress, cancellation, frame manifests, output staging and job scheduling | Storage, exchange, evaluation and Metal |
| `MacPoly` | NSDocument, command routing, inspector, accessibility and window lifecycle | All via public services |
| `macpoly` | Argument decoding, process exits, diagnostics and headless execution | Same services as app, no views |

**ARCH-02 — Data flow.** Maintain exactly one serialized editor authority per document on the main actor. Keep large geometry in immutable reference-counted chunks with copy-on-write patches. CPU workers receive immutable snapshots. Long commands return validated deltas, inverse data, affected IDs, bounds and diagnostics. The editor compares document ID, revision and request serial before publication. Never hold an actor lock while waiting for disk or GPU work. Serialize a document's writes. Queue one full-resolution render at a time by default. Prioritize active gestures over background evaluation. Cancel superseded work at bounded batch boundaries. Closing a window must not allow late completions to target a reused view.

```text
menu / gesture → command + base revision → validated delta → commit + inverse
                                        ↘ preview only → temporary overlay
committed snapshot → clip pose → local stack → world instances → render packet
                   ↘ native save             ↘ export          ↘ viewport / PNG
```

**ARCH-03 — Invalidation.** Cache by immutable content identity, settings and evaluator version. Mesh edits invalidate downstream stacks, relevant normals, bounds, spatial indices and draw ranges. A transform updates its subtree and instance buffers. A changed light or camera never rebuilds mesh topology. A material edit updates only affected bindings and necessary passes. Selecting an element changes overlays only. Use persistent element IDs across commits and compact per-packet indices for GPU picking. Keep buffers alive through command completion with bounded in-flight frames. Evict unreferenced derived caches before reducing viewport quality. Never silently reduce final output quality. Expose peak memory, cache misses, frame time, triangle count and last evaluation time in an opt-in local diagnostics panel.

**ARCH-04 — Error containment.** For every external file, inspect headers and decoded size before allocation. For every mutation, validate preconditions, construct a candidate, validate invariants, then publish all changes once. Report malformed geometry without throwing across the Swift/C boundary. Reject document-controlled scripts, shader source, network fetches and arbitrary external file access. Keep temporary files private and clean abandoned job-owned files only. Use user-selected destinations, least-privilege access and balanced security-scoped resource lifetimes when enabled. No broad disk permission requirement. The CLI uses explicit paths under the invoking user's permissions. Never include project data or full paths in shared diagnostics by default.

## 10. Acceptance criteria and performance targets

**PERF-01 — Proposed budgets.** These numbers are engineering targets to measure on physical hardware. Use the fixtures, sampling rules and failure policy in [ACCEPTANCE.md](ACCEPTANCE.md). Do not present them as achieved benchmarks.

**Acceptance criteria.** Starting in an empty window, complete the reference windmill without an external authoring tool. Reopen the relocated package with linked meshes intact. Render exactly 48 images and independently verify a two-second animated export in both consumers. After an interrupted save, restore a complete generation and retain the separate unsaved work covered by the latest valid checkpoint. Every applicable release test in [ACCEPTANCE.md](ACCEPTANCE.md) must pass.

| Metric | Target on M1 with 16 GB, release build |
| --- | --- |
| Cold launch to usable empty window | Median ≤ 3 seconds |
| 250,000 visible triangles in solid mode at 1920 × 1080 drawable pixels | 95th percentile presented interval ≤ 20 ms |
| 1 million visible triangles in material preview at the same resolution | 95th percentile interval ≤ 40 ms |
| Pick feedback on the smaller scene | 95th percentile input to visible selection ≤ 50 ms |
| Local edit preview on 50,000 triangles | 95th percentile updated frame ≤ 75 ms |
| Open and save the reference 100 MiB package | Median ≤ 5 seconds each on local SSD |
| Reference million-triangle scene | Peak process footprint ≤ 4 GiB with bounded resident caches |
| Render cancellation | Visible acknowledgement ≤ 250 ms, stop scheduling new frames immediately and finish cleanup ≤ 5 seconds on the reference shot |

**QA-01 — Release evidence.** A release needs a clean build, test report, saved reference projects, golden images, exchange validator output, external app observations, recovery fault results, performance traces, accessibility walkthrough, dependency notices and signed clean-machine launch evidence. Zero known data-loss, document-crossing, reproducible crash or silent-export-corruption defects. Missing hardware evidence stays marked unverified. All requirements have a test owner in [the acceptance matrix](ACCEPTANCE.md).

## 11. Delivery and support

**SHIP-01 — Install and maintain.** Package the arm64 app, helper, Metal libraries, examples, offline help, licenses and version information in a signed disk image. Code-sign nested code inside out. Verify hardened runtime, notarization, stapling and launch under Gatekeeper. A clean supported Mac must run the app and bundled CLI without Xcode, Homebrew, Blender, Godot or a separate runtime. Opening Help reveals version, package support, keyboard shortcuts, conversion limits and how to recover a scene. Updates are user-initiated downloads. Preserve old documents through migrations. Require a fresh recovery backup before migrating the only saved copy.

## 12. Beyond 1.0

The following tracks define the broader Blender alternative. They have distinct entry criteria in [PLAN.md](PLAN.md). Each needs schema migration, undo, command access, performance fixtures and a named workflow before release. Each row is independently deferrable.

| Track | Authoring scope | Demonstration required |
| --- | --- | --- |
| Character animation | Skeletons, local rest poses, envelope and weight painting, normalized influences, inverse kinematics, shape keys, retargeting, clip blending and glTF skins | Rig a character, animate a walk, export, compare joint poses and deformed vertices in Godot |
| Advanced modeling | Boolean union, intersection and difference, curves, text outlines, sweep, shrinkwrap, remeshing, multiresolution sculpt, texture painting and texture baking | Build a curved handle, carve a recess, sculpt wear, bake high-to-low normals and revise the source |
| Procedural authoring | Typed geometry and material graphs, fields, attributes, instancing, group inputs, deterministic seeds, reusable node groups and baking | Scatter a forest, change density, isolate an error and reproduce the same baked instance transforms in the CLI |
| Production rendering | Progressive path tracing, physically based area and environment lights, motion blur, depth of field, denoising, linear EXR, passes and color management | Converge a reference interior, compare against numeric radiance tests and composite separate passes |
| Dynamics | Rigid bodies, constraints, cloth, particles, hair, then smoke and fluid research with versioned disk caches | Re-bake a cloth drop after editing a collider and reproduce the cached frames offline |
| Motion and finishing | Camera tracking, compositing graph, masks, titles, audio synchronization, sequence editing and movie output | Track and composite a rendered object into footage, deliver a frame-accurate movie with synchronized sound |
| Automation and exchange | Versioned local scripting API over editor commands, reviewed extension permissions, USD/USDZ, optional external digital content creation converters and a documented asset library | Build a scene from a script, validate it in a clean process, exchange a hierarchy and recover from an extension crash |

Direct editing of Blender files, network collaboration, iPad delivery and parametric solid modeling need independent product decisions. A later interchange bridge must describe which features survive conversion and remain optional.

## 13. Technical references

These sources establish platform behavior and interchange conventions. The scope, thresholds, application design and release sequence are MacPoly proposals.

- Apple documents [NSDocument](https://developer.apple.com/documentation/appkit/nsdocument), [autosaving in place](https://developer.apple.com/documentation/appkit/nsdocument/autosavesinplace) and [file access under App Sandbox](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox). Prototype save coordination and recovery together.
- Apple describes [MTKView](https://developer.apple.com/documentation/metalkit/mtkview), [Metal ray tracing](https://developer.apple.com/documentation/metal/ray-tracing-with-acceleration-structures) and [device capability checks](https://developer.apple.com/documentation/metal/mtldevice/supportsraytracing). Raster output remains the 1.0 baseline.
- The [glTF 2.0 specification](https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html) and [Khronos validator](https://github.com/KhronosGroup/glTF-Validator) govern the GLB boundary. The [Godot import guide](https://docs.godotengine.org/en/stable/tutorials/assets_pipeline/importing_3d_scenes/index.html) informs consumer tests.
- Apple describes [notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) and [third-party use of the Mac trademark](https://www.apple.com/legal/intellectual-property/guidelinesfor3rdparties.html). Retain MacPoly as the chosen project name and review release branding separately.


## 14. Glossary

Requirement prefixes identify the owner of each release decision. The acceptance matrix references the full IDs.

| Prefix | Area | Prefix | Area |
| --- | --- | --- | --- |
| PLAT | Platform | UI | User interface |
| SCN | Scene hierarchy | EDIT | Editing transactions |
| GEO | Geometry | SURF | Surface authoring |
| ANIM | Animation | REND | Rendering |
| DOC | Documents | IO | File exchange |
| AUTO | Automation | ARCH | Architecture |
| PERF | Performance | QA | Quality assurance |
| SHIP | Distribution | | |

**Technical terms**

- **Edit cage** — The original, directly selectable mesh underneath the modifier result. **Evaluated mesh** means the geometry after the enabled stack runs.
- **Half-edge** — One directed use of an edge by a face. A **twin** is its opposite use. A **fan** is the connected sequence of incident faces around a vertex.
- **UV** — Two texture coordinates at a surface corner. A **chart** or **island** is a connected patch laid out in the image plane.
- **GLB** — The binary container for glTF 2.0 scenes. **OBJ** is the Wavefront geometry exchange format. **STEP** is the Standard for the Exchange of Product Model Data used in engineering.
- **RGBA** — Red, green, blue and alpha. **HDR** means high dynamic range. **GGX** names the microfacet distribution used to approximate specular reflections.
- **XYZW** — Three vector components followed by the scalar component of a quaternion. **XZ** is the horizontal plane at a fixed Y.
- **GPU** — Graphics processing unit. **SIMD** means single instruction, multiple data. **SSD** is a solid-state drive. **M1** in the performance table refers to the Apple chip.
- **SHA-256** — A 256-bit content digest used to detect changed content. **UUID** means universally unique identifier.
- **CLI** — Command-line interface. **QA** means quality assurance. The graphical user interface (GUI) and the CLI share the same scene services. A **revision** identifies an in-memory commit. A **generation** identifies a published package write.
- **PNG** — Portable Network Graphics, the lossless frame output format. **JPEG** means Joint Photographic Experts Group and identifies the accepted lossy texture format.
- **EXR** — OpenEXR high-dynamic-range image format. **USD** means Universal Scene Description. **USDZ** is a packaged USD archive.
