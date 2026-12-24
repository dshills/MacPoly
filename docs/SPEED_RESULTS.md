# Speed results

How long people wait in MacPoly, measured against the targets in [the backlog](BLENDER_BACKLOG.md), package 24. [How to measure](../Scripts/Performance/README.md#speed-targets) explains each number and what it leaves out.

**Status on 23 December 2026: rough first numbers, not starting values.** They come from one Mac that was busy with other work. The targets were a proposal made before anything was measured.

| Mac | Live view | Ray traced view | Final pictures |
| --- | --- | --- | --- |
| M1 Pro laptop | 3 runs, busy | 1 run each on 3 scenes, 2 of them busy | Waiting for a free night |
| M1 mini | Not yet | Not yet | Not yet |
| M4 Pro | Not yet | Not yet | Not yet |

Golden Hour, the starter scene, was added after these runs and has no numbers yet.

## M1 Pro laptop, 23 December

macOS 27.2.1, Release build of `89956302`, whose drawing code is that of `main` at `faa59be7`. The load average was 9 to 19 during the live view runs, and other programs used 3 to 9 of the 10 cores. Most of the time is spent on the graphics chip, which nothing else was meant to use, so the middle values moved little between runs. The slowest frames suffered more. The targets are those for the M1 mini, which has a smaller graphics chip, so a pass here does not promise a pass there.

### Live view at 2560 by 1440

Turning is the time that 95 of 100 frames stay within. Changing is the same for the slowest of a material, a light and a position. Each is the middle of three runs.

| Scene | Turning | Target | Changing | Target | Opening | Target |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Dayroom | **39.0 ms** | 16.7 ms | 45.8 ms | 50 ms | 123 ms | 1 s |
| Hazel | **22.4 ms** | 16.7 ms | 30.1 ms | 50 ms | 451 ms | 1 s |
| Solstice | **23.8 ms** | 16.7 ms | 26.1 ms | 50 ms | 121 ms | 1 s |
| CoastalLighthouseStorm | about 20 to 25 ms | 16.7 ms | **55.8 ms** | 50 ms | 160 ms | 1 s |
| TajMahalAlpenglowPalace | **38.9 ms** | 33 ms | 44.5 ms | 50 ms | 124 ms | 1 s |

Bold values miss their target. The turn in CoastalLighthouseStorm went around a point far behind the island and lost sight of it, so only the few frames that still showed it count, and they point to a miss. The test has been fixed and now stops when a turn loses its subject. Opening leaves out starting the app, and the files were probably already in memory.

### Ray traced view at 2560 by 1440

| Scene | First picture | Target | Good enough to judge light | Target | Neighbours |
| --- | ---: | ---: | ---: | ---: | --- |
| Dayroom | **0.96 s** | 0.3 s | 2.1 s | 8 s | Busy |
| Hazel | **0.67 s** | 0.3 s | 1.3 s | 8 s | Busy |
| Solstice | **0.86 s** | 0.3 s | 0.9 s | 8 s | Quiet |

### Where the turning time goes

Middle frame, in milliseconds. The work per pixel is worked out from the same turn with a quarter of the pixels.

| Scene | Whole frame | Work per pixel | Screen effects | Shapes and the rest | Processor | Frame with a quarter of the pixels |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Dayroom | 36.1 | 33.0 | 0 | 2.1 | 0.9 | 11.3 |
| Hazel | 19.8 | 14.4 | 0 | 4.0 | 1.4 | 9.0 |
| Solstice | 21.7 | 17.3 | 0.4 | 3.4 | 0.7 | 8.5 |
| TajMahalAlpenglowPalace | 36.2 | 19.3 | 10.8 | 5.0 | 1.2 | 13.6 |

CoastalLighthouseStorm is left out until its turn is measured again. The number of triangles does not explain the times: Dayroom has 15 thousand and takes 36 ms, and Hazel has 329 thousand and takes 20 ms.

## What to change first

These follow from the numbers and from reading the shaders. None has been tried yet, so each needs a before and after with `speed.py guard`.

**For turning the view:**

1. **Draw fewer pixels while the view moves, and sharpen when it stops.** With a quarter of the pixels, the middle frame of these four scenes took 8 to 14 ms, inside the 16.7 ms target. Lower the size only as far as the last frames require, so that light scenes stay sharp. `StageRefiner` on `claude/beautiful-view` already adds up frames when the view stands still, so let its first still frame return to full size and continue from there. It works only on the stage in Material view today, so other views need it too.
2. **Work out the light from the sky once, not for every pixel.** `pbr_fragment_instanced` looks up the sky 9 times for soft light and up to 9 more for reflections, for every pixel in every frame, each with a turn into map coordinates. A small prepared map for soft light and a set of blurred ones for reflections would need about 2 lookups. This also helps when the view stands still. The saving is not known yet: measure it on Dayroom, where work per pixel is 33 of 36 ms. The picture will change slightly, so compare it as well.
3. **Make the screen effects cheaper.** They cost 11 ms in TajMahalAlpenglowPalace. Item 1 already shrinks this while moving. Darkening in corners could stay at half size when still.

**For the other misses:**

- **Ray traced view:** each step draws every pixel once, which takes 0.67 to 1.03 s. Starting at half the width and height should take about a quarter of that and would meet the 0.3 s target if the time follows the pixels.
- **Changing CoastalLighthouseStorm:** 17 to 22 ms go to working out the scene again and about 16 ms to shadows and the rest. A new color or roughness moves nothing, so it needs neither all objects again nor a new shadow map.

## Final pictures

Only a short trial on Dayroom so far: 16 samples at 1920 by 1080 take 10.3 s. At that rate the 4,096 sample picture that others are compared with takes about 45 minutes on this laptop. Results follow after a night with the laptop free.
