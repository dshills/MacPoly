# Exchange profiles v1

Open **File → Exchange Profiles**. Choose a format and direction, then review supported channels. Export uses the last committed revision. Choose a frame for a frozen pose or keep available animation. Loss approvals start clear. Import previews a conversion before saving a separate native package. To resolve sidecars, explicitly select their containing folder. It must contain the input file as well.

The public Swift entry points are `ExchangeRegistry.profiles`, `profile(_:direction:)`, `preflight`, `write` and `read`. They share the app's and CLI's format plans. Profiles describe a maximum capability by channel. A particular selection can still be blocked. Preflight records warnings, errors, affected entities and the approval codes needed for this export. The writer runs preflight against its own input. Earlier single-file APIs keep their original sidecar policy.

```sh
macpoly exchange profiles --json
macpoly exchange import art/Pane.gltf --root art --output Pane.macpoly --json
macpoly exchange preflight Pane.macpoly --format obj --sidecars --json
macpoly exchange export Pane.macpoly --format obj --sidecars --output Pane.obj --allow-loss materials,hierarchy,lighting --json
```

Only approve the codes from your report after reviewing their effects. The CLI requires `--overwrite` to replace an exchange file. Import always requires an unused package destination and reopens the staged native document before publication. Exports stage resources under a new sibling directory and publish the root file last. Existing resource directories stay intact, including on successful replacements, since other files can refer to them.

## Format scope

| Profile | Read | Write |
| --- | --- | --- |
| GLB 2.0 | Triangle geometry, PBR, TRS, supported skins, morphs, cameras and animation. Bounded sparse and meshopt accessors, sequential Draco subset. | Dense accessors or optional sequential Draco, referenced geometry, supported PBR, cameras, directional, point and spot lights, and motion. No area lights. |
| External glTF 2.0 | Same scene conversion after resolving relative local buffers and PNG/JPEG images or bounded data URIs. | JSON and one local binary resource with embedded images. |
| OBJ | Metres and +Y up by default. One UV set. Assign materials with explicit folder authorization. | World-space meshes in one piece: faces share the points they share in the project, quads and larger faces stay whole, and each corner keeps its normal and UV. Choose optional MTL for diffuse color and texture, opacity, metallic and roughness. |
| USD, USDA, USDC | Static USD prim subset, selected variant and approved layer composition. Y or Z up and stage units, with any stack of transform ops. See [Open FBX and USD files](OPEN_MORE_FILES.md). | Metres and +Y up, PreviewSurface, sampled transforms, cameras, lights and placements within the stage profile. USD writes an editable root and sublayer. USDA writes ASCII, USDC a binary crate. |
| USDZ | The first layer in a stored ZIP, text or binary, with layers and images from the same archive and checked entry CRCs. | ASCII root and embedded assets, uncompressed, aligned at 64 bytes. |

GLB, glTF and FBX can also carry [detail levels and collision shapes](PARITY_GAME_ASSETS.md) for game engines.

See [additional profiles](PARITY_ADDITIONAL_FORMATS.md) for STL, PLY, Alembic, FBX, SVG and OpenVDB. Each direction has a separate versioned registry entry. Unsupported flags in the matrix are conservative, including channels which cannot be round-tripped reliably.

Use `USDLayerExchange.writeVariants` for named design alternatives in a USD or USDA root. Each alternative needs an independent preflight. A failed alternative leaves the existing root in place. USD import flattens the selected composition into static data. It does not preserve layer authorship, motion, shader networks or editable variant sets. Native crate conversion and composition require the signed macOS tool at `/usr/bin/usdcat`. Only rebased copies of authorized, literal references are composed. The import budget is 512 MiB with at most 4,096 assets and 32 nested layers. Dynamic asset expressions, value clips and references to unknown layer types fail closed. Other linked files are left out with a warning.

glTF import checks each buffer before joining, caps combined binary data at 512 MiB and checks ordered, unique sparse indices. Both EXT and KHR meshopt streams are decoded with the pinned [meshoptimizer source subset and license](third-party/meshoptimizer/PROVENANCE.md). External resources never grant access to a directory. Parent traversal above the chosen directory, symbolic links, remote URLs, non-regular files and broken references fail before publication.

## Draco mesh compression

Open **File → Exchange Profiles**, choose **Export** and **GLB** or **GLTF**, then turn on **Draco**. The starting precision is 14 bits. The 8–20 bit stepper controls both vertex positions and the first exported UV map. Keep it off for the original dense output. The native document remains unchanged.

```sh
macpoly exchange preflight Panel.macpoly --format glb --draco-bits 14 --json
macpoly exchange export Panel.macpoly --format glb --draco-bits 14 --output Panel.glb --json
macpoly exchange import Panel.glb --output Reopened.macpoly --json
```

Choose the same options for review and export. Approve any reported losses separately. The Swift equivalents are `GLBExportOptions(dracoBits: 14)` and the optional `dracoBits` argument of `ExchangeRegistry.preflight` and `write`.

- The writer uses the [Draco 2.2 bitstream](https://google.github.io/draco/spec/) and marks [KHR_draco_mesh_compression](https://github.com/KhronosGroup/glTF/blob/main/extensions/2.0/Khronos/KHR_draco_mesh_compression/README.md) required. Recipients need a compatible decoder. The file omits uncompressed copies of the positions, UV0 and indices. Normals, tangents, other UVs, colors, skin and morph buffers use ordinary accessors. Sequential order keeps the vertices aligned with those buffers.
- Quantization is lossy. The report gives the coarsest local position and UV grid steps. Each step equals the widest axis span divided by `2^bits − 1`, with unit span for constant UVs. Rounding introduces up to half a step per coordinate plus floating-point error. Object scale can magnify the world-space error. Shared material boundaries use one lattice per mesh. Preflight rejects a collapsed or reversed triangle in the exported base geometry. Inspect deformation and UV detail separately before delivery.
- The offline Swift codec reads its own required profile only. It handles indexed triangles, direct connectivity, one sequential controller, float3 POSITION with ID 0 and float2 TEXCOORD_0 with ID 1, both quantized without prediction or entropy coding. Edgebreaker streams, including common compressed Blender exports, need an uncompressed source. The reader checks counts, indices, widths, metadata, finite values and stream bounds before passing decoded data to the ordinary import pipeline. The combined binary budget is 512 MiB. Small files can grow due to metadata.
- Run `python3 Scripts/Parity/draco.py .build/q30-draco .build/DerivedData/Build/Products/Release/macpoly` with a fresh output directory. It uses the same local Node validator as the profile probe. Set `--blender` to choose the executable. The validator checks glTF structure and reports unsupported extension validation at information severity. Blender independently decodes each compressed stream. Neither dependency ships with the codec.
- Blender 5.3.0 and 5.3.1 read both GLB and external glTF with all 1,190 triangles, unchanged index order and two material assignments, and no gaps across coincident vertices. The 14-bit GLB shrank from 180,944 to 145,236 bytes on that fixture. Maximum per-coordinate errors were 0.0916 mm and 0.0000297 UV units. The 20-bit GLB used 163,092 bytes and measured 0.00144 mm or less. Exported normal and tangent bytes were identical. Blender’s reconstructed corner normals differed by up to 0.000515 per component.

## Reproduction and evidence

After a Release build run `bash Scripts/Parity/exchange_profiles.sh .build/q30-new Release`. Supply a new directory. The probe uses the installed Khronos glTF validator through Node, the macOS USD checker and Blender in background mode. Set `NODE_PATH` to a directory containing `gltf-validator` and `BLENDER` to the Blender executable if their defaults are unavailable. Neither is a runtime dependency.

The isolated Q30 probe verified ten output artifacts using Blender 5.3 and its OpenUSD bindings. It checks reflected transforms and bounds, the UV layer, alpha and color, three joints, one shape key, sublayers and a selected wide variant. Four Khronos results had zero errors and zero warnings. Unused tangent and UV information is retained for later texturing. All five USD roots passed usdchecker, including both variant choices. OpenUSD's architecture warning about the host cache line size is emitted at library initialization before opening a file. It is unrelated to stage data. Seven independently authored inputs reopened as native packages with the expected metre-space bounds and unchanged source hashes. The probe also exercises explicit folder authorization, collision refusal and preflight approvals.

Run ExchangeProfileTests for the meshoptimizer triangle, implicit sparse zeros, invalid counts and indices, external path denials, CRC damage, variant selection and failed publication. The proof covers these fixtures. It does not qualify every rig, filter, USD composition arc, texture or application-specific extension. Other cross-application probes in Scripts/Parity cover placement animation, materials and rigs.
