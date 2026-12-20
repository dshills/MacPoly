# Marée FM–1 · Native asset workflow

This [P16 workflow](../specs/BLENDER_PARITY_ACCEPTANCE.md#release-demonstrations) starts with an empty MacPoly document. Its output is an editable radio, two portable exchange files, a still and a four-second turntable. The [machine-readable record](milestones/P16-Maree.json) covers one product on one Mac.

## Build and revise

The authoring helper uses document commands and transaction history. The cabinet consists of rounded sections with rolled edges. A second loft forms the faceplate, a curved brass bail supports the saddle grip, and ribbed knobs sit over dial bezels. The speaker cloth uses a procedurally woven herringbone texture. The original frequency scale and rear identification plate are drawn into separate embedded PNGs. The radio uses millimetres inside an assembly that converts to metres.

The upstream edit changes the cabinet loft from 272 to 304 mm wide. A single transaction includes 16 commands to refit the cabinet, edge trim, service panels, speaker panel, carry handle, mounting points and controls. The helper explicitly computes these dependent edits. Changing the cabinet manually will require a corresponding refit. The native check compares both control geometry and evaluated display vertices before and after the edit, after undo and redo and after moving the saved copy. It rejects an invalid empty loft and checks the prior document hash. The moved copy has a new document identity, starts at revision zero and matches the redone design. Its 43 authored sources remain editable.

## Inspect the deliveries

- Open `Relocated/Maree.macpoly` for the revised product. `Original.macpoly` contains the narrow revision. Open `Studio.macpoly` for the separate seamless sweep, three softboxes, directional key, 56 mm camera and animation. Scrub `Turn` through frames 0–95 at 24 fps. Frame 96 is the terminal key.
- Deliver `Maree.glb` and `Maree.usdz`. The helper also exports the original revision for independent comparison. Both formats carry tessellated geometry. Keep the native package to edit curves or sections. The GLB exporter requests approval for omitting the studio environment. A denied overwrite preserves the existing bytes. USDZ requires no additional approval for this scene.
- Set Blender's frame rate to 24 before importing. Import GLB with the default glTF reader. On USDZ import, disable **Merge Parent Xform** and pack textures to retain meaningful assembly names and all printed artwork. Independently inspect the USDZ through the bundled OpenUSD bindings. The test uses a Y-up, one-metre stage and checks start and end times.
- Read `Maree.png` for the 1600 × 1120 Metal path-traced still. Play `Maree.mp4` for the 1280 × 896 raster turntable. The native renderer and H.264 encoder create both outputs. FFmpeg decodes the output and checks every frame.

## Reproduce

Use matching Release libraries and CLI, Xcode's Swift compiler, Python 3, node with gltf-validator 2.0.0-dev.3.10, FFmpeg and ffprobe. Both Blender builds require their bundled OpenUSD modules. Set the executable paths to the pinned 5.3.0 build `02f0899d78e3` and stable 5.3.1 build `6dba84d904e6`. Start from a new output directory. Running the Swift helper generates new object identities. Recorded hashes describe the tested files.

```sh
python3 Scripts/Parity/product_tests.py
python3 Scripts/Parity/product.py \
  --products .build/DerivedData/Build/Products/Release \
  --blender /Applications/Blender.app/Contents/MacOS/Blender \
  --stable-blender .build/parity/p16-root/stable/Blender.app/Contents/MacOS/Blender \
  --validator .build/parity/tools/node_modules/gltf-validator \
  --output .build/parity/product-check
python3 Scripts/Parity/product.py --verify-only --output .build/parity/product-check
```

Use `--no-render` for the authoring, exchange and consumer steps without a GPU. Continue with `--render-only` against the same output and Release build. The raw native observations, command envelopes, independent samples and decoded picture checks remain beside the output. The short record is `evidence.json`.

## Observed scope

Each of the two Blender builds imported both revisions through both GLB and USDZ. Each bundled OpenUSD reader also independently opened both USDZ files. The checks found 135 meshes in every import. All three embedded images matched their native SHA-256 digests, material bindings and signed UV corner locations. This caught an upside-down service label during development. The cabinet measured 272 and 304 mm across the front, 88 mm across the side and 172 mm high. Both GLB files passed Khronos validation with zero errors and warnings.

An independent formula predicts the position of the tuning knob, needle, speaker centre and aerial tip at 193 whole and half frames. The largest position error across all readers was 4.33 × 10⁻⁸ m, below the 10⁻⁶ m check. The test also compares the cabinet's world-space bounds at all five quarter-turn endpoints.

The path tracer produced the still with 96 samples per pixel and four bounces. The four-sample raster turntable decoded to 96 distinct H.264 pictures at 24 fps. The check projects the two end keys through the 56 mm camera and counts red pixels inside their silhouettes, excluding any shared area. A pilot check on just the centre failed because a highlight can cover the top face. With the same red threshold, the projected power key contained 985 red pixels in the still and at least 29 in each video frame. The opposite ivory key had zero. This checks a moving physical detail in addition to image hashes.

The recorded preflight omits a tessellation advisory. Keep the [native studio](milestones/P16-Maree.macpoly) for editable curves and lofts. The [GLB](milestones/P16-Maree.glb) and [USDZ](milestones/P16-Maree.usdz) contain generated meshes.

This is scripted authoring evidence. It leaves interactive discovery, task timing, accessibility, paired benchmarks, comparable renderer quality, other formats and clean-machine runs open. Passing a single asset cannot qualify the Q05–Q16, W01–W05, Q24, Q30 or Q33 suites.

### Preflight follow-up

The Release preflight now discloses conversion of editable geometry to triangles. GLB, USDZ and OBJ each reported one curve (Bail) and 43 lofts in the saved studio. The note describes the exported payload and leaves explicit loss approval separate. Selection tests exclude unrelated geometry and transform-only parents. The original measurement file above retains the original preflight result.
