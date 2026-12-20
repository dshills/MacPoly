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
