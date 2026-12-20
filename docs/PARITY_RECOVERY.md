# Q34 local upgrade, rollback and recovery

The reader version in a package is independent of the application version. MacPoly 9.6.0 builds from different stages can have different reader capabilities. Keep the exact earlier executable, its digest, the original package and its referenced libraries and media together. Save copies before upgrading. Preserve the original folder layout for relative media references.

## Upgrade and return to an earlier build

1. With the project closed, duplicate its whole folder. Keep an immutable backup outside the working folder. Confirm the old build can open the backup's working copy.
2. Open the working copy with the new build. Use **Save Migrated Copy** when offered, or **Save Copy** for an already supported document. Choose another path. Inspect the result and reopen it before continuing.
3. Check the copy's `manifest.json`. The format still uses schema 1.0. The `minimumReaderVersion` and `requiredFeatures` fields identify the reader that can preserve this document. A recent writer can still save a document readable by 1.0.0 if it uses only baseline features.
4. For rollback, reopen an untouched duplicate of the pre-upgrade backup in the previous build. If a newer file requires unsupported features, retain it for use with the newer reader. Never remove feature declarations or lower the reader version by hand. A migrated copy preserves authoring features and does not provide automatic downgrade.

| Earliest reader | Additional features |
| --- | --- |
| 1.1.0 | Linked images |
| 1.2.0 | Extended modifiers |
| 1.3.0 | Geometry sources, surface modifiers, scene layout |
| 1.4.0 | Geometry fields |
| 1.5.0 | Surface layers and material programs |
| 1.6.0 | Multires sculpt and groom guides |
| 1.7.0 | Rig authoring, layered actions, property animation |
| 1.8.0 | Calibrated lighting and film color |
| 1.9.0 | Compositor graph |
| 1.10.0 | Drawing, tracking, sequencer |
| 1.11.0 | Asset libraries and version 2 sequences with per-strip framing |
| 1.12.0 | Child Of constraints, compositor denoising, empty groom layers, explicit connected joints and geometry socket extensions |

## Interrupted edits or damaged packages

Preserve the package and any existing recovery directory before attempting repairs. At startup, **Recover Unsaved Work** lists verified checkpoints and identifies fallback to an earlier one. Select **Open Recovered Copy**, review the revision and changed content, and save to a fresh destination. Check **Help → Crash Recovery Guide** for the application workflow. Recovery checkpoints are local and can be retired on clean close. If no verified checkpoint remains, restore a duplicate from backup. Keep the damaged source for investigation.

## Repeat the local probe

Use a trusted checkout with Xcode, XcodeGen 2.49.x and Python 3. Run from the repository root with a Release products folder built from that same checkout. The command uses the CLI in that folder and compiles the small recovery probe against its matching static libraries. For historical readers use captured executables with recorded SHA-256 digests. If those are unavailable, the following recipe builds **comparison** readers from local Git history. Rebuilds have distinct identities. Do not substitute them in an archived binary claim.

```sh
set -eu
mkdir -p .build
work="$(mktemp -d "$PWD/.build/q34.XXXXXX")"
build_reader() {
  floor="$1"
  revision="$2"
  src="$work/$floor"
  mkdir -p "$src"
  git archive "$revision" | tar -xf - -C "$src"
  (
    cd "$src"
    bash Scripts/bootstrap.sh
    xcodebuild build -project MacPoly.xcodeproj -scheme MacPoly \
      -configuration Release -derivedDataPath "$src/derived" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
    cp "$src/derived/Build/Products/Release/macpoly" "$work/reader-$floor"
  )
}
build_reader 1.0.0 a5a13452efacbe2484b048a027f92056e403ae5b
build_reader 1.8.0 a35fed3faa9afe76e4ed99dec5cd3f8a5c48a000
build_reader 1.9.0 c367b82c8f5d03ccebc4422dfdc287740e3d9578
build_reader 1.10.0 ffb9de280c06b976f86d150885cf4164d0338697

python3 -m unittest discover -s Scripts/Parity -p 'recovery_tests.py'
python3 Scripts/Parity/recovery.py \
  --products .build/DerivedData/Build/Products/Release \
  --reader "1.0.0=$work/reader-1.0.0" --reader "1.8.0=$work/reader-1.8.0" \
  --reader "1.9.0=$work/reader-1.9.0" --reader "1.10.0=$work/reader-1.10.0" \
  --output "$work/compatibility.json"
```

Use only trusted reader executables. The check verifies the configured application, build, helper, MCP, writer, schema and notices. For development, `--cli PATH --probe PATH` runs a standalone candidate and a separately compiled matching helper. This skips app and bundled-helper checks and marks the omission in the report. `--corpus PATH` selects a different checkout's Examples and docs/milestones directories.

All readers operate on private copies. The probe checks examples and milestone packages with each reader, verifies source digests and expected refusals, and records historical validation errors separately. It also creates an asset-library document and a provisional 0.9 fixture. For those and each milestone it saves a migrated copy, checks three revisions, damages only the newest private checkpoint and launches a separate process to verify fallback to revision 2. It saves the recovered draft under a new identity and checks CLI semantic hashes. Older readers that opened the source must see the same content after migration. A separate negative suite covers future schema and reader floors, unknown and hidden features, wrong digest, truncation and symlink substitution.

Archive the JSON, printed digest, source revision, reference binaries, candidate products, notices and corpus together. Compare replay outcomes by reader floor and package. Generated document UUIDs, timestamps and rebuild digests can differ. A nonzero exit reports candidate failures or missing evidence. A zero exit does not qualify a release. Review historical failures individually.

## Evidence limits

Two local development runs used the integrated P15 command sources with the joint-target validation correction. Both used four earlier reader executables and separately compiled recovery helpers. The candidate CLI and writer reported app version 9.6.0. The standalone CLI included both license texts. Five Python gate tests passed.

| Run | Candidate observations | Earlier reader observations |
| --- | --- | --- |
| First local matrix | All 72 examples, 12 P03–P13 milestones and two generated packages validated. All 86 source trees were unchanged. All 14 migration and recovery cases reopened revision 2 using a fresh manager in the same process. | 352 validations, 38 expected reader-floor refusals and 10 historical validation failures. |
| Separate-process replay | Alhambra, Interval, Cabin, Summit and the two generated packages passed. All five recovery cases survived process restart. All seven damaged or unsupported cases failed validation and migration without publishing output. | 26 validations and 18 expected reader-floor refusals. |

One observation is one CLI call. The totals include migrated copies and cannot be added across runs as distinct documents. Earlier validators reported missing objects for joint targets in ArticulatedRobot (four builds) and Medusa (three builds, original and copy). The corrected CLI resolves those targets against skeletons. The earlier validators' results remain recorded as failures. No hash differences were observed for earlier readers which validated both a source and its migrated copy.

**Older-reader limitation.** All four historical readers correctly rejected the true 1.11.0 linked package and six damage or incompatibility controls based on a 1.0.0 document. All four also accepted a deliberately altered linked package that falsely declared 1.0.0 and no required features. The current reader detected the inconsistency. An older reader validating such a modified manifest gives no assurance it preserves newer content. The probe records these results under `rejections.hiddenFeature.readers` and never saves the altered input with an older application.

This controlled fault tests persisted checkpoint discovery. It does not demonstrate crash durability under power loss, a user-interface recovery session, a signed or notarized distribution, clean-account installation, offline startup, or all original hardware gates. Those parts of B34 and Q34 remain open.

## Reader 1.12 follow-up

A local Release run including [Crossing](milestones/Crossing/Crossing.macpoly) checked 72 examples, 22 milestone projects and two generated fixtures. All 96 inputs validated with the candidate and remained byte-identical. All 24 migration and recovery exercises passed. The report digest was `f8aaf27ade4ce8e157fe486a3d856b881f26d2b996cefdb37dfcdd423180a5af`. Replay the command above with the additional `--reader 1.11.0=/path/to/P16/macpoly` argument.

Across originals and migrated copies the five historical binaries validated 510 reads, refused 74 higher minimum versions and produced 16 historical animation target failures on ArticulatedRobot, Medusa and CopperHill. Reader 1.11.0 reported none of the animation errors. It detected the stripped library declaration that earlier readers accepted. All five refused the intact 1.12.0 Crossing package before and after migration. This run predates the new geometry sockets and connected bones.
