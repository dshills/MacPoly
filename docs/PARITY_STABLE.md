# Blender 5.3.1 reference review

Two clean factory captures of the macOS ARM64 build `6dba84d904e6` matched byte for byte.
The [official release directory](https://download.blender.org/release/Blender5.3/) lists
`blender-5.3.1-macos-arm64.dmg`. The archived [checksum list](https://download.blender.org/release/Blender5.3/blender-5.3.1.sha256)
gives SHA-256 `06033f8b57a87dc29cd93ad0046cb9b8aabfdcc7f03414bf31d652670da7288f`.
The [review fixture](../Fixtures/Parity/Catalogue/stable-5.3.1.json) pins the capture separately.
The P00 reference stays at 5.3.0 build `02f0899d78e3`. Both inventories contain 18,212 IDs.

**All 21 differences are unverified.** One option appeared, one disappeared and 19 entries
changed. No MacPoly behavior tests ran in this comparison. Positive, negative, round-trip,
timing, editor walk and artist review remain pending for every affected ID. Recheck dependent
workflows before carrying evidence to this build. The Q01 manual reconciliation remains open.

| Primary and related checks | Evidence from the two inventories |
|---|---|
| P05 Q12 and P16 Q33, collections | `outliner.collection_new` changes `nested` from false to true and adds `rename` defaulting to true. The old Outliner keymap had C without overrides and Shift+C with `nested=true`. The new capture lists only C with `rename=false` for this action. |
| P14 Q30 and P13 Q28, timeline interchange | `wm.otio_import.relative_path` previously defaulted to true. The option is absent in 5.3.1. Actual media resolution after relocation still needs testing. |
| P07 Q16 and P10 Q21, shader links | The disabled `LightIndex` input, default 0, moves from position 0 to 7 on Light Accumulation, 3 on Light Evaluation, 2 on Shadow Raycast and 1 on Vector Transform. Each intervening input moves one slot earlier. All 17 socket records retain their other fields. Reopen links by stable ID and inspect rendered patches. |

## Replay

Use a previously captured P00 reference and a verified 5.3.1 executable. Use a new directory
for each run. A changed reference makes `catalogue.py diff` exit with status 1 by design.

```sh
python3 Scripts/Parity/stable_review_tests.py
python3 Scripts/Parity/catalogue.py capture --blender "$BLENDER_531" --out "$RUN/a"
python3 Scripts/Parity/catalogue.py capture --blender "$BLENDER_531" --out "$RUN/b"
python3 Scripts/Parity/catalogue.py diff "$P00/reference.json" "$RUN/a/reference.json" > "$RUN/diff.json" || test "$?" = 1
python3 Scripts/Parity/stable_review.py "$P00/reference.json" "$RUN/a/reference.json" "$RUN/b/reference.json" --diff "$RUN/diff.json" --out "$RUN/review"
```

Replace `--out` with `--verify` to replay against archived results. The report includes the complete
before and after records, owners, related tests and planned checks. A null record indicates
absence in that capture. The script verifies the input captures and diff. Verify the downloaded
binary and its signature separately before capture.

## Follow-up probes

[OpenTimelineIO cuts](PARITY_OTIO.md) tests the changed relative-path option on both builds with a moved timeline, space in a media filename, trimmed picture and sound, and native readback of the Blender export. [BVH motion capture](PARITY_MOTION_CAPTURE.md) checks both builds on the same set of endpoint and orientation samples. These limited profiles do not change the historical factory comparison.
