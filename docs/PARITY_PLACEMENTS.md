## P06 placement exchange

After building MacPoly in Release, run the following with a fresh output directory. Set `BLENDER` to another Blender executable if needed. Blender must include OpenUSD.

```sh
bash Scripts/Parity/placement_exchange.sh .build/placement-exchange Release
```

This fixture generates eight trees under an animated host, exports GLB and USDA, then compares Blender's imported GLB and OpenUSD against MacPoly's evaluated world positions and linear material colors. OpenUSD must resolve a material binding on every mesh proxy and exactly one shared prototype. The script fails above 0.1 mm position error or 0.00001 error per linear color channel.

The local Release run with Blender 5.3.0 checked frames 0, 12 and 24. Maximum error across both consumers was 0.000477 mm in position and 0.00000001491 in color. This fixture covers single-material placements with inherited rigid motion. It does not measure rendered pixels or validate every consumer.

GLB reuses vertex and index accessors across material variants. USDA uses instanceable references. Export preflight caps either at 100,000 placements and 4,096 material variants. A time-varying scatter requires an explicit frozen pose. Realized per-face tints require a material assignment before exchange. OBJ needs explicit approval to flatten the hierarchy and omit colors, with a budget of 500,000 placement vertices or triangles. STL requires realization. See `PlacementExportTests` for the approval and failure cases.
