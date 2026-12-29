# Environment challenge · Autumn Island

Use the editable [Autumn Island](PARITY_FOREST.md) project to change a shared tree, thin a woodland, advance its growth and recover the edited state. The [CPU probe](../Scripts/Parity/challenge_environment.swift) reads the tracked package and writes to a new directory on each run.

## Run

Build the tracked MacPolyCLI scheme in Release, then run the challenge from the repository root.

```sh
xcodebuild build -project MacPoly.xcodeproj -scheme MacPolyCLI -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/.build/DerivedData" -jobs 2
bash Scripts/Parity/challenge_environment.sh
```

Pass the absolute products directory as the first argument to use an existing build. Keep the printed directory with `revision.txt`, `libraries.txt`, `report.txt` and `Autumn.macpoly`. The revision describes the checkout. Verify that the libraries were built from the intended revision separately. Select **From the lake** at 1600 × 1000 to compare frames 0 and 10. The save precedes selective realization and the separate seedling stress test.

## Independent checks

- Project every original tree root onto the XZ plane of the source woodland triangles. Recover its expected elevation from barycentric coordinates within 0.00001 scene units. Check 860 distinct IDs, 733 tints and one shared prototype with separate bark and foliage slots.
- Widen the crown radius from 0.43 to 0.62 and recolor the bark. Check the actual prototype radius, material and unchanged placements.
- Start at density 0.73. Two increments of 0.01 give 645 trees at frame 0. Ten further increments give 731 at frame 10. Existing trees retain their identities, positions and colors. Verify the semantic hash and compare every placement with a fresh reference evaluation after reopening.
- Realize three trees from index 2. Check the exact IDs, 78 added faces and 642 shared survivors. Recover all 645 placements from the transaction’s inverse snapshot.
- In memory only, distribute 1,000 patches over the woodland. Each has 100 or 1,000 seedlings. Check each child’s parent envelope, tint and scale, unique IDs and a single shared prototype. At 100,000 placements repeat both edits. Demand a limit error for 1,001 seedlings per patch.

## First run

M4 Pro, revision `ee0c3f245`, Debug libraries with an optimized Swift driver. These are single observations under concurrent load. Evaluation times exclude document edits, assertions and display. The process peaked at 356,630,528 resident bytes including the test harness.

| Operation | Time |
| --- | ---: |
| Cold forest evaluation | 37.6 ms |
| Widen crowns / recolor bark | 16.3 / 2.7 ms |
| Thin woodland / advance to frame 10 | 20.5 / 14.7 ms |
| Save / reopen | 105.3 / 38.9 ms |
| 100,000 nested placements | 647.0 ms |
| 100,000 prototype / material update | 844.5 / 24.3 ms |
| 1,000,000 nested placements | 7.54 s |

The prototype edit warrants a Release profile before making an interactive performance claim. This covers part of W05. Export, Blender timings, GPU residency, displayed frame latency and the same edit through UI, MCP and scripting remain open. The simulated change is density growth. Wind, deformation and collision avoidance are outside this test.
