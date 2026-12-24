# Cloth and soft bodies

Cloth is a surface that folds, such as a tablecloth, a flag or a curtain. A soft body is a closed mesh that keeps its volume, such as jelly, a cushion or a ball. Both fall, drape over the solids in the scene and follow obstacles that move or turn. They do not push solids.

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
