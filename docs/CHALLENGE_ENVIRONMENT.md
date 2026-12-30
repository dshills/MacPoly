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

The prototype edit warrants a Release profile before making an interactive performance claim. This covers part of W05. Animated export, GPU residency, displayed frame latency and the same edit through UI, MCP and scripting remain open. The simulated change is density growth. Wind, deformation and collision avoidance are outside this test.

## Deliver two frozen scenes to Blender

Use the edited `Autumn.macpoly` from the CPU probe above. Run the [delivery check](../Scripts/Parity/challenge_forest.py) with the matching build products and a new output directory. Substitute the directory printed by the first command for `environment.XXXXXX`. Pass `--blender` to specify a different Blender executable.

```sh
python3 -B Scripts/Parity/challenge_forest.py .build/environment.XXXXXX/Autumn.macpoly \
  .build/DerivedData/Build/Products/Release .build/forest-delivery
```

The regular GLB export must refuse the time-varying field without writing a file. A frozen export must request permission to omit studio lighting. For this test the driver approves only the lighting loss and exports separate GLBs with `--current-pose 0` and `--current-pose 10`. It checks the output digests and verifies the source package stayed unchanged.

A [native reader](../Scripts/Parity/challenge_forest.swift) samples the saved graph in reference mode before export. An [offline Blender import](../Scripts/Parity/challenge_forest_blender.py) reads the two GLBs in separate empty scenes. Each tree must keep its stable ID. Compare world matrices, including every root position, and world bounds from actual vertices after converting Blender axes. Check 24 crown and 28 bark triangles per tree. Match both Principled base colors to the saved material factors multiplied by the placement tint. All three comparisons require Euclidean errors below 0.00001. The importer uses the GLB extras only to identify each tree. The colors come from its assigned materials.

### First delivery

M4 Pro, checkout `558da3c45`, edited project from `013fd0c93`, Debug CLI with SHA-256 beginning `a5f433ad4`, Blender 5.3.0. These single observations include CLI startup for export. Import times exclude Blender startup. The second import took longer in the same Blender process. The run does not establish a scaling trend.

| Frozen frame | Trees | Blender tree meshes | GLB bytes | Export | Import |
| --- | ---: | ---: | ---: | ---: | ---: |
| 0 | 645 | 558 | 2,065,032 | 0.296 s | 1.273 s |
| 10 | 731 | 633 | 2,151,248 | 0.344 s | 8.471 s |

All 645 original placements survived the growth step. The largest errors were 2.14 × 10⁻⁶ or less for matrices, 2.57 × 10⁻⁶ or less for bounds and 3.98 × 10⁻⁸ or less for colors. The comparator rejected four altered records in memory. One lost a tree and the others changed a root position, one bound or a bark color component by 0.001.

The GLBs share the same vertex and index accessors across tints within each frame. Blender creates a mesh per distinct tint, so editing a single imported mesh will not update the whole forest. These snapshots transfer the evaluated trees. They do not carry the procedural graph or animated growth. The test does not compare final shading, lighting or non-tree objects. The output directory includes the two GLBs, refusal and approval receipts, both readers’ measurements and `report.json`.

## Hold the first forest until the second snapshot

The [handoff test](../Scripts/Parity/challenge_forest_motion.py) reads the two frozen GLBs, their export receipts and both native placement lists from the previous step. Use Blender 5.3 and a new output directory.

```sh
python3 -B Scripts/Parity/challenge_forest_motion.py .build/forest-delivery .build/forest-motion
```

Open `Autumn-hold.blend` and scrub from frame 9 to 10. The lake camera frames the scene. The timeline labels both snapshots. Frame 0 is held through frame 9.999. **All 86 additions appear together at frame 10.** This is a Blender visibility cut between two measured states. Native growth during frames 1–9 was never sampled for this delivery.

The test compares every GLB tree ID, transform and tint with the native measurements. It accepts additions only. Each of the original 645 trees must retain its matrix, bounds and tint. The [Blender driver](../Scripts/Parity/challenge_forest_motion_blender.py) imports the frame 10 GLB once because that scene contains every tree. Only the 86 newcomers receive constant visibility keys for the viewport and rendering. All other objects come from the final GLB.

A second offline Blender process reopens the saved project and inspects every visibility key. It checks visible IDs, render flags and world transforms at every integer frame, just before the cut and after seeking back and forward. The verifier also checks both tree materials and sharing by tint. It then hides one new tree from renders and moves one retained tree 0.01 m in memory. Each defect must be detected. Hash checks protect the six input files and the saved Blender project against accidental changes.

On the M4 Pro at `9382d5690`, Blender 5.3.0 took 2.24 s to assemble and save and 1.12 s to reopen and verify, including both launches. The saved file was 1,894,576 bytes. All 731 trees appeared at frame 10. The largest matrix and material color errors were 2.14 × 10⁻⁶ and 3.98 × 10⁻⁸ or less, respectively, below the 0.00001 limits. Both negative controls failed as expected. See `report.json` for hashes and measurements.

This test leaves animated GLB export and the editable procedural graph open. It checks Blender’s visibility state without rendering. It does not restore the omitted studio environment or verify changes to non-tree objects.

## Deliver the native growth steps

For the full sequence, use the same edited package and frozen GLBs as above. The [growth probe](../Scripts/Parity/challenge_forest_growth.py) also reads the original procedural graph at intermediate times. Supply a fresh output directory.

```sh
python3 -B Scripts/Parity/challenge_forest_growth.py .build/environment.XXXXXX/Autumn.macpoly \
  .build/DerivedData/Build/Products/Release .build/forest-delivery .build/forest-growth
```

Open `Autumn-growth.blend` at 24 fps. Scrub the lake view through frames 0–10 to see 86 trees appear in ten groups. The earlier two-snapshot hold is a separate control.

| Frame | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Trees | 645 | 654 | 662 | 671 | 679 | 688 | 697 | 705 | 714 | 722 | 731 |

The [native reader](../Scripts/Parity/challenge_forest_growth.swift) compares a fresh reference evaluation with the live evaluator at 81 times. It samples quarter frames and checks 0.001 frame and one native tick on each side of every half frame. The simulation rounds the frame number to the nearest integer with ties to even. At 0.5 the count stays 645 and advances one tick later. At 1.5 it advances immediately to 662. One frame is 1,155,000 ticks here.

The probe checks the counts against 860 attempts at density 0.75 plus 0.01 per simulation step. It records actual stable IDs at every sample and refuses missing samples, disappearing trees, changed matrices, altered tints or a changing prototype. The [Blender driver](../Scripts/Parity/challenge_forest_growth_blender.py) uses the final GLB and adds constant visibility keys at measured arrivals. Blender 5.3.0 switched boolean values slightly before the stored keys. The driver measures that behavior on each curve and places the key about 0.0001 frame later so the evaluated state switches on the correct tick. It refuses a curve that cannot distinguish that tick from its predecessor.

### First growth run

M4 Pro, checkout `37b0ace22`, Debug libraries, Blender 5.3.0. Native sampling took 3.02 s. Assembly and save took 2.39 s, and a fresh process took 1.50 s to reopen and verify. The two Blender times include launch. Every sampled viewport ID and render flag matched in both directions across 162 seeks. Maximum visible world matrix error was 2.14 × 10⁻⁶ or less against the 0.00001 limit. A deliberately delayed arrival failed the reopened check. Separate in-memory tests rejected a missing frame, an invented ID, the earlier hold and an equal-count substitution.

Inspect `samples.json` for measured IDs, `births.json` for first visible ticks and `report.json` for timings, versions, hashes and key offsets. This delivery supports a fixed prototype and additions only. It verifies the sampled timeline and visibility settings without rendering. Animated GLB export, a live Blender procedural graph, non-tree motion and the original environment lighting remain outside this result.

## Edit one shape across the forest in Blender

Use the growth delivery above and a new output directory. The [edit probe](../Scripts/Parity/challenge_forest_edit.py) preserves the input project and writes `Autumn-crowns.blend`.

```sh
python3 -B Scripts/Parity/challenge_forest_edit.py .build/forest-growth .build/forest-edit
```

Open the new file at frame 10, select any tree and enter Edit Mode. Editing a crown vertex now changes all 731 trees, including the 86 arrivals. The two material slots on each object keep its crown and bark colors. Objects with matching tints still share materials.

The [Blender driver](../Scripts/Parity/challenge_forest_edit_blender.py) checks that all 633 source meshes have identical local vertices, triangles, material indices and smoothing flags. It moves the material assignments to the objects and links every tree to one mesh. It then enlarges the foliage by 25% about its base at local Z = 0.40. The radius grows from 0.62 to 0.775 and the top rises from 2.16 to 2.60. The bark stays fixed.

On the M4 Pro with Blender 5.3.0, using the growth delivery from `37b0ace22`, the saved project shrank from 1,894,929 to 1,634,526 bytes. A fresh process reopened the original and edited projects. All IDs, topology, bark coordinates and 633 material pairs survived. The largest crown vertex, Principled base color and visible world matrix errors were below 1.55 × 10⁻⁷, 3.98 × 10⁻⁸ and 2.14 × 10⁻⁶ respectively, against a 0.00001 limit. Viewport and render visibility matched native IDs across all 162 seeks.

After reopening, raising one tip by another 0.125 reached all 731 evaluated meshes at frame 10. The verifier caught a detached newcomer and a bark material assigned to foliage. These three probes remained in memory. See `report.json` for timings and hashes.

This is a fixture-specific Blender postprocessing step. It leaves the raw GLB import unchanged. Procedural editing, return to MacPoly, non-tree content, final shading and rendered appearance remain unverified.

## Return the edited forest as a static frame

The [return probe](../Scripts/Parity/challenge_forest_return.py) uses the growth measurements and edited Blender project above. Choose a fresh output directory.

```sh
python3 -B Scripts/Parity/challenge_forest_return.py .build/forest-growth .build/forest-edit \
  .build/DerivedData/Build/Products/Release .build/forest-return
```

The [Blender driver](../Scripts/Parity/challenge_forest_return_blender.py) seeks to frame 10 and writes `Autumn-10.glb` with animation export disabled. Open the GLB in Blender or open `Autumn-10.macpoly` in MacPoly. Both show the final forest as a static scene. For growth playback and editing one shared shape, keep `Autumn-crowns.blend`.

The verifier refuses animation tracks and checks the GLB placement names, stable ID extras and shared geometry accessors. A fresh Blender process imports the GLB into an empty scene. Independently, the [native reader](../Scripts/Parity/challenge_forest_return.swift) imports the GLB, saves a new package, reopens it and evaluates it at frame zero. Native placements are matched by their `Placement_<id>` names. The package allocates its own object IDs.

For each tree, compare world matrices and both assigned base colors against the original native frame-10 measurements. Compare local triangle coordinates, winding, multiplicity and material slot exactly against the edited prototype, allowing face reordering and cyclic corner rotation. The verifier also checks the crown base, height and radius and rejects a moved root, a changed tint and a flipped triangle in copies of the native measurements.

### First return run

M4 Pro, checkout `0647f9cdc`, existing Debug PolyExchange library with SHA-256 beginning `c23cdec0`, Blender 5.3.0. The 1,623,204-byte GLB preserved 731 trees and 633 tint pairs. Both readers reproduced all 38,012 oriented tree triangles. The native importer reported no warnings or errors.

| Stage | Tree meshes | Largest world matrix error | Largest base color error |
| --- | ---: | ---: | ---: |
| Blender before export | 1 | 2.14 × 10⁻⁶ | 3.98 × 10⁻⁸ |
| Blender reimport | 633 | 3.90 × 10⁻⁶ | 3.98 × 10⁻⁸ |
| Reopened MacPoly package | 633 | 2.89 × 10⁻⁶ | 3.98 × 10⁻⁸ |

Errors are rounded up. Both tolerances are 0.00001. Repeated tints still share meshes. The GLB binds materials per mesh, so a single mesh edit in either returned project no longer updates the whole forest. This check covers static tree surfaces and placements. It leaves the procedural graph, growth animation, vertex indexing, normals, non-tree content, lighting and rendered appearance unverified. See `report.json` and `import.json` for measurements and importer diagnostics.

## Restore one editable mesh in the static MacPoly project

Run the [relink probe](../Scripts/Parity/challenge_forest_relink.py) with the growth measurements, the static return directory and a new output directory.

```sh
python3 -B Scripts/Parity/challenge_forest_relink.py .build/forest-growth .build/forest-return \
  .build/DerivedData/Build/Products/Release .build/forest-relink
```

Open `Autumn-linked.macpoly` for the original Blender crown shape or `Autumn-raised.macpoly` for the second edit. In both copies, the 731 trees use one mesh. Material slots belong to the objects, so the forest keeps its 633 tint pairs. The original static return stays untouched.

The [native helper](../Scripts/Parity/challenge_forest_relink.swift) checks for plain mesh objects and refuses meshes with users outside the forest. It compares complete mesh content hashes after setting the same resource ID on temporary clones. It replaces the duplicate references in a disposable snapshot and saves a new document. After reopening, a single mesh edit lifts the seven split vertices at the crown tip by 0.125 local units, from 2.60 to 2.725. The helper undoes and redoes that edit through transaction history before saving the raised copy with its own document ID.

The [shared reader](../Scripts/Parity/challenge_forest_measure.swift) evaluates each saved package. The independent check uses the Blender triangle coordinates to predict both shapes and the original native frame-10 measurements for each placement and color. It also compares serialized object records apart from the tree mesh references, checks material file hashes and verifies that the source package is unchanged.

On the M4 Pro at `7073d3478` with existing Debug libraries, both copies reproduced all 38,012 oriented tree triangles, 731 tree IDs and 633 tint pairs. Maximum world matrix and base color errors were below 2.89 × 10⁻⁶ and 3.98 × 10⁻⁸, respectively. Package contents totaled 4,498,801 bytes per copy, down from 14,947,657 bytes. See `report.json` for the library hashes and measurements.

A deliberately changed source mesh prevented relinking. In-memory controls detected a detached tree, moved root, altered tint and reversed triangle. This fixture demonstrates shared geometry and an undoable mesh edit on the static return. The relink itself runs in the helper. Automatic import consolidation, UI and automation entry points, growth animation and visual rendering remain outside this check.
