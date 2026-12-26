# Wonderland characters

Generate each scene as an editable MacPoly project and a portrait with the MacPoly CLI. The meshes, painted surfaces, lights and motion are generated locally.

Set `MACPOLY_BIN` to the path of your MacPoly CLI. If unset, the script uses the helper in the installed app.

```sh
python3 Scripts/examples/wonderland.py alice .build/wonderland/garden --width 1600 --draft --samples 4
python3 Scripts/examples/wonderland.py alice .build/wonderland/portrait --portrait --width 1120 --draft --samples 4
python3 Scripts/examples/wonderland.py alice .build/wonderland/swing --pose windup --width 1680 --draft --samples 4
python3 Scripts/examples/wonderland.py trickster .build/wonderland/sable --width 1560 --draft --samples 4
python3 Scripts/examples/wonderland.py trickster .build/wonderland/seat --pose seated --width 1600 --draft --samples 4
python3 Scripts/examples/wonderland.py trickster .build/wonderland/jump --pose leap --width 1600 --draft --samples 4
python3 Scripts/examples/wonderland.py cheshire .build/wonderland/cat --width 1960
```

Use a fresh output directory each time. The command leaves existing projects and pictures untouched.

## The Queen’s Garden

The default scene is the checkerboard court at dusk, with roses, a lantern and a winding staircase. Use `--morning` to return to the daylit garden.

Open **QueenGarden.macpoly** and play **Hammer Stand** for Alice’s breathing pose. Choose **Hammer Walk** to see her shift the mallet to her shoulder and step forward in place. The **Porch** camera frames the rose arch and **Mirror** brings her face and braids close.

Alice uses the `character_add` option `bareLegs=true` and short lace-up boots. This shapes the kneecaps, shins and calves directly on the rigged body. It requires medium detail or higher. For an older scene, generate a fresh copy in another folder to see the new mesh.

Use `--pose walk` to open on the walking clip. Both clips are saved either way. Choose `--hair honey`, `--hair copper`, `--hair walnut` or `--hair midnight` to change the fringe and braids together. Hand-painted highlights follow the locks. Alice has individual fingers, short gloves, four tiers of lace, brass buckles and heeled boots.

The draft has over a million triangles and takes several minutes in a debug build. Use `--draft` for lighter scenery and a single sample. Pair it with `--samples 4` for smoother edges at the same geometry density. Omit both flags for denser scenery and four samples per pixel.

Use `--pose windup` to build **HammerWindUp.macpoly**. A separate High Guard camera frames a wider stance with both hands on a shorter mallet. The project opens on a single pose just before the swing.

Alice stands with her feet planted wide. She wears a one-sided smirk in the standing and walking clips. In High Guard she tucks her chin, presses her lips together and looks out under drawn brows. The eyes use vertical strips that meet at the corners so the iris follows the lid. To check the close-up, render the Mirror camera at 1120 × 1160 with four raster samples. Run `python3 Scripts/Parity/wonderland_check.py` to check all four expressions, including Sable’s, for folded eye faces and changes to the rig attachment.

## Sable, the cardsharp

Open **Sable.macpoly**. The **Cardsharp** camera frames her standing pose at dusk. Switch to **Smile** for the violet bob, ear hoops and cards. Play **A Royal Flush** for a subtle breathing loop. The gloves, striped tail, boots, lantern and coat follow the rig. The two floating cards, **The Joker** and **The Knave**, and the light trail **Sleight of hand** remain separate scene objects. Select each one to move it or change its material.

Use **SableSeated** or **SableLeap** for a single posed frame. The raised knee, wrists and tail have separate targets for each pose. The coat and petticoat are shaped for the stance. The seat in the seated project is a separate object. Both pictures use a wider 4∶5 composition.

## The Cheshire Cat

Open **CheshireCat.macpoly** and play **A little mischief**. The head tilts and the curled tail sways over 72 frames. The terminal key returns to the initial pose, so the clip loops without a jump.

For lower polygon counts and collision checks, see [Game Sets](GAME_SETS.md).

## Illustrated shading

Alice and Sable use **Illustrated shading** in the Shadow group of Anime Look. For an existing drawn material, set `illustrated` to true with `material_anime`. Leave out `preset` to retain the current palette and line settings. Set it to false to restore the original cel shading. Older projects open with their previous look.

The dusk cameras use **Focus** to soften the distant towers and keep the eyes clear. This also works in ordinary opaque, scene-lit raster exports. Transparent pictures, custom film processing and composite graphs skip the raster approximation. Realistic pictures use the traced lens. For an entirely sharp view, switch off blur on the selected camera with `camera_edit`.

## Matched camera checks

The table records a local M4 Pro Debug run. Each row uses the same standing clip at frame 0 with four raster samples. For each camera, discard the first render and take the median of three subsequent `render_frame` times. Other builds were running during this study. Treat the times as approximate. They exclude opening the project, generating geometry and saving the scene.

| Change | Mirror, 1120 × 1160 | Porch, 1600 × 2400 |
| --- | ---: | ---: |
| Previous courtyard | 415 ms | 523 ms |
| Portrait geometry | 414 ms | 549 ms |
| Tapered fringe | 442 ms | 633 ms |
| Illustrated materials | 401 ms | 521 ms |
| Stance and tailoring | 486 ms | 614 ms |
| Palace, roses and camera focus | 452 ms | 609 ms |

- Generating the head fell from 1.501 s to 0.508 s over three trials. Hair construction fell from 92.86 ms to 67.20 ms over ten alternating trials, adding 80 triangles.
- In the fixed sphere test the number of distinct red levels along a 72-pixel shadow increased from 7 to 37 in raster and from 5 to 31 in tracing. The focus chart preserved foreground edge contrast at 226 and reduced far contrast from 221 to 23.
- The third skirt tier took 100.8 ms to generate, up from 89.7 ms. The largest mismatch between the endpoints of a skirt profile fell from 23.23 mm to zero across four layers. This measures the shape at the join, not the width of a hole.

Run `python3 -m unittest discover -s Scripts/Parity -p 'wonderland*check.py'` for the character checks. The Metal checks are in `AnimeLookTests` and `CameraFocusTests`.
