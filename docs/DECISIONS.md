# MacPoly Platform Decision Record (M0)

**Baseline:** 1.0 · **Status:** Active Architectural Decisions
**Spec References:** [SPEC.md](../specs/SPEC.md) · [PLAN.md](../specs/PLAN.md) · [ACCEPTANCE.md](../specs/ACCEPTANCE.md)

This document records the foundational engineering decisions established at Milestone M0 to resolve platform, memory ownership, concurrency, rendering, persistence, and file-interchange risks before scaling the 1.0 feature set.

---

## ADR-001: Apple Silicon (`arm64`) & macOS 15.0+ Platform Target

- **Requirements:** `PLAT-01`, `PLAT-02`, `SHIP-01`
- **Decision:** Target Apple Silicon (`ARCHS = arm64`) exclusively on `macOS 15.0` (Sequoia) or later, with a 16 GB unified memory reference tier (M1 16 GB) and a current pro tier (M4 Pro 24 GB+).
- **Rationale:**
  - Unified memory eliminates explicit discrete-GPU staging copies and allows predictable memory budgeting (4 GiB peak footprint target for 1M-triangle reference workloads).
  - macOS 15.0 provides modern AppKit document coordination, SwiftUI/AppKit interop, Metal 3 capabilities, and current Security/Hardened Runtime baselines.
  - GPU capabilities are feature-tested at runtime via `MTLDevice`; hardware ray tracing (`supportsRaytracing`) is **not** required for 1.0 raster pipelines.
- **Degraded-Mode Contract:** If Metal initialization fails or a device is lost, `MacPoly` keeps AppKit menus, recovery dialogs, and **Save Copy** operational while disabling viewport rendering and geometry mutations until a valid device is available. `macpoly inspect` and `macpoly validate` remain functional without a Metal device; `macpoly render` exits with code `6`.

---

## ADR-002: XcodeGen Project Graph & Modular Target Boundaries

- **Requirements:** `ARCH-01`, `AUTO-01`
- **Decision:** Define the entire Xcode workspace declaratively in `project.yml` and generate `MacPoly.xcodeproj` reproducibly with pinned **XcodeGen 2.49.x** (`Scripts/bootstrap.sh`).
- **Module Graph (9 targets, strictly layered):**
  1. `PolyGeometry` (static C++20 library, `libc++`, C module map) — Half-edge topology, validation, modeling ops, modifiers, UV unwrap/pack, sculpt sessions, BVH raycast, `.mpmesh` binary codec.
  2. `PolyCore` (Swift 6 static library) — Typed IDs, immutable document values, resource handles, transaction reducer, undo history budget, command registry, schema Codable models.
  3. `PolyEvaluation` (Swift 6 static library) — Dependency graph, modifier stack evaluation, animation tick sampling, display triangulation caching, immutable render packets.
  4. `PolyStorage` (Swift 6 static library) — `.macpoly` package reader/writer, SHA-256 manifest inventory, validation limits (`DOC-02`), migrations, coordinated safe replacement, recovery checkpoints.
  5. `PolyExchange` (Swift 6 static library) — glTF 2.0 `.glb` and Wavefront `.obj` readers/writers, preflight checks, loss classification codes (`lighting`, `optics`, `materials`, `animation`, `hierarchy`).
  6. `PolyMetal` (Swift 6 static library + MSL shaders) — Viewport `MTKView` renderer, offscreen ID picking pass, full-quality offscreen PNG renderer, linear HDR pipeline, GPU resource caches.
  7. `PolyJobs` (Swift 6 static library) — Frozen snapshot job queue, staged frame publication, `manifest.render.json`, cancellation, resume verification.
  8. `MacPoly` (AppKit + SwiftUI `.app` bundle) — `NSDocument`, window restoration, workspaces, menus, command palette, inspectors, VoiceOver accessibility. Embeds `macpoly`, `Docs/`, `Examples/`, and `Shaders/`.
  9. `MacPolyCLI` (`macpoly` command-line executable) — Headless argument parsing, `--json` stdout envelope, stderr progress, exit codes (`0/2/3/4/5/6/130`). Links the exact same core/evaluation/storage/exchange/metal/jobs libraries as `MacPoly.app` with zero UI dependencies.
- **Shared Schemes:** `MacPoly`, `MacPoly-CPU`, `MacPoly-Metal`, `MacPoly-UI`, `MacPoly-Sanitizer` (ASan enabled), and `MacPolyCLI`.
- **Zero Third-Party Runtime Dependencies:** Baseline 1.0 ships with zero external runtime libraries beyond Apple system frameworks and `libc++`.

---

## ADR-003: C++20 `PolyGeometry` Opaque-Handle C ABI & Immutable Ownership

- **Requirements:** `ARCH-01`, `ARCH-02`, `ARCH-04`, `GEO-01`
- **Decision:** Expose `PolyGeometry` to Swift exclusively through a narrow, pure-C header (`Sources/PolyGeometry/include/poly_geometry.h`) with opaque handles (`PGMeshRef`, `PGDisplayMeshRef`, `PGSculptSessionRef`), explicit retain/release (`pg_mesh_retain` / `pg_mesh_release`), status codes (`PGStatus`), and caller-freed diagnostic/remap structs.
- **Ownership & Thread Safety:**
  - `PGMeshRef` represents an **immutable, atomically reference-counted** mesh snapshot.
  - Any editing operation takes an immutable input `PGMeshRef`, constructs a validated candidate mesh with copy-on-write storage sharing where applicable, validates all manifold invariants, and returns a new `PGMeshRef` alongside a `PGRemapTable` and `PGDiagnosticList`.
  - Background workers and the Metal upload pipeline can safely read an older `PGMeshRef` concurrently while an interactive preview or subsequent edit produces a new handle, with deterministic destruction when the last reference drops.
  - Borrowed array pointers (`pg_mesh_vertices`, `pg_mesh_edges`, etc.) remain valid strictly for the lifetime of the retained `PGMeshRef`.
  - C++ exceptions, templates, and STL types never cross the C ABI boundary. Every entry point catches internal exceptions and translates failures into `PGStatus` + `PGDiagnosticList`.
  - Authoring positions use IEEE-754 `double` (`Float64`); display triangulation uploads camera-relative `float` (`Float32`) vertices to Metal (`SCN-01`).

---

## ADR-004: Swift 6 Strict Concurrency & Main-Actor Document Authority

- **Requirements:** `ARCH-02`, `ARCH-03`, `EDIT-01`, `PLAT-02`
- **Decision:** Build all Swift targets with `SWIFT_VERSION = 6.0`, `SWIFT_STRICT_CONCURRENCY = complete`, and `SWIFT_UPCOMING_FEATURE_EXISTENTIAL_ANY = YES`.
- **Authority & Data Flow:**
  - Each open `NSDocument` window owns exactly one serialized editing authority isolated to `@MainActor`.
  - All authored state is represented as immutable `Sendable` value snapshots (`DocumentSnapshot`) paired with a monotonic `revision: UInt64` and `documentUUID`.
  - Long-running evaluation, modifier execution, export, save staging, and offscreen rendering execute off the main actor on immutable snapshots.
  - Before publishing any async preview or commit delta back to the document, the main-actor authority verifies `(documentUUID, baseRevision, requestSerial)`. Stale completions are discarded without mutating state or touching reused views after window close.
  - Main-actor locks are never held across disk I/O or GPU command buffer waits.
  - Undo history enforces an explicit **512 MiB** budget (retaining ≥ 100 ordinary reference-prop edits), evicting oldest entries first and warning with **Cancel**, **Save Copy and Continue** or **Continue Without Undo** before accepting any single operation that would exceed the undo budget. An import counts only what it replaces: what it adds is held by the scene already.

---

## ADR-005: Metal Shader Compilation & Shared Rendering Pipeline

- **Requirements:** `REND-01`, `REND-02`, `ARCH-01`, `AUTO-01`
- **Decision:** Author Metal Shading Language kernels in `Sources/PolyMetal/Shaders/MacPolyShaders.metal` and support both **precompiled `.metallib` loading** (when bundled in `Contents/Resources`) and **runtime source compilation** (`device.makeLibrary(source:options:)`) as a deterministic fallback for unit tests and CLI invocations.
- **Pipeline Parity:**
  - Viewport camera preview and offscreen final renders (`MacPoly.app` and `macpoly render`) execute the exact same linear-HDR raster pass: depth-tested GGX microfacet specular + Lambertian diffuse, shadow maps, environment diffuse/specular lighting, exposure adjustment in EV stops, filmic tone mapping, and color-tagged 8-bit sRGB output.
  - Editor overlays (grid, axes, selection outlines, normals, origin, gizmos, camera/light icons) are isolated in a separate overlay pass that is never executed during offscreen final renders.
  - Spatial sampling supports `1×` (center sample) and `4×` (four deterministic subpixel rotated-grid samples resolved in linear light prior to tone mapping) at arbitrary even or odd dimensions from `16` to `4096` pixels per side. A single path traced picture can have up to `16384`.
  - Viewport rendering is demand-driven (invalidated on scene/camera/selection changes only) to keep idle GPU utilization near zero.

---

## ADR-006: Offscreen GPU ID Picking with CPU BVH Raycast Fallback

- **Requirements:** `UI-03`, `REND-01`, `PERF-01`
- **Decision:** Combine an **offscreen GPU ID pass** (for surface face/object picks and visible occlusion determination) with **CPU BVH ray/projection queries** (`pg_mesh_raycast` + projected screen-space vertex/edge distance tests) for 6-point vertex/edge hit tolerance, X-ray mode, and deterministic fallback.
- **Coordinate & Synchronization Rules:**
  - Hit tolerance is defined in **logical points** (`6 pt` for vertices and edges, `10 pt` for snapping), converted to drawable pixels using the `MTKView` backing scale factor (`1×` / `2×`) and actual drawable pixel dimensions.
  - Equal screen distances break ties deterministically by **view depth** first, then **persistent 64-bit element ID**.
  - Compact per-render-packet indices are written to the GPU ID attachment and mapped back to persistent object/element IDs; any pick result whose `(sceneRevision, cameraHash, viewportSize)` no longer matches the current frame is discarded (`UI-03`, `REND-01`).
  - If GPU readback exceeds interactive feedback budgets (50 ms p95 target) or when running headless/without a drawable, the CPU BVH raycast path provides exact deterministic hit resolution.

---

## ADR-007: `NSDocument` Coordination, Safe Replacement & Recovery Checkpoints

- **Requirements:** `DOC-01`, `DOC-02`, `DOC-03`, `DOC-04`, `PLAT-02`
- **Decision:** Use AppKit's `NSDocument` with file coordination (`NSFileCoordinator`) and a single change-count authority driven strictly by committed transactions on the document's `NSUndoManager`.
- **Save Protocol (`DOC-03`):**
  1. Resolve any active live tool preview before save/close; save always consumes the last committed `DocumentSnapshot`.
  2. Serialize the complete `.macpoly` package into a private sibling staging directory (`manifest.json`, `scene.json`, `render.json`, `meshes/*.mpmesh`, `materials/*.json`, `clips/*.json`, `images/<sha256>.<png|jpg>`, optional `preview.png`).
  3. Compute and verify every member's byte length and SHA-256 digest against `manifest.json`, then flush (`fsync`) before replacement.
  4. Under file coordination, recheck the target package's file identity and `manifest.json` `generation`. If another process advanced the generation, abort replacement and present **Reload**, **Save Copy**, or **Cancel**.
  5. Atomically replace the target package (`FileManager.replaceItemAt`). Mark only the written revision clean so edits committed during an in-flight save keep the document dirty.
  6. Never mutate content-addressed `images/<sha256>.<ext>` files in place.
- **Recovery Checkpoints (`DOC-04`):**
  - Store checkpoints in an isolated per-user Application Support recovery directory keyed by `documentUUID`, reusing unchanged images by SHA-256 digest.
  - Schedule checkpoint writes within 30 seconds of the first unprotected commit and immediately on application backgrounding; coalesce dirty revisions while a write is in flight.
  - Retain the **two most recent verified** checkpoints per open document so corruption of the newest checkpoint still falls back to the prior valid checkpoint.
  - On relaunch after abnormal termination, offer preview and open recovered content as an **unsaved copy**—never silently overwriting a newer saved original.
  - Open packages with missing/corrupt images in explicit **Repair Mode** (checker placeholder, Relink/Replace controls, normal save and final render blocked until repaired). Structural corruption (bad manifest, invalid `scene.json`, or malformed `.mpmesh`) blocks editable open and offers recovery.

---

## ADR-008: Coordinate System, UV Origin & GLB/OBJ Interchange Conventions

- **Requirements:** `SCN-01`, `SURF-01`, `IO-01`, `IO-02`
- **Decision:** Standardize MacPoly's native space to align directly with glTF 2.0 and Metal to minimize boundary transforms:
  - **Axes:** Right-handed, `+X` right, `+Y` up, `+Z` asset front; ground plane is `XZ`.
  - **Units:** Meters (`1.0 = 1 m`); UI display units (`m`, `cm`, `mm`) never rescale stored geometry.
  - **Cameras & Directional/Spot Lights:** Look/emit along local `-Z` with `+Y` up.
  - **Matrices & Quaternions:** Column vectors (`world = parentWorld × T × R × S`); rotations stored as normalized `[x, y, z, w]` quaternions. Non-finite values, scale magnitudes `< 1e-6`, and shear matrices are rejected.
  - **Winding:** Counterclockwise (CCW) front faces; negative-determinant transforms reverse winding or flip normals consistently on bake/export.
  - **UV Origin:** Top-left `(0, 0)` natively—matching Metal textures and glTF 2.0 `TEXCOORD_0` without vertical flip. Wavefront OBJ import/export explicitly flips `V` (`v_obj = 1.0 - v_native`) and prompts for source units and up-axis (default meters, Y-up).
  - **Loss Reporting:** Every lossy export requires preflight classification using the five frozen loss codes: `lighting`, `optics`, `materials`, `animation`, and `hierarchy`. Interactive users approve each class; CLI callers pass repeatable `--allow-loss <code>` flags.
  - **External Verification:** All GLB outputs are verified against Khronos `glTF-Validator` (zero errors) and cross-checked numerically and visually in fresh **Blender** and **Godot** projects (`T11`).
