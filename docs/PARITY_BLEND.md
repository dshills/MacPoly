# Blender 5.3 project migration

This profile covers the 64-bit little-endian Blender 5.3 block layout 01 observed in build `02f0899d78e3`. The reader checks the file header, block lengths, schema digest, SDNA field sizes and scoped address references. Unknown layouts and versions stop with an explicit diagnostic. MacPoly uses no Blender runtime or Python code for this route.

Choose **Inspect Blender Project** to examine the first 1,000 resources and any known conversion losses. The original stays read-only. Save a separate native document or edit one of the first 2,000 supported controls in a sibling or explicitly remapped Blender copy. The CLI reports the complete inventory within the file budget and accepts multiple changes at once. Relative links remain in the Blender copy, as do scripts and other unsupported content. Use an isolated Blender session with auto-execution disabled when inspecting an untrusted copy.

## Command line

```sh
macpoly blend inspect Stage.blend > stage-inventory.json
macpoly blend convert Stage.blend Stage.macpoly --accept-losses
macpoly blend convert Stage.blend WithRig.macpoly --accept-losses --library-root .
macpoly blend edit Stage.blend changes.json Stage-variation.blend
```

Convert to a fresh `.macpoly` package. Omit `--accept-losses` for a conversion that refuses declared losses. Inspection never resolves external links. Explicit `--library-root` allows direct relative Blender libraries within that directory, solely to copy matching armature rest data. The desktop conversion leaves links unresolved. A missing file, symlink, absolute library path or path outside the chosen root aborts the authorized conversion.

For copy edits, use the exact `sourceSHA256` and control paths returned by inspection. This example corresponds to the Q32 generated project.

```json
{
  "sourceSHA256": "<replace with the inspected digest>",
  "values": {
    "OBController/modifier/Refine/levels": 2,
    "OBController/modifier/Refine/renderLevels": 2,
    "ACTravel/location[0]@11.0": 5,
    "NTSignal/node/Drive/value": 0.75,
    "SCAlternate/frameEnd": 55
  }
}
```

Copy edits use Blender's axes and units. The scalar inventory covers object and pose-channel locations and scales, viewport and render subdivision levels, scene end frames, action curve key values and Shader Value node outputs. Moving a curve key vertically moves both handles by the same amount. Every write requires an unchanged source digest, a fresh destination, finite values in range and distinct typed data ranges. Reopening verifies resource identities and all control values before exclusive publication. An existing destination or stale plan fails. Copy output is uncompressed. It preserves unrelated decoded bytes in place. It cannot add or remove blocks, replace topology or serialize an arbitrary new Blender project.

## Copy to another folder

Choose **Inspect Blender Project → Save Blender Copy** and enable **Remap relative links in a project directory**. Pick a real directory containing the source, new destination and all referenced files. Leave the number field empty to copy without a control edit. The project root authorizes checking file locations. MacPoly does not import external file contents, copy assets or remove the source during this operation.

The CLI accepts the same option on `blend edit`. Use the digest from `inspect` in the changes file. An empty `values` object is allowed with remapping. Without this flag, edits still require a new sibling filename and at least one control change.

```sh
macpoly blend inspect Project/Author/Stage.blend
macpoly blend edit Project/Author/Stage.blend changes.json Project/Review/Take.blend --relative-remap Project
```

The returned inventory includes `remappedPaths` entries with the resource ID and its `before` and `after` paths. For example, `//assets/Grain.png` becomes `//../Author/assets/Grain.png`. Percent signs are literal. MacPoly restricts edits to the 1,024-byte SDNA path fields of local single-file images and direct Blender libraries. It zeroes unused bytes in those fields. Bare scene render and bake output defaults (`//`) stay unchanged. Before exclusive publication it parses the result and verifies both paths against the original target under the authorized directory.

The profile accepts up to 4,096 direct references and 128 components per path. Use local Blender-relative links. Missing files, symbolic links, root escapes, overlong names, absolute or network references, packed data, multiview or tiled images and unclassified `//` markers can block remapping. This conservative check can also reject an unrelated marker in text or binary data. Use a sibling copy in those cases. Indirect dependencies inside referenced libraries and filenames synthesized by scripts are outside this check. External files can still change after verification. Keep auto-execution disabled when opening untrusted copies.

Reproduce the two-folder check with Blender 5.3.1 and the Release CLI.

```sh
python3 Scripts/Parity/blend_remap.py --output .build/parity/blend-remap.json
```

The Q32 probe starts with a Blender-authored project. An independent Blender process saves an oracle copy with `relative_remap=True` and another reopens the original, oracle, native copy, edited Zstandard-source copy and return trip. Build `6dba84d904e6` reported matching paths, 4×4 image pixels, linked rig, action and inert script. The edited scene end frame changed from 40 to 55. The plain copy changed only the two path fields. Seventeen refusals including stale plans, existing destinations and unknown output links preserved the destination state. These checks cover the supported references only.

## Conversion coverage

| Area | Native conversion | Open limits |
| --- | --- | --- |
| Storage | Uncompressed, gzip and Zstandard. | 256 MiB source, 512 MiB expanded, 500,000 blocks, 250,000 controls. Copy output must fit the 256 MiB reader budget. |
| Objects | Shared mesh data, local XYZ or quaternion transforms, supported parent inverses, metres, right-handed Y up | Shear, delta transforms, linked object hierarchies and unsupported rotations can block conversion. |
| Meshes | Direct position and polygon arrays, material slots, up to eight UV sets, live Catmull–Clark levels 0–6 | Unsupported topology, attributes, subdivision limit-surface settings and other stacks require review. MacPoly caps viewport levels at render levels. |
| Scenes | Active scene, names and shared object membership grouped into native collections | Per-scene frame ranges, layer restrictions and original nested collection structure remain in Blender. |
| Materials | Viewport factors, direct Principled base color, metallic, roughness, opacity and simple scalar value groups | Other nodes, textures and closure channels stay in Blender. Native groups are local to their material. |
| Motion | Single-layer, single-slot root location and scale curves at integral fps. Preserves constant, linear and weighted cubic controls. | Rotation channels, NLA, drivers, constraints and multi-slot actions stay in Blender. |
| Rigs | Rest hierarchy, bind transforms, direct authorized linked armatures and four strongest normalized vertex weights | Rig poses, constraints, masks and live external resync stay in Blender. Binding assumes aligned armature and mesh space. |
| Bundled scripts | Text stays inert on import. Native conversion preserves local embedded text as [document blocks](PARITY_TEXT.md). It ignores module flags and never resolves external script paths. | No Python execution or third-party add-on compatibility is inferred. |

## Native Zstandard decoding

The application and command line link the decompression-only C implementation of [Zstandard 1.6.0](https://github.com/meta/zstd/tree/v1.6.0) through PolyGeometry. No library lookup, runtime package manager or external converter is required. The sizing pass checks up to 4,096 frames, including Blender's skippable seek table, before allocating the exact output size. Unknown expansion sizes, excessive declared sizes, incomplete frames, invalid checksums and trailing junk fail closed. Copy edits always use the digest of the original packed file and write a separate uncompressed file.

The vendored file is the unchanged single-file decoder generated from the upstream tag, renamed to `Sources/PolyGeometry/src/vendor/zstd/zstddeclib.h` for inclusion by `pg_zstd.c`. Its SHA-256 is `4cfed1bbf0c884e2974c6a1229f22f9ed9e9181254bae6208e3844c579437b6c`. To reproduce in an empty scratch directory, use the following commands.

```sh
curl -fL -o zstd.tar.gz https://github.com/meta/zstd/archive/refs/tags/v1.6.0.tar.gz
echo '289bb207935e5b4f241239f9832e665fa6b9636c3f87f479e125371e13842b8e  zstd.tar.gz' | shasum -a 256 --check
tar -xzf zstd.tar.gz
cd zstd-1.6.0/build/single_file_libs
python3 combine.py -r ../../lib -x legacy/zstd_legacy.h -o zstddeclib.c zstddeclib-in.c
shasum -a 256 zstddeclib.c
```

## Independent verification

```sh
python3 Scripts/Parity/migration.py --output .build/parity/migration.json
```

The independent test author creates local linked rig data, two scenes sharing one mesh, a live subdivision modifier, an action, a connected shader group and an embedded script with an execution marker. Only the test author and external reader run Blender. Native commands run with no executable search path. The test compares compressed and plain inventories, edits a compressed source, verifies its digest is unchanged and reopens the sibling. It also simulates broken references, symlink substitution, malformed archives, stale plans, unknown controls, existing destinations and unapproved losses.

| Measurement | Original | MacPoly copy | Blender re-edit |
| --- | ---: | ---: | ---: |
| Native cage vertices | 8 | 8 | 8 |
| Evaluated vertices in both apps | 26 | 98 | 386 |
| End translation in metres | 2 | 5 | 5 |
| Group-driven roughness | 0.25 | 0.75 | 0.375 |
| Alternate Blender scene end | 40 | 55 | 55 |

The merged native probe preserved the source, edited eight bytes in the decoded sibling copy, kept one linked joint and two shared scenes, and showed at most 1.41 × 10⁻⁷ m translation discrepancy across five samples per project. No script marker appeared. The bundled decoder also read the P00 rig fixture with 120 joints and 80,000 weighted vertices. The fixture is synthetic. A production migration, broader graph and rig editing, a clean machine without Blender, and additional version layouts remain unqualified.


## Zstandard license

MacPoly redistributes the upstream decoder under BSD-3-Clause. The following notice from the upstream LICENSE file is also retained in linked executables.

```text
BSD License

For Zstandard software

Copyright (c) Meta Platforms, Inc. and affiliates. All rights reserved.

Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the following conditions are met:

 * Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

 * Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

 * Neither the name Facebook, nor Meta, nor the names of its contributors may
   be used to endorse or promote products derived from this software without
   specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR
ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```
