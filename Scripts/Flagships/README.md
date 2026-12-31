# Gallery studies

These six studies are editable MacPoly projects. They use the scene builder in
`Scripts/examples`. Run from the repository root with a local MacPoly CLI.
Set `MACPOLY_BIN` to its absolute path if you want to use a development build.

```sh
python3 -B Scripts/Flagships/Craft/build.py
python3 -B Scripts/Flagships/Places/build.py --preview
python3 -B Scripts/Flagships/Machines/build.py dragon observatory
```

Run these commands in sequence on one GPU. Each writes packages and stills to
`.build/Flagships`. Craft and Machines require `--replace` to overwrite existing
output. Places keeps a numbered backup.

| Study | What to inspect |
| --- | --- |
| The Watchmaker | Animated forceps, fastener and watch movement |
| The Last Bee | A raindrop splashes beside the bee in a close view of its face |
| The Glasshouse | Maple canopy, monarchs, water and moss on the fountain |
| The Cathedral Below | Torchlit reliquary, a moray, submerged Gothic arches and stained glass |
| The Observatory | A cloaked astronomer and a transit circle framing an eclipse |
| The Dragon’s Library | A sleeping dragon, its folded wings and a reader by candlelight |

The earlier studies After the Storm, Velocity and Midnight Express stay available
by name if their packages are present. Their cards have left the gallery.
To rebuild them explicitly, pass `coast`, `velocity` or `train` to the Places,
Machines or Craft builder respectively.

For a local preview, copy each desired `.macpoly` package and matching `.png`
to `~/Library/Application Support/MacPoly/Gallery/` under their generated names.
Keep the source files and use **Save As** for edits. Only known names with a
manifest and scene appear. Local projects stay out of the application bundle
and the static guide.

Browse **Library → Examples → Studies** or **Help → MacPoly Help → Scene Gallery**. Use
`scene_examples` with `collection="studies"` in MCP, then pass a title as the
`path` for `scene_open`. In a script with `tools.run`, list the same projects
using `scene.tools.scene_examples(collection="studies").result["examples"]`.
Start a script on one with `macpoly script run my_script.py --example "The Last Bee" --preview`.

Run `Scripts/Flagships/check-gallery.sh` after a Debug build-for-testing to
exercise the native gallery offscreen. Pass the absolute Debug products
directory if you used a different DerivedData path.

For local QA with all six projects staged, run
`MACPOLY_CHECK_STUDY=all Scripts/Flagships/check-gallery.sh`. Each line lists
the title, the project hash used by CLI validation and scripting, then the
appearance comparison hash used by MCP. Use the corresponding column for
each check. Without the environment variable only the bundled example and
retired search checks are required.
