# Q26 · Gas noise bake

Choose **Scene → Simulation Cache… → Smoke and fire**. Set a base resolution and target frame, then **Bake Through Frame**. In **Gas detail**, set the scale and strength and click **Bake Noise**. The preview, **Export Volume…** and **Add Surface** use the last result. **Read Frame** selects base gas and **Read Noise** selects the fine volume. Both read the requested frame without running either solver. Adding the surface is an undoable document edit.

**Free Noise…** preserves the base. **Invalidate From Frame** and **Clear Cache…** act on both timelines. Canceling keeps completed frames. Resume with the same settings. **Restore Cached Noise Settings** recalls the fine controls from the last published noise index, including an interrupted bake. The base controls still have to match. Caches are local to the document and machine. Keep the exported volume or CLI settings alongside the project for handoff.

## CLI

Use new output directories. Reuse one dedicated cache directory for the base and its nested `noise/` cache.

```sh
macpoly fluid plume --resolution 16 --frame 24 --cache GasCache --output Base
macpoly fluid Base/settings.json --frame 24 --cache GasCache --output Fine \
  --noise 3 --noise-strength 0.8 --noise-size 2 --noise-renewal 1.5 --noise-seed 17
macpoly fluid Fine/settings.json --frame 24 --cache GasCache --output Replay --noise Fine/noise.json
```

The CLI completes or reuses the base first. `settings.json` holds the base recipe, `noise.json` holds the fine controls. The top-level metrics count base work and the nested `noise` object reports detail work. The result is a fine `fluid.mpvolume` and linear `preview.exr`. The [volume adapter](PARITY_FLUIDS.md) accepts the same five grids. Standalone volumes have no time history and can only be previewed.

| Control | Range | Effect |
| --- | --- | --- |
| Scale | 2–4×, result ≤96³ | Multiplier per axis. 3× stores 27 fine voxels per base voxel. |
| Strength | 0–2 | Modulates subcell scalar contrast. Zero leaves conservative interpolation. |
| Size | 1–8 base cells | Nominal wavelength of the seeded wave pattern. |
| Renewal | 0–10 per second | Replenishes detail lost to advection. Zero transports only the initial pattern. |
| Noise seed | Unsigned 64-bit integer | Changes the pattern independently of the base solver seed. |

Every source frame from zero through the target must be available. The disk quota applies independently to the two caches. Allow at least `32 × resolution³ + 8` bytes per fine frame plus the manifest. Under disk pressure, earlier fine frames can be evicted. If the base has gaps, increase the quota, clear the base and bake it again. Noise reads hold a shared source lock, verify the base dependency chain and check the source payloads through the target. This verification costs time proportional to the retained source range. A detail recipe change invalidates noise from frame zero. A moving collider edit invalidates the first changed source sample and later dependent frames.

## What the solver computes

The CPU kernel initializes a repeatable set of oblique waves with periods of at least 2.5 fine voxels. It samples the cached staggered velocity at fine centers, backtraces the prior signal over the frame and mixes in fresh detail at the selected rate. It interpolates the positive face velocities separately. It weights the interpolated density, heat, fuel and flame by the signal, masks the sphere interior and normalizes each scalar within each original cell. The base pressure, velocity and mass transport remain unchanged. The checkpoint contains the fine fields and the transported signal.

This is a detail pass over the native gas solver. It does not implement Mantaflow’s wavelet solver, create new pressure dynamics or guarantee identical smoke shapes. Fine velocity is interpolated without a second pressure projection. Transport uses one backtrace per frame, so large displacements can blur detail. Empty parent cells remain empty. The available renderer is the orthographic emission and extinction preview described in the fluid guide.

## Reproduction and evidence

```sh
OMP_NUM_THREADS=1 blender --background --factory-startup --disable-autoexec --threads 1 \
  --python-exit-code 1 --python Scripts/Parity/gas_noise.py -- /tmp/gas-reference.json
cmp /tmp/gas-reference.json Fixtures/Parity/GasDetail/reference.json
python3 Scripts/Parity/gas_detail.py --cli .build/DerivedData/Build/Products/Release/macpoly \
  --out .build/parity/gas-detail-replay
```

* Blender 5.3.1 build `6dba84d904e6` ran the modular CPU bake twice with identical probe JSON. The script reads four actual OpenVDB frames from a two-meter gas domain with a continuous source. On frame four, `density` had 480 active voxels at 0.125 m and `density_noise` had 4,333 at 0.0625 m. Data-only, data-plus-noise and data-only flags matched the three operations. Baking and freeing noise left all four base VDB files byte-identical.
* MacPoly’s 16³ pulse produced the same pitch change and cache lifecycle. The independent comparison checks pitch and behavior. The source models differ. The native 32³ bake showed a maximum density range of 2.054 inside a base cell. Across all four scalar fields, the largest absolute block-mean error divided by the greater of one and the base value was 6.77 × 10⁻⁸. A separate uniform 0.25 m/s flow carried the previous signal one 0.0625 m voxel in 0.25 s within 10⁻⁶ signal units.
* The integrated Release CLI reproduced both the EXR and volume byte for byte with zero recomputed frames. A strength change recomputed five fine frames including frame zero and left the base index and outputs unchanged. `GasDetailTests` also exercise cancellation, exact restart, collider edits, solid masking, quota failures and corruption of either cache. `GasPreviewTests` compares the rendered alpha with strength off and on. The editor was typechecked separately. Interactive UI verification and broad production-scene performance comparisons remain open.
