# Material nodes

## Goal

An artist builds a finished surface with nodes in MacPoly and sees it change while they work. The baseline is git commit `19aabc83`: ten nodes that drive color, metalness and roughness, applied only by pressing Bake.

## Shared rules

- **Catalogue.** `Sources/PolyCore/ShaderNodeCatalog.swift` is the single description of nodes, sockets, settings, titles and help. The editor, evaluator, storage and automation read it and never keep their own lists.
- **Native data.** A graph that uses a recent node, an image or live maps needs the package feature `material-nodes.v1` with reader `1.14.0`. Other packages are written byte for byte as before.
- **One undo step.** Every change to a live graph, together with the images it makes, is one `DocumentCommand.setMaterialNodes`.
- **No silent loss.** Exporters carry the images. What they cannot carry is named.
- **Colors** in graphs are linear.

## Requirements

- **MAT-01** All nodes in the catalogue evaluate. Graphs from the baseline give the same images as before, except that the Noise Roughness and Voronoi Randomness settings now work.
- **MAT-02** The Surface node drives color, metalness, roughness, bumps, glow and opacity. An input without a connection becomes a plain factor and makes no image.
- **MAT-03** Editing a live graph updates the material without a Bake button. A slider shows a quick result while it moves and becomes one undo step when it stops. Editing never blocks the main thread.
- **MAT-04** Patterns can follow the real shape of a chosen object, so they cross UV seams without a break. The object needs a UV map in which every face has its own place, and MacPoly offers to make one. When the shape changes, the material says that it is out of date and offers an update.
- **MAT-05** Image size can be 256 to 4096. Work stops when a newer edit arrives.
- **MAT-06** Add Node is a searchable menu with every node, grouped by purpose, each with one plain sentence. A new node can be connected without knowing socket names: dragging or clicking works, and a wire of the wrong type converts.
- **MAT-07** Color ramps hold 1 to 32 stops that can be added, moved, recolored and removed on the card. Color curves are edited by dragging points.
- **MAT-08** Each card can show a picture of what it makes.
- **MAT-09** Ready materials can be applied in one click, and each is an ordinary graph.
- **MAT-10** Removing the nodes keeps the look as ordinary images.
- **MAT-11** Automation can list nodes, build a graph, change settings, apply a ready material, choose the size and shape, and read problems.
- **MAT-12** Graphs, images, undo, duplicate, library import and packages keep working together. Damaged files are refused with a reason.

## Limits

Results are images, so effects that depend on the viewing angle, volumes and displacement of the real surface are out of scope. Node groups are out of scope for visual graphs.
