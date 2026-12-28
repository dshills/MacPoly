# P15 implementation review against the P00 catalogue

The [P00 reference](PARITY_CATALOGUE.md) still contains 18,212 IDs from Blender 5.3.0 build `02f0899d78e3`. This separate [review](../Fixtures/Parity/Catalogue/p15/review.json) revisits all 79 earlier decisions and examines another 139 IDs. Its scope includes every factory editor and each of the 25 import and export requests. It samples new work under Q03 through Q32 and retains seven interface assignments under Q33.

**Zero operations qualify from this review.** A candidate identifies a particular native workflow to compare. A gap means the reviewed route does not provide the requested behavior, or the review found no adequate route. The other IDs keep their P00 triage assignments. Owners and tests describe the next evaluation. They confer no result.

| P00 state | Candidate now | Gap now | Still unreviewed |
| --- | ---: | ---: | ---: |
| Candidate | 51 | 0 | 0 |
| Gap | 12 | 16 | 0 |
| Unreviewed | 124 | 15 | 17,994 |
| Total | 187 | 31 | 17,994 |

The 12 former gaps with candidate routes are clip tracking, layered action strips, sequence editing, spreadsheet inspection, Alembic read and write, PLY read and write, the two FBX import commands, FBX export and Blender project inspection with conversion. Their individual constraints remain in the delta. The 31 explicit gaps are a lower bound on outstanding work. No family, modifier, socket or file extension grants credit to its siblings.

## Reproduce

Use the original checked P00 evidence directory, or generate a fresh one using the pinned Blender build. Keep both evidence directories outside the tracked tree. Choose new output names for each run.

```sh
base=.build/parity/inventory-p00
out=.build/parity/inventory-p15
python3 Scripts/Parity/catalogue.py check --out "$base"
python3 Scripts/Parity/inventory_delta_tests.py
python3 Scripts/Parity/inventory_delta.py "$base" --out "$out"
python3 Scripts/Parity/inventory_delta.py "$base" --verify "$out"
```

The [generator](../Scripts/Parity/inventory_delta.py) first verifies both P00 snapshot digests and replays its mappings against the checkout. It checks a separate canonical review digest, exact IDs, Q assignments and unique source anchors. A missing prior decision, stale locator or missing test blocks output. The generator refuses to reuse a directory. Verification regenerates the files in memory and compares their bytes.

| Generated file | Contents |
| --- | --- |
| `summary.json` | Reference build and digests, state transitions, phase and kind counts, evidence types, checks executed and qualification count. `unreviewedByKind` and `unreviewedByTest` each partition the remaining IDs once. |
| `inventory.json` | Every ID, proposed state, scoped action or gap, remaining work, primary owner and shared Q oracle |
| `delta.json` | The 218 explicit decisions, including original and proposed rows, raw Blender metadata and native evidence |

Each evidence record identifies a path, exact line, nearby text and file SHA-256. The second locator points to related test code in 205 cases, a probe in one and a documented scope in 12. A related test may cover only a prerequisite or a neighboring case. The generator does not run it. For gaps the source may show the closest supported feature. Inspect its boundary before designing the missing operation. To compare a candidate and a gap directly, run this from the same shell.

```sh
python3 - "$out/delta.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    rows = json.load(f)["rows"]
for key in ["node:GeometryNodeRealizeInstances", "socket:GeometryNodeRealizeInstances.in.Depth"]:
    print(key, json.dumps(rows[key], indent=2))
PY
```

## Boundaries worth retesting

| Area | Route to exercise | Remaining question |
| --- | --- | --- |
| Motion and files | Export a constrained path to GLB or USD and read it independently | Does the correct parent basis survive, and are unrepresentable channels rejected? |
| Evaluation and geometry | Invalidate a linked mesh, inspect its triangulated corners, mirror it and undo with two documents open | Does a second document keep its own revision, selection and frame? |
| Modeling and fields | Project a lattice cage, evaluate seeded scatter, then realize a range | A range cannot express recursive depth or a minimum distance between points. |
| Materials and sculpt | Paint named UV layers, test a glass closure and reshape a retained sculpt | A fixed closure list excludes ray portals. Creating levels does not establish extending an existing sculpt. |
| Rigging and rendering | Mirror a rig branch, retime strips and inspect linear EXR channels | Bone creation alone does not establish endpoint extrusion. Fixed passes leave shader-defined AOVs unresolved. |
| Jobs and simulation | Relink a composite, interrupt a shot, change a collider and resume | Recheck temporal dependencies. A liquid cache does not establish a separate turbulence bake. |
| Tracking and finishing | Solve a surveyed camera, overlay strokes and split audio-linked media | Verify unsurveyed reconstruction, nested strip phase and drift. OTIO remains open. |
| Exchange and libraries | Resync native links and compare a static mesh in another application | A first-sample Alembic mesh lacks animated geometry. SVG triangle projection cannot preserve drawing layers. |
| Scripting and migration | Review a scoped command, convert a supported Blender project and edit a sibling copy | JSON transactions do not run arbitrary Blender Python. Updating existing controls cannot serialize an arbitrary native project to Blender. |

Keep the P00 lock and review fixed. When deliberately revising this overlay, review each changed ID, boundary and locator, then refresh only `Fixtures/Parity/Catalogue/p15/review.sha256` with `catalogue.digest(inventory_delta.read_review())`. Re-run both the tests and generator. Preserve earlier evidence when source digests change. [Q01](../specs/BLENDER_PARITY_ACCEPTANCE.md) still needs human workflow review and reference-version reconciliation. The option matrix, independent results, timings and hardware campaign remain separate.

## Follow-up after P16

The optional [follow-up review](../Fixtures/Parity/Catalogue/followup.json) revisits individual gaps with a preserved Q assignment, an implementation locator, a native test locator and remaining limits. The original review and its checksum are unchanged. Run the same command with `--followup` and a new output directory. Pass `--followup` again when verifying those outputs.

| Assignment | New candidate workflows | Scope |
| --- | --- | --- |
| Q03 | [Child Of](PARITY_CHILD_OF.md) | World-space objects with inverse binding and animated influence |
| Q13, Q14 | [Point spacing and realization depth](PARITY_GEOMETRY_SOCKETS.md) | Scalar inputs, seeded candidates and ordered placement ranges |
| Q16 | [Ray portals](PARITY_RAY_PORTAL.md) | Redirect CPU and Metal paths, including chained crossings |
| Q17, Q18 | [Sculpt subdivision and empty grooms](PARITY_BRUSH_OPERATORS.md) | Existing detail preservation, root planting and batch append |
| Q19 | [Bone extrusion](PARITY_ARMATURE_EXTRUDE.md) | Single head or tail, connected joint motion and editable roll |
| Q21 | [Named shader passes](PARITY_SHADER_AOV.md) | Per-sample color and scalar outputs on CPU and Metal |
| Q23 | [Guided denoise](PARITY_COMPOSITOR.md#denoise-a-render) | Spatial CPU and Metal filters on linear passes |
| Q26 | [Gas detail](PARITY_GAS_DETAIL.md) | Bake a separate advected field from cached base data |
| Q29 | [Project Settings](PARITY_PROJECT.md) | Configure project-relative library folders and imports |
| Q30 | [Motion capture](PARITY_MOTION_CAPTURE.md) | BVH read and write |
| Q30 | [Editorial interchange](PARITY_OTIO.md) | Flat timeline read and write |
| Q30 | [Vector drawing exchange](PARITY_DRAWING_VECTORS.md) | SVG read and write, multi-page PDF export |
| Q30 | [Collection export](PARITY_COLLECTION_EXPORT.md) | Atomic export batches for five profiles |
| Q30 | [SVG curves](PARITY_SVG_CURVES.md) | Editable path handles and restricted paint |
| Q30 | [Gaussian splats](PARITY_SPLATS.md) | Read SPZ and inspect the source separately from the scene mesh |
| Q30 | [Draco](PARITY_EXCHANGE.md) | Compressed glTF and GLB using a sequential codec |
| Q31 | [Console](PARITY_AUTOMATION.md) and [Text Editor](PARITY_TEXT.md) | Edit, review and apply a bounded subset of Python from console input, stored text or a local file |
| Q32 | [New Blender scenes](PARITY_BLEND.md) | Editable geometry and one object transform timeline with explicit loss review |
| Q32 | [Relative remap](PARITY_BLEND.md) | Move supported Blender copies while preserving asset resolution |
| Q33 | [Split areas](PARITY_KEYBOARD.md#split-and-rejoin-a-workspace) | Switch editors and return focus to the viewport |
| Q33 | [Info & Reports](PARITY_INFO_REPORTS.md) | Session history, diagnostic filters and scoped replay |

Each of the initial 31 gaps now has a scoped candidate, bringing this sample to 218 candidates with **17,994 IDs still unreviewed**. The new routes have significant limits. For instance, the console can build the [Pendulum model](milestones/Pendulum.py), but arbitrary Python extensions and layered rig animation in newly authored Blender files remain unsupported. A candidate still requires its own comparison, quality, performance and artist review. The inventory tool runs no application checks and awards no qualifications.
