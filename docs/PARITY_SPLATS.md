# SPZ Gaussian cloud import

The native SPZ reader preserves the original point cloud, including its directional color coefficients. A regular scene render uses a simplified mesh. Use **Gaussian Splats** or `macpoly splats` to render the cloud itself.

## Editor

1. Open **File → Exchange Profiles…**, switch to **Import**, choose **SPZ**, select a local file and save a new native copy.
2. Open the copy, select its Gaussian splat proxy, then click **Gaussian Splats** in the inspector. Adjust yaw, pitch and zoom. The preview renders when a slider is released or a numeric entry is submitted.
3. Choose a width and save a transparent PNG, or use **Extract SPZ…** to recover the original file. Keep the native project for later inspection.

The **object-space preview** projects oriented Gaussian covariance ellipses through a perspective camera. It evaluates spherical harmonics toward each sample, then composites depth-sorted splats with opacity over a transparent background. It honors the training antialias flag with determinant-based attenuation. Orbit framing uses a sample of the cloud to avoid distant background shells dominating the view. The preview uses CPU rendering. It ignores object transforms, scene lighting, modifiers and other scene objects.

The **scene proxy** uses up to 12,288 sampled octahedra, oriented and scaled from the splats. A palette of up to 64 colors approximates base color. For large scans the proxy skips distant background samples. The ordinary viewport, scene renderer and mesh exchange paths use this opaque approximation. The conversion report warns about loss of the original cloud on mesh export. Converting the source in place to a mesh discards the original cloud and is undoable. Convert a copy to retain it. There is no SPZ re-encoding, point editor or GPU splat rendering in this profile.

## CLI

```sh
macpoly exchange import scan.spz --output scan.macpoly --json
macpoly splats scan.spz orbit.png --yaw 35 --pitch 20 --zoom 1.2
macpoly splats scan.macpoly view.png --width 1280 --height 720
macpoly splats scan.macpoly recovered.spz
```

Use `--object UUID` with a native package containing more than one Gaussian object. Choose a new output path. PNG sizes range from 16 to 2048 pixels per axis. Yaw accepts ±360°, pitch ±89° and zoom 0.05–20. If projected footprints exceed 256 million pixel visits, reduce the resolution or zoom out.

## Profile and limits

- The reader follows the [SPZ format](https://github.com/nianticlabs/spz#file-format) and [reference encoding](https://github.com/nianticlabs/spz/blob/main/src/cc/load-spz.cc). It supports gzip versions 2 and 3 and the standard Zstandard streams of version 4. Right, up and back correspond to native +X, +Y and +Z. One source unit is treated as one metre.
- Version 1, vendor extensions, unknown flags, fractional precision greater than 23 bits and spherical harmonic degrees above 4 are rejected. Version 2 triplets and version 3–4 smallest-three rotations are reconstructed and normalized. Vectors remain in source coordinates.
- Limits are 32 MiB of compressed input, one million splats and 92 expanded attribute bytes per splat. The reader checks the layout before allocating expanded buffers. It uses zlib and the repository's bounded Zstandard decoder. Reading a file launches no external process.
- Packages require `geometry-sources.v1`, `spz-cloud.v1` and reader 1.12.0. The original bytes are stored as base64 in the geometry source keyed by mesh UUID. Multiple sources share the normal 64 MiB scene JSON limit. A package exceeding that budget cannot be saved.

## Reproduce the CPU checks

Build the arm64 libraries and CLI, then supply a fresh output directory and the matching products directory. The script creates synthetic SPZ 2, 3 and 4 fixtures independently of the reader. Add `--scan /path/to/local.spz` to include a real scan. It copies that scan and renders into the evidence folder. The script downloads nothing. Set `--blender /path/to/Blender` and `MACPOLY_CLI` to override the defaults.

```sh
python3 Scripts/Parity/splats.py .build/spz-check .build/parity/p12-c/Clean/Build/Products/Debug
```

The checks import through the CLI, reopen the package, compare extracted bytes, write a CPU preview and independently invoke Blender's `wm.spz_import` with automatic execution disabled. `comparison.json` checks point counts, sampled positions, scale, opacity, base coefficients, rotation and first-order harmonics after converting axes. The comparison records raw quaternion differences separately and compares unit quaternions after matching sign. A version 2 quantized triplet can slightly exceed unit length. Blender exposed non-unit values in the sampled scan.

Both Blender 5.3.0 (`02f0899d78e3`) and 5.3.1 (`6dba84d904e6`) passed these checks. The external fixture was [Niantic's horned-lizard scan](https://github.com/nianticlabs/spz/blob/main/samples/hornedlizard.spz), SHA-256 `a076ca6aeb9f1a8fe52526f4a7c381fe8fffec60c0d7eb64b45532189b64bc6a`. It was not added to the repository.

| Input | Point count | Sampled rows | Maximum absolute difference | Raw quaternion L2 difference |
| --- | ---: | ---: | ---: | ---: |
| Synthetic v2 | 2 | 2 | 8.97e-8 | 1.34e-7 |
| Synthetic v3, v4 each | 2 | 2 | 5.97e-8 | 5.97e-8 |
| Horned lizard v2, degree 3 | 786,233 | 257 | 1.20e-7 | 0.00328 |

Values are rounded upward. This is a sampled attribute comparison. It does not establish pixel parity with Blender or verify every higher-order coefficient. Swift tests independently check anisotropic footprints, depth-dependent opacity, malformed streams, package gates, proxy conversion and undo.

## Whirlpool

[Play the four-second orbit](milestones/Whirlpool.mp4) · [View the still](milestones/Whirlpool.png) · [Import the original SPZ](milestones/Whirlpool.spz)

This original procedural spiral includes 126,505 Gaussians. The two main arms, star-forming clusters, dust lanes, bulge and foreground points occupy a warped disk and surrounding space. The camera climbs from 14° to 46° over 96 frames. MacPoly renders each view from the recovered SPZ, composites it over a dark sky and applies two bloom passes. The shot uses fixed colors. The separate scan check exercises directional lighting coefficients.

Build Release and run `bash Scripts/Parity/whirlpool.sh .build/whirlpool-run Release 96` with a new output folder. The script generates and imports the source, reopens the package, checks the extracted bytes, renders a 1664 × 1040 still and encodes a 1152 × 720 H.264 movie. Use 1 for just the still. The Debug and Release stills matched byte for byte. FFmpeg decoded 96 unique frames at 24 fps. The repository keeps the compact SPZ source. Reimporting it also rebuilds the scene mesh proxy.
