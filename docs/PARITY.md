# Blender parity evidence log

[Implementation plan](../specs/BLENDER_PARITY_PLAN.md) · [Acceptance](../specs/BLENDER_PARITY_ACCEPTANCE.md) · [Historical audit](BLENDER_COMPARISON.md)

## P00 · Baseline tools integrated, qualification open

Run from the repository root on an Apple silicon Mac with Xcode, XcodeGen, Python 3 and Blender 5.3.0 build `02f0899d78e3`. Use a fresh run directory and an idle machine. Preserve all output including failed trials outside the checkout when archiving a campaign. Do not overwrite the historical audit. See [catalogue review](PARITY_CATALOGUE.md) for the inventory lock and [fixture decisions](PARITY_DECISIONS.md) for risk investigations and reproduction steps.

```sh
run="$(mktemp -d "$PWD/.build/parity-run.XXXXXX")"
export MACPOLY_REPORTS_DIR="$run" MACPOLY_BENCH_DIR="$run/bench"
bash Scripts/bootstrap.sh
bash Scripts/benchmark.sh
python3 Scripts/build_identity.py .build/DerivedData/Build/Products/Release
bash Scripts/check.sh all
python3 -m unittest Scripts.test_build_evidence
export MACPOLY_FIXTURE_CLI="$PWD/.build/DerivedData/Build/Products/Release/macpoly"
python3 -m unittest discover -s Scripts/Parity -p '*test*.py'
python3 Scripts/Parity/catalogue.py check --out "$run/inventory"
python3 Scripts/Parity/fixtures.py --output "$run/fixtures"
python3 Scripts/Comparison/compare.py
python3 Scripts/Parity/campaign.py controls --output "$run/controls"
python3 Scripts/Parity/campaign.py grid --output "$run/w01" --blocks 20
```

Create `.build` first on a fresh checkout. Archive the manifest digest printed before measurement independently. Capture success only means the run finished. On another machine with Python 3 and a copy of the campaign directory, replace MANIFEST_DIGEST with that recorded value and run

```sh
python3 Scripts/Parity/verify.py "$run/w01" --expect-manifest MANIFEST_DIGEST > "$run/recomputed.json"
result=$?
cmp "$run/recomputed.json" "$run/w01/verdict.json"
echo "$result"
```

Verifier exits 0 for pass, 1 for observed failure, 2 for invalid evidence and 3 for unverified. Preserve the original manifest, index, raw files, events and verdict together. The checker derives timing from the trial events. A checksum protects against inadvertent edits. It does not authenticate an operator. The controls command expects two successful replays and three rejected injections. Unit tests also check missing hardware identity, ratio direction and incomplete data.

### Recorded run · 20 December 2026

M4 Pro, 64 GiB, macOS 27.2.1 (26B131), Xcode 27.2. P00 working tree based on `f37776d`. Release 9.6.0 (960). App executable SHA-256 `cc56a95bd4c3023427badfe8d5ff0dc576d874892652f80ab47d66c57f42d37e`, CLI/helper `ba5179217f341aded0693f963b5dce50b867de64d13255dba3ed35bf727382b3`. Identity checks and Release benchmarks completed. Debug unit, Metal, recovery, exchange and CLI smoke passed with **14 of 23** historical gates evidenced and nine unverified. All 20 Python tests passed. Both factory inventories matched. The recipe run generated 309 artifacts. Controls rejected cached output, delayed work and a missing texture.

W01 preregistration digest `a9187665bd4388c91010245fbd34d80ca3f67f8cfa6c9e33a224d8d5962a1261`. Twenty balanced paired blocks, two warmups and nine measured trials per side per case, 2,160 measured events. Offline recomputation matched the recorded failure byte for byte. Values are median paired duration ratios (MacPoly divided by Blender), with bootstrap bounds in parentheses. Smaller is better.

| Grid | Mirror | Array | Subdivision |
| --- | ---: | ---: | ---: |
| 32 × 32 | 11.15 (11.02–11.24) | 22.32 (22.13–22.42) | 4.36 (4.33–4.42) |
| 128 × 128 | 124.92 (123.90–126.70) | 216.29 (213.98–220.05) | 7.15 (7.11–7.18) |

All six failed. This diagnostic measures materialization with counts, bounds and sampled position-set checks. It cannot establish topology, attribute, presentation or workflow parity. Some startup work overlapped Debug checks. Repeat in isolation on both tiers before a claim. The original comparison also reproduced the silent loss of Tower motion. The generated fixture pair exported identical GLBs (SHA-256 `bc292f0887b6c812709d17be9986eccc8874616febbf42c89c41fca36cd6204f`).

**Open evidence.** Q01 requires a second Blender version and a manual artist walkthrough. Q02 needs independent operator replay for sign-off. Interactive presentation, additional Mac tier, hardware input, accessibility, UI, sanitizer and external workflow gates require separate evidence. No operation earns parity from the catalogue count or a native benchmark alone.

## P01 · Evaluated motion integrated, qualification open

See [reproduction instructions and before/after errors](PARITY_CONSUMERS.md). On the P00 Mac the Release benchmark completed, 199 tests across the unit and Metal suites passed, and the recovery, exchange and CLI smoke gates passed. The 25 Python parity tests and four build evidence tests passed. Rechecking the catalogue found no drift. UI automation was not part of this run.

The new command `macpoly inspect <package> --clip Turn --frame 12 --json` exposes the origin, column-major matrix and bounds from the same evaluated packet. MCP returns separate pre-constraint and evaluated matrices. In the relocated Windmill, Orbit and Follow Path cases all 882 MCP and 21 CLI checks passed. Six GLBs passed Khronos validation. Blender, OpenUSD and Godot at 240 samples/s passed the motion oracle. **Default Godot resampling still exceeds 0.1 mm** on Orbit and Follow Path.

The Release Metal raster job below produced 48 distinct PNGs in 1.23 s. This is a completion check on one Mac, without a paired Blender timing or image-quality comparison. Use the output directory of `motion.py` as `run`.

```sh
.build/DerivedData/Build/Products/Release/macpoly render "$run/relocated/Orbit.macpoly" \
  --clip Turn --range 0:47 --output "$run/frames" --width 960 --height 540 --samples 4 --json
```

Bake failure, unrepresentable local transforms and cyclic dependencies block export. Animated IK deformation, particles and potentially changing Boolean topology require a single evaluated pose. Multi-format MCP delivery now requires explicit `allowLoss` approvals and checks all formats before replacing a file. Rerun Q03–Q04 after character and simulation integration. Independent deformed markers, animated optics, live editor interaction and full release qualification remain open.

### P01 gallery

[Orrery movie](milestones/P01-orrery.mp4) · [Path-traced still](milestones/P01-orrery.png) · [Synthetic orbit diagnostic](milestones/P01-orbit-check.mp4)

The four-second 1280 × 720 movie uses the bundled Kinetic Orrery, clip OrreryMotion, frames 0–95 at 24 fps, with four raster samples. The still uses frame 12, 256 path samples and six bounces. The diagnostic is a separate 48-frame Windmill test. The deliberately detached Tower moves independently of the rotor. A path-traced movie attempt at 48 samples and five bounces reported a Metal GPU hang on frame 9 and returned exit 6. No failed output was published. Recheck that job independently before qualifying long path-traced sequences.

## P02 · Project safety and incremental evaluation

[View the reopened project render](milestones/P02-jade.png)

On the M4 Pro, all 224 unit and Metal suite tests passed, plus the recovery, exchange and CLI smoke gates. The P01 consumer replay retained its explicit profile pass and the two known default Godot failures. The Debug UI runner built and started, then timed out enabling macOS automation. The image link and pose sheets still require UI verification. Ad-hoc signing uses the standard non-hardened runtime for the Debug UI test runner only. The application and Release configuration retain their original runtime policy.

### Reproduce the storage demonstration

After the Release build, run the following command with a new directory.

```sh
python3 Scripts/Parity/reopen_render.py --output .build/parity/jade-replay
```

The script saves a native copy through MCP, relocates it, reopens both projects in fresh processes and compares identities, hashes, triangle counts and PNG bytes. Both 1600 × 900 Metal renders at 128 samples and six bounces had 9,964 triangles and PNG digest `4cdd0e1406d90eb0f8c02ba5c82d3d7871b2d67674db6826c66aae22453f1ef3`. Compare the two files within the run. Different hardware or image encoders can change the digest. The source remained unchanged.

### What changed

- **Storage.** The migration command publishes a new, disjoint destination only after staging, syncing and reopening the result. It checks authored content before publication. Tests migrated 72 bundled projects plus a legacy 0.9 fixture. Faults at staging, member and manifest writes, sync and publication preserved the source. Unknown required features are refused. Unsupported optional fields are preserved or trigger read-only protection.
- **Image links.** Use File → Manage Image Links. Match an embedded image to the same bytes on disk. Choose Check Folder to explicitly inspect availability. The app keeps the embedded copy for offline use. Make Local removes one link. Pack All removes all links. Undo and redo restore the inventory. Linked projects declare `linked-images.v1` and require reader 1.1.0. Ordinary portable projects keep 1.0.0. Link paths are relative. Neither opening a file nor rendering follows external paths automatically.
- **History.** Document-scoped properties use stable entity IDs. Changes report affected domains, linked users, vertex ranges and estimated bytes. Common edits use sparse inverse data. Structural edits keep snapshot pairs. Saving, undo and redo preserve the current package generation. A request carries window ownership and a serial in addition to the document and revision.
- **Evaluation.** Playback schedules bounded background work and publishes on the main actor. Superseded and closed requests are rejected. `SceneEvaluator(mode: .reference)` computes without inter-evaluation caches. `.differential` compares incremental and reference results and returns the clean result after clearing suspect caches on disagreement. A 10,000-step replay with seed `0xC0DE600D` and a 1 MiB cache passed in 6.77 s with no output differences. Selection and camera edits did no topology work.
- **Resource limits.** The broker accounts for CPU scratch, retained geometry, GPU uploads, cache files and background job slots. It reserves capacity for interaction and reduces admission during memory pressure. The diagnostics panel reports queue time, branch count, transform reuse and pressure. Upload leases follow Metal resource lifetime past cache eviction. Estimates for temporary render targets and non-kernel modifiers are approximate. These limits do not measure all process allocations.

**Remaining scope.** The optional descriptor schema preserves future data. Later phases still need the editors, evaluators and migration logic for those feature families. Linked images currently require identical bytes. P14 owns richer linked-asset updates. Further physical hardware and interactive presentation tests remain open.

**Release timing on this Mac.** The 1M material and 250k solid 1080p p95 times were 13.86 and 4.70 ms at P01. During concurrent movie work the P02 run measured 49.28 and 15.04 ms, missing the 40 ms material target. Two idle reruns measured 18.74 and 9.22 ms, then 20.88 and 9.03 ms. These are local offscreen checks. The slowdown merits investigation in P04 with paired runs and actual presentation timestamps.
