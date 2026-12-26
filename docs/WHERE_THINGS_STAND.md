# Where things stand

Stopping point of December 25, 2026. This note says what the last version contains, and what is parked on which branch.
A parked branch is pushed, but it isn't in main. Don't merge one before it has been built and tested on top of today's main.

Last version: `df127fc0`, signed and installed on December 25, 2026. Tried in the signed app: opening examples by name, three looks, a dressed figure, a sunset in mist, saving and opening again. The app before it was built from `23f27196`.

## New in the last version

- **Looks by name.** Cinema, Noir, Dreamy and others with one request; the reply brings the picture. Examples open by their name.
- **Plain wishes.** Tool search understands ordinary sentences.
- **Varied copies.** Copies that share a material each get their own tone, shine and part of the pattern.
- **Night and light.** Stars and northern lights light the scene, and sunbeams show in haze.
- **Clothes.** Ruffled coat tails that move, a corset with lacing, straps and buckles, heeled boots, and lace that is drawn with its cloth.
- **Library.** New examples and hair that moves with fewer bones.
- **Faster final pictures.** Neon's speed-up, measured at 1920 x 1080: 1.6 to 3 times faster in three of four scenes. The neon alley gains only 7 percent. claude/neon-paths 7cfe6cc24 would add about 3 percent there and was left out.

## Parked: first step for each

| Branch | What it brings | State and first step |
|---|---|---|
| claude/weather 12f252c0b | Rain and snow in one request | Partly drawn, no tests. Find out why the wet ground shader didn't load |
| claude/glow-and-firelight 22216ddae | Live glow that fits the finished picture, fire that lights its surroundings | Build, then FinalGlowTests and LampGlowTests |
| claude/game-sets 2dfc430ca | Matching sets of game assets from one sentence | Seven files clash with main: keep both sides, then its own tests. The set's light is 0.7; try 0.5 if pictures look washed out |
| claude/light-layers 78d90899a | Reflections, glow, shadow and fog as separate pictures | Newest state not built or tested; last tested at 73ada546. Join main after Neon's speed-up, then build |
| claude/three-fixes 69aeef6af | Inset past corners, video file endings, inside out parts | Last commit not built; c77938104 is tested. Build |
| claude/step-notes 9875b9464 | Notes on what probably went wrong in a step | Never compiled |
| claude/project-thread-9jmapd cdcbb50fa | "Tame bright dots" for final pictures | 14 files clash with main. Join after Neon's speed-up, then the trial with light through a window |
| claude/clean-cuts 5bfc038c7 | Joining and cutting without broken results | Built. Run the existing mesh tests and `Scripts/random_cuts.sh 1 20000` |
| claude/clean-bisect f21117c2f | The same for straight cuts | A draft on top of clean-cuts, not compiled |
| claude/soft-edges 23a9136da | Edges that look softly rounded | Bake tests first |
| claude/live-mirrors d7f631787 | Mirrors and calm water in the live view | Tests first |
| claude/stage-shadow e9c382acf | Cheaper soft shadows, corners included (claude/cheap-corners) | Not compiled. Build and time it |
| claude/subdivide-folds 6be71323b | Subdivide for folded surfaces | Built. Run its tests |
| claude/eight-bones-next ec80278ef | Up to eight bones per point | Real failures in twisting, skirts and exports. Start with dual quaternions |
| claude/keys-and-swing 39e88e310 | Recording follows the chosen set of keys | Build |
| claude/pose-room dd6f35e64 | Pose bar that stays clear of the figure | Build |
| claude/effect-examples 3c2dd9c17, claude/shatter-stands 34049a905 | The bursting urn and the leaves as examples to play with | Read the results of their test runs |
| claude/palettes 8676b962e, claude/make-realistic e3f4cc0ae | "Make it look real" in one request | Not compiled. Start with make-realistic, then claude/chapel f2e1a91ae |
| claude/anime-hair 5d2b1c79e | Drawn hair with three tones | Never compiled. Look at the head pictures first |
| claude/alice-in-wonderland 6364a409e | Alice, her stage and her moves | Work in progress. Her chosen face stays as it is |
| claude/ready-figures 85624ba6d | Ready faces and figures | Parked, not tested |
| claude/pinch 2edcc984a | Drawn gloves, straps and thin things held between fingers | Build |
| claude/leather-gear 729b5cbfa, claude/project-thread-dy109z 1dafcf06f | Hanging straps and every skirt follow the legs, dresses | Not built |
| claude/match-video 77c8c187a | 3D objects placed into video clips | Check the branch first |

Branches with "kit", "pictures", "lab" or "probe" in their name only helped with testing. They are never meant for main.

## Known small things

- FinalGlowTests is red in main (1.3414). Check claude/glow-and-firelight 22216ddae first.
- Faster renderer: behind a glass block on a floor, 52 pixels differ from the ordinary path at 512 samples.
- Scenes with sunbeams gain nothing from the faster renderer yet. The ruined chapel took 64 seconds, about 10 percent longer than with the older method.
- Ruined chapel: tiny black dots on the right wall and a thin white line at its foot. Both are older than this version.
- No library example uses sunbeams or stars yet.
- The final picture of the crystal dungeon is still to come from claude/project-thread-6aps7l. Until then its present picture stays.
- An agent's first figure stands inside the starter cube, unless the agent begins with an empty scene.

## Good to know when work goes on

- Every feature that changes the final renderer has to go into both of its paths. The tests CopyVarietyTests, NightStarsTests, SunShaftTests and QuickKernelTests notice when one is missing.
- The app is mostly used through an AI agent over MCP. A new feature needs one request that does it, words that find it, and a try through MCP on the signed app.
- The short tool list has to stay under 40,000 characters. A new tool or setting also has to be in Schemas/tools-v1.json, written from the built app.
