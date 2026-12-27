# Photorealistic portraits in MacPoly

The [first portrait study](../Scripts/Portrait/README.md) records the setup and timings for 14 hardware renders on an M4 Pro. Its [licensed head scan](../Scripts/Portrait/CREDIT.md) has closed eyes. It provides a baseline for skin and lighting. The follow-up studies add a skin profile, optical eyes and editable hair to two static portraits.

**First deliverable** — Open a saved head study, light it with one command and render the same person from the front, three-quarter view and profile. At full size the viewer should see pores through a broad highlight, depth behind a corneal reflection, fine hairs catching the rim light and a translucent ear with no glow through the skull.

Start with one neutral, open-eyed adult bust at real scale. Target the calibrated Metal path tracer for final stills, with a useful interactive preview. Keep the scan optional for automated tests. Defer facial capture, animated wrinkles, full body generation, hair simulation, DNA and RigLogic.

## What we can reuse

| Area | Evidence in this checkout | Consequence for the work |
| --- | --- | --- |
| Head | [DetailedBody](../Sources/PolyCore/DetailedBody.swift) builds a character. [PortraitFitButton](../Sources/MacPoly/PortraitFitButton.swift) fits reference landmarks. [FBXImporter](../Sources/PolyExchange/FBXImporter.swift) and [GLTFExchange](../Sources/PolyExchange/GLTFExchange.swift) provide import paths. | Use the generated head for repeatable controls. I found no documented, licensed head scan with matching maps in Examples or Fixtures. |
| Skin | [RealMaterials](../Sources/PolyCore/RealMaterials.swift) has three skin presets. [MaterialResource](../Sources/PolyCore/Resources.swift) stores subsurface strength and tint. [Raster](../Sources/PolyMetal/Shaders/MacPolyShaders.metal) wraps diffuse light and adds translucency. The [Metal tracer](../Sources/PolyMetal/Shaders/MacPolyPathTracer.metal) already has backlighting, absorption and stochastic transmission. | Measure the current effect first. The missing controls are spatially varying skin response and scattering distance at anatomical scale. |
| Eyes | The regular eye in DetailedBody assigns pupil, iris and white to rings on one ball. [FaceShape](../Sources/PolyCore/FaceShape.swift) builds glints and iris discs for anime eyes. The renderers already handle dielectric materials. | Fit separate optical surfaces to the imported head. Preserve the existing character styles. |
| Hair | [GroomBinding](../Sources/PolyCore/GroomBinding.swift) tracks roots with stable face and corner IDs. [GroomGeometry](../Sources/PolyEvaluation/GroomGeometry.swift) sweeps tapered tubes. [LiveHair](../Sources/PolyEvaluation/LiveHair.swift) simplifies and thins them. | Add controlled placement and directional shading. Reuse [brushes and guides](../docs/HAIR.md). |
| Lighting | [StudioStageBuilder](../Sources/PolyCore/StudioStageBuilder.swift) already generates three rectangular lights, a sweep and a 50 mm camera. It bounds all visible meshes and floors the subject radius at 0.75. [CameraInspector](../Sources/MacPoly/CameraInspector.swift) offers an 85 mm preset. | Add head-relative framing and actual eye focus. A new color palette alone would still frame a small bust incorrectly. |

## Build order and checkpoints

| Order | Work | Depends on | Review artifact |
| --- | --- | --- | --- |
| 1 | Head intake and fixed test lighting | None | Reopenable baseline plus texture and memory report |
| 2 | Skin | Baseline | Unchanged lighting with scattering off, current and new |
| 3 | Eyes | Baseline and socket landmarks | Close-ups with moving light and changing gaze |
| 4 | Scalp hair and facial fuzz | Stable head topology and eye boundaries | Rim-lit detail and viewport versus final comparison |
| 5 | Portrait Studio and final review | All of the above | One-command setup and matched three-view contact sheet |

Build a minimal version of the lights in step 1. Keep that setup locked through step 4. Eye geometry and groom placement can proceed alongside skin work once the head is fixed. Integrate overlapping Metal changes one at a time. End each step with a saved example or generator, focused tests, measured limitations and a local commit.

## 1. Acquire and establish the head study

1. Select a scan with neutral, de-lit albedo, intact UVs, tangent normals, roughness, separate eyes or usable sockets, and preferably displacement and a reference render. Inspect the ear, eyelid edges, nostrils, mouth seam and neck opening. Record the source, license scope, permitted uses of renders and redistribution terms before bringing files into the project.
2. One candidate is [3D Scan Store HD Male Head 51](https://www.3dscanstore.com/hd-head-scans/hd-head-models/hd-male-3d-head-model-51). The vendor lists FBX, separate eye parts, 16K sources and business license options. Confirm roughness availability and applicable terms before acquisition. Its [free head](https://www.3dscanstore.com/blog/Free-3D-Head-Model/Tutorials) is labeled personal use only. Keep restricted files, derived projects and renders outside version control. Check in a generator using MacPoly geometry and synthetic maps so development can start immediately.
3. Prefer FBX with an explicit map manifest. Normalize to meters, verify eye separation against source measurements, preserve split normals and UV seams, and record the head frame, eye centers and front direction in local coordinates. Check albedo as sRGB, normals and roughness as linear data, normal Y convention and roughness in the green channel with metal zero. List missing or unused maps, including displacement. Use a supplied detailed mesh or [detail bake](../docs/TEXTURE_SETS.md) for the first pass.
4. Prepare a 2K working set and 4K final set before import. [GPUResourceCache.mapArray](../Sources/PolyMetal/GPUResourceCache.swift) caps each dimension at 8192 and allocates each slice at the largest width and height in its array. One 8K RGBA8 slice costs 256 MiB before mipmaps. Report allocation by [map role](../Sources/PolyMetal/SurfaceMaps.swift), including small eye maps sharing large arrays. Try 8K only after comparing an identical crop and measuring peak memory.
5. Save front, three-quarter and profile cameras. Fix white balance, exposure, neutral backdrop, soft key, low fill and a switchable rear light. Use pinhole focus, no bloom, grain or denoising for diagnosis. Capture the current renderer before changing it.

**Exit** — Reopen without the source directory mounted. Mesh scale, image bindings, material slots and camera transforms survive. Render a UV checker, neutral clay and textured views. Compare with the source reference for orientation and seams. Missing rights or a missing scan leave real-person visual acceptance open while synthetic tests continue.

## 2. Add a skin profile to the existing material

- First compare the scan with ordinary PBR, existing subsurface controls and a preset on the same geometry. Check normal strength, roughness, exposure and backlight shadows before changing the shader.
- Add an optional profile to MaterialResource with RGB scattering distances in millimeters, a per-texel strength mask and micro-normal scale. Reuse existing tint, strength, normal and roughness. Begin with authored pore detail in the normal map. Add an independent tiled detail normal only if the close-up shows lost detail. Keep specular highlights sharp.
- For the first Metal implementation, sample nearby points on the same skin surface with a normalized, distance-dependent diffusion profile. Weight diffuse light by channel, reject disconnected surfaces and invalid exits, and respect light visibility at the sampled point. Use a bounded thickness estimate for backlit thin regions. Test an open neck and closed volumes separately. On a failed probe fall back to local diffuse. Replace the corresponding share of diffuse and legacy glow to avoid double-counting energy.
- Prototype on the full path first. Share the math across the row and wavefront kernels before enabling the feature in both. For raster preview use the existing wrap/backlight approximation modulated by the mask. Expose the profile in [UV & Materials](../Sources/MacPoly/UVMaterialWorkspaceView.swift) with a reset to existing behavior.

**Exit** — A thin wedge passes more warm light than a thick one. An opaque blocker stops the glow. A nearby disconnected patch gets no color bleed. Increasing radius softens diffuse detail while retaining the reflected highlight. Compare cheek, nose and ear crops across the three existing skin presets and the scan. Zero strength and old wax, jade and skin files retain their prior appearance.

## 3. Fit and shade optical eyes

- Reuse suitable scan components. Otherwise build an editable pair from two centers, radii and gaze targets. Use a scleral globe, recessed textured iris with a darker outer ring, dark pupil, curved clear corneal front and a narrow wet margin at the lid. Remove duplicate scan shells only from the working copy. Keep a common rotation pivot for each globe and iris, with the wet margin attached to the lid.
- Start with existing transmission, index of refraction and roughness. Check winding, entry and exit rays, shadowing and bounce depth. Test [the tracer's water classification](../Sources/PolyMetal/Shaders/MacPolyPathTracer.metal) for low-index transparent surfaces. If it misclassifies an eye, use explicit material semantics. Verify rectangular lights produce reflected catchlights. If necessary add light reflection support before tuning the iris.
- Use a depth-adjusted iris and environment reflection in raster if transmitted geometry is unavailable. Keep the stylized eye and expression paths intact. Give the user separate fit, gaze, pupil size and iris color controls.

**Exit** — At fixed gaze the highlight follows a moving softbox. At fixed lighting the iris follows gaze independently. Side views show corneal curvature and iris depth without floating discs, black glass or doubled highlights. Test both eyes, upper-lid shadow, grazing angles, save/reopen and unchanged anime glints.

**Prototype** — [Reproduce the editable scan study](../Scripts/Portrait/README.md#optical-eyes).
The controls use existing object and material commands. The optical result is
specific to the native path tracer. Rigged Studio attachment is a separate check.

## 4. Add scalp strands, brows, lashes and facial fuzz

- Use the [existing groom model](../Sources/PolyCore/Groom.swift). [DocumentSnapshot](../Sources/PolyCore/DocumentModel.swift) currently holds one groom per object with one material slot. Bind fuzz to the head, scalp strands to a separate fitted scalp cap, and use separate brow and lash meshes where available. Avoid coincident duplicate skin. If separate hosts prove insufficient, design a layer migration separately.
- Generate repeatable, area-weighted roots from a painted density mask and seed. Exclude lips, eyelid margins, nostrils and eye surfaces. Expose length, radius, tilt, density and color variation. Let the existing brushes refine the result. Preserve existing hand-combed guides on regeneration.
- Replace the view-only fiber accent for opted-in strands with a light-dependent highlight along the fiber and controlled backscatter. Tube UV **V** runs root to tip. Verify the longitudinal direction on a bent test strand before using the tangent frame. Test subpixel coverage, shadow offsets and denoising at real scale. Keep cards and locks available for cheaper previews.
- Measure [SceneEvaluator](../Sources/PolyEvaluation/SceneEvaluator.swift) at 64,000 live segments and up to 500,000 segments per groom. Six triangles per segment can produce three million triangles for one full groom. Start sparse, report total triangles and acceleration-structure memory, and reduce preview density before considering a native curve renderer.

**Exit** — Rim light reveals individual hairs without a bright outline. No roots in excluded areas, no detached brows after head rotation, no loss of existing guides after undo or reload. Compare final and preview silhouettes, adjacent camera angles, and denoising on/off. Test a masked lash card against a nearly coincident opaque surface in both draw orders.

**Prototype** — [Build and check both grooms](../Scripts/Portrait/README.md#groom-study).
The local study has 13,330 Lee guides and 9,380 Mira guides. Both use the
existing mesh hosts, native brushes and mesh_groom tool. Configuration and
comb strokes matched through native commands, MCP and scripting. Regeneration
preserved edited guides. The Metal Hair change handles direct lighting.
Raster aliasing, the hairline, the clipped profile and a Studio deformation
adapter remain separate follow-ups.

## 5. Ship Portrait Studio

- Extend StudioStageBuilder with a portrait option that accepts an explicit subject and eye targets. Use the head frame and projected bounds, including hair, independent of unrelated objects. Start at 85 mm, 4:5 framing and f/5.6. Solve distance from sensor fit and margin. Set camera focus on the nearer eye along the view axis. Respect and display [render overrides](../Sources/PolyCore/RenderSettings.swift).
- Place a large soft key about 45° to one side and slightly above eye level, a weaker opposite fill, and a rear strip aimed at the hair. Start with fill two stops below key at the subject. Verify shadow visibility for every light. Provide neutral and rim-lit setups with identical camera and exposure.
- Wire the same atomic command through [AssetLibraryView](../Sources/MacPoly/AssetLibraryView.swift), [DocumentEditorState](../Sources/MacPoly/DocumentEditorState.swift) and [studio_stage_scene](../Sources/PolyMCP/MCPTools.swift). Track generated objects by ownership so reapplying cannot delete user objects sharing a name prefix. Undo restores camera, environment, lights and focus. Preserve existing product styles.

**Exit** — Adding a distant prop leaves framing unchanged. Reapplying produces one rig. Undo, redo and reopen preserve the intended state. Deliver a 1600 × 2000 three-view series, eye/cheek/ear/hair crops at 100%, and a matched before/after with only one feature changed per comparison. Review the unretouched images before enabling creative grading.

**Implementation** — [Portrait Studio controls, script and checks](../Scripts/Portrait/README.md#portrait-studio).
The static head study uses iris origins for focus and projected head and groom
bounds for the three views. Both lighting modes share the same camera and
exposure. A new stage owns its lights and camera by ID. Legacy sets with
only a name prefix remain untouched. Keep animated Studio adaptation and
full release validation separate from these static reference pictures.

## Verification and release criteria

- **Compatibility.** Default new fields to absent. Audit [package versioning](../Sources/PolyStorage/PackageSchema.swift), image references, library merge, material hashes, shader specialization, cached renders, texture baking and export warnings. Preserve editing data when a renderer approximates it. The current [CPU tracer](../Sources/PolyMetal/CPUPathTracer.swift) reads a smaller material set without the Metal skin or fiber controls. Report reduced fidelity explicitly on CPU. Do not silently approve a CPU fallback as the Metal reference.
- **Shader coverage.** Keep [ShaderSources](../Sources/PolyMetal/ShaderSources.swift) and [PathTracerShaderSources](../Sources/PolyMetal/PathTracerShaderSources.swift) synchronized with the Metal files. Exercise `pathtrace_rows_kernel`, `wf_bounce0`, `wf_shade` and shadow handling. Compare ordinary beauty renders and passes enabled, since they can select different kernels. Check finite linear output and consistent direct, diffuse and glossy passes.
- **Tests.** Extend TextureSetTests, SurfaceMapMetalTests, RoughReflectionTests, LiveShadowTests, QuickKernelTests, CameraFocusTests, FaceShapeTests, GroomEvaluationTests, GroomStorageTests and the existing studio command and MCP tests. Run `Scripts/check.sh unit`, `exchange`, `metal` and `ui` for the affected work. Record skipped hardware tests separately.
- **Cost.** Record device, build, actual engine, resolution, samples, bounce limit, denoiser, peak memory, time to first preview, orbit frame time and median of three warm final renders. Use [compare_renders.py](../Scripts/compare_renders.py) for unchanged scenes. Compare old files using both builds and new profiles toggled in the new build. Investigate a repeatable slowdown above 5% on unchanged scenes. Set portrait performance targets after step 1 on the chosen Mac.
- **Decision after the first render.** If the scan already looks convincing under neutral light, keep the simpler material wherever it passes the checks. If the clay view fails, fix geometry and fit first. If realism fails only after denoising, address detail retention before adding more geometry or texture resolution.
