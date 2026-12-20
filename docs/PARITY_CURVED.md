# W01 · Curved mesh and first-modifier edit

This [modifier diagnostic](../specs/BLENDER_PARITY_ACCEPTANCE.md) supplements the historical grid comparison. It retains the [P00 recipe](../Fixtures/Parity/Recipes/v1.json) for the 2 m, 128² curved sheet at X = 2 m, seed 421. A seam at U = 0.5 separates the two halves of the UV map. The right island starts at U = 0.75. A smaller companion case adds a full crease at U = 0.25. The two sheets are generated independently from the same analytic signal.

## Exercise

Measure the three modifiers individually and as a full stack. Mirror about X without welding, make four unmerged copies at 3 m intervals along X, then subdivide once with Catmull–Clark. Use smooth boundaries, linear UVs and no limit-surface projection. Change the first modifier's axis to native Z, mapped to Blender Y. This leaves the topology counts unchanged while replacing the mirrored silhouettes. Evaluate the entire changed stack and separately commit its topology to an editable mesh.

In MacPoly the timed preview starts with a history command and ends with a full-quality SceneEvaluator packet, including display triangulation. The edit updates the existing mirror modifier in the same history and evaluator. Apply takes the last evaluated result through the reducer. Undo is checked outside timing. Blender publishes the dependency graph result, then on Apply copies the evaluated data with all layers, replaces the source datablock, removes the stack and updates the view layer. Blender does not perform a matching native history transaction or force display triangulation. Both sides record a second interval reading all positions and corner UVs to compute sums. Python uses NumPy bulk reads and coordinate conversion. Swift reads native buffers.

The comparison records both durations in nanoseconds as `publishNS` and `readNS`. Large binary captures, verification and full diagnostic sweeps are outside the measured intervals. Captures are made between stages and can warm derived caches. The four native counters are mesh evaluations, mesh cache hits, display triangulations and display cache hits. `countVEFC` lists vertices, edges, faces and corners.

## Observations

Each [128² case](milestones/P16-Curved128.json) and [32² creased case](milestones/P16-Curved32Crease.json) passed against Blender 5.3.0 build `02f0899d78e3`. The full 128² stack, its edit and the applied result each have eight connected components, 528,392 vertices, 1,052,672 edges, 524,288 quads, 2,097,152 corners and 2,048 flagged seam edges. The smaller stack has 512 seams and 512 creased edges. The maximum position error was 2.42 × 10⁻⁸ m and the largest face-normal angle was 0.000219°. Corner UVs, crease and sharp flags, ordered loops and material slots matched exactly.

The diagnostic below lists single 128² observations from the pre-optimization Release libraries. The raw records include input, executable and library digests. Values in the table are milliseconds.

| Stage | MacPoly publish | Read | Blender publish | Read |
|---|---:|---:|---:|---:|
| Mirror | 11.378 | 0.138 | 0.545 | 1.500 |
| Array | 16.526 | 0.257 | 0.751 | 2.963 |
| Subdivide | 17.048 | 0.252 | 17.044 | 3.064 |
| Initial stack | 147.638 | 2.025 | 141.215 | 23.672 |
| Mirror axis edit | 158.332 | 2.348 | 37.070 | 21.665 |
| Apply after edit | 900.139 | 2.484 | 39.487 | 22.828 |

The long Apply interval led to a separate 32² inspection. Running full mesh validation took 50.6 ms, cloning took 0.62 ms and applying the stack took 54.4 ms. The reducer repeated an unconditional whole-mesh validation even when a published immutable result already carried the kernel’s successful validation flag.

The [isolated candidate replay](milestones/P16-Curved128Apply.json) reused that in-memory proof only for Apply. A missing proof takes the full diagnostic path. Explicit validation still traverses the entire mesh and clones start uncertified. The 128² Apply observation was 8.375 ms plus 2.129 ms for downstream consumption. The axis edit was 152.740 ms plus 2.104 ms. All six stages returned identical geometry error measurements. This replay used the same Release evaluation library with an isolated optimized Swift whole-module build of PolyCore and the replacement C++ object for the validation query.

The axis edit remains a performance investigation. These are single observations under development load, with different host, history, display and readback costs. They do not establish a speed ratio, confidence bound, input-to-present latency or a pass for W01. A measured performance claim still needs the controlled paired campaign on the deliverable build.

## Verification and replay

The stacks can overlap exactly in XZ. Each reader partitions the actual edge graph and identifies a copy from its X centroid and the sign of its height–Z moment. An independent check rejects a stale first-axis edit using the expected set of centres. Within each component the lattice projection gives a one-to-one vertex key. All coordinates are compared at original precision after remapping. Edge endpoints and flags must match. Each outgoing half-edge must agree with its corner and successor. Canonical face cycles rotate to the smallest index without allowing reversal. Normals, slots and UV corners follow that cycle. The split values on both sides and every matching seam flag are checked against the expected atlas. Limits are 10⁻⁵ m, 10⁻⁵ UV units and 0.1° with exact discrete checks.

Use matching Release static libraries, Xcode's Swift compiler, Python 3 and a pinned Blender build. The Blender Python installation supplies NumPy. Use a fresh directory per command. Temporary full-array dumps are removed after verification. Each block launches fresh workers and stores six events per side. The first worker alternates on successive blocks. Use `--blender-first` to reverse the initial order. The 5.3.1 stable build `6dba84d904e6` can also be selected with `--blender`.

```sh
python3 Scripts/Parity/curved.py --sizes 128 --output .build/parity/curved-sheet
python3 Scripts/Parity/curved.py --sizes 32 --crease --output .build/parity/creased-sheet
/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13 Scripts/Parity/curved_tests.py
```

## Integrated follow-up

The [integrated Release capture](milestones/Curved-Integrated.json) passed the same 128² input, structural comparisons and undo checks. The live evaluator now keys display buffers for deterministic Mirror, Array and Subdivision stacks by their complete source and parameter identity. This avoids hashing all output faces and corners merely to display a changed stack. Explicit mesh identities, persistent signatures and differential comparisons still compute the full canonical hash. Disabled stages cannot contribute stale output. External dependencies, failed stages, deformation and procedural graphs retain the general path.

A single run during development measured initial stack publication at 72.85 ms, first-axis edit at 73.89 ms and Apply at 8.13 ms. Blender 5.3.0 measured 135.91, 36.16 and 36.36 ms. The first-axis edit remains slower here. The different work at each boundary and the single observations preclude speed claims. The Apply path only trusts already validated immutable kernel outputs. A mutable clone, an unverified mesh or a read-only preview cannot supply that proof.
