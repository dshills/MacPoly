# MacPoly Compatibility, Format Policy & Supported Subset

**Baseline:** 1.0 · **Schema Version:** `1.0` (`com.macpoly.scene`)
**Spec References:** [SPEC.md](../specs/SPEC.md) · [ACCEPTANCE.md](../specs/ACCEPTANCE.md)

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
| Linear Array modifier count | `256` copies (`1..256`) |
| Catmull–Clark Subdivision modifier levels | `0..3` levels |
| Bevel segments | `1..8` segments |
| Loop cut count | `1..32` cuts |
| Offline render image dimensions | `16..4,096 px` per side (even or odd) |
| Offline render spatial samples | `1×` or `4×` |
| Animation frame rate | `1..120` integer fps (clock: `27,720,000` ticks/sec) |
| Undo history memory budget | `512 MiB` (≥ 100 ordinary reference-prop edits) |

---

## 3. glTF 2.0 (`.glb`) Supported Subset (`IO-01`)

MacPoly exchanges self-contained binary glTF 2.0 (`.glb`) conforming to the [Khronos glTF 2.0 Specification](https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html), targeting zero errors in `glTF-Validator` and verified import in **Godot** and **Blender**.

| Category | Supported in 1.0 | Unsupported / Deferred (Behavior) |
| --- | --- | --- |
| **Container** | Self-contained `.glb` binary with embedded buffers and PNG/JPEG images. | External `.gltf` + `.bin` / external URI references (rejected with diagnostic). |
| **Scene & Hierarchy** | Active scene or selected subtrees (with ancestor empties), scene order, unique names, local TRS transforms, decomposable static matrices, compatible mesh sharing, meters, +Y up. | Shear matrices (rejected). |
| **Geometry** | `TRIANGLES` mode (indexed or non-indexed on import; indexed on export), `POSITION`, `NORMAL`, `TANGENT` (parity-aware `w`), `TEXCOORD_0` (top-left origin), material-partitioned primitives, negative-scale winding preservation. | `POINTS`, `LINES`, `TRIANGLE_STRIP`, `TRIANGLE_FAN`, sparse accessors, Draco/meshopt compression, multiple UV sets (`TEXCOORD_1+`), vertex colors (rejected or reported). |
| **Materials** | Core metallic-roughness PBR (`baseColorFactor`, `metallicFactor`, `roughnessFactor`, `emissiveFactor`), embedded PNG/JPEG maps (`baseColorTexture`, `metallicRoughnessTexture` G=roughness/B=metallic, `normalTexture` + scale, `occlusionTexture` R=occlusion + strength, `emissiveTexture`), `OPAQUE` and `MASK` (`alphaCutoff`), `doubleSided`, wrap/filter samplers. | `BLEND` transparency, `KHR_texture_transform`, clearcoat/transmission/sheen/specular extensions, custom shader graphs (reported as unsupported or loss). |
| **Animation** | Named clips, node `translation`, `rotation` (XYZW quaternion), `scale` tracks; `STEP` and `LINEAR`; cubic vector import; bounded linear baking for cubic/mixed export (≤ 0.1 mm, ≤ 0.1°, ≤ 0.0001 scale error, max 12 subdivision levels); terminal loop key preservation. | Cubic quaternion (`CUBICSPLINE` rotation) import (rejected), skins/joints, morph targets/weights (rejected as unsupported required inputs). |
| **Cameras & Lights** | Perspective and orthographic static cameras. | Lights (`KHR_lights_punctual`), studio environments, animated camera focal length, animated light intensity (omitted with explicit `lighting` / `optics` loss codes). |
| **Authoring Data** | Evaluated meshes exported at full modifier settings; Current Pose export option freezes a single frame. | Base edit cages, modifier stacks, sculpt masks, UV pins, pivot helpers remain native to `.macpoly` (reported as informational conversions). |

### Frozen Conversion Loss Codes (`IO-01`, `IO-02`, `AUTO-01`)

| Loss Code | Meaning |
| --- | --- |
| `lighting` | Authored lights and/or studio environment lighting omitted from export. |
| `optics` | Animated camera focal length, animated light intensity, or camera-only properties omitted. |
| `materials` | Material definitions, `.mtl` libraries, or embedded textures omitted (e.g. OBJ export). |
| `animation` | Animation clips omitted (e.g. OBJ export or Current Pose export). |
| `hierarchy` | Scene parent-child hierarchy flattened or stripped (e.g. OBJ export). |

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

## 5. Deferred Capabilities (Beyond 1.0)

In accordance with [SPEC.md §12](../specs/SPEC.md) and [PLAN.md §5](../specs/PLAN.md), the following feature tracks are explicitly out of scope for 1.0 and require separate schema feature flags, migrations, and qualification gates in future releases:

| Deferred Track | Scope |
| --- | --- |
| **Character Animation** | Skeletons, joints, inverse bind matrices, weight painting, IK, shape keys/morphs, clip blending, and glTF skin exchange. |
| **Advanced Modeling** | Exact Booleans (union/intersection/difference), parametric curves & text outlines, sweeps, shrinkwrap, dynamic remeshing, multiresolution sculpt, 3D texture painting, and high-to-low normal baking. |
| **Procedural Authoring** | Node-based geometry and shader graphs, typed fields, instancing scatter, reusable node groups, and deterministic CLI baking. |
| **Production Rendering** | Progressive path tracing (Metal ray tracing), physical area/HDRI environment lights, motion blur, depth of field, denoising, multi-pass linear OpenEXR output. |
| **Dynamics & Simulation** | Rigid bodies, constraints, cloth, particles, hair, smoke/fluid caches. |
| **Motion & Finishing** | Camera tracking, compositing graph, timeline video/audio editing, and direct movie encoding (`AVAssetWriter`). |
| **Automation & Exchange** | Versioned local scripting API, sandboxed extensions, USD/USDZ exchange, and asset library indexing. |
| **Explicit Non-Goals** | Reading/writing Blender `.blend` files, embedding Blender or Python runtimes, parametric CAD/STEP solid modeling, cloud-required sync, and iPad builds. |
