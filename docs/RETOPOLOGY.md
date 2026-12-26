# Retopology

Turn a dense sculpt into a clean quad mesh. **Mesh → Quad Remesh…** does it in one step. **Mesh → Quad Draw** lets you draw the cage by hand. Both are also in the command palette and in the Object inspector under **Retopology**. Automation uses the MCP tool `mesh_quad_remesh`.

## Quad Remesh

| Setting | Effect |
| --- | --- |
| Target faces | Approximate face count of the whole result, including mirrored halves. Small targets can end higher because each shape needs a minimum number of faces. |
| Faces | **Pure** gives quads only. **Dominant** gives a few percent triangles. |
| Mirror across | Uses the positive side of each chosen local axis and mirrors it exactly. The other side of the source is discarded. |
| Keep folds above | Folds steeper than this angle become edge lines. 0° turns this off. |
| Follow curvature | 0 gives the smoothest flow, 1 the strongest pull toward curvature. |
| Density in mask | Give painted areas more of the target faces. Off keeps spacing uniform. At 4× a fully painted patch asks for four times the face density of an unpainted patch. |
| Flow guide | Choose one editable curve in the scene to turn nearby edges along its path. None uses the usual curvature and feature lines. |
| Transfer rig and shape keys | On a bound mesh, keep the original skeleton and give the new cage editable weights and shape keys. On by default. |
| Result | A new object that hides the source, or the same mesh. Replacing is refused for skinned meshes, shape keys, multires and generated meshes. |

Open borders keep their outline. A static copy uses the shape with modifiers applied at frame 0. A live rig uses the rest surface before modifiers. Replacing uses the base mesh. Each operation is one undo step.

What happens to the data on the source:

- Material slots and smooth shading come from the nearest source face. Masks and every color layer are resampled.
- UV maps keep their names, so materials stay bound, but their corners are unmapped. **Transfer UV maps** resamples every map and keeps the seams as edge lines.
- Sharp, seam and crease marks return on the edge lines that were kept.
- Authored split normals are dropped. All component IDs are new.

### Guide the loops around a joint

1. In Sculpt mode, paint a mask across a narrow band around the elbow. Feather the edges for a gradual change. Leave the straight sections of the arm unpainted.
2. Place a curve along the crease where the elbow bends. Keep it close to the skin. The centerline guides the quads, so the thickness of the curve has no effect.
3. Select the arm and choose **Mesh → Quad Remesh…**. Set **Density in mask** to **3×** and choose the curve under **Flow guide**. Keep **New object** for a first pass.
4. Hide the curve and inspect the new cage in wireframe. Undo to adjust the mask or path and run it again. Neither control changes the original mesh or curve.

The mask redistributes a fixed budget. A uniform mask has no effect. On a mirrored mesh, paint and guide the positive side. The guide influences edges within roughly four coarse cells. Borders and preserved creases take priority. The path can contain 2 to 1,025 samples at the curve’s display resolution. The guide is sampled when you run the command. Later edits to it leave the cage unchanged.

### Bend the new cage

1. Go to a frame where the joint bends. Choose **New object** and leave **Transfer rig and shape keys** on.
2. Run **Quad Remesh**. The result shows how many points were bound and the maximum skin gap in millimetres. This measures each new vertex’s distance to the old skin at that frame in world space, before modifiers. Check the inside crease and outside silhouette at other frames too. A small gap at one frame can miss pinching elsewhere.
3. For a tighter bend, undo and paint a wider band or try a larger face budget. You can also refine weights on the new cage in **Edit Rig, Poses & Weights**.

MacPoly builds the cage on the rest surface. A multires sculpt supplies the detailed outline. Each new vertex samples one triangle on the original base mesh for its skin weights, vertex groups and shape offsets. Up to eight bones contribute to each point. Face controls, keyed expressions and corrective shapes follow the new vertex IDs. Compare close surfaces such as lips and eyelids carefully because a nearby triangle may be on the opposite side.

The new cage stays on the same armature. The original object remains its parent so object motion and attached props stay in place. Keep that parent, even when hidden. MacPoly hides an unlocked source in the viewport and in renders. A locked source stays visible. Modifiers and multires levels remain on the original. To get a static copy instead, turn **Transfer rig and shape keys** off. See [Character rigs and exchange](PARITY_RIGGING.md) for weight and pose tools.

For automation, pass the same controls to `mesh_quad_remesh`. A `maskStrength` from 0 to 1 maps to a density request from 1× to 4×. Use the curve’s object name or UUID as `flowGuide`. For a skinned source, `transferRig` defaults to true. Set `inspectFrame` to the frame to compare (default 0). The `rig` result gives counts for bound vertices, shape keys and pose correctives, the frame, and `maximumSkinGapMeters`.

```json
{"object":"Arm","targetFaces":5000,"maskStrength":1,"flowGuide":"Elbow crease","inspectFrame":24}
```

Edges shared by more than two faces are cut open, and the result reports how many. Sizes are measured in local space, so apply a non-uniform object scale first. Small details such as eyelids need a high target or hand work.

The method follows Jakob, Tarini, Panozzo and Sorkine-Hornung, *Instant Field-Aligned Meshes* (2015), for the orientation and position fields. The extraction is our own: it contracts the source under the link condition, so holes and handles survive.

## Quad Draw

Select the sculpt in Object mode and choose **Mesh → Quad Draw**. The first action creates an object named after the sculpt with the suffix *Cage*. To continue a cage later, select the sculpt first, then Shift-select the cage. Every action below is one undo step.

| Input | Action |
| --- | --- |
| Click the surface | Place a point |
| Shift-click between points | Fill a quad, or a triangle, from the nearest points |
| Drag a border edge | Pull out a new quad. Its corners weld to points nearby |
| Drag a point | Move it along the surface. Drop it on another point to weld |
| Command-click, or Delete under the pointer | Delete a point or face |
| Option-drag, scroll, pinch | Navigate as usual |
| Escape | Cancel the drag, then leave the tool |

Points snap to the sculpt with its modifiers applied. An action that would make a non-manifold cage is not offered. The cage has no modifiers of its own when it is created. Add Mirror or Shrinkwrap as needed.
