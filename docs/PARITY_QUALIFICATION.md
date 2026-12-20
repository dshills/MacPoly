# Offline release qualification

`Scripts/Parity/qualification.py` evaluates a frozen archive against the [acceptance protocol](../specs/BLENDER_PARITY_ACCEPTANCE.md). It reads files and emits JSON on stdout. It never runs archived applications, rewrites references, signs results, installs dependencies or fetches the current Blender release.

## Invocation

Run from a trusted checkout with Python 3 and the local OpenSSH verifier. Keep the trust list, approved hashes and current stable Blender build ID outside the archive. Obtain those values from the separate release approval and preregistration records.

```sh
python3 Scripts/Parity/qualification_tests.py -v
python3 Scripts/Parity/qualification.py "$ARCHIVE" > "$REPORT"
python3 Scripts/Parity/qualification.py "$ARCHIVE" \
  --candidate-sha256 "$FROZEN_CANDIDATE_SHA256" \
  --stable-build "$CURRENT_BLENDER_BUILD_ID" \
  --plan-sha256 "$PREREGISTRATION_SHA256" \
  --allowed-signers "$REVIEWER_TRUST_FILE" > "$REPORT"
```

Use a report path outside the archive. The first verifier command is useful during collection. It cannot qualify a release. Inspect `gates`, `timing` and the exit status. Exit 0 means qualified, 1 indicates a required failure, 2 flags malformed or inconsistent evidence, and 3 means unverified. Invalid evidence takes precedence. A confirmed failure outranks missing observations. An unverified or failed gate blocks the full claim. The verifier prints up to 16 examples per missing or failure list for each gate and preserves the total missing count.

## Archive identity

Use UTF-8 JSON, unique keys, finite numbers, timezone-aware ISO dates, lowercase SHA-256 hex digests and exact archive-relative paths. Paths cannot contain symlinks, parent traversal, aliases or backslashes. Every registered file must be nonempty. Files in the candidate index and the evidence index occupy distinct paths. Candidate assets can be reused by referring to their registered paths. Hash entire file bytes, including newlines. For an inline object digest only, use SHA-256 of Python `json.dumps(value, ensure_ascii=True, sort_keys=True, separators=(",",":"), allow_nan=False).encode()`.

Place `candidate.json` at the archive root. This abbreviated example shows the shape. Replace all ellipses, include every named artifact in `files`, and record actual build identities.

```json
{
  "schema": 1,
  "version": "...",
  "build": "...",
  "created": "2026-12-20T00:00:00Z",
  "commit": "...",
  "dirty": false,
  "configuration": "Release",
  "products": {"app": "products/MacPoly", "cli": "products/macpoly-cli"},
  "references": {
    "pinned": {"version": "5.3.0", "build": "02f0899d78e3", "binary": "ref/blender", "inventory": "ref/initial.json"},
    "stable": {"version": "...", "build": "...", "binary": "ref/current", "inventory": "ref/stable.json"}
  },
  "files": {"products/MacPoly": "...", "products/macpoly-cli": "..."}
}
```

When the local freeze includes baseline/benchmark.json, the verifier checks its Release arm64 configuration, full-run mode, clean source commit, product version, build and exact app, helper and CLI digests. The embedded CLI must match the standalone CLI. The archived app property list must match the frozen product version and build. A verified local benchmark establishes identity only. Paired performance and presentation remain separate gates.

Reference inventories are the raw catalogue captures with `platform`, `version`, `build` and `entries`. The original snapshot must match the P00 canonical digest. The current build must match the externally supplied build ID. A missing reference stays unverified. A declared but corrupted, missing or stale artifact is invalid. Candidate-only collections remain usable for diagnosis.

## Preregistration and evidence

Keep `evidence.json` at the root. Supply `schema` 1, `candidateSHA256`, `published`, `files` (the evidence path-to-hash map), `plan` (a registered file path), `results` (case ID to registered result file), `reports` (the verifier's REPORTS keys to distinct artifact paths), `reviews` and `blockers`. Explicitly supply an empty blocker list only after reviewing the issue register. For each blocker include `id` and `status` equal to open or closed. Closed items require owner, affectedVersion, case IDs in cases, and firstFailure, change and fullRerun paths in artifacts. Independent replay must cover every closed blocker.

The plan stores schema 1, candidateSHA256, registered, machines, previousBinary, inventory and cases. Freeze it before any measured case. Supply the externally retained plan file digest at verification time. A plan assembled after results are known cannot establish preregistration. The current and previous product binaries must differ.

* Register separate floor and pro machines. Record distinct device IDs, chip, cpuCores, gpuCores, ramGiB, macOSMajor, osBuild, display, driver, toolchain, thermal, scale and refreshHz. The physical, ac, idle and isolated flags must be true. Set debugger and lowPower to false. Use drawable [1920,1080] at 60 Hz. Supply equivalence evidence for a newer Pro device.
* Map each reference role in inventory to a registered file keyed by the exact raw entry IDs. Each entry needs gate, requirement, owner and state. A mapped row needs an action and all registered tests in both tiers. A gap fails. An unreviewed or missing row remains open. An outside row requires reason platform-only and a published explanation. A team independently reviews exclusions.
* Cases are keyed by unique IDs. Include gate, machine, reference, kind, operation, owner, discipline, product, path, fixture, settings and parameters. The product identifies app or cli. The path identifies the implementation route. Fixture and settings name hashed members. Parameters is an object. Each Q case includes the matching B requirement. Use entry for each individual inventory record. Register separate tuples for every parameter and implementation path.
* Cover Q01–Q34 with positive, negative, roundtrip and timing cases for floor and pro against both pinned and stable references. Register T00–T22 with kind and reference native, using the gate ID as the operation. The demos gate uses delivery cases and both references. The walks gate uses observed cases with reference native. See DEMOS, WALKS, WORK and expected_matrix() in the verifier for the required operation keys. Report advertised extra configurations separately and withhold broader claims until separately verified.

Each result records id, candidateSHA256, binarySHA256, caseSHA256, fixtureSHA256, machineSHA256, started, ended, status and, for comparative tests, referenceSHA256. Machine and case digests cover the registered inline objects. Use failed or unverified with a reason, or complete with artifacts, checks and an integer errors count. A precomputed pass string carries no authority. Include observations, diagnostics, diff, candidate and trace paths, plus a reference path for comparative results. Consumer and observed tests require independentConsumer and signedObservation records where indicated in observed_result(). Checks include oracle, fidelity, editability, budget, outputs, native and complete. Q tests also require undo, redo, reload, revision and errorPath. Additional applicable criteria are enforced by that function and quality(). Store all original measurements and artifacts, including independent outputs, even when a gate uses normalized observations.

## Performance and review

Timing cases register mode, unit ms, pairs, seed, and fps where applicable. Supply fractional overhead and resolution, and raw blocks. Each block carries a unique ID, balanced randomized order MB or BM generated by orders(), freshProcess, reset, fixture and separate macpoly, blender and previous measurements. Each measurement stores fixture, settings, samples, completed, verifiedWork, errors, peakBytes and metalBytes. Use the protocol sample counts, warmups, measured boundaries and restart conditions in statistic(). Exclusions require a record and invalidated equal to external-interruption or capture-fault. Replace the whole pair. Keep previous-release regressionDisposition evidence when triggered.

The verifier recomputes 10,000 paired bootstrap resamples with seed 421, per-case latency and peak physical footprint decisions, absolute budgets and prior-release regressions. An exact cadence tie applies only to mutually deadline-sustaining traces. Original T20 needs a separate absolute block with all five runs and individual interaction measurements. W09 requires both artist cohorts, separate pilotMS, pilotReport and limitMS, counterbalancing, stable participant IDs, practice and eligibility records and each participant's intervention, usable, delivered, corrections and losses data. Pilot and qualification cohorts must be independently vetted.

### Sign-off

Use a separately managed trust file with one literal principal per distinct public key, in the format `principal ssh-ed25519 BASE64_PUBLIC_KEY`. Keep key files outside the archive. Reviewers first inspect the complete reports, affected domains, source inventories, genuine physical observations, outstanding exclusions and prior issues. Record distinct approval records under reviews. Each needs principal, role, approved and a unique record path. Require one release reviewer, at least one independent reviewer outside the implementation discipline and three individual visual reviewers. Independent reviewers supply discipline and a replayed map from case ID to rerun evidence covering each Q domain and prior blocker. Visual reviewers supply blind, randomized, observed case IDs and defects. Resolve reported defects and repeat review before promotion.

After all review records are included, freeze evidence.json. Each reviewer signs its exact bytes independently. With an existing authorized signing key, a reviewer can produce their detached signature this way.

```sh
ssh-keygen -Y sign -n macpoly-p16-v1 -f "$REVIEWER_PRIVATE_KEY" < "$ARCHIVE/evidence.json" > "$ARCHIVE/signatures/$PRINCIPAL.sig"
```

Create the signatures directory in advance. Signatures remain outside both file indices. Any change to the signed evidence invalidates the approvals. Check signer independence and qualification through a trusted process outside the bundle.

The verifier checks consistency, coverage and declared measurements. It cannot establish that a human actually performed a walkthrough, that a sensor was calibrated or that a rendered image was assessed honestly. These require independent observations and review of the archived raw artifacts. The public test controls generate temporary keys and a synthetic miniature inventory pin in memory to exercise the decision logic. They grant no product qualification. The release CLI has no alternate pin switch.
