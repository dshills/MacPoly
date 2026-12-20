# OpenTimelineIO cuts

Open **Render → Finishing → Edit video and audio… → OTIO**. The sheet works on a draft. Inspect the imported strips and preview before **Apply to document**. Apply creates one undoable change. Cancel discards the draft. Keep the native edit for effects, unused assets and detailed trim history.

## Move a timeline with its media

1. Place the movie, still and audio files under a common project folder. Use separate channels for picture and sound. Keep clips on a channel from overlapping.
2. Choose **Export with relative paths…** and save the `.otio` in that folder. MacPoly writes references, so include the files when moving the project.
3. Use **Import timeline…** in the new location. The file's containing folder is the default media boundary. If the timeline sits below its media, use **Import with media folder…** and select their common parent.
4. For a local Blender session, **Export with absolute paths…** writes `file:///` URLs with the full local directory names. Those paths can expose private folder names. Moving this timeline alone leaves it bound to the original files.
5. If absolute paths go offline, use **Import and relink by filename…** and select one directory containing all replacements. It remaps every source. Ambiguous duplicate names stop import. Verify the takes before applying, since a matching filename alone cannot establish media identity.

## Native profile

The Swift reader and writer exchange `Timeline.1`, a flat `Stack.1` of `Track.1` video and audio tracks, `Gap.1`, `Clip.2`, and local `ExternalReference.1` media. The reader also accepts `Clip.1`. Gaps preserve leading, interior and trailing empty frames. Source trims are relative to the available media start. Global start time and named point markers on the top-level stack survive. PolyCore metadata preserves the canvas, exact rational rate terms, sparse channel numbers and split audio sample phase when available. Standard OTIO timing remains authoritative.

The cut profile uses the existing MacPoly sequence limits, a 16 MiB JSON limit, integral edit frames and one playback rate. It supports MOV, MP4, M4V and AVI picture references, PNG, JPEG, TIFF and EXR stills, and separate audio files including WAV, AIFF and M4A. Media decoding depends on the installed codecs. The importer verifies regular local files under the selected root and rejects symlinks below it, network URLs, duplicate JSON keys and out-of-range trims. A media file can still be corrupt or too short when no available range is declared. Check playback before delivery.

Flatten retiming, effects, transitions, nested edits, fades, titles, drawings, image sequences and transformed strips before exporting. Muted items and multiple active media alternatives are unsupported. Import reports omitted track names, marker presentation and application metadata. MacPoly uses the current draft dimensions when no canvas is declared. This interchange covers editorial timing. Color management, spatial framing and audio mixing need independent review. No adapter code runs in MacPoly.

## Q28 and Q30 verification

After building, supply a new output directory and the directory containing the matching Swift modules and static libraries. The probe uses FFmpeg and a local Blender installation. Override `BLENDER` and `OTIO_PYTHON` to select other local builds.

```sh
bash Scripts/Parity/otio.sh .build/q30-edit path/to/Build/Products/Release
BLENDER=/path/to/Blender.app/Contents/MacOS/Blender \
  bash Scripts/Parity/otio.sh .build/q30-edit-stable path/to/Build/Products/Release
```

The probe generates a short movie and sound, writes two exports, moves the directory, checks offline rejection and relinking, then reopens both results in Blender's bundled OpenTimelineIO C++ reader. The reference API independently authors a nonzero media origin for MacPoly import. A separate Blender background session imports both path variants and exports the absolute version for native readback. Inspect `Moved/report.json` for every strip's stored path and resolution, timing and the presence of `relative_path`.

| Saved host and moved project | Blender 5.3.0 `02f0899d78e3` | Blender 5.3.1 `6dba84d904e6` |
|---|---|---|
| Default `wm.otio_import` | Tried to open `//portable.otio` and failed. The probe retried with `relative_path=False`. | Option absent. The supplied file opened. |
| Relative media with a different process working directory | 0 of 3 strip paths resolved | 0 of 3 strip paths resolved |
| Absolute references after explicit relink | 3 of 3 resolved | 3 of 3 resolved |
| Cuts and audio trim after Blender re-export | Preserved in MacPoly | Preserved in MacPoly |

Both operators retained relative strings such as `Media/Angle%201.mov`. The 5.3.1 change fixed opening the fixture in a saved host. It did not establish portable media resolution in Blender. The separate reader accepted both path forms. In MacPoly, the fixture retained 21 frames at 24000/1001, start timecode 48, two movie cuts, one sound trim and marker 8. Blender wrote its integer fps divided by a single-precision 1.001 and an audio start of 0.9999999533166417. The importer recognizes that specific rate representation and restores the integer offset only when exact rescaling agrees within floating-point precision. A deliberate 23.976 stays 2997/125.

The 5.3.0 open error is an expected negative observation. OpenUSD's host cache-line warning occurs during Blender startup. These probes establish the listed cuts and media paths only. They do not qualify all OTIO schemas, other Blender builds, codec fidelity or artist review. `PolyExchangeTests/OTIOExchangeTests` also covers invalid timing, unsupported effect loss, folder boundaries, missing files, history and refusing to overwrite an earlier valid edit on failure.
