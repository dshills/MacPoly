# Illustrated reference

[Studio guide](../../README.md) · [Academy](../academy/README.md) · [Complete command reference](../../HELP.md)

![The framed spacecraft and the controls for a final render](../shots/render.webp)

## Learn the controls

| Chapter | What to look for |
| --- | --- |
| [01 · Workspace](workspace.md) | Find a selection, move the view and keep a copy. |
| [02 · Modeling](model.md) | Edit faces, bevel edges and use the modifier stack. |
| [03 · Sculpting](sculpt.md) | Block out a silhouette, protect an edge and rebuild the surface. |
| [04 · Materials](surface.md) | Read reflections, lay out a texture and paint in layers. |
| [05 · Characters](people.md) | Try [a portrait](../portrait.md), fit hair and clothes, rig a mesh and pose a hand. |
| [06 · Animation](motion.md) | Read keyframes, shape the timing and transfer a performance. |
| [07 · Simulation](physics.md) | Run a drop test, inspect collision and add cloth or particles. |
| [08 · Camera and light](camera.md) | Set the lens, place focus and make a reflection. |
| [09 · Film](film.md) | Choose a format, count frames and finish a sequence. |
| [10 · Game assets](game.md) | Reuse a model, review export changes and test the result. |

## When something looks wrong

- **The gray model lost its color.** Switch from Solid to Material, then check [materials](surface.md).
- **The final picture changed angle.** Compare My View and Shot Camera in [Preview](../../HELP.md#preview-while-you-work).
- **The same edit appears on another object.** Check for a linked mesh, shared material or [overlapping UV pieces](../../UV_EDITING.md).
- **An object reverts as the timeline moves.** Inspect [keys](motion.md), [constraints](../../HELP.md#let-objects-follow-each-other) and [simulation results](../../PHYSICS_RUN.md).
- **The export leaves something out.** Review [conversion limits](../../HELP.md#6-glb--obj-conversion-limits-and-loss-codes) and save the native project before simplifying it.
