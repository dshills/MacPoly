# Spin Profile

Choose one mesh in Edit mode. Select an open chain of edges on one side of the object’s origin. For a vase, choose a vertical contour along the side of a strip. Choose **Mesh → Spin Profile…** and set the local axis, angle and steps. Try Y, 360° and 48 steps, or 210° to see inside the surface. A negative angle sweeps the other way.

The result is a separate, selected mesh in Object mode. The source stays in place. Move the new object aside to compare, or hide the original. Undo returns to the selected profile. **Spin Faces 360°** still makes separate copies.

A full revolution shares the first and last ring. UVs run around the sweep and along the length of the profile, with a UV split at the first ring. Endpoints exactly on the axis become shared poles with triangular fans. Ends off the axis stay open. Existing material slots are copied and new faces use slot zero. The operation uses base mesh positions and the source’s local transform and parent. It leaves modifiers, rigging, custom normals and other per-element data on the source.

Use one connected chain of 1–8,192 unique edges, 1–1,024 steps, and at most one turn. Each step must be less than 180°. Interior points cannot sit on the axis, and adjacent radii must point less than 90° apart. For a clean surface, keep the contour in a plane through the axis. A looping or twisted contour can intersect itself.

## Blender comparison

After a Release build, run `PRODUCTS=.build/DD/Build/Products/Release bash Scripts/Parity/spin_profile.sh .build/profile-check` with a new output folder. Run `PolyCoreTests/SpinProfileTests` for pole, UV, winding, selection and undo coverage.

A 25-point vase contour was spun in Blender 5.3.0 using BMesh Spin with duplicate off and merge on for full turns. The closest prior MacPoly command spun a 0.055 m wide strip of faces using the same leading contour. Its copies stayed disconnected. Timings include mesh creation for each native operation and BMesh spin plus normal update for Blender. Selection setup and display are excluded. The tools produce different results and the times are specific to this profile.

| Turn | Boundary edges before → after / Blender | Spin Faces | Spin Profile | Blender | Largest reference-to-output distance |
|---|---|---:|---:|---:|---:|
| 210° in 28 steps | 1,450 → 104 / 104 | 4.477 ms | 0.302 ms | 3.724 ms | 0.246 µm |
| −90° in 12 steps | 650 → 72 / 72 | 0.968 ms | 0.159 ms | 0.989 ms | 0.173 µm |
| 360° in 48 steps | 2,400 → 96 / 96 | 11.865 ms | 0.508 ms | 7.464 ms | 0.498 µm |

Medians pool three runs of eleven measured trials per case after one warmup per run. Optimized Swift and single-thread Blender ran locally. The new mesh matched vertex, edge, face and boundary counts in all three cases. Each reference point was compared to its closest output vertex. UVs are native, with no UV correspondence asserted.
