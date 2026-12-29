# Paired portrait fit study

Internal offline calibration for the five registered Iona foundation projects.
Run in a private arm64 macOS checkout with the testable Debug products used
by the portrait studies. Set P to the products directory if necessary. The study
uses local Apple Vision, MacPoly Metal and the existing OIDN and AgX finish.

```sh
bash Scripts/Iona/Identity/replay.sh "$foundation" "$references" "$newResults"
```

The first argument is the directory of untouched foundation packages
for Iona, Kenji, Amara, Priya and Evan. The second contains upright sRGB PNGs
named like Kenji-Front.png and Kenji-Side.png with a single face and the
nose pointing left in profile. The third must be a new directory. It will
contain references to the source files, intermediate measurements, two
sets of frames and five independent native copies under Projects.

The same correction field is solved from each pair and the corresponding
baseline renders. It expects the foundation mesh, its body material order,
the skin atlas and named cameras. It is unsuitable for arbitrary projects.
Measurements are normalized by the combined scale of contour width,
eye-to-chin height and eye spacing. The profile uses a simple warm edge
against a neutral background. Hair, highlights, skin under different
illumination, unusual projection and a poor landmark detection can all
bias this estimate. Hold lower profile depths when the lower silhouette
appears ahead of the nose. Use the same limits for every subject.

The four Photo channels store the corrections together with any earlier fitted
offsets. Zeroing them removes the *combined* channel. Reopen the baseline
project for the exact earlier geometry and materials. Skin and lip pigmentation,
brow contrast and surface detail are saved as material and atlas changes.
The pinna deformation is a shared approximation on the existing ear topology.
The study does not infer ancestry or reconstruct unobserved anatomy.

Each project must reopen without repair, with the same semantic hash as its
in-memory result and an independent document ID. Each channel is exercised
at half strength through native history with undo, redo and restore.
The CSV compares 17 frontal measurements at matched framing. These are
in-sample residuals in normalized units. Assess resemblance separately
from both views, including features omitted by the detector such as ears.

## Adjust a result

Open the new package in the matching MacPoly app and choose File → Character
Studio… → Scene portrait… → Photo fit. Adjust a weight and apply the review.
The original internal mesh name in these projects is Iona.

In MCP, call `character_studio_review` with
`{"character":"Iona","weights":{"Photo jaw":0.5}}`. Inspect the result and
pass its checkpoint and `accept: true` to `character_studio_apply`.
In a permitted Python transaction use
`scene.tools.character_studio_edit(character="Iona", weights={"Photo jaw":0.5})`.
These are existing editing operations. This batch experiment does not replace
the built-in photo importer or change the product API.
