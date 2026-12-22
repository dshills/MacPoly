# MacPoly 9.6.0 (960) local artist beta

This is a local Apple silicon test build. It is intended for hands-on evaluation. The local signing route omits the timestamp service, notarization, stapling and Gatekeeper assessment. Keep this build private.

## Suggested walkthrough

1. Follow the [hinged case exercise](PARITY_ARTIST_CASE.md). Test the knife across the two front faces, cycle vertex rails, extrude the connected boundary and enter a bevel in millimeters. Cancel once, then confirm and undo. Save, reopen and revise the handle path and lid angle.
2. Open an editable Blender mesh with two UV maps. Pin different corners in each map, mark a seam, set a fractional edge crease and inspect the [round trip](PARITY_BLEND.md) in Blender. Check the crease weight, modifier order and disabled modifiers after reopening.
3. Try [both Godot delivery routes](PARITY_CONSUMERS.md). Use the original hierarchy with the bundled 240 Hz script for a script-bound scene. Use Godot 30 Hz pivots for compatible rigid roots when the receiver needs the default GLB import settings. Check the root changes before exporting.
4. For an image comparison see [calibrated transport](PARITY_GGX.md). Indirect clamping is opt-in. Keep the same setting on every resume.

## Solstice results

[Release measurements](milestones/Artist-Render.json) use the frozen 800 × 560 reference and the original masks at 256 samples per pixel and eight bounces, with no denoising and the studio's indirect limit of 10. The [earlier measurements](milestones/Calibrated.json) used unrestricted indirect light. The change includes both the transport improvements and the matched limit.

| Metric | Prior CPU | CPU v5 | Prior Metal | Metal v4 | Target |
| --- | ---: | ---: | ---: | ---: | ---: |
| Whole frame RMS | 8.95% | 5.00% | 9.44% | 4.21% | ≤3% |
| Cap RMS | 12.84% | 12.71% | 7.86% | 6.22% | ≤5% |
| Glass RMS | 23.35% | 10.15% | 25.74% | 9.86% | ≤5% |
| Shadow RMS | 9.13% | 3.12% | 10.99% | 3.19% | ≤5% |

Both backends reconstructed the beauty image from their passes and matched reference alpha and silhouette. CPU display SSIM was 0.9692 and Metal was 0.9686. The target is 0.98. Full-frame, cap, glass and SSIM still fail at 256 samples. The image check returns a failing exit code for these results. A single still cannot establish time to quality, flicker or cross-machine performance.

## Reproduce local checks

On the M4 Pro test machine, the [five-run on-screen diagnostic](milestones/Artist-Display.json) reported a median open time of 541 ms for a 100 MiB package. The worst 95th-percentile intervals were 16.67 ms in both solid and material views. Pick and edit latency were 32.81 ms or less at the same percentile. These measurements use a 1920 × 1080 drawable, seed 421 and actual Metal presentation timestamps. They cover one display and one machine.

Reproduce this measurement after building the Release libraries with `python3 Scripts/Parity/presentation.py --products /path/to/Build/Products/Release --output /path/to/new/results`.

Use a fresh reports directory. The [consumer setup](PARITY_CONSUMERS.md) needs the local Khronos validator, Blender and Godot. The Windmill check verifies 49 frames, the reference tip and rotor table, UVs, blade markings, normals, factors and tower bounds. Keep the raw observations with the receipt. Replaying changed measurements or inputs fails the gate.

```sh
export MACPOLY_REPORTS_DIR="$(mktemp -d "$PWD/.build/beta-reports.XXXXXX")"
bash Scripts/check.sh consumers
bash Scripts/check.sh ui
MACPOLY_ASAN_DIRECT=1 bash Scripts/check.sh sanitizer
bash Scripts/check.sh reliability
bash Scripts/check.sh all
python3 Scripts/verify_dmg_tests.py
python3 -m unittest Scripts.test_build_evidence
```

The reliability gate uses the ordinary Debug products and a separate instrumented build under the derived-data path with an `-asan` suffix. To reuse a separate sanitized build, set `MACPOLY_ASAN_DERIVED_DATA` to its path. The T19 integration test must complete in both runs, with no sanitizer findings and zero leaked bytes.

For local signing set MACPOLY_SIGN_IDENTITY to a valid Developer ID Application signing identity. Choose a new output directory and build from a clean checkout. The verifier checks the manifest and signatures, mounts a private image copy read-only, copies the app and detaches the volume. It then blocks network access to the copied helper while exercising example validation, save and reopen, GLB export and a CPU render.

```sh
dist="$(mktemp -d "$PWD/.build/beta-dmg.XXXXXX")"
bash Scripts/package.sh --local-signed --output-dir "$dist"
python3 Scripts/verify_dmg.py "$dist" --commit "$(git rev-parse HEAD)" --output "$dist/verification.json"
```

## Outstanding qualification

A signed local test is only one step toward distribution. Retain separate evidence for an independent timed artist session, VoiceOver, physical input and tablet use, both performance tiers, clean offline installation on both OS tiers and final release review. Track these separately from automated checks in the [acceptance protocol](../specs/ACCEPTANCE.md).
