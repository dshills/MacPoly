# Drawing Studio vector exchange

This P13 follow-up covers a static, editable subset of B27. The Blender comparison exercises `wm.grease_pencil_import_svg`, `wm.grease_pencil_export_svg` and `wm.grease_pencil_export_pdf` in Blender 5.3.1. The workflow uses the native drawing resource. The separate SVG mesh-projection profile still handles triangles.

## Working with a shot

1. In the Drawing window, move to the desired frame and choose **Open → Add SVG Layers…**. The artwork is centered and uniformly fitted inside the current canvas. Existing keys and materials stay in place. Every imported layer starts with a held key at the selected frame.
2. Select an imported layer, move a stroke, change the ink or add exposures. Local Undo and Redo cover the entire import as one change. Use **Apply to Document** or save a drawing file to retain the editable resource.
3. **Export → SVG Frame…** writes the visible drawing at the current frame. Groups retain layer names. IDs are unique ASCII-safe labels and `data-layer` retains the original label. **PDF Frame…** creates a single page. **PDF Key Pages…** uses the distinct key frames on visible layers, in time order, up to 240 pages. Each page evaluates all layers at that time. PDF pages have a physical resolution of 96 canvas pixels per inch.
4. For the tested Blender workflow, import with scale 1, resolution 1 and recentering disabled. One pixel spans 0.0254 / 96 metres. Screen X maps to X and screen Y maps to negative Z. For a matching export, point an orthographic camera down positive Y, use the canvas resolution, set the horizontal scale to the canvas width in metres and center the camera over the artwork. See the probe for exact settings.

The frame outputs sample interpolated strokes, project world points through the active or supplied camera and bake offset, smoothing, thickness and trim. Pressure changes become opaque, round-ended segments inside an opacity group. The maximum diameter change per segment is 0.5 px. Only the source retains continuous pressure, 3D placement, editable effects, timing and animation. Read back a pressure stroke as separate editable segments. A single dot becomes a filled circle. The vector outputs clip and quantize paint to 8-bit sRGB, with separate opacity. External viewers may blend translucent overlaps differently from the linear native renderer. Plate, depth occlusion, onion skin and hidden layers are excluded. A visible matte-dependent layer fails with a diagnostic. Use the raster or EXR frame export for that case.

## SVG input profile

- Supply local UTF-8 XML, at most 8 MiB. Use numeric or px dimensions, or a viewBox. The viewport uses centered uniform fit. Nested named groups become ordered contiguous layers. When group opacity requires compositing as one unit, descendants share that layer.
- Supported shapes include a single contour per path, line, polyline, polygon, plain rectangle, circle and ellipse. Use absolute or relative M, L, H, V, Q, C and Z. Curves flatten adaptively to 0.2 canvas px before placement. Open fill and outline become separate strokes. Use simple contours with even-odd fills. The native brush always has round caps and joins. Self-intersections with nonzero winding can differ.
- Use solid hex RGB, black, white, red, green, blue or none. Stroke and fill opacity, stroke width, layer opacity and the matching inline style declarations are supported. Use translation, rotation, reflection and uniform scaling. Shear, unequal scale, compound paths, arcs, nested nonunit opacity, paint servers, masks, text, external references, scripts and CSS stylesheets are rejected. Complex exports with nested transparency, very large fitted widths or more than 4096 distinct paints may exceed the editable input profile.
- XML input strips a small allowlist of literal prolog lines, including the public SVG 1.1 declaration and generator comment written by the tested Blender version. Other declarations, comments and processing instructions fail before XML parsing. External entity resolution is disabled. Parsing bounds include depth 64, 50,000 nodes, 250,000 sampled points, 256 layers and the native 32 MiB encoded resource limit. The drawing is validated before installation.
- Export limits are 8 MiB for SVG, 64 MiB for PDF and evaluated point budgets of 250,000 for an SVG and one million across PDF pages. Saving uses the local atomic exchange writer. The panel controls overwrite approval.

## Reproduce the comparison

Use matching Release Swift modules and static libraries on Apple silicon with Xcode, librsvg, FFmpeg and Poppler on PATH. Supply a fresh output directory. The probe runs Blender in background with factory settings and auto-execution disabled. It uses a generated drawing and a calibrated 640 × 360 camera.

```sh
python3 Scripts/Parity/ink_vectors.py \
  --products .build/DerivedData/Build/Products/Release \
  --blender .build/parity/p16-root/stable/Blender.app/Contents/MacOS/Blender \
  --output .build/parity/ink-verify
```

[Recorded probe](milestones/P16-DrawingVectors.json) used the integrated Release build and Blender 5.3.1 build 6dba84d904e6. Six isolated DrawingVectorTests cases passed. The editor view was type-checked against an editor stub. No interactive UI pass is claimed.

| Check | Observed result |
| --- | --- |
| Native SVG → Blender GP | Two layers in order, one closed fill and one open stroke, eight editable knots. Maximum coordinate error 0.000014 px, diameter error below 0.0000001 px and linear RGBA error below 0.00000012. |
| Blender camera SVG → native drawing | Two named layers, three editable contours because Blender separates the fill and border. Maximum coordinate error 0.00017 px. Both exported width values were read exactly. |
| Native vector delivery | librsvg and Poppler returned matching 6 px border and 8 px signal. Three PDF pages moved the signal by 30 px per page through the interpolated exposure. A separate taper measured 4, 18 and 30 px across both formats. |
| Blender PDF | Poppler recovered the fill and all 290 sampled positions along the last green segment. Blender uses a 640 × 360 point page here. The native page is 480 × 270 points. Render at 72 and 96 dpi respectively for matching pixel dimensions. |

**Known discrepancy.** In this headless camera configuration Blender's uniform-width SVG exporter emitted 0.0945859328 and 0.12602073 px for the 6 and 8 px strokes, although Blender imported the original radii accurately. The native reader honors the emitted widths. The report records `sourceWidthsSurviveBlenderExport: false`. Keep the native drawing for stroke-width-sensitive exchanges. The probe establishes the tested geometry and color correspondence only.

## Alpenglow Express

[Watch the 48-frame shot](milestones/Alpenglow.mp4), [inspect the still](milestones/Alpenglow.png) or [compare four wheel positions](milestones/Alpenglow/WheelStudy.pdf). The [source folder](milestones/Alpenglow) includes the two editable drawings, original SVG layers and settings for both gas bakes.

With Release products built, run `bash Scripts/Parity/alpenglow.sh .build/alpenglow-replay Release 48` in the repository. Choose a fresh directory and allow about 1.3 GiB for caches. Use 1 in place of 48 for the still. The script imports both drawings, keys the driving rods and wheels and advances the trestle by one 59 px radius wheel circumference each second. A 32³ gas simulation drives a separate 96³ [detail bake](PARITY_GAS_DETAIL.md). The example uses density to composite gold-lit steam between the landscape and engine at double drawing resolution. MacPoly encodes the result at 1024 × 640 and 24 fps. FFmpeg decoded 48 distinct pictures in the published file.
