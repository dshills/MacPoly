# GPU hang notes

Working notes on the graphics resets seen on 2026-12-23 on an M4 Pro. No cause is proven yet.

## What is known

- Seven hangs were reported against xctest processes between 13:37 and 15:07, and one against another program 0.13 s after the hang at 14:34. Every xctest process that hung was running tests that path trace. Two of the processes held no compositing work.
- The three saved GPU reports for xctest carry the same signature (659) and the same `guilty_dm` value (3). The kernel finished the restarts at 14:34 in about 5 ms each.
- An M1 Pro ran the same suites without a hang line in its log. That GPU has no hardware ray tracing.
- The low-memory event at 14:28 was one system agent at its own limit. It looks unrelated.

## Ruled out or unlikely

- Structures or bound buffers released while in use: ruled out. Command buffers keep references, and every trace encoder names all structures. `withExtendedLifetime` in 018640fd is not a fix.
- Reuse of structure or scratch memory: none in the code. Every build is waited for before tracing.
- Long buffers: unlikely. The longest trace buffer measured was 37 ms, and two hangs came, by timing, during 128x96 renders with 4 samples.
- Bad input: rebuilt copies of tests V54, V55, V56 and V58 ran clean once under API and shader validation. In V54, V55 and V56 a check found no invalid ray, vertex or transform. V57 was not replayed.

## Baseline rate

The 1080p timing test hung three times in about 750 s, so about once in 250 s. This is a rough rate from three events, and that test also did raster frames and compositing. At that rate a variant needs about 750 s without a hang for 95% confidence.

## Controlled runs

One process renders ArticulatedRobot and CoastalLighthouseStorm at 1920x1080 with 64 samples in a loop, without a compositor graph, on main plus failure logging. Every command buffer is written to disk before its commit and after its completion. The first failed buffer ends the process. The session ends after 6 hangs.

| Variant | Clean seconds | Hangs | Notes |
| --- | --- | --- | --- |

## M4 Pro delivery and replay investigation, 2026-12-31

All three original events were on the local Mac. The OS reports say
`CDM Kill timeout` with signature 659 and no register dump. Metal marked the
path tracer as the cause. The simultaneous Watchmaker denoiser and the window
server were victims of the first reset. Both later replays ran independently
of that render. See [distributed proof](DISTRIBUTED_PROOF.md).

| Time CST | Operation and frame | Affected region | Samples in the command | Pixel-samples |
| --- | --- | --- | --- | --- |
| 06:35:30 | 640 × 360 delivery, Side 45 | 640 × 96 | 16 through 23 | 491,520 |
| 06:42:05 | 1920 × 1080 replay, Slide 24 | 256 × 256 | 0 and 1 | 131,072 |
| 06:43:38 | 640 × 360 replay, Side 43 | 128 × 256 | 4 through 7 | 131,072 |

The replay numbers are relative to a 16-sample block. The original command
labels did not identify the tile origin or absolute block. A separate local
Slide 24 run with Metal API validation reproduced the timeout at 06:53:42,
on samples 4 and 5. Restricting traversal to triangles in triangle-only
scenes also produced a reset at 06:56:26. That experiment was discarded.

### Changes and limits

Fast background strips could increase the next full-frame command many
times over its initial size. Tile recovery recreated the same schedule on
each attempt. The transport scheduler now limits geometry batches on Apple
GPU family 9 and newer to 65,536 pixel-samples or one whole row when wider.
This is a conservative operational limit, half the smaller failed batch.
It is not a hardware specification. Both multi-sample kernels and separate
encoders in one command count against the budget. Dense geometry, skin and
volume budgets still apply. Sample grouping and RNG coordinates stay fixed.

A lost tile starts over with half as many rows per command, down to one
quarter after two resets. The visibility check also reduces rows on retry.
A failed tile command now identifies its film position and sample block.
The [local replay checker](DISTRIBUTED_RENDERING.md) fails a recovered run
independently of image differences. Use a fresh report and record the CLI
revision. A successful image or exit status alone cannot establish GPU health.

The failure was intermittent. The reports identify the offending command,
but neither the failing GPU instruction nor a proven driver cause. Retain
the system logs and the exact frame inputs if a smaller command fails.
Do not intentionally provoke a graphics reset in a regression test.

### Local verification on the M4 Pro

The combined patch on top of `2890d656b` passed 53 focused Metal tests
(including the opt-in checkpoint comparison at 2560 × 1600 and 3840 × 2160)
and 12 distributed Python tests. The regression tests cover the three
command shapes, consecutive injected losses, exact film and guide recovery,
and a numerically correct replay that nevertheless reported a reset.

Debug and Release each reproduced all 36 direct PNGs and the archived
local raw film hashes for 12 HD and 36 smaller replays. All 48 worker film
comparisons passed in each build. The checker recorded zero resets. The
kernel log contained no GPU restart from 06:58:10 through 07:18:33 CST.
These checks reused archived inputs locally without running remote workers.

The three 640 × 360, 64-sample Release deliveries took 17.542, 15.211 and
14.814 seconds. The historical Debug median was 8.41 seconds. The change in
build and background workload prevents a controlled estimate of overhead.
Treat the slowdown as a performance concern before release. Preserve the
reset gate and pixel checks when tuning command size or submission cost.
