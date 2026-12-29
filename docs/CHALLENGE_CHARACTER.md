# Character challenge · animated costume handoff

Can a Blender artist reopen the delivered character and switch from idle to wave with the fitted hair and pleated skirt still following the pose?

Build the MacPolyCLI scheme from the tracked Xcode project and run the probe with the matching libraries. The script defaults to Debug products in this checkout. Use `PRODUCTS` for a different products directory and `BLENDER` for a different Blender executable.

```sh
bash Scripts/Parity/challenge_character.sh
```

Each run creates a fresh directory under `.build` and prints its path. Keep the recipe, project, GLB, Blender file, `native.json`, `consumer.json` and exit status together. The consumer writes measurements before applying its motion thresholds so a failed trial can be inspected. A zero exit status is required.

## Independent checks

The [native probe](../Scripts/Parity/challenge_character.swift) edits the public Mira preset to 1.79 m with a pleated skirt, teeth and a partially open jaw. It checks recipe equality, saves and reopens the project, verifies its semantic hash, then records the solved motion before export. The [Blender probe](../Scripts/Parity/challenge_character_blender.py) imports the GLB with auto-execution and networking disabled, writes a Blender project, clears the scene and reopens that project.

The receiver selects the matching action slots at 30 fps. It converts Z-up coordinates back to Y-up and checks each joint head at every integer frame including terminal keys. Each clip must move at least one joint by more than 1 mm. For each clip, the probe also tracks 64 bind points on each of the hair and skirt at the start, quarter and midpoint. Every Blender vertex matching a bind point within 0.01 mm must follow the native pose, including seam splits. Both head and surface positions must agree within 0.1 mm.

## First observation

M4 Pro, native libraries from `ee0c3f245` in Debug, Blender 5.3.0. These single-run timings exclude compilation and process startup. They are diagnostic.

Figure generation took 12.778 s. Native save and reopen took 1.364 s. Native evaluation took 1.923 s. GLB delivery including MacPoly's reimport audit took 4.472 s. Blender imported in 0.472 s, saved and reopened in 0.198 s, and measured the poses and materials in 0.529 s.

| Action | Frames | Joint positions | Maximum head error | Hair and skirt matches | Maximum surface error |
| --- | ---: | ---: | ---: | ---: | ---: |
| Mira Idle | 73 | 4,161 | 0.000522 mm | 1,572 | 0.000357 mm |
| Mira Wave | 81 | 4,617 | 0.000610 mm | 1,572 | 0.000235 mm |

All three skins had normalized weights within 0.00001. All 24 used base RGB factors agreed within 0.00001. A separate negative control shifted the expected hips by 10 mm at wave frame 40 in a disposable copy. The receiver reported a 10 mm discrepancy and exited with failure.

## Remaining production work

The delivery report flags loss of editable rig controls, skin scattering, studio environment lighting and stylized shading. Motion travels as sampled keys. This fixture uses modeled hair. Final strand appearance, facial motion, cloth collisions, bone twist about the joint axis, full surface coverage and returned Blender edits remain unverified. This CPU handoff does not test an artist session, MCP, scripting or a rendered sequence.
