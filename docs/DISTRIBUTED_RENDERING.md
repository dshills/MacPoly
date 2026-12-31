# Render Network on Mac

Use a trusted LAN to move whole source shots to Metal Macs and Linux CUDA/OptiX workers. The editing Mac evaluates a frozen copy, checks every frame and finishes the returned linear images. It writes the only output generation. You can close the document while its helper runs.

**Pilot scope.** Use a perspective camera with pinhole focus, opaque default materials with base color or an ordinary base-color map, triangle geometry, standard shadow-casting point lights and a constant studio or transparent background with zero sky intensity. Select the Realistic path tracer. Turn off denoising, glow, shutter, depth of field, bounce clamping, extra passes, drawing and project compositing. Unsupported scenes fail review. [Shading details](DISTRIBUTED_SHADING.md) explain the supported equations.

## Set up a trusted worker

1. Build the MacPoly and MacPolyCLI targets. The coordinator looks for Python 3 with TLS 1.3 at `/opt/homebrew/bin/python3` or `/usr/local/bin/python3`. Keep `transfer.py` beside a standalone CLI. The app bundles its own copy.
2. On each worker follow the [Metal or Linux RTX worker instructions](../Workers/Metal/README.md). Use the CLI SHA-256 as the build identifier. Exchange public certificates only. Keep both private keys on their original machines. Check both fingerprints with the owners.
3. On the coordinator create a private `pair.json` for each worker. Enter the ID, build and port shown by that worker. The three file paths are absolute paths **on the coordinator**. The peer path names the worker's public certificate. Use `"backend":"cudaOptix"` for Linux. Omitting the backend selects Metal. Linux requires a [portable CUDA build](../Workers/Portable/README.md) that passes its startup render. Use at most 16 point lights and equal dimensions for mapped textures on RTX. For UHD or larger (at least 8,294,400 pixels), select at least **four samples** on an RTX worker reporting `tracerRevision: 2`. Use the matching worker adapter, renderer and coordinator. Pair the new executable by its SHA-256 and review the job again. Older RTX workers without the revision still require 64 samples. The coordinator rejects lower counts before sending assets and leaves Metal sampling unchanged. See the [measured cases](DISTRIBUTED_PROOF.md) for coverage and cost.

```json
{
  "id": "mini", "build": "replace-with-worker-build", "host": "mini.local", "port": 49500,
  "cert": "/Users/me/Render/local.pem", "key": "/Users/me/Render/local.key",
  "peer": "/Users/me/Render/mini.pem"
}
```

4. Open **Render → Render Several Shots → Render Network → Pair Worker…**. Choose that file, compare its fingerprint and confirm. This makes a live authenticated identity check. Keep the credential files in place. Use **Revoke** before changing a pairing. Revocation cancels outstanding work on that pairing. Previously transferred bytes may remain on a disconnected worker.

Workers are opt-in foreground processes. Stop a worker with Control-C when finished. Cache size and the bind address are startup options. There is no auto-discovery, background installation or automatic switch to a different backend.

## Submit a shot list

Save a [shot list and source](PARITY_DELIVERY.md) in a fresh folder. Use **Make a Shot List → Save Shot List…**, MCP `deliver_shots` with action `create`, or the corresponding script method. Keep the saved copy unchanged.

| In Render Network | MCP tool | Python method on `scene.tools` |
| --- | --- | --- |
| Refresh | `render_workers` with action `list` | `render_workers(action="list")` |
| Select devices and Check Job… | `render_dispatch` with action `check` | `render_dispatch(action="check", **job)` |
| Queue Job | `render_dispatch` with action `submit` | `render_dispatch(action="submit", review_id=review, **job)` |
| Network Queue | `render_jobs` with action `list` or `status` | `render_jobs(action="status", job_id=key, path=path)` |
| Pause, Resume or Cancel | `render_jobs` with action `pause`, `resume` or `cancel` | `render_jobs(action=operation, job_id=key, path=path)` |

For independent shots the panel assigns workers in sorted ID order, wrapping around. Each shot stays on one worker. The review lists assignments, assets, cold upload cost, raw return size and a review ID bound to the source, job folder and worker selection. Checking contacts the selected workers for metadata. No scene is sent at this step.

**Automation permission.** In the panel check the exact same file and devices, then choose **Allow Once → MCP** or **Script**. A grant lasts ten minutes and permits one submission by that client type. A review ID alone grants no access. Automation cannot confirm trust or grant itself permission. A clean script session requires `tools.run` and folder access. Preview, confined or staged-edit sessions are refused. A submitted job is an external operation. Document undo and later script errors do not cancel it.

For MCP use `tools_find` and `tools_run` or call `render_dispatch` directly. Send these arguments for a check.

```json
{"action":"check","path":"/Users/me/ShotList/job.json","workerIDs":["mini","pro"],"mode":"pool","backend":"metal"}
```

Repeat with `"action":"submit"`, adding the returned `reviewID` and optionally a unique `submissionID`. Reuse the same submission ID only for an exact retry. To inspect the queue call `render_jobs` with `{"action":"status","jobID":"…"}`. Use `single` with one ID for a single worker. Select `backend` to match the paired workers. Use `metal`, `cudaOptix` or `mixed`. For example, select a Mac and an RTX worker in the panel, pass `"workerIDs":["mini","rtx"],"mode":"pool","backend":"mixed"` in MCP or use `worker_ids=["mini","rtx"], mode="pool", backend="mixed"` in Python. Review both `assignment` and `backends` before submitting. A mixed pool needs enough independent shots to use both backends. Retries keep the reviewed worker, certificate, build and backend. Local tracing is excluded.

For Python use a saved job already approved for scripting. The same three methods are available through generated TypeScript, Go, Rust, C and C++ bindings.

```python
import macpoly

path = "/Users/me/ShotList/job.json"
with macpoly.script("Render the reviewed list", needs=["tools.run"]) as scene:
    job = dict(path=path, worker_ids=["mini", "pro"], mode="pool", backend="metal")
    review = scene.tools.render_dispatch(action="check", **job)["reviewID"]
    result = scene.tools.render_dispatch(action="submit", review_id=review, **job)
    print(scene.tools.render_jobs(action="status", job_id=result["jobID"], path=path).result)
```

## Film transfer

Update the worker script and rebuild the app or CLI to use [streamed film returns](../Workers/Metal/README.md#film-downloads). The panel, MCP and scripts use the same coordinator. Streaming is automatic. Each opaque frame sends 12 bytes per pixel and restores the original 16 bytes before verification. Frames with any other alpha value send all 16 bytes. Either older endpoint keeps the original chunked path.

To measure a trusted worker, choose an approved synthetic package containing `scene.json` and `blobs/`. This command sends the package, renders once and downloads that same film repeatedly. Use a known RGBA SHA-256 from that renderer when available. Run one worker at a time.

```sh
python3 -B Scripts/Distributed/benchmark-transfer.py --config "$PAIR" \
  --cli .build/DistributedDD/Build/Products/Debug/macpoly --package "$PACKAGE" \
  --runs 4 --expected-sha256 "$FILM_SHA256"
```

The benchmark warms each path once, alternates which goes first and reports JSON. Timing includes TLS, reconstruction, SHA-256, disk write and sync. It excludes upload, tracing, ready-state inspection and the independent byte comparison. See the [hardware report](DISTRIBUTED_PROOF.md) for measured results.

## Recovery and limits

Pause drains current frames. Cancel stops new work and retains accepted films. Resume verifies the frozen input and receipts. If a worker disappears, the job may wait or exhaust three attempts. Restore the same worker, then resume. If GPU memory runs out, free memory on that device, check any configured allocation limit and explicitly resume. Changing the renderer build requires a new review and generation. If a helper stops unexpectedly, reopen the queue and resume. A reused process ID can delay detection. A completed generation contains the images, optional movies, matching receipt files and `delivery.json`. The sibling hidden `.<generation>.distributed` journal holds raw films and attempts. Budget 16 bytes per pixel per frame for those films in addition to final files. Keep both folders during recovery.

The coordinator uses a private per-user spool in Application Support under MacPoly/Render Network. Jobs are scoped to native, MCP or script access. Automation clients of the same type share that scope. Trust administration stays with the native operator and worker configuration stays on the worker. Remote worker administration, per-connection grants, an integrated worker installer and per-frame timing views are open. To render locally, make a fresh generation and use **Render a List…**. Never continue a distributed generation with the local runner.

## Reproduce the checks

From the repository root with Xcode and a TLS 1.3 Python, build the Debug CLI and run the isolated SwiftUI, MCP and generated Python comparison. The script creates its own small two-shot job and loopback certificates, launches a temporary worker and checks each PNG byte for byte. Its SwiftUI test replaces the system file chooser with a fixed fixture selection. It exercises real controls inside a private window.

```sh
xcodebuild -project MacPoly.xcodeproj -scheme MacPolyCLI -configuration Debug \
  -derivedDataPath .build/DistributedDD -destination 'platform=macOS,arch=arm64' build
Scripts/Distributed/check-studio.sh .build/DistributedDD/Build/Products/Debug
Scripts/Distributed/check-contract.sh
```

Append `--rtx /absolute/path/to/pair.json` to the studio check to run on a paired Linux test worker. Add `--mixed` to split separate shots with the temporary Metal worker. For a single revision 2 RTX worker, add `--uhd` to test four-sample 3840 × 2160 delivery and three-sample refusal. These checks send the generated synthetic scene to the selected worker. The UHD check renders four frames through each entry point and requires several GiB of scratch space.

For a hardware run use [ProofScene.swift](../Scripts/Distributed/ProofScene.swift) with its default 24 frames per shot. The explicit operator CLI accepts the following command sequence. Inspect the review before copying its ID. For interrupted runs use `resume` with the same arguments.

```sh
macpoly distributed check "$JOB" "$(command -v python3)" "$PWD/Scripts/Distributed/transfer.py" mini.json pro.json
macpoly distributed run "$JOB" "$(command -v python3)" "$PWD/Scripts/Distributed/transfer.py" "$REVIEW" mini.json pro.json
```

See the [hardware report](DISTRIBUTED_PROOF.md) for measured results and open qualification gates.

### Compare local delivery with three workers

Use the default two-shot synthetic fixture produced by [ProofScene.swift](../Scripts/Distributed/ProofScene.swift). The benchmark sends the synthetic scene to the paired machines. Run with two available Metal workers and one CUDA/OptiX worker. Supply their private pairing files on the coordinator. Choose a fresh output directory on a disk with a few GiB free. The example assumes the Debug CLI from the preceding build.

```sh
products="$PWD/.build/DistributedDD/Build/Products/Debug"
work="$(mktemp -d "$PWD/.build/pool.XXXXXXXX")"
swiftc -swift-version 6 -target arm64-apple-macos15.0 \
  -module-cache-path "$work/cache" -I "$products" -I Sources/PolyGeometry/include \
  -L "$products" -lPolyJobs -lPolyStorage -lPolyExchange -lPolyMetal \
  -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Distributed/ProofScene.swift -o "$work/fixture"
job="$("$work/fixture" "$work")"
python3 -IB Scripts/Distributed/benchmark-pool.py --fixture "$(dirname "$job")" \
  --cli "$products/macpoly" --pairs "$MINI" "$PRO" "$RTX" --output "$work/results"
for trial in "$work/results"/trial-*; do
  python3 -IB Scripts/Distributed/check-pool-delivery.py "$trial/local" "$trial/pool" \
    --report "$trial/metrics.json" || exit 1
done
```

The benchmark splits the moving shot at its camera change so each worker receives a separate shot. Each pair gets identical input copies and fresh output folders. Four pairs alternate running local or pool first. The pool timer includes the separate assignment review. The run also samples the coordinator journal every 50 ms for overlapping attempts on all three workers. This demonstrates concurrent assignments without measuring GPU kernel overlap.

Use `--hd --frames 4 --runs 2` for 1080p or `--samples 64 --runs 2` for a higher sample budget. The default 16 samples avoid a difference in adaptive sampling above 16. See [hardware results](DISTRIBUTED_PROOF.md) before extrapolating to a different job.

The independent checker requires FFmpeg and FFprobe. It verifies input bytes, job and film receipts, PNGs, movie timing and published hashes. It measures decoded RGB differences and rejects a frame-to-frame change in the difference above one 8-bit code value RMS, including across cuts. These display measurements complement the separate linear film comparisons. Inspect `local.resetTrials` in `timings.json` and the individual `local/run.json` warnings. Successful publication can include a GPU retry. The linear comparison below also records local replay process IDs for correlation with system logs.

For the independent linear comparison, run the following after the delivery checker. The script re-exports each verified scene and uses local fixed-budget Metal replay. It checks the scene digest and compares the returned pre-display film with this separate control using the existing cross-device frame and region gates. The extra renders are outside the benchmark.

```sh
trial="$work/results/trial-1"
python3 -B Scripts/Distributed/check-pool-films.py "$trial" \
  --cli "$products/macpoly" --report "$trial/linear.json"
```

Use the current local CLI for this check. On a graphics reset during
`distributed replay`, it prints `RENDER_GRAPHICS_RESET` on stderr and keeps
the film receipt on stdout. The report records the local process in
`replayPID` and counts its reset notices in `replayResets`. Even if every
`numeric_pass` is true, the checker writes the report and exits 1 if a
replay needed recovery. Older CLIs can recover silently.
