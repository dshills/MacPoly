# The Queen’s Garden and the Cheshire Cat

Generate either scene as an editable MacPoly project and a portrait with the MacPoly CLI. Both are original interpretations of the characters from Lewis Carroll’s public-domain book. The meshes, painted surfaces, lights and motion are generated locally.

Set `MACPOLY_BIN` to the path of your MacPoly CLI. If unset, the script uses the helper in the installed app.

```sh
python3 Scripts/examples/wonderland.py alice .build/wonderland/garden --width 1920 --draft
python3 Scripts/examples/wonderland.py cheshire .build/wonderland/cat --width 1960
```

Use a fresh output directory each time. The command leaves existing projects and pictures untouched.

## The Queen’s Garden

Open **QueenGarden.macpoly** and play **Hammer Stand** for Alice’s breathing pose. Choose **Hammer Walk** to see her shift the mallet to her shoulder and step forward in place. The **Porch** camera frames the rose arch and **Mirror** brings her face and braids close.

Use `--pose walk` to open on the walking clip. Both clips are saved either way. Choose `--hair honey`, `--hair copper`, `--hair walnut` or `--hair midnight` to change the fringe and braids together. Hand-painted highlights follow the locks. Alice has individual fingers, short gloves, four tiers of lace, brass buckles and heeled boots.

The garden is a large illustration. Even the draft has around 1.6 million triangles and takes several minutes in a debug build. Use `--draft` to reduce the distant foliage and the sample count. Omit it for all the leaves and four samples per pixel.

## The Cheshire Cat

Open **CheshireCat.macpoly** and play **A little mischief**. The head tilts and the curled tail sways over 72 frames. The terminal key returns to the initial pose, so the clip loops without a jump.

For lower polygon counts and collision checks, see [Game Sets](GAME_SETS.md).
