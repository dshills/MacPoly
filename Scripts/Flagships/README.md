# Gallery studies

These six first studies are editable MacPoly projects. They use the scene builder in
`Scripts/examples`. Run from the repository root with a local MacPoly CLI.
Set `MACPOLY_BIN` to its absolute path if you want to use a development build.

```sh
python3 -B Scripts/Flagships/Craft/build.py
python3 -B Scripts/Flagships/Places/build.py --preview
python3 -B Scripts/Flagships/Machines/build.py velocity observatory
```

Run these commands in sequence on one GPU. Each writes packages and stills to
`.build/Flagships`. Craft and Machines require `--replace` to overwrite existing
output. Places keeps a numbered backup.

| Study | What to inspect |
| --- | --- |
| The Watchmaker | Animated forceps, fastener and watch movement. The hands are still to come. |
| After the Storm | Harbor scale, water and reflections |
| The Glasshouse | Light through the roof, leaves and fountain |
| Velocity | Bike suspension, silhouette and ground contact |
| The Observatory | The instrument against clouds and sky |
| Midnight Express | Animated night carriage and reflections. The carriage is unoccupied. |

For a local preview, copy each desired `.macpoly` package and matching `.png`
to `~/Library/Application Support/MacPoly/Gallery/` under their generated names.
Keep the source files and use **Save As** for edits. Only known names with a
manifest and scene appear. Local projects stay out of the application bundle
and the static guide.

Browse **Library → Examples → Studies** or **Help → Scene Gallery**. Use
`scene_examples` with `collection="studies"` in MCP, then pass a title as the
`path` for `scene_open`. In a script with `tools.run`, list the same projects
using `scene.tools.scene_examples(collection="studies").result["examples"]`.
Start a script on one with `macpoly script run my_script.py --example "Velocity" --preview`.

Run `Scripts/Flagships/check-gallery.sh` after a Debug build-for-testing to
exercise the native gallery offscreen. Pass the absolute Debug products
directory if you used a different DerivedData path.
