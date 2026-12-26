# Cloth and soft bodies

Cloth is a surface that folds, such as a tablecloth, a flag or a curtain. A soft body is a closed mesh that keeps its volume, such as jelly, a cushion or a ball. Both fall, drape over the solids in the scene and follow obstacles that move or turn. They do not push solids.

## Stack two fabrics

Give each sheet its own mesh and set both to **Cloth**. Pin two opposite edges of the lower sheet and start the other a little above it. Run physics. As the top sheet lands, its weight pulls the lower sheet down. Try placing a **Soft Body** on top to press both sheets into a sling.

- Released cloth and soft bodies interact when they share a collision group. Put them in separate groups to pass through each other. **Self Collision** controls folds within one object independently.
- Leave room for both thicknesses. Two sheets set to 1 cm each try to keep a 2 cm gap. Avoid starting inside another surface.
- Increase substeps for fast movement and stacks. MacPoly follows vertices against moving triangles and checks where two moving edges cross between corners. Nearly parallel edges, coincident sheets and multiple crossings within one substep can still slip through. Separate the layers before starting and subdivide very long faces if necessary.
- Run physics again for existing cloth scenes and stacks of soft bodies. Cloth quads now share their mass evenly across the four corners to avoid twisting a ribbon along one diagonal. Their saved motion stays playable until you replace it.

## Settings

- **Stretch, Shear and Bend** run from 0, loose, to 1, as firm as possible. They mean the same on a coarse and a fine mesh, and at every quality setting. Shear decides how easily a square of fabric leans over, and Bend how large the folds are.
- **Mass** is the weight of the whole object. A heavier cloth hangs the same, but wind and air move it less.
- **Damping** takes away motion inside the cloth. Soft bodies wobble for a shorter time.
- **Thickness** is the gap to anything the cloth touches, itself included. Keep it smaller than the distance between points.
- **Air Drag** is how strongly wind catches the surface. It also slows a falling cloth.
- **Volume**, for soft bodies, keeps the starting volume at 1 and inflates above 1. Firm fabric resists, so a cube becomes a cushion.
- **Friction** and **Bounce** work as they do for solids.

## Pins

Pinned points go exactly where they are held, also through obstacles. A sudden pull of more than about 5 metres per second can crumple the cloth into itself. It works itself free again over the next moments.

## When something looks wrong

- **Folds are too large or angular.** Add points, for example with **Make It Finer** in the panel. Folds cannot be smaller than the mesh.
- **"A soft body needs a closed mesh."** Fill the holes, and merge points that lie on top of each other.
- **Too many points lie closer together than the thickness.** Lower Thickness.
- **A solid shows through a coarse cloth.** Check that the faces are flat, or use triangles. The cloth collides with the triangles that each face is split into.

## Reproduce the layer benchmark

After a Release build, run `bash Scripts/Parity/layers.sh .build/layer-check` with a fresh output directory. Set `MACPOLY_DERIVED_DATA` to the build folder and `BLENDER` to the Blender executable if needed.

Both runs drop a 0.9 m square sheet 45 cm onto a 2 × 1.5 m canvas pinned at its ends. Both use 24 fps, gravity of 9.81 m/s², an eight-step quality setting, 1 cm contact distances and no self-collision. Blender uses a Collision modifier after the lower Cloth modifier. MacPoly transfers the load in both directions. The solvers have different stiffness models and internal update rates.

Discard trial 0 and compare the median of the other five trials. Timings cover MacPoly’s physics bake including motion recording and Blender’s single-threaded scene evaluation through frame 19. Startup and validation are excluded. The last three columns count upper vertices below the deformed canvas at that frame, the total number of vertices tested, and the smallest vertical gap in metres. Negative means penetration.

The December 26 comparison used optimized Swift builds and Blender 5.3.0. Background load varied during the first two batches. The final five trials ran in reverse order. These times describe only this fixture, with a different solver and recording path in each application.

| Solver | Below canvas at frame 19 | Minimum gap | Median, 15 trials | Median, final 5 |
| --- | ---: | ---: | ---: | ---: |
| MacPoly before | 169 / 169 | −2,256.3 mm | 104.80 ms | 91.35 ms |
| MacPoly with contact | 0 / 169 | +20.0 mm | 140.28 ms | 101.60 ms |
| Blender 5.3.0 | 1 / 169 | −15.3 mm | 160.26 ms | 155.49 ms |

## Crossed ribbons

For a simple test, cross two strips of cloth at right angles. Give each strip just one rectangular face. Pin all four corners of the lower one. Lift the other strip, then run physics. Each corner passes outside the opposite sheet, so only a contact between edges can support the falling strip.

After a Release build run `bash Scripts/Parity/ribbons.sh .build/ribbon-check` with a new output directory. Set `MACPOLY_DERIVED_DATA` to the build folder if needed. The probe drops a 0.48 × 1.8 m strip from 34 cm above a 2.4 × 0.28 m support. Both use 1 cm thickness. It checks the height of the center at frame 19 against a 20 mm target with 2 mm tolerance. Each center is the average of the four corners. The lowest corner must remain above the support.

| Solver | Center relative to support | Ribbon median | Dense layer median |
| --- | ---: | ---: | ---: |
| MacPoly before | −2,421.46 mm | 0.700 ms | 102.89 ms |
| MacPoly with edge contacts | +20.00 mm | 0.948 ms | 113.41 ms |
| Blender 5.3.0 | +19.73 mm | 6.556 ms | 159.00 ms |

These are three interleaved runs with one warm-up per process, 30 measured ribbon trials and 15 measured trials of the denser layer probe above. All 169 upper vertices stayed above the denser canvas in both MacPoly builds. One went below in Blender. Both tests use 24 fps and eight substeps or quality steps. MacPoly times the optimized Swift physics bake including recording. Blender times single-threaded scene evaluation with its Collision modifier. The engines differ in stiffness and internal stepping.
