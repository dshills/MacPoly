# Game Sets

Describe a game in one sentence, choose one of three looks, and get a set of pieces that belong together.

## In the app

1. Choose **Add > Game Set…**.
2. Describe the game, such as "a cozy pirate island with barrels". You can also choose the place beside the text.
3. Click the look you like, then **Build Set**. **Other Shapes** makes each piece a little different.

**Stand them on an island** adds a small piece of ground and a camera, for a good picture right away. A pirate island gets sea and sky as well. All of this is in a collection of its own, so you can hide or delete it before you export.

Open the window again to add more pieces or to give the whole set another look. Pieces that you changed by hand keep their shape and only take the new colors. Every step can be undone.

## The looks

| Look | Shapes |
|---|---|
| Storybook | Chunky, low and round, in warm, full colors |
| Clean Cut | Few, crisp faces and even shapes, in light, clear colors |
| Old Tale | Tall, thin and crooked with pointed tops, in deep colors with glowing lights |

There are ready pieces for a forest, a desert, a pirate island, winter, a haunted place, a castle, a farm, a magic land, a space station and a place underwater.

All pieces share their materials, and the materials follow the project palette. Each piece stands on its pivot, has a collision shape, and has a simpler version for the distance when it has 200 triangles or more.

## For agents

- `game_set_looks` draws the three looks and changes nothing.
- `game_set_build` builds the set, adds pieces, or changes the look. `style` takes your own proportions and colors for any theme.
- `game_set_check` returns the rules of the look and says which pieces don't fit it and why: other materials, too many triangles, edges that are too sharp or too round, or a pivot that is not at the foot.

To add a piece of your own, read the rules, build it with the set's materials in the set's collection, and check again.

Projects with a game set need MacPoly 1.17 or later.

## Example

For a ready-made set in one call, ask the agent to build a storybook pirate island. The following arguments to `game_set_build` create a new collection and include a camera.

```json
{"game": "a cozy pirate island", "look": "storybook", "island": true}
```

To compare the three styles, save a project and verify that the same pieces pass the game check after reopening, run `python3 Scripts/game_set_demo.py /path/to/macpoly .build/pirate "a cozy pirate island"`.

The [Wonderland examples](WONDERLAND.md) include a rigged character and a moving cat.
