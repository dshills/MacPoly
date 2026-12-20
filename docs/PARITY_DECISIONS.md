# P00 · Fixture provenance and engineering decisions

20 December 2026 · [Phase plan](../specs/BLENDER_PARITY_PLAN.md) · [Test matrix](../specs/BLENDER_PARITY_ACCEPTANCE.md)

## Reproduce the investigation

From the checkout root, use Python 3 and the local Blender 5.3.0 Release executable. Pass a new or empty output directory each time. Each invocation isolates Blender preferences, disables scene script execution and writes only to its output and disposable user directories.

```sh
python3 Scripts/Parity/fixtures.py --output .build/parity/fixtures-a
python3 Scripts/Parity/fixtures.py --output .build/parity/fixtures-b
diff .build/parity/fixtures-a/probes.json .build/parity/fixtures-b/probes.json
MACPOLY_FIXTURE_CLI=.build/DerivedData/Build/Products/Release/macpoly python3 Scripts/Parity/fixtures_test.py
```

Set `BLENDER` or pass `--blender` for a different executable. Use `--recipes-only` for the two native documents and descriptors without Blender. The full run creates approximately 124 MiB of disposable synthetic artifacts. The CLI validation test requires a built helper. The other tests need only Python.

- [Recipes](../Fixtures/Parity/Recipes/v1.json) fix the seed, fixture parameters and provenance. The native Windmill comes from the checked-in synthetic scene. Verify the manifest digest and every required member before copying it. Orbit changes only the copied Tower constraint, document identity and the affected inventory record. The original file remains untouched.
- [Expected values](../Fixtures/Parity/Recipes/reference-v1.json) contain analytical results independent of measured output. The generator copies them into each run. A changed reference requires a separate reviewed revision. The [recorded measurements](../Fixtures/Parity/Recipes/blender-5.3-observations.json) capture Blender build 02f0899d78e3. Do not regenerate them as part of an ordinary test.
- [Generation](../Scripts/Parity/fixtures.py) emits a manifest of script and artifact digests. Check the native packages byte-for-byte. Compare the semantic observations for Blender files. Container metadata, creation identifiers and compression can vary. The two local runs produced identical probe reports. New hardware and library versions require independent checks.
- [Blender probes](../Scripts/Parity/probe_blender.py) create editable grids, the seamed curved case, four-tile UV prop, material ball, three-layer rig, 100,000-instance scatter, interior, tank, free-fall test, tracking plate and two rational-rate timelines. These are development inputs. Full paired capture, complete quality checks and independent consumer coverage remain required. In particular, the material preview uses the seeded textures but the effective material and light settings must be aligned before a timing claim. The timeline uses ten held images with a sync signal. Decoding, cuts, retiming and proxy workloads still need their full Q28 campaign.

## Decisions from the reference build

The estimates below are planning ranges in engineer-weeks for the **next prototype**. They exclude editable product integration, physical-machine campaigns and final qualification. No component from the Blender installation is redistributed. Every proposed shipping dependency requires its own pinned source, redistribution review, dependency list, notice and offline test before adoption.

| Area | Measured result and limit | Decision, dependency and next prototype |
|---|---|---|
| Editable .blend projects | The compressed ball reopened with 1,986 control vertices. Editing the live subdivision level changed evaluated counts from 8,066 to 32,258. An independent native reader/writer remains unverified. | P15, 4–8 weeks. Prototype inert, version-aware inspection of object and mesh blocks with bounded decompression. Retain the external Blender process only for comparison. Require independent review before using any runtime code or format implementation. |
| Python | Blender's bundled Python 3.13.13 invoked the cube operator and observed five frame callbacks. No isolated MacPoly worker or third-party add-on was tested. | P15, 3–5 weeks. Test a separate CPython worker with a narrow command bridge and revocable document grants. Inventory Python, bundled modules and add-on terms separately. Never load project code on open. |
| FBX | Base mesh export and reimport retained 1,986 vertices. The selected static profile returned no live modifier stack. Rig and material interchange remain open. | P14, 3–6 weeks. Compare independently sourced import and export libraries using skinned and reflected assets. Record capabilities by direction. Do not bundle the Blender exporter. |
| Volume files | OpenVDB 13.0.0 round-tripped an 8,192-voxel density field, sampled values, origin and 0.125 m spacing. Blender imported the named grid. This is one frame, with no motion or solver validation. | P12/P14, 2–4 weeks. Evaluate a native sparse-grid adapter and dependencies including compression and threading. Test velocity, transforms, quotas and truncated input. |
| Floating-point color | OpenEXR 3.4.10 stored RGB and depth values including −0.25 and 8.0 exactly. Blender read peak 8. OpenColorIO 2.5.0 mapped sRGB 0.5 to linear 0.21403687 with absolute error 0.00000428. A single-part patch does not qualify multilayer output. | P10, 3–5 weeks. Prototype a native film adapter against an independent reader and a separately cleared color configuration. Review libraries and lookup tables independently. |
| Subdivision | OpenSubdiv 3.7.0 produced 66,049 vertices and 65,536 faces for the 128² flat and curved grids. Equal counts leave seam and stencil correctness open. | P03, 2–4 weeks. Compare the compact native kernel to a separately sourced OpenSubdiv build. Keep the existing checked path until face-varying coordinates, creases, memory and time pass. |
| Simulation | Bullet at 16 substeps per 24 fps frame dropped the box 4.91777 m in one second, about 0.26% travel error. This tests ballistic motion only. | P12, 3–5 weeks. Compare the native solver with an isolated Bullet build on contacts, joints and checkpoint replay. Evaluate fluid and fire dependencies separately. |
| Presented frames | Five frame-change callbacks, zero presentation timestamp properties in the background window metadata. Display delay is unverified. | P00/P04, 1–3 weeks. Record the same physical display and a synchronized input marker on both apps using an external high-speed camera. Calibrate its interval against known refresh events. Use generated scenes only. Keep recordings local. Correlate native presentation timestamps with the observed first correct frames before scoring. |

The packaged artifacts establish fixture feasibility and failure boundaries. They do not establish that MacPoly already implements these capabilities.
