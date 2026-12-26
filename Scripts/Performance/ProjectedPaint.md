# Projected paint and multires brush comparisons

Run each built revision and Blender on the same Mac while the system is otherwise idle. The commands below expect Release libraries in the given directory. Use Blender 5.3 in a separate background process with factory settings.

```sh
P=.build/DerivedData/Build/Products/Release
mkdir -p .build/BrushComparison
swiftc -O -I "$P" -I Sources/PolyGeometry/include -module-cache-path .build/BrushComparison/modules \
  Scripts/Performance/ProjectedPaint.swift -L "$P" -lPolyCore -lPolyGeometry -lc++ -lz \
  -o .build/BrushComparison/projected
.build/BrushComparison/projected
BLENDER=/Applications/Blender.app/Contents/MacOS/Blender
"$BLENDER" --background --factory-startup --disable-autoexec --python-exit-code 1 --python Scripts/Performance/projected_paint_blender.py
"$BLENDER" --background --factory-startup --disable-autoexec --python-exit-code 1 --python Scripts/Performance/multires_brush_blender.py
MACPOLY_PAINT_TIMING=1 xcrun xctest -XCTest PolyCoreTests.PaintTimingTests "$P/PolyCoreTests.xctest"
```

Take the median of five warm trials after a single warmup. Run three serial rounds to check variability. The brush scripts report wall time. The separate 4K XCTest reports wall time and CPU time summed across cores, including layer preview construction.

* Projected paint uses a 2,048-square canvas, a plane spanning 900 screen units, 400 points on a sinusoid, a 40-pixel input radius, and 10% nominal spacing. Both programs validate the changed color footprint after painting. MacPoly takes live preview patches on every move and finishes a layer. Blender runs its image paint stroke operator. Neither script presents a frame or includes saving an image in the timed interval.
* Sculpt uses a six-level Catmull-Clark cube with 24,578 vertices. Both programs run 300 mirrored Draw inputs at radius 0.16 and strength 0.01. MacPoly times dabs in an open session. Blender times the stroke operator in Sculpt Mode. Both check that the surface changed after the timer stops.
* These are comparisons of native workflows. Sampling, falloff, brush strength and undo bookkeeping differ. Compare output hashes between MacPoly revisions. No pixel or vertex identity with Blender is implied.
