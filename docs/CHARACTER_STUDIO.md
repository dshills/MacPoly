# Character Studio

Open **File → Character Studio…** in the MacPoly window that should receive the character. Starting the app with `--character-studio --empty` opens the workspace on an empty scene. The Studio window belongs to that document. You can switch to another window without applying the draft.

## Create and edit

1. Choose a starting point from **Presets**. Theo and Kai use natural proportions. Mira and Aya use illustrated faces. The presets are editable starting shapes.
2. Name the character. In **Body**, set the height in meters, head and leg shares, build, muscle definition, and individual hand proportions. A share of 0.50 means half the standing height. **Medium** is a useful starting resolution. **High** rebuilds a denser surface.
3. Select **Face**. Drag the paired points on the front diagram to change width, cheeks, eyes, mouth or jaw. Drag the nose vertically for height and horizontally for size. The chin controls face length. The map represents a symmetric frontal view, independent of camera rotation. The feature selector underneath gives finer adjustments. Natural faces offer 15 settings and illustrated faces offer 29.
4. In **Expression**, combine the brow, smile, eyelid and jaw controls. Enable fitted teeth to add two arches with 28 crowns. Lower teeth share the jaw morph. **Surface** sets skin and eye colors, skin roughness and subsurface scattering. Subsurface scattering depends on the shader and lighting.
5. In **Hair**, choose a guided cut or sculpted locks. Guided styles use layers of guides fitted to the head. For strand-level edits, use MacPoly's hair and groom tools after insertion. Turning off fitted hair keeps the painted scalp of the original figure.
6. In **Wardrobe**, choose the base clothing. Pleats use a pinned waistband and a deterministic relaxation against the hips during fitting. The skirt is a separate skinned object. The layered skirt instead has its own swing bones. Inspect motion for intersections, especially when mixing fitted layers with extreme proportions.
7. **Motion** provides a scrubber with 24 intervals per clip. Drag the view to orbit, switch between portrait and full body, or use the viewfinder to return to the front. The first loop renders on demand. Repeated frames use cached images. Measurements run along the rig in its rest pose.

**Save** writes an editable `.mpcharacter` file. **Open** restores it in Studio. **Add to Scene** creates a new figure with its own rig, meshes, materials, facial controls and animation. One undo in the scene removes the insertion. Use the normal MacPoly scene save to keep edits made there, including sculpting, rig changes, hair guides, surface work and animation. The Studio file and scene are independent. Reopening the Studio file and adding again creates another character. Hand edits to scene geometry do not flow back into the recipe.

## Document and interchange contract

- `PolyEvaluation.StudioCharacter` owns a versioned JSON recipe. It includes a name, proportions, face settings, expression values, appearance, garment and hair settings, a motion and speed. Colors are linear RGB. Settings are checked before building and after decoding. The file has a 256 KiB limit. The encoder sorts object keys. Version 1 contains no paths, linked assets, executable content or scene identifiers.
- `make(in:at:animated:)` builds against a specific document revision. The returned command checks its document and revision, commits one change and selects the body. An existing scene's clip selection is retained. A new scene starts on the chosen motion. Names are disambiguated by the workspace at insertion time.
- The figure stands on the floor facing +Z, with +Y up and meters as units. Left and right refer to the character. Mesh weights refer to the ordered joints of the shared skeleton. Hair and skirts can add joints. Facial shape keys use the existing MacPoly expression names. The standard body and its garments are generated procedurally from native MacPoly code.
- `StudioDelivery.export(_:bodyID:)` collects the selected rig and its bound pieces. It exports the selected performance and idle when created in Studio. It reopens the bytes with MacPoly's GLB importer before offering to save. Review includes joint hierarchy, bind transforms, normalized weights, weighted joint membership, morph names, defaults and maximum displacement, material colors and PBR factors. Animation checks compare joint transforms and morph weights at start, midpoint and end of each clip. This is a sampled comparison. UV and material seams can increase the exported vertex count.
- GLB bakes movement. Editable controls, the Studio recipe, native lighting, custom illustrated shading and skin scattering remain native. Review the reported losses before saving. Prefer `.macpoly` for continued scene editing.
- [MCP inspection, measurements, reviewed edits and image capture](CHARACTER_STUDIO_MCP.md) operate on the inserted scene. They do not edit an uncommitted Studio draft.

## Focused checks

Build the tracked `MacPoly` scheme in Debug. Set `MACPOLY_DERIVED_DATA` to its DerivedData directory, optionally set `MACPOLY_REPORTS_DIR`, and run `Scripts/check-character-studio.sh`. This compiles a small XCTest bundle against the built modules, runs only the Studio checks and MCP inventory assertion, and writes a fresh disposable fixture with the recipe, scene package and exported GLB under the report directory. Scene resource IDs are fresh on each run. Tests compare settings, geometry and relationships instead of requiring byte-identical exported scenes.

For a coordinated, offscreen Metal check, use the Debug app executable with isolated defaults, private temporary and recovery directories, no MCP socket, `MACPOLY_SNAPSHOT_ONLY=character-studio` and a private `MACPOLY_SNAPSHOT_DIR`. Check for `READY character-studio true`, the full-body, face and wave PNGs, and successful process exit.

## Provenance

All figure geometry, clothing, teeth, hair, motion, presets and materials in the fixture come from MacPoly's procedural generators and Studio source. The feature uses no Humanoit, Epic, speech, downloaded model or third-party texture assets. Existing repository notices remain in place.
