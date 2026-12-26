# Wonderland characters

Generate each scene as an editable MacPoly project and a portrait with the MacPoly CLI. The meshes, painted surfaces, lights and motion are generated locally.

Set `MACPOLY_BIN` to the path of your MacPoly CLI. If unset, the script uses the helper in the installed app.

```sh
python3 Scripts/examples/wonderland.py alice .build/wonderland/garden --width 1600 --draft --samples 4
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

Use `--pose walk` to open on the walking clip. Both clips are saved either way. Choose `--hair honey`, `--hair copper`, `--hair walnut` or `--hair midnight` to change the fringe and braids together. Hand-painted highlights follow the locks. Alice has individual fingers, short gloves, four tiers of lace, brass buckles and heeled boots.

The draft has over a million triangles and takes several minutes in a debug build. Use `--draft` for lighter scenery and a single sample. Pair it with `--samples 4` for smoother edges at the same geometry density. Omit both flags for denser scenery and four samples per pixel.

Use `--pose windup` to build **HammerWindUp.macpoly**. A separate High Guard camera frames a wider stance with both hands on a shorter mallet. The project opens on a single pose just before the swing.

The standing and walking clips share a relaxed smile. High Guard has a firmer mouth and drawn brows. The eyes use vertical strips that meet at the corners so the iris follows the lid. To check the close-up, render the Mirror camera at 1120 × 1160 with four raster samples. Run `python3 Scripts/Parity/wonderland_check.py` to check all three expressions, including Sable’s, for folded eye faces and changes to the rig attachment.

## Sable, the cardsharp

Open **Sable.macpoly**. The **Cardsharp** camera frames her standing pose at dusk. Switch to **Smile** for the violet bob, ear hoops and cards. Play **A Royal Flush** for a subtle breathing loop. The gloves, striped tail, boots, lantern and coat follow the rig. The two floating cards, **The Joker** and **The Knave**, and the light trail **Sleight of hand** remain separate scene objects. Select each one to move it or change its material.

Use **SableSeated** or **SableLeap** for a single posed frame. The raised knee, wrists and tail have separate targets for each pose. The coat and petticoat are shaped for the stance. The seat in the seated project is a separate object. Both pictures use a wider 4∶5 composition.

## The Cheshire Cat

Open **CheshireCat.macpoly** and play **A little mischief**. The head tilts and the curled tail sways over 72 frames. The terminal key returns to the initial pose, so the clip loops without a jump.

For lower polygon counts and collision checks, see [Game Sets](GAME_SETS.md).
