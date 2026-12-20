# Simulation timelines

## Using the cache

Open **Inspector → Scene → Simulation Cache**. Choose a solver, frame, rate, substeps, time scale, disk quota and checkpoint interval. Frame zero is the initial state. **Bake Through Frame** verifies prior data and fills the range needed to reach the requested frame. **Read Frame** loads only a matching saved result. **Invalidate From Frame** removes the specified frame and everything later. **Clear Cache** removes generated timeline data for this document and solver.

Rigid bodies use visible top-level meshes. Select an active mesh for the other solid modes. The remaining visible top-level meshes are colliders. Hair needs a groom. An optional animated collider samples the active clip's local translation at each numbered frame, preserving the initial rotation and scale. The tether option anchors the active rigid body along positive X. **Apply Frame** commits the displayed step as one undoable document edit. Applying the result can change the starting conditions for a later bake.

Liquid and gas use a two-meter domain with a selectable grid resolution. **Add Surface** inserts the extracted mesh. **Export Volume** writes the selected sparse volume as a native `.mpvolume` file. The diagnostics and preview use the restored state.

In a geometry field editor, choose a simulation zone's field domain and **Bake Zone**. A bake advances the authored integer steps on a frozen input mesh or placement stream. Changing the program or input signature requires a fresh bake. Manual checkpoints remain available. The node editor limits each disk timeline to 128 MiB.

## Cache contract

One directory represents one timeline. The app uses the user's Caches directory under `MacPoly/Simulation/<document UUID>`. The operating system can reclaim it. These transient files are excluded from the authored document. API clients needing shared or archival storage can supply their own local directory and preserve the validated manifest together with its referenced chunks.

```swift
let solver = try FluidSimulation(settings: .tank(resolution: 16))
let cache = try SimulationCache(directory: directory, diskQuotaBytes: 512 << 20)
let timing = SimulationBakeOptions(fps: 24_000 / 1001.0, substeps: 2, checkpointInterval: 12)
let report = try cache.bake(solver, through: 240, options: timing)
let randomFrame = try cache.read(solver, frame: 120, options: timing)
```

- `SimulationIdentity` records a versioned solver, seed, topology and immutable settings. Clock options also participate in the timeline key. Solvers should serialize stable arrays for sets and dictionaries with non-string keys.
- `dependencies(at:)` describes all varying inputs used during the step. IDs are sorted and must be unique. A cumulative digest includes all preceding inputs, so a later frame remains invalid even if a moved collider returns to its starting point.
- `simulation-v1.json` indexes self-contained snapshots in ascending order. Each entry records the frame, checkpoint preference, cumulative dependency digest, payload length and SHA-256 checksum. The reader derives payload names from these fields. Manifest names never supply arbitrary paths.
- A bake verifies retained chunks in order through its target. A changed dependency or corrupted payload invalidates that chunk and its successors. Recovery advances from the preceding verified state, computing missing steps across eviction gaps. A damaged manifest or unsupported solver state reports the required invalidation or full cache reset.
- A random read validates dependency metadata from frame zero and verifies one payload. It never steps the solver. Independent readback can succeed if another snapshot has been damaged. Re-baking detects and repairs the earlier damaged snapshot. The read cost includes reevaluating the input digests.
- Writes hold a nonblocking advisory directory lock. Each payload is complete before publication of its replacement index. Writes use atomic file replacement. Interrupted writes can leave orphan payloads, reclaimed on the next bake. Cancellation preserves the committed prefix.
- The quota counts live file lengths including the index. Atomic publication may temporarily require an extra index and filesystem allocation overhead. On eviction the cache favors periodic checkpoints and protects the requested step. Shrinking the quota is applied on the next bake. No more than 65,536 snapshots, a 32 MiB manifest and 512 MiB per payload are supported. Resource broker admission applies to active reads and writes.

Run `PolyEvaluationTests/SimulationCacheTests` to cover exact 240-frame replay, collider invalidation, corrupted chunks, cancellation, concurrent ownership, quota reduction, solver isolation, and geometry zone restoration.

## Delivery from frozen frames

Set the optional `simulation` field on a source shot to a JSON file relative to the job. Each track in a version 1 `SimulationDelivery` names a different directory, its exact bake options and either the solid solver configuration and object IDs or the liquid settings and destination mesh object. No two tracks may control the same object. The timeline rate and all requested frame numbers must match. The renderer checks the frozen manifest, dependencies and payload on read. It stages the simulated changes together on a frame-local document, then evaluates the clip and modifiers. No live scene edits or new solve steps are necessary. Changing a bake invalidates resume of a delivery using it. Use a new generation after a revision. The solver itself can still retain its unmodified frame prefix.

The example uses triangles near tight sail corners. A twisting quad can cross itself in projection. If applying a solved mesh fails face validation, inspect the reported frame, triangulate the affected panels in the starting cage and bake again.
