# Kenji · Registered skin and curvature

The editable control is **File → Character Studio → Scene portrait → Sculpt →
Cheeks → Scan relief**. Scroll down, adjust the strength and choose **Apply to
Scene**. Undo restores the previous strength. See the [matching MCP and Python
edits](../../../../docs/CHARACTER_STUDIO_MCP.md#tune-brows-and-lids-on-a-fitted-head).
There is no new project type. Existing studies without the independent key
have the same controls as before.

The experiment used one registered pair of local assets. The chart coordinates
and masks are specific to those heads. The script will decline other inputs.
It transfers local variation in a color map and a height-derived normal map
while retaining Kenji's broader palette. It also compares the frontmost depth
sheets of the two meshes, removes broad differences and fades offsets around
the eyes, mouth, nose and silhouette. The **Scan relief** key carries depth
only. Zero leaves the skin maps in place. This is an artistic approximation.
A single frontal depth field cannot describe undercuts.

## Replay from the repository root

Use absolute paths, a compatible arm64 MacPoly library build, Python with
NumPy and SciPy, and a new output directory. The reference inputs are private.
The underlying scanner asset is credited below. The script checks input
manifests, keeps the source packages intact and writes an editable, rigged
project using the native body attachment path. New rig resources receive
new IDs. Compare motion samples and image bytes across runs.

```sh
study=Scripts/Iona/HeadStudy
PRODUCTS="$RELEASE_PRODUCTS" PYTHON="$PYTHON_EXE" bash "$study/ScanRelief/run.sh" \
    "$STUDIO_55/Lighting/earlier.macpoly" "$PORTRAIT_STUDY" "$NEW_OUTPUT"
bash "$study/check.sh" "$DEBUG_PRODUCTS" "$NEW_OUTPUT/Projects/Kenji.macpoly" --scan
```

Use `RENDER=1` with Metal, OIDN, AgX and ffmpeg for the render comparison
and walk. The original maps, the new maps alone, and the new maps plus relief
use identical cameras and motion. The script also compares 13 facial curves
at 155 whole and half frames and checks the signed area projected onto each
original triangle normal for both diagonals of the affected face grid.
This tests the local deformation before bone transforms. It cannot certify
the absence of self-intersections. The Studio check uses a testable Debug app
and CLI, an offscreen panel, three live previews, history and invalid requests.

## Attribution

“Infinite, 3D Head Scan” by Lee Perry-Smith, © I-R Entertainment Ltd., via
Morgan McGuire and Guedis Cardenas in the McGuire Computer Graphics Archive.
See the [scan credit and license links](../../../Portrait/CREDIT.md).
Derived color, tangent normal and surface displacement are resampled,
filtered, masked, combined with Kenji and relit. Keep the generated credit
and original CC BY 3.0 license with derived projects and renders.
