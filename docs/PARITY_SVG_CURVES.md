# Editable SVG curves

In Exchange Studio choose **Import → SVG → Editable Bézier curves**, then choose a local SVG and save a new native document. Open the copy, select a curve and use its geometry inspector to move knots, edit handles or change the bevel. A geometry revision regenerates the mesh and can be undone. The original SVG remains unchanged.

```sh
macpoly exchange import design.svg --svg-curves --output Design.macpoly --json
macpoly validate Design.macpoly --json
```

The CLI requires a new destination. This option only applies to SVG import and excludes `--root`. Without it, SVG exchange keeps the previous mesh projection profile. For timed, layered screen strokes use [Drawing Studio](PARITY_DRAWING_VECTORS.md).

## Scope

- Authored curves lie in the XY plane in metres, with positive Y up and the origin at the bottom left. For correspondence with Blender's `import_curve.svg`, bare dimensions and px use 90 px/in. Millimetres, centimetres, inches, points, picas and quarter-millimetres are accepted for dimensions. A viewBox uses centered uniform fit or explicit `preserveAspectRatio="none"`. Transforms are baked into positions and absolute handles. Nonuniform scaling and shear require fill-only geometry.
- M L H V C S Q T Z support absolute and relative coordinates. Cubic handles survive directly. Quadratics elevate exactly to cubics. Straight stroke segments balance implicit handles through sharp corners while remaining straight. Rectangles, lines, polygons and polylines are supported. Ellipses use four approximate cubic arcs. Convert SVG arc commands before importing.
- Each contour becomes an independent editable source. Each visible fill becomes a planar face. Each stroke becomes a round tube with flat end caps. The fill and stroke of a two-paint path are separate objects. Width sets the bevel diameter. Solid colors become linear materials. Paint or layer opacity maps to material alpha, which cannot reproduce arbitrary group compositing, painter order or coplanar overlap. Unpainted paths and the open source of an implicit fill without a stroke are hidden guides. A two-point cyclic spline can gain a midpoint on a straight closing edge. Two-point cyclic paths with curved closure are refused.
- The reader refuses overlapping control bounds within a multipart fill because the single-contour fill model cannot reliably preserve holes. Split suitable artwork into disjoint contours or use outlines. Degenerate contours and invalid generated meshes fail the whole import. The restricted UTF-8 XML and solid paint rules of the drawing reader apply. Limits include 8 MiB, 512 objects, 4,096 controls per contour, 25,000 controls per file and an estimated 500,000 generated vertices. This adds no native storage format.

## Reproduce the independent comparison

```sh
python3 Scripts/Parity/svg_curves.py \
  --cli .build/DerivedData/Build/Products/Release/macpoly \
  --blender .build/parity/p16-root/stable/Blender.app/Contents/MacOS/Blender \
  --output .build/parity/svg-curve-check
```

Use a new output directory. The [integrated Release report](milestones/P16-SVGCurves.json) compares two generated documents in Blender 5.3.1. Each has 11 knots and six explicit controls under nested transformation, a multipart fill and an open rail. The largest coordinate difference from analytic controls was 1.39 × 10⁻¹⁷ m. Blender differed by up to 16.36 µm with physical units and 18.42 µm with pixel dimensions, within the 25 µm comparison tolerance. Fill linear color error stayed below 5.35 × 10⁻⁸. Blender emitted no material on the open rail. The native stroke color and width were checked against the input values separately.

The probe also validates each package, rejects overwrite and checks negative cases. Six curve tests cover editing a handle, regenerating geometry, undo state, reopening a saved document, multipart and implicit closure, transformed colors, sharp turns, units and malformed inputs. The six drawing exchange tests remained green. UI verification covered Swift type-checking only.
