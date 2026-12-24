# Static exchange profiles v1

Use Exchange Profiles to choose a reader or writer. The registry describes each direction separately. Check the conversion report and approve only the losses you accept. An unsupported or failed conversion leaves an existing destination intact. Inputs never supply an executable or a sidecar path. MacPoly uses right-handed world coordinates in metres with +Y up.

| Profile | Reads | Writes | Recipient settings |
| --- | --- | --- | --- |
| STL | Binary and ASCII triangle facets with exact coordinate welding. The 3D print importer also welds on a configurable tolerance grid. | Binary millimetres with recomputed facet normals. The print command also offers ASCII and custom scale. | In Blender use forward −Z, up Y and scale 0.001. |
| PLY | PLY 1.0 ASCII or binary little endian, scalar vertex properties and a single face index list. Reads XYZ and red, green and blue by property name and skips other vertex attributes. | Little-endian Float32 XYZ and indexed triangles. | Forward −Z, up Y, scale 1. |
| FBX | Binary 7.3–7.7 [scenes](OPEN_MORE_FILES.md) with hierarchy, pivots, units and axes, normals, UVs, colors, materials, textures, skeletons, shape keys, cameras, lights and clips. | Binary 7.4 scene in centimetres with hierarchy, normals, UVs, colors, materials, skeletons, shape keys, sampled clips, [detail levels and collision](PARITY_GAME_ASSETS.md). | Import with FBX file units and axes. |
| Alembic | Ogawa [scenes](OPEN_MORE_FILES.md) with hierarchy, meshes, moving points, subdivision surfaces, curves and cameras. | Ogawa scene with hierarchy, cameras and the evaluated points of every frame. | Use Alembic defaults. |
| SVG | UTF-8 linear closed paths, polygons and rectangles without transforms, links, styles affecting geometry or declarations. Supports mm, cm, inches, points and CSS px at 96 dpi for a uniformly scaled viewBox. | Front projection onto XY as filled triangles, SVG +Y down. Width and height in mm. Edge-on faces omitted. | Read coordinates relative to the declared viewBox origin. Some curve importers recenter the drawing. |
| OpenVDB | One zero-background FloatGrid named density, values in [0,1], quantized to UInt8. | One sparse fog density grid with metre spacing, sample origin and resolution metadata. | Select a native volume. Only translation and uniform positive scale can be baked. |

A writer samples the requested frame, or frame zero if omitted. Visible evaluated geometry in scope includes selected descendants and placements. Winding is corrected after reflections. FBX and Alembic are the exceptions. They keep the scene as listed above. FBX samples every clip and Alembic the active clip, unless you choose a frame. For the other profiles, object identities, animated caches, animation channels, skin, morphs, editable stacks, UVs, split normals, tangents, materials, cameras and lights do not survive as editable channels. SVG projection does not perform a hidden-line pass. The volume profile keeps density and regenerates an editable surface. Iso-threshold, velocity, temperature and fire channels are outside this profile. Use the simulation sparse volume tool for multiple grids.

Apart from FBX, the native interchange limits are 128 MiB per file, two million faces, four million positions, six million indices and 4,096 vertices per face. FBX files can be 512 MiB, with 1 GiB of decoded numeric arrays in aggregate and 100,000 objects. Alembic files are read from disk where they lie, and every size in them is checked before use. The optional OpenVDB route requires a trusted Python interpreter with OpenVDB and NumPy. Set `MACPOLY_OPENVDB_PYTHON` to its absolute path at launch. No installed Blender application is discovered automatically. The grid must be cubic, uniformly spaced and at most 96³. The converter runs in a private working directory with isolated Python imports, limited time and 16 MiB maximum output. Use trusted VDB files. Neither platform decoder carries a verified hard peak-memory bound for arbitrary compressed archives.

The dedicated 3D print command refuses unrealized placements. Use Realize Instances before checking physical print readiness. Its `export_stl` automation command accepts `allowLoss` and `overwrite`. A bare, unstyled triangle mesh at identity in a transparent scene needs no loss approval. ASCII printing is capped at 250,000 facets. Use binary for larger jobs.

## Independent checks

After building the Release libraries, run from the repository root on macOS. The script uses a local Blender installation and OpenVDB Python solely as explicit test dependencies. Pass `--products`, `--blender` or `--python` to override the paths.

```sh
python3 Scripts/Parity/additional_formats.py --output .build/parity/additional-formats.json
```

The test generates a box beneath a reflected parent in MacPoly and checks all world-space vertices, outward faces and volume in Blender. It also creates independent Blender STL, PLY, compressed FBX and Alembic meshes, a separate SVG path and an OpenVDB grid. MacPoly checks bounds, signed volume and watertightness or quantitative density values, then reopens its own exports.

| Consumer of MacPoly output | Isolated measurement | Disposition |
| --- | --- | --- |
| Blender 5.3.0 STL | 6.85 × 10⁻⁷ m maximum position error | 12 outward triangles, signed volume 5.999999 m³ |
| Blender PLY | 6.75 × 10⁻⁷ m | 12 outward triangles, signed volume 6.000000 m³ rounded |
| Blender FBX | 1.19 × 10⁻⁷ m | 12 outward triangles, signed volume 6 m³. Blender’s compressed 150-quad FBX returned to MacPoly within 2.94 × 10⁻⁷ m at the bounds. |
| Blender Alembic | Zero measured position error | Apple writes an empty materials container that Blender skips. Apple ignores Blender visibility metadata on import. Neither channel is promised. |
| XML and Blender SVG curves | Exact vector positions and four curves. Blender extent error 0.383 mm. | Blender recentres the curves. Compare raw coordinates in XML and physical extents independently. |
| OpenVDB | Maximum absolute density error 2.97 × 10⁻⁸ over 512 samples. | All 510 nonzero samples active. MacPoly read both grids with exact density bytes, spacing and origin. |

The measured scope covers these fixtures and settings only. Re-run the test on the shipping build before qualification. The optional Blender architecture warning about cache-line size occurs during startup, independently of input.
