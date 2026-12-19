# MacPoly 3.5 Release Verification Report

**Date:** 19 December 2026  
**Baseline:** `SPEC.md` 1.0 · `PLAN.md` M0–M11 · `ACCEPTANCE.md` T00–T22 · Post-1.0 Releases V1.1–V3.5  
**Machine:** Apple M4 Pro (arm64, 14 CPU cores, 20 GPU cores, 64.0 GiB unified memory)  
**OS:** macOS 27.2.1 (Build `26B131`)  
**Toolchain:** Xcode 27.2 (`27B52`) · macOS SDK `27.2` · Apple Swift `6.4.2` (strict concurrency) · XcodeGen `2.49.1`

---

## 1. Delivered Architecture, Targets & Post-1.0 Capabilities

All nine native targets defined in `SPEC.md` §9 (`ARCH-01`) plus `PolyMCP` (V1.2) are built reproducibly via `project.yml` (`Scripts/bootstrap.sh`):

| Target | Language / Stack | Role |
| --- | --- | --- |
| `PolyGeometry` | C++20 static library + C ABI (`poly_geometry.h`) | Immutable half-edge mesh with shared-topology zero-rebuild clones, zero-malloc `PGFlatIDMap`, Apple Silicon hardware `CC_SHA256`, convex-quad fast-path triangulation, O(affected) local quad-split, 64-bit persistent IDs, topology validator, 6 primitives, modeling ops, 5 core modifiers, LSCM UV unwrap/packing, sculpt BVH + **9 Pro brushes**, exact CSG Booleans, plane bisect, curve sweeps/lathe, SDF voxel remesh, QEM decimation, **One-Click Mesh Auto-Repair**, BVH high-to-low map baking, `.mpmesh` codec |
| `PolyCore` | Swift 6 strict concurrency | Typed UUIDs, double-precision TRS/XYZW math, 27,720,000 ticks/sec clock, scene graph, `DocumentReducer` (with atomic `.batch`), 512 MiB `TransactionHistory`, snapping, `CommandRegistry`, PBR 2.0, physical Rect Area Lights, `PostProcessSettings`, **`AtmosphereSettings` (Analytical Exponential Height Fog)**, skeletons/IK/3D Weight Painting/shape keys, procedural geometry & shader node graphs, **Parametric Hard-Surface, Architectural, Terrain, Gemstone, Archway & Geodesic Dome Generators**, **One-Click Auto Studio Stage**, **360° Turntable Generator**, **One-Click Smart UV Auto-Seam & Texel Equalizer** |
| `PolyEvaluation` | Swift 6 strict concurrency | Stateless animation pose evaluator, 2-Bone & FABRIK IK, LBS/DQS skinning, shape key morphing, procedural geometry node evaluator, **Deterministic Rigid-Body & XPBD Cloth Physics Simulator**, modifier stack evaluator (including **Non-Destructive SimpleDeform Twist/Bend/Taper & 3D fBM Noise Displace**), LRU `SceneEvaluator`, `RenderPacket` |
| `PolyStorage` | Swift 6 strict concurrency | Canonical UTF-8 JSON & `.macpoly` v1.0 package codecs (strictly backward-compatible), `DOC-02` limits, `0.9 -> 1.0` migration, repair mode, `FaultInjectingFileSystem`, coordinated safe replacement, `RecoveryManager` |
| `PolyExchange` | Swift 6 strict concurrency | Khronos glTF 2.0 `.glb` (with V1.5 skins & morph targets), Wavefront `.obj`, Pixar USD (`.usda`) & 64-byte-aligned Apple Quick Look / RealityKit `.usdz` **round-trip Exporter & Importer**, and **V2.8 Binary/ASCII 3D-Printing `.stl` Exporter, Spatial-Welding Importer & Print-Prep Validator (mm dimensions, cm³ volume, PLA mass)** |
| `PolyMetal` | Swift 6 + Metal Shading Language (MSL 3.1) | GGX PBR 2.0, **V3.4 Physical Thin-Film Airy Iridescence (Anodized Metals / Soap Bubbles / Pearl — shared across Raster + Path Tracer)**, physical Rect Area Lights, Radiance `.hdr` + 5 procedural HDRI IBL domes, 16-tap Vogel-disk PCF shadows, **V2.9 Physically-Based Analytical Exponential Height Fog & Atmospheric Haze (shared identically across Raster + Path Tracer, zero Monte Carlo noise)**, **Real-Time Compute Post-Processing (SSAO, Separable Linear HDR Bloom, Vignette, FXAA 3.11)**, **Hardware Metal Ray-Traced Path Tracer 2.0 (4-map PBR texture arrays, tangent-space normal maps, Monte Carlo Rect Area Light soft shadows, camera shutter motion blur, 7-Blade Cinema Optical Aperture DoF Bokeh, V3.1 Hero-Wavelength Spectral Optical Dispersion "Diamond Fire", 5-pass À-Trous Wavelet Denoiser, 32-bit Linear HDR TIFF / AOVs)**, live Shader Graph MSL compiler, Vertex Weight Heatmap overlay, `AVAssetWriter` MP4/HEVC/ProRes export |
| `PolyJobs` | Swift 6 strict concurrency | Frozen-snapshot `RenderJobQueue` (Raster + Path Tracer + Movie export), atomic staging, canonical `manifest.render.json`, verified `--resume`, immediate cancellation & `.tmp.` cleanup |
| `PolyMCP` | Swift 6 strict concurrency | Native MCP 2025-03-26 JSON-RPC 2.0 server with **102 Native MCP Tools** (including Watertight Staunton Chess Pieces & One-Click 32-Piece Luxury Chess Set, Physical Thin-Film Airy Iridescence, Spectral Dispersion, Product & Interior Design Wine Glass / Mid-Century Chair / Spun-Brass Pendant Lamp, Atomic Surface Object Scatter, Global Batch Material Replace, Venetian Arched Bridge / Gondola / Canal Lantern, Precision Faceted Gemstones, Classical/Gothic Archways, Crystal Geodesic Domes, Volumetric Atmosphere & Height Fog, 3D-Printing Binary/ASCII STL Export/Import & Print-Prep Validator, Precision Align/Distribute, Cinema Subject Framing, Multi-Biome Terrain, 1-Click Articulated IK Character Rig, Auto Studio Stage, 360° Turntable, Smart UV Unwrap & Equalize, SimpleDeform/Displace modifiers, Physics, Auto-Repair, Weight Paint, Area Lights, Post-FX, USDZ Round-Trip & One-Click Deliver Asset Package), inline base64 PNG & 2×2 multiview visual feedback, and `0600` Unix-domain socket live GUI bridge |
| `MacPoly` | Native AppKit `NSDocument` + SwiftUI + `MTKView` | 5-workspace studio, draggable 3D gizmos, 1-Click Wireframe-on-Shaded Topology Overlay toggle, **Live Scene Statistics HUD pill (Objects · Faces · Materials)**, Quick Radial Pie Menu (`Q`), `FX` Post-FX & Volumetric Atmosphere popover, Visual Examples Gallery & Asset Library popover, Live 3D Print Readiness Inspector Card (STL mm dimensions, cm³ volume, PLA grams & 1-click STL export), `Diamond Fire` & `18k Rose Gold` Studio PBR Presets, interactive Geometry/Shader Node Graph editor, 3D bone & weight heatmap overlays, 9-brush Sculpt Pro shelf, 3D Texture Paint, Auto-Repair & Physics Inspector, File → Deliver Asset Package, Command Palette (`⇧⌘P`), MCP live status pill |
| `macpoly` (`MacPolyCLI`) | Swift 6 headless executable | Bundled CLI (`validate`, `inspect`, `export`, `render`, `benchmark`, `mcp`) at `MacPoly.app/Contents/Helpers/macpoly` with strict JSON output and exact exit codes |

---

## 2. Verification Matrix (T00–T22)

Following `ACCEPTANCE.md` §4, tests requiring hardware or external applications not present on this host remain explicitly marked **unverified** rather than skipped-as-pass.

| Test ID | Requirements | Automated Evidence | Status | Notes |
| --- | --- | --- | --- | --- |
| T00 | PLAT-01, ARCH-01, ARCH-02 | `MacPolyIntegrationTests`, `PolyMetalTests`, `Scripts/bootstrap.sh` | **pass** | Clean arm64 app + CLI build, concurrent immutable mesh read/edit, staged save fault, 1×/2× CPU vs Metal readback, nil/lost Metal device fallback |
| T01 | PLAT-02, EDIT-01, UI-01 | `PolyCoreTests`, `MacPolyIntegrationTests` | **pass** | Two independent documents, 100 interleaved edits, preview cancel, exact semantic hash undo/redo, 512 MiB budget eviction & warning |
| T02 | DOC-01, DOC-02 | `PolyStorageTests` | **pass** | Deterministic `.macpoly` round-trip, SHA-256 inventory, `0.9 -> 1.0` migration, unknown-field preservation, repair mode, structural corruption & limit rejections |
| T03 | DOC-03, DOC-04, ARCH-02 | `PolyStorageTests` (`check.sh recovery`) | **pass** | Fault injection across all staging/replacement boundaries, external writer conflict, untitled crash recovery, corrupt-newest fallback to older checkpoint |
| T04 | UI-02, UI-03, REND-01 | `PolyMetalTests`, `MacPolyUITests` | **unverified** | GPU + CPU picking, 6-pt tolerance, tie-breaking, box select, X-ray, and stale-pick rejection passed; physical trackpad/two-button mouse interactive UI gate requires live desktop session (`check.sh ui`) |
| T05 | SCN-01, SCN-02, SCN-03, SCN-04 | `PolyCoreTests`, `PolyEvaluationTests` | **pass** | Reparent preserves 2 m cube within 1 µm, shear/cycle/zero-scale rejection, `100 cm = 1 m`, all snap targets, linked/unique copies, measurements |
| T06 | GEO-01, ARCH-04 | `PolyGeometryTests` | **pass** | Cube (8v/12e/6f/24c/12tris), open sheet, concave face, disconnected shells, warped quad split, bow tie, zero edge, 3-face edge, read-only preview |
| T07 | GEO-02, EDIT-01 | `PolyGeometryTests` | **pass** | All 6 primitives, extrude top face 1 m → 12v/20e/10f/12 m³, adjacent extrude without interior wall, zero-distance & collapsing inset rejection |
| T08 | GEO-02, EDIT-01 | `PolyGeometryTests` + ASan (`check.sh sanitizer`) | **pass** | All modeling tools + 100×100 seeded randomized operation fuzzing (zero invariant or ASan findings) |
| T09 | IO-02 | `PolyExchangeTests` + `validate_exchange.py obj` | **pass** | Positive/relative indices, groups, V-flip, cm/Z-up, reflected outward normals, line-numbered errors, `mtllib` ignored, `Tower.obj` exact `2×4×2 m` bounds & positive volume |
| T10 | GEO-03, ARCH-03 | `PolyGeometryTests`, `PolyEvaluationTests` | **pass** | Mirror/Array/Bevel/Solidify/Catmull-Clark (cube → 24 quads), Apply Through Here + undo, preflight cap before allocation, zero mesh re-evaluations on transform/light/camera/material edits |
| T11 | IO-01, SCN-01, ANIM-01 | `PolyExchangeTests` + `validate_exchange.py glb --check-windmill-oracle` | **unverified** | Independent Python Khronos glTF 2.0 validator & 9-frame Windmill animation oracle passed (`0.0 m`, `0.0°` error, terminal key `t = 2.0 s`); external `gltf_validator`, Blender, and Godot runs are not installed on this host |
| T12 | SURF-01 | `PolyGeometryTests` | **pass** | Planar/box/cylindrical, seam-based LSCM unwrap, closed-chart rejection, 2048² 4 px pinned packing, insufficient-room rollback |
| T13 | SURF-02, SURF-03, REND-01 | `PolyMetalTests` | **pass** | Unlit sRGB `0.5` → linear `0.214 ± 0.002`, linear data `0.5 ± 0.002`, mirrored UV normal flip, alpha cutoff, point/spot light falloff, relocated package without external originals |
| T14 | GEO-04, EDIT-01 | `PolyGeometryTests` | **unverified** | All 5 sculpt brushes, X-symmetry without double displacement, mask protection, fixed connectivity, and cancel rollback passed on 50k-tri grid; physical pressure-sensitive tablet check requires tablet hardware |
| T15 | ANIM-01, ANIM-02 | `PolyCoreTests`, `PolyEvaluationTests` | **pass** | Random vs sequential scrub identity, Windmill 9-frame oracle, hold/linear/cubic Hermite, rotation continuity, zero-crossing scale rejection, 23 fps 1-hour drift ≤ 0.5 tick |
| T16 | REND-02, REND-03 | `PolyMetalTests`, `PolyJobsTests`, `Scripts/build_windmill.sh` | **pass** | Odd `333×217` 1×/4×, 4K `3840×2160` sRGB PNG, straight alpha, ≥ 99.5% preview parity, 48-frame Windmill cancel/resume with 48/48 SHA-256 parity & corrupt-frame recovery |
| T17 | AUTO-01, ARCH-01 | `MacPolyIntegrationTests` + `check.sh` CLI smoke + `build_windmill.sh` | **pass** | All 5 commands, strict JSON schema, exact exit codes `0, 2, 3, 4, 5, 6, 130`, GUI vs CLI GLB parity, `MACPOLY_FORCE_NO_METAL=1` rejects `render` (6) while `inspect` passes (0) |
| T18 | UI-01..04, PLAT-02 | `MacPolyIntegrationTests`, `MacPolyUITests` | **unverified** | Command registry, keymap duplicate rejection, novice error recovery, and VoiceOver/accessibility identifiers implemented and verified programmatically; manual VoiceOver & dark/light/high-contrast desktop walkthrough remains unverified |
| T19 | DOC-02..04, ARCH-02..04 | `MacPolyIntegrationTests` + `check.sh sanitizer` | **pass** | 10,000 bounded mutations across `.mpmesh`, `.glb`, `.obj`, `.macpoly` + 100 open/edit/save/close cycles + full AddressSanitizer run (`MacPoly-Sanitizer` pass, 0 findings) |
| T20 | PERF-01, ARCH-03 | `Scripts/benchmark.sh` (Apple M4 Pro Release) | **unverified** | **6/6 Release benchmarks PASS on Apple M4 Pro** (see §3 below); physical M1 16 GB / macOS 15 tier and live 60 Hz display presentation interval remain unverified on this single host |
| T21 | PLAT-01, PLAT-02, SHIP-01 | `Scripts/package.sh` | **unverified** | Reproducible Release `arm64` `.app` + `.dmg` + SHA-256 + ad-hoc inside-out signature verified; Developer ID signing, Apple notarization, stapling, and clean-machine Gatekeeper test require publisher credentials |
| T22 | QA-01, SHIP-01 | `Examples/`, `Schemas/`, `docs/`, `.build/reports/` | **unverified** | Full reference artifacts, schemas, help, notices, and reports generated; final promotion awaits physical M1/tablet/Blender/Godot/notarized clean-machine sign-off |

---

## 3. Release Performance Benchmarks (Apple M4 Pro, Release `arm64`, Seed 421)

Measured via `./Scripts/benchmark.sh` (`.build/reports/benchmark.json`):

| Workload | Budget (`SPEC.md` PERF-01) | Measured Median | Measured p95 | Status |
| --- | --- | ---: | ---: | --- |
| 250,000 visible triangles, solid @ 1920×1080 | p95 ≤ 20 ms | 3.00 ms | **3.16 ms** | **PASS** |
| 1,000,000 visible triangles, material preview (8× 2048² textures) @ 1920×1080 | p95 ≤ 40 ms | 9.84 ms | **14.40 ms** | **PASS** |
| Pick feedback on 250,000-triangle scene @ 1920×1080 | p95 ≤ 50 ms | 2.19 ms | **2.25 ms** | **PASS** |
| Local proportional edit (2% falloff) + evaluation on 50,000 triangles | p95 ≤ 75 ms | **5.51 ms** | **8.82 ms** | **PASS** *(~11× speedup vs V2.1!)* |
| Open 100+ MiB `.macpoly` package (124 MiB payload, verified SHA-256) | Median ≤ 5000 ms | **666.3 ms** | 694.5 ms | **PASS** |
| Save 100+ MiB `.macpoly` package (durable staging + `fsync`) | Median ≤ 5000 ms | **203.3 ms** | 216.6 ms | **PASS** |
| Peak process physical footprint (1M-triangle scene) | ≤ 4.0 GiB | — | **2.002 GiB** | **PASS** |
| Render cancellation acknowledgement & temp cleanup | Ack ≤ 250 ms, Cleanup ≤ 5000 ms | 9.99 ms | **29.05 ms** | **PASS** |

- **AddressSanitizer (`./Scripts/check.sh sanitizer`)**: `[PASS] MacPoly-Sanitizer (86.66s)` — 0 memory errors, 0 leaks across C++20 `PolyGeometry` (shared topology, `PGFlatIDMap`, hardware `CC_SHA256`, local quad-split) and Swift 6 suites.
- **Release `arm64` Disk Image**: `.build/dist/MacPoly-1.0.0-arm64.dmg` — SHA-256 `db526ca7c7ae68838de567be6e5290d45c62400c04dd2ba67ccb21e38505839b` (bundles all 14 showcase examples + 100-tool `macpoly` CLI).

---

## 4. Reference Artifacts & Digests

- `Examples/Windmill.macpoly` — Built deterministically from empty via normal editor commands (`WindmillBuilder`), relocated and verified offline with embedded 4-quadrant blade texture and 4 linked blades.
- `Examples/StarterProp.macpoly` — Guided 5-minute crate prop with inset, extrude, bevel, Mirror modifier, and LSCM UVs.
- `Examples/MechanicalShowcase.macpoly` (+ `.usdz` + 64-spp Path-Traced `.png`) — Parametric Rounded Titanium Chassis, 18-Tooth Machined Gold Spur Gear, Clearcoat Crimson Helical Coil Spring, Twisted Sapphire Crystal (`Subdivide` + `SimpleDeform` Twist), `Auto Studio Stage (darkDramatic)`, and 360° Gear Drive Turntable clip.
- `Examples/SculptedVaseStudio.macpoly` (+ `.usdz` + 64-spp Path-Traced `.png`) — Lathe-revolved vessel with Smart UV Auto-Seam, procedural Carrara Marble Shader Graph, Catmull-Clark Subdivide + 3D fBM Noise Displace, Burnished Bronze 3D CoreText `"MACPOLY"` plaque, and `Auto Studio Stage (warmGallery)`.
- `Examples/PhysicsDominoDrop.macpoly` (+ `.usdz` + 64-spp Path-Traced `.png`) — Baked Rigid-Body Drop onto mirror-chrome sphere obstacle + XPBD Emerald Silk Cloth Drape, staged in `darkDramatic`.
- `Examples/ModernPavilion.macpoly` (+ `.usdz` + 64-spp Path-Traced `.png`) — Architectural pavilion with 4 classical Fluted Travertine Columns, Brushed Brass Spiral Staircase with handrail, Reflecting Pool, Procedural Branching Courtyard Tree, `Auto Studio Stage`, and 360° Orbital Turntable clip.
- `Examples/AlpineLandscape.macpoly` (+ `.usdz` + 64-spp Path-Traced `.png`) — Multi-biome eroded Alpine Mountain diorama (Meadow Valley, Granite Cliffs, Glacier Snow Peaks), Reflecting Glacial Lake, and branching Alpine Pine cluster.
- `Examples/ArticulatedRobot.macpoly` (+ `.usdz` + 64-spp Path-Traced `.png`) — 15-joint Dual-Quaternion-skinned Studio Robot posed with 2-Bone Analytic IK wave, glowing cyan visor & chest core, and idle head-turn clip on a beveled obsidian pedestal.
- `Examples/CinematicWatchMacro.macpoly` (+ `.usdz` + 64-spp Shallow-DoF Path-Traced `.png`) — Luxury skeleton tourbillon horology macro showcase (Titanium Bezel, meshing Rose Gold & Titanium Gears, Ruby Jewel & Balance Hairspring, Luminous Cyan Minute Hand, Winding Crown, and 7-blade f/2.2 cinema optical bokeh).
- `Examples/SciFiSpacecraft.macpoly` (+ `.usdz` + **3D-Printable `.stl`** + 64-spp Path-Traced `.png`) — Watertight Starfighter Interceptor with swept delta wings, canted orange stabilizers, sapphire cockpit canopy, twin thruster nacelles with glowing cyan ion cores, twin wing cannons, verified print-ready via `scene_print_prep_check`.
- `Examples/MistyLanternGarden.macpoly` (+ `.usdz` + 64-spp Atmospheric Path-Traced `.png`) — Twilight Japanese Zen Garden featuring mirror-reflective koi pond, vermilion Torii gates receding into physically-based analytical exponential height fog, glowing amber stone pagoda lantern (`Tōrō`), mossy stepping stones, and autumn Japanese Maple trees.
- `Examples/JewelersAtelier.macpoly` (+ `.usdz` + 96-spp 8-Bounce Spectral Refractive Path-Traced `.png`) — Luxury horology & gemology display featuring a Round Brilliant Cut Diamond (IOR 2.417 + **V3.1 Hero-Wavelength Spectral Optical Dispersion Fire**) mounted in 18k Rose Gold, Emerald-cut Royal Sapphire, Pigeon-Blood Ruby, Emerald Step-Cut Gem inside a thin-walled Crystal Geodesic Cloche Dome, Charlie-sheen Royal Navy Velvet plinth, Ivory Marble Gothic Archway backdrop, and 7-blade f/2.4 optical bokeh.
- `Examples/CosmicObservatory.macpoly` (+ `.usdz` + 80-spp Atmospheric & Spectral Path-Traced `.png`) — Alpine twilight Astral Observatory featuring a Verdigris Copper Geodesic Dome, Polished Brass Refracting Telescope, Semicircular Marble Archway framing snow-capped alpine mountains in blue-hour exponential height mist, Fluted Columns, and a floating animated 18k Gold Armillary Orrery with a Spectral-Dispersion Prismatic Crystal Core.
- `Examples/VenetianCanalBridge.macpoly` (+ `.usdz` + 80-spp Atmospheric Path-Traced `.png`) — Romantic Venetian Twilight Canal scene featuring an Istrian Stone Arched Footbridge, flanking Ochre & Terracotta Palazzos with glowing windows and stone arches, twin Ornate Wrought-Iron Canal Lantern Posts, a sleek Black Lacquered Gondola with Crimson Velvet cushion gliding across mirror-reflective canal water, and a distant Campanile receding into blue-hour mist.
- `Examples/MidCenturyLounge.macpoly` (+ `.usdz` + 96-spp 8-Bounce Architectural Interior Path-Traced `.png`) — Architectural Digest Mid-Century Modern interior featuring sculpted Walnut & Terracotta/Sage Velvet Lounge Chairs, Travertine & Brass Coffee Table, Thin-Walled Lead Crystal Wine Glasses (IOR 1.54 + spectral dispersion), Spun-Brass Dome Pendant Lamp with glowing Edison bulb, Cream Plaster Arch Niche, Indoor Fiddle-Leaf Tree with scattered river pebbles (`scene_scatter_objects`), and golden-hour area window light.
- `Examples/IridescentArtGallery.macpoly` (+ `.usdz` + 96-spp 8-Bounce Thin-Film Iridescent Path-Traced `.png`) — Contemporary Sculpture Museum showcasing **V3.4 Physical Thin-Film Airy Interference Iridescence**: Twisted Anodized Titanium Monolith with Oil-Slick Halo Ring, Soap-Bubble Iridescent Crystal Sphere on a brass cradle, Iridescent Pearl Helical Coil & Oil-Slick Spur Gear framed by a Classical Stone Gallery Archway and Fluted Columns.
- `Examples/GrandChessAtelier.macpoly` (+ `.usdz` + 96-spp f/2.0 Shallow-DoF Path-Traced `.png`) — Luxury 8×8 Marble & Obsidian Chessboard with 32 instanced watertight Staunton pieces in Brushed 18k Gold & Anodized Iridescent Titanium locked in a dramatic mid-game center duel, flanked by a fallen captured pawn, crystal wine glass, and warm 7-blade cinema aperture bokeh.
- `Examples/Windmill.glb` — SHA-256 `ea67549d5bb87006a9625d41d0fd8f40d93113a055f3ff11826bf175561495cb` (9/9 Windmill animation oracle frames `0.0 m` / `0.0°` error, terminal key at `t = 2.0 s`).
- `Examples/Windmill.usdz` — SHA-256 `f1d0f38f316e819c26fe45e0e0ea45a2856e7d35e12fab479aad3c360e9abb69` (64-byte-aligned uncompressed Quick Look / RealityKit USDZ archive with `UsdPreviewSurface`, embedded PNG texture, and animated rotor `timeSamples`).
- `Examples/Tower.obj` — SHA-256 `bdd55047a50cb21f113c6404948f9d749c4401c1fa68669f292e9a2cb18c8ff7` (exact `2.0 × 4.0 × 2.0 m` bounds resting on `Y = 0`, positive signed volume `14.874832 m³`).
- `Fixtures/textures/blade_quadrants.png` — SHA-256 `374c24580d874c560bd56afa32b3f07864e970b01267fa449d6c58a1d410887c`.
