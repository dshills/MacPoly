# Joining, cutting and intersecting shapes

`pg_mesh_boolean` in `Sources/PolyGeometry/src/pg_boolean.cpp` does all three.

## What you can count on
- Two closed shapes give a closed shape with a possible volume, or a sentence that says what to do. MacPoly checks the closure and volume of a candidate before accepting it.
- Shapes that only touch, along a line or at a point, work. Each part gets points of its own there.
- Open shapes, such as a sheet, can be cut too. They have no inside to check against, so only the usual rules for a valid mesh apply.

## How it works
1. **One tolerance**, a ten-millionth of the size of both shapes together. A point closer to a plane than that lies in the plane, both when asking where faces cross and when asking whether they lie in one plane.
2. **Shared lines.** Every edge and every place where the shapes meet is one line with one list of points. All faces at the line use that list, so no seam can open.
3. **Splitting.** `pg_cut_triangles.hpp` splits a face along its lines and keeps every line. Its test for the side of a line is exact.
4. **Inside or outside.** Pieces that no cut separates form one area. Several points of it are asked, and they have to agree. The angles at each cut line are a second check.
5. **The check.** Every edge needs a face on both sides, and the volume has to be possible. Otherwise two finer tolerances follow, a coarser one, and a move of the second shape by less than a millionth of the size.

## Random tests
`Scripts/random_cuts.sh 1 20000` makes 20,000 pairs of shapes, runs all three operations and lists every fault with its smallest case. `RandomCutTests.swift` runs 250 pairs and the hard cases on every test run.

### Paired local benchmark

The same harness ran seeds 1 through 250 three times on each version. We used `clang++ -O2` for each revision of `pg_boolean.cpp`, the same Debug geometry library for supporting functions and `swiftc -O` for the harness. Three operations ran on each pair. Both versions ran while other builds were in flight, so timing is indicative.

| Measure | Before (`df127fc0c`) | Revised |
| --- | ---: | ---: |
| Pairs with a fault | 21 | 0 |
| Pairs producing an invalid mesh | 14 | 0 |
| Unnecessary refusals | 7 | 0 |
| Refusals of self-touching results, excluded from faults | 28 | 0 |
| Median wall time | 19.9 s | 13.4 s |
| Wall time by run | 12.9, 19.9, 22.0 s | 9.3, 13.4, 18.9 s |

Use `Scripts/random_cuts.sh 1 250 0` to repeat the accuracy check with all geometry sources optimized. Its timings can differ from this mixed build.

## Limits
- A cut through almost identical shapes may still fail when the angle between them is tiny.
- A flat, densely subdivided face may be slow if it coincides with another surface.
