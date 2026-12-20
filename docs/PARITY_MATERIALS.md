# P07 material checks

Run this from the repository root after a Release build, using a new output directory. The optional second argument accepts Debug. Set `BLENDER` to another Blender executable if needed.

```sh
bash Scripts/Parity/materials.sh .build/material-patches Release
```

The fixture edits one shared finish group used by roughness and strength. It creates cutout, continuous alpha, metal, anisotropy, glass, subsurface and volume patches. Each patch has an editable program and two 32 × 32 baked maps. The authoring script reopens the package, compares its materials and bindings with the originals, exports a GLB and USDA copy with explicit material conversion approval, and imports the GLB to verify the alpha modes. The source package retains its groups, including the original references used by the bake.

The Blender script loads the USDA stage through OpenUSD, verifies shader connections and cutout thresholds, and compares the referenced texture bytes to the GLB image buffers. It samples an entire row of each patch through Blender's image decoder. Color channels are converted from sRGB to linear values. Coverage, roughness and metallic remain linear.

The local Debug and Release checks with Blender 5.3.0 sampled 224 texels. The table shows maximum absolute channel errors against the reference program.

| Channel | Error | Limit |
| --- | ---: | ---: |
| RGB | 0.001849 | 0.0045 |
| Alpha | 0.001900 | 0.0020 |
| Roughness | 0.001471 | 0.0020 |
| Metallic | 0 | 0.0020 |

These checks cover graph evaluation, texture transfer and material connections. They do not establish image parity with Cycles. The reference editor shows base color and coverage. Until a UV bake, raster and path projection use one center sample for spatial variation. Layered materials interpolate closure parameters. Hair, subsurface and volume remain approximations. The reference evaluates normal perturbation and displacement without tessellating geometry. The UV-plane bake accepts one render UV domain and one tile, and it emits base color with coverage plus packed roughness and metallic. Use the mesh baking and atlas workflows for multiple map domains or UDIMs. USD export rejects unsupported map assignments and requests material loss approval for unsupported closure conversions.

For the editor, open a material in Node Editor, choose a Surface preset and edit the shared finish gain. Reconnect a socket from its menu or open Edit program for the full graph. Invalid cycles, unknown sockets, conflicting types and excessive expansion are rejected. Bake & Apply connects the maps in a single undoable transaction. The bake discards stale results if the source material or any referenced image has changed.
