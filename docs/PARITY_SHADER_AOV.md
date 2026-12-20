# Q21 and Q22 · Named shader passes

In the Render workspace, select the path tracer and open **Shader AOVs & Multilayer EXR…**. Give the pass a name such as `Paint`, choose **Base color** or **Roughness**, then choose **All surfaces** or a specific material. **Add Pass** stores the binding in the scene. To use an authored output, choose **Shader node**, select a material with a typed shader graph, pick a top-level node and match its color or value type. Each add, update or removal is undoable.

**Render Multilayer EXR…** uses the CPU, current frame, saved passes, scene dimensions and path tracing settings. Canceling discards the temporary output. The older single-frame TIFF and PNG bundle still exports its fixed images. For tiled CPU or Metal rendering, save the scene and request passes explicitly.

```sh
macpoly render-tiles Panel.macpoly --output panel.exr --engine cpu --passes --spp 32
```

The compositor reads a color pass through the color socket and a scalar pass through the mask socket. For example, take `CompositeReference("Shot", pass: "Paint")` and `CompositeReference("Shot", pass: "Wear", socket: .mask)` into a Mask node. The EXR stores linear `ViewLayer.Paint.R`, `.G`, `.B`, `.A` and `ViewLayer.Wear.X`. Mask operations can clamp a value to the unit range even when the stored scalar exceeds one.

## Editing and storage

Call the MCP tool `scene_shader_aovs` with no arguments to list the current passes. Supply `outputs` to replace the whole list atomically, or an empty array to remove all passes. Materials accept names or UUIDs. The following example assumes the material Paint has a scalar node called mask.

```json
{
  "outputs": [
    {"name":"Paint","kind":"color","source":"baseColor"},
    {"name":"Wear","kind":"value","source":"shaderNode","material":"Paint","nodeID":"mask"}
  ]
}
```

The native command is `DocumentCommand.setShaderAOVs`. A nonempty list requires `shader-aovs.v1` and reader 1.12.0. Older documents start with no custom passes. Names are case-insensitively unique, 1–48 ASCII letters, digits, underscores or hyphens. Built-in pass names are reserved. A targeted pass binds by material UUID and node ID. Update or remove the binding before deleting its source. Render checkpoint keys include the named outputs and their compiled instructions in addition to the scene identity.

## Sampling and boundaries

* Each of up to four passes has one source, optionally restricted to one material. Background samples and other materials contribute zero. Scene-wide passes share the existing view layer. Independent per-layer lists and multiple different material programs writing to the same pass are outside this profile.
* Color outputs store the average RGB contribution and the fraction of camera samples matching the binding. A shader color’s own alpha remains available through an alpha node. Scalar outputs average the matching values over all samples. Evaluation takes place at each accepted primary hit, before pixel or shutter accumulation, preserving mixed-material coverage.
* Surface sources read the backend’s base color, emission, metallic or roughness response. CPU and Metal can differ where their existing texture, procedural shading and roughness models differ. A targeted shader node reads its own typed expression at the hit. Supported operations include constants, UV, world position, normal, mapping, X/Y, checker, scalar arithmetic, alpha, ramp and expanded groups. The reachable expression must fit 16 instructions. Unsupported operations such as image lookups, noise and surface closures are rejected. Use a baked surface channel where appropriate.
* This compares named film channels and their behavior. It does not establish matching integrators, pixel filters, arbitrary Cycles shader support or multipart EXR support. The MacPoly writer emits one scanline image with named channels. The independent reader inspects every part of Blender’s file.

## CPU and Metal reproduction

Use Blender 5.3.1 with its bundled Python modules and a fresh evidence directory.

```sh
MACPOLY_CHECK_METAL=1 BLENDER=/Applications/Blender.app/Contents/MacOS/Blender \
  bash Scripts/Parity/shader_aov.sh .build/parity/shader-pass-run .build/DerivedData/Build/Products/Release
```

Omit `MACPOLY_CHECK_METAL` for CPU-only checks. The probe authors a two-meter panel, saves it, verifies reopen and renders a transparent 32 × 32 frame with eight samples and four tiles per renderer. A second invocation resumes all four checkpoints and compares the entire EXR byte for byte. A separate CPU Cycles scene uses two Shader AOV output nodes. Blender’s OpenEXR module verifies the five named channels in both files, including the relationship between output, coverage and partial pixels. The retained reference comes from Blender 5.3.1 build `6dba84d904e6`.

In the integrated Release check on M4 Pro, all three center samples yielded Tint RGBA `(0.25, 0.5, 0.75, 1)` and Mask X `0.375`. The shader color’s alpha was 0.25. Cycles produced 102 partially covered pixels, the native CPU renderer produced 82 and Metal produced 84. Both native engines resumed all four tiles and returned byte-identical copies of their respective originals. The check compares values given each renderer’s coverage, without requiring identical edge pixels. Separate tests exercise UV-driven ramps, mixed material coverage, crop equivalence, shutter accumulation, stale shader checkpoints, compositor reads, reader compatibility, undo and automation. The hardware test in `ShaderAOVMetalTests` passed on M4 Pro, including complementary front and back coverage and crop consistency.
