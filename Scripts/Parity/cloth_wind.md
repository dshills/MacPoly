# Cloth in a uniform updraft

Run from the project root with a matching Debug build of PolyEvaluation that has testing enabled. Supply an unused directory.

```sh
bash Scripts/Parity/cloth_wind.sh .build/DD/Build/Products/Debug .build/wind-results
```

The probe compiles the three cloth solver sources with Swift optimization. It uses the existing testable modules for supporting types. To compare another revision, use the same three probe files in that checkout with that revision’s sources and products. The script writes the final positions to `positions.json` in row order for the free sheet and the sheet pinned along one edge.

Both programs advance a one-metre square of 144 quads and 100 grams through 12 frames at 24 fps under gravity. MacPoly runs four iterations, 6 m/s wind and 0.8 air drag. Blender runs quality 4 with a wind field of strength 6. Blender’s field strength and MacPoly’s air velocity have different units. Compare the shape and the cost of these two workloads separately. Blender includes dependency graph evaluation. The native benchmark calls the solver directly. Each prints the median elapsed seconds across three trials.

For the free sheet, uniform wind perpendicular to the surface should accelerate each point equally. Compare the range of heights against zero. The pinned control should bend. The native regression also checks triangles, stationary pins and an isolated vertex. Run `PhysicsClothTests` for the collision and soft-body controls.
