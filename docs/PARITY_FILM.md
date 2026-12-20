# Linear film and display verification

## Reproduce Q22

Build the Release products first. Blender 5.3 supplies the independent OpenEXR and OpenColorIO Python modules.

```sh
resources=/Applications/Blender.app/Contents/Resources/5.3
python="$resources/python/bin/python3.13"
mkdir -p .build/parity/p10-q22
"$python" Scripts/Parity/film_color.py "$resources/datafiles/colormanagement/config.ocio" \
    .build/parity/p10-q22/agx.json --display sRGB --view AgX
"$python" Scripts/Parity/film.py --out .build/parity/p10-q22 \
    --products .build/DerivedData/Build/Products/Release
```

The Swift probe writes an odd-sized 61 × 37 image in 17 × 13 tiles with clipped edges. The Python reader checks both layers against independently computed arrays, the declared channel types, scene-linear pass reconstruction, high-bit integer IDs, matte hashes, alpha convention and display metadata. It then writes three files for the Swift reader to check. Inspect `film-check.json` in the output directory.

An isolated run with OpenEXR 3.4.10 and OCIO 2.5.0 found zero errors across 88,023 samples in 39 channels and exact direct plus indirect reconstruction. It also read back uncompressed, ZIP and ZIPS files. The 65³ AgX display approximation had maximum absolute error 0.002422 and mean absolute error 0.000463 over 16 patches. The test rejects a maximum above 0.01. This synthetic fixture checks file interoperability. It does not measure light transport fidelity.

## Display and storage limits

The compiler requires a config naming Linear Rec.709. Use `--look` to apply a named look before the selected display view, and `--exposure` for stops. The JSON contains the sampled transform, roles and SHA-256 digests of the configuration, referenced files and lookup table. Recompile when the OCIO configuration or its dependencies change. The Mac uses tetrahedral interpolation on a signed HDR grid. Inputs beyond approximately −0.273 to 814 after exposure clamp to its boundary. Exact agreement on arbitrary saturated colors or other transforms remains unverified. Preview conversion unassociates alpha and produces 8-bit output. EXR color stays scene linear. Data channels bypass display processing.

The writer streams uncompressed single-part scanlines to a temporary sibling and publishes only after complete tile coverage. Supply serial tiles left to right in top-to-bottom bands of equal height within each band. The reader accepts full-resolution UINT, HALF and FLOAT scanline channels and supports cropped and channel-selective reads. It retains string attributes. Deep, multipart, tiled, subsampled and other compression formats remain unsupported.

The path tracer exports exact integer object and material IDs and optional Cryptomatte channels for a single hit. Procedural placements share the host's matte name. The two-layer fixture uses explicit layer names and synthetic pass data. Fractional multisample matte rankings, automatic multi-view-layer rendering, light-group assignment and holdout behavior require separate verification.
