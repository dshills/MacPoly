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
