# Recognition · A performance for Mira

This experiment uses the local Crown Ends study of Mira, a fictional adult
sculpt derived from a scan. Her eyelid mesh, separate optical objects and
strand guides were already fitted in the still. Here the actual cage and
guide hosts move together through one editable native take. The project
does not require a learned model or a connection.

Open the resulting project in a build containing this change. Select
**Mira → File → Character Studio → Scene portrait**. Under **Profile**
change **Jaw width**, scrub to 44, compare **Original**, and **Apply to Scene**.
For [MCP and scripting](../../../../docs/CHARACTER_STUDIO_MCP.md#edit-an-artist-defined-portrait)
the complete name is `Portrait • Jaw width`. The ordinary object shape
and animation tools also work. The eight identity sliders are independent
of the 21 tracks on the head, its two gaze pivots, brow guides, lash emitters
and wet lines. The other facial shapes support the performance. Their values
must stay synchronized with the corresponding tracks on the attachments.

## Local replay

Use an Apple silicon Mac with Xcode, the checked-out libraries, Python with
NumPy and SciPy, a testable Debug app and CLI, and absolute paths. The input
folder must contain the original Mira-front-Rim.macpoly from Portrait-Crown-Ends,
CREDIT.md and Infinite-Scan_License.txt. Do not publish the source or output
as part of the code change. The script checks this single input manifest.

```sh
study=Scripts/Iona/HeadStudy/Recognition
PRODUCTS="$RELEASE_PRODUCTS" PYTHON="$PYTHON_EXE" bash "$study/run.sh" "$CROWN_SCENES" "$NEW_OUTPUT"
bash "$study/check.sh" "$DEBUG_PRODUCTS" "$NEW_OUTPUT/Projects/Mira.macpoly"
```

Set `RENDER=1` with Metal ray tracing, OIDN, AgX and ffmpeg for stills and a
three-second silent film. The original still and new performance use the
same portrait camera and renderer. Posing, lamps, iris color and facial
shapes differ. This is an art comparison. The two motion stills come from
frames 26 and 44. Use frame 12 to inspect lid closure.

## What is measured

- Four support rings per eye move across the curved eye surface. The
  corrective field supplies the extra depth between open and closed.
  The two lash strips follow the front ring, with the upper strip rolling
  around its roots. Each wet line follows the lower edge. The smile
  raises the cheek and compresses the lower eyelid. The ports for those
  movements use native linear keyframes on separate objects.
- After reopening, check the original mesh hashes, grooms and clip.
  Sample all 72 whole frames and 71 intervening half frames in head space.
  Compare emitter roots and wet-line displacement with cubic interpolation
  of the actual lid ring. Check signed projected area against the rest
  triangles. These checks cannot prove absence of all intersections in
  subdivided skin, strand tips or arbitrary combinations of sliders.
- **check.sh** uses a disposable offscreen session, native three-view
  preview, save and reopen, MCP over stdio and Python via the host.
  It checks a protected slider, refusals, undo, redo, and rollback.
  **PortraitSculptDiscoveryTests** exercises discovery without private data.

The prefix convention works on other independent, unbound sculpts. The
generation script has Mira-specific indices, proportions and artist choices.
The scene is a portrait bust. It cannot yet use the Head II body binding
or photo solver, and it is not a gallery preset.

## Mira’s eye and lash studies

Use the **archived Studio 57 folder** for this replay. It contains
`Projects/Mira.macpoly`, `CREDIT.md` and `Infinite-Scan_License.txt`.
The two passes check the exact input document hashes. A new run of the
original builder can create different shape and animation IDs.

```sh
study=Scripts/Iona/HeadStudy/Recognition
PRODUCTS="$RELEASE_PRODUCTS" bash "$study/refine.sh" "$STUDIO_57" "$FRESH_OUTPUT"
bash "$study/check.sh" "$DEBUG_PRODUCTS" "$FRESH_OUTPUT/Mira.macpoly"
```

- **Eyes.macpoly** adds synchronized gaze, iris and sclera maps, adjusted
  optical materials and lid contact. The fixation check samples both eyes
  at every frame and half frame.
- **Mira.macpoly** adds the upper lash roll on closure, individual guide
  thicknesses and localized skin color and normal detail. The guide check
  verifies 444 roots at 143 times, including the blink at frame 12.
- In the scene editor, select **Upper lashes** or **Lower lashes** and use
  **Hair and Fur → Thickness**. The MCP equivalent is `mesh_groom` with
  `action="stroke"`, `brush="radius"` and `invert=true` to thin the hairs.
  [The Python example](Lashes/feather.py) applies a stroke on the upper
  guides and checks that the lower guides stay unchanged. Run it with
  `macpoly script run` on a copy with `--allow tools.run`.
- Use **Detail** or **Grazing** to inspect individual hairs. The skin maps
  belong to **Head-4096**. The project carries the changes as ordinary
  scene assets. Only the original eight independent facial controls appear
  in the Studio portrait panel.

## Attribution

“Infinite, 3D Head Scan” by Lee Perry-Smith, © I-R Entertainment Ltd., via
Morgan McGuire and Guedis Cardenas in the McGuire Computer Graphics Archive.
[Source and CC BY 3.0 credit](../../../Portrait/CREDIT.md). The original
study sculpted a new identity, changed materials and fitted optics and hair.
This pass adds shape keys, coordinated animation and lighting. Keep the
credit and supplied license with the derived project and imagery.
