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
| GLB 2.0 | Triangle geometry, PBR, TRS, supported skins, morphs, cameras and animation. Bounded sparse and meshopt accessors. | Dense accessors, referenced geometry, supported PBR, cameras and motion. No punctual lights. |
| External glTF 2.0 | Same scene conversion after resolving relative local buffers and PNG/JPEG images or bounded data URIs. | JSON and one local binary resource with embedded images. |
| OBJ | Metres and +Y up by default. One UV set. Assign materials with explicit folder authorization. | World-space triangles. Choose optional MTL for diffuse color and texture, opacity, metallic and roughness. |
| USD, USDA, USDC | Static USD prim subset, selected variant and approved layer composition. Y or Z up and stage units. Use TRS transform ops. | Metres and +Y up, PreviewSurface, sampled transforms, cameras, lights and placements within the stage profile. USD writes an editable root and sublayer. USDA writes ASCII, USDC a binary crate. |
| USDZ | One ASCII root in a stored ZIP with embedded resources and checked entry CRCs. | ASCII root and embedded assets, uncompressed, aligned at 64 bytes. |

See [additional profiles](PARITY_ADDITIONAL_FORMATS.md) for STL, PLY, Alembic, FBX, SVG and OpenVDB. Each direction has a separate versioned registry entry. Unsupported flags in the matrix are conservative, including channels which cannot be round-tripped reliably.

Use `USDLayerExchange.writeVariants` for named design alternatives in a USD or USDA root. Each alternative needs an independent preflight. A failed alternative leaves the existing root in place. USD import flattens the selected composition into static data. It does not preserve layer authorship, motion, arbitrary transform stacks, shader networks or editable variant sets. Native crate conversion and composition require the signed macOS tool at `/usr/bin/usdcat`. Only rebased copies of authorized, literal references are composed. The import budget is 512 MiB with at most 256 assets and 32 nested layers. Dynamic asset expressions and unknown asset types fail closed.

glTF import checks each buffer before joining, caps combined binary data at 512 MiB and checks ordered, unique sparse indices. Both EXT and KHR meshopt streams are decoded with the pinned [meshoptimizer source subset and license](third-party/meshoptimizer/PROVENANCE.md). Draco-only files need an uncompressed copy. External resources never grant access to a directory. Parent traversal above the chosen directory, symbolic links, remote URLs, non-regular files and broken references fail before publication.

## Reproduction and evidence

After a Release build run `bash Scripts/Parity/exchange_profiles.sh .build/q30-new Release`. Supply a new directory. The probe uses the installed Khronos glTF validator through Node, the macOS USD checker and Blender in background mode. Set `NODE_PATH` to a directory containing `gltf-validator` and `BLENDER` to the Blender executable if their defaults are unavailable. Neither is a runtime dependency.

The isolated Q30 probe verified ten output artifacts using Blender 5.3 and its OpenUSD bindings. It checks reflected transforms and bounds, the UV layer, alpha and color, three joints, one shape key, sublayers and a selected wide variant. Four Khronos results had zero errors and zero warnings. Unused tangent and UV information is retained for later texturing. All five USD roots passed usdchecker, including both variant choices. OpenUSD's architecture warning about the host cache line size is emitted at library initialization before opening a file. It is unrelated to stage data. Seven independently authored inputs reopened as native packages with the expected metre-space bounds and unchanged source hashes. The probe also exercises explicit folder authorization, collision refusal and preflight approvals.

Run ExchangeProfileTests for the meshoptimizer triangle, implicit sparse zeros, invalid counts and indices, external path denials, CRC damage, variant selection and failed publication. The proof covers these fixtures. It does not qualify every rig, filter, USD composition arc, texture or application-specific extension. Other cross-application probes in Scripts/Parity cover placement animation, materials and rigs.
