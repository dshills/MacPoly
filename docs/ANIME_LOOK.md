# Anime look

Any material can be drawn as in a hand-drawn film: a few clean tones in place of soft light, and ink lines around shapes, in folds and between materials. The working view and final pictures use the same rules, so both show the same drawing.

**In the app:** Surface panel, **Anime Look**, switch on *Draw with clean tones and ink lines*, and pick a kind of surface under **Start From**.

**For scripts and agents:** `material_anime` with `materials`, `action` (`set`, `remove`, `inspect`), a `preset` and any of the settings below. `set` changes only what you pass.

**A whole character in one step:** choose it and press *Draw Whole Character*. The button is in the Character section, at the top of the Material tab and in the Anime Look section. A line at the bottom says what was drawn. Agents call `material_anime` with `figures` in place of `materials`. Skin, eyes, hair, clothes, leather, wood and metal each get the preset that fits, also on hair, clothes and gear that move with the bones. Colors stay, clear glass stays clear, and parts that are drawn already keep their settings unless you pass `again`. One undo takes it all back. A new character with an anime face starts drawn like this already, and so do the clothes you put on it. A drawn head of hair on a realistic face looks like two pictures glued together, so draw the character as a whole.

**A lantern that glows:** give its pane the preset `flat` and a `glow` of about 2, then switch on bloom with `configure_post_process` (`bloomEnabled`, `bloomIntensity` 2, `bloomSpread` 0.12). `bloomSpread` is how far the halo reaches as a share of the picture's height, so it looks the same at every size. In the app it is *Reach* under *Glow around bright areas*.

| Preset | For |
|---|---|
| `cloth` | Three tones, shadows inside folds |
| `skin`, `face` | Two pale, soft tones. A face takes light as one smooth egg, so a nose throws no hard shadow |
| `eyes` | Clear and bright, with one crisp spot and a soft shade from the lid |
| `hair` | A band of shine around the head, and shadows in a deeper shade of each hair color |
| `leather` | A small, stepped spot in the color of the leather, lighter worn edges and darker creases |
| `wood` | Matte and warm, with lighter worn edges and darker creases, for handles, furniture and crates |
| `metal` | Dark, middle and bright steps |
| `scenery` | Quiet lines that get thinner with distance |
| `stone` | Scenery with flecks and violet shadows, for walls, columns and floors |
| `flat` | The plain color without lines, for clouds, glowing things and painted highlights |

In the app the settings lie in five groups: *Shadow*, *Folds and Gaps*, *Shine and Light*, *Ink Lines* and *Paint and Wear*. The size of an effect shows up once the effect is switched on. Every number can be typed, sizes as `0.3 cm` or `3 mm`. Tools take the names below.

| Setting | What it does |
|---|---|
| `accentColor` | The color is multiplied by this in the deepest places. Linear red, green and blue, 0 to 1. |
| `ownHue` | How far shadows deepen the color they fall on: blue hair gets a deeper blue, red hair a deeper red. The shadow and accent colors tint them on top. 0 uses only those two, and tools start there when they set one of them. From 0.0 to 1.0. |
| `accentEdge` | Where the shadow turns into the deeper accent. Used with three tones. From -1.0 to 1.0. |
| `borders` | Draw a line where this material meets another one on the same object. Both materials have to allow it. |
| `seamLines` | Draw an inner line along every edge that is marked as a seam. |
| `backLight` | A sun or lamp behind the figure gives the rim its own color, side and strength. Off, the rim takes the color of the main light. On for new looks, off in projects from before. |
| `roundFaces` | Large flat faces of a low-poly shape take shadow as one round shape instead of tile by tile. Steep and sharp edges stay hard, and the model itself stays as it is. On for cloth, skin, face, hair and leather. With `sharpLines` only edges that somebody marked as sharp stay hard. |
| `sharpLines` | Draw an inner line along every edge that is marked as sharp. |
| `bounce` | Warm light from the ground on the shadow side. From 0.0 to 1.0. |
| `calm` | Shades the part as one smooth egg, so that a nose or cheek throws no hard shadow. For faces. From 0.0 to 1.0. |
| `contact` | Soft dark where parts meet or one lies over another, such as under a chin or a tier of cloth. Above 1 it gathers in narrow grooves and goes on to the accent color there, as in a thick braid. In a fringe of fine strands that looks stripy, so hair starts at 0.6. From 0.0 to 2.0. |
| `contactSize` | How far the soft shade reaches, in meters. From 0.001 to 10.0. |
| `fade` | Lines get thinner beyond this distance from the camera in meters. 0 keeps them the same. From 0.0 to 1000.0. |
| `foldShade` | Narrow, pointed shadows where cloth folds inward. From 0.0 to 1.0. |
| `foldSize` | How wide a fold is, in meters. Wider values find broad folds, small ones find fine pleats. From 0.001 to 10.0. |
| `folds` | How easily folds and creases get a line. 0 draws none. From 0.0 to 1.0. |
| `frame` | How firmly lines hold where something lies on this surface or hangs over it, such as hair, brows and mouth on a face. Keeps a face readable when the figure is small. From 0.0 to 1.0. |
| `glow` | Makes the drawn color brighter than its paint, for lamp panes, embers and magic. With bloom switched on, a halo spreads around it. From 0.0 to 4.0. |
| `gradient` | A quiet change of brightness inside each tone. 0 keeps every tone flat. From 0.0 to 1.0. |
| `inkColor` | The color of the lines. Linear red, green and blue, 0 to 1. |
| `innerLine` | Thickness of lines inside the shape, compared with the outer one. From 0.0 to 1.0. |
| `innerTint` | 0 draws lines in ink, 1 in a darker shade of the surface they lie on. The outer line takes only a hint of it. From 0.0 to 1.0. |
| `lampLight` | How strongly lamps color the surface. 1 is quiet, 3 a warm glow. From 0.0 to 4.0. |
| `line` | Thickness of the outer ink line. 0 draws no lines. From 0.0 to 4.0. |
| `paper` | A quiet, uneven pigment as on paper. From 0.0 to 1.0. |
| `receivedShadow` | How strongly the shadows of other shapes fall on this one. From 0.0 to 1.0. |
| `rim` | A bright edge on the side away from the main light, where a form turns away. Low-poly forms count as round. Flat faces, such as a floor or the side of a crate, get none. From 0.0 to 1.0. |
| `rimWidth` | How far the rim light reaches in. Cloth and leather start at 0.25, because a wide rim fills the sides of folds and pleats. From 0.0 to 1.0. |
| `shadowColor` | The color is multiplied by this in the shadow. Linear red, green and blue, 0 to 1. |
| `shadowEdge` | Where light turns into shadow. Higher values give more shadow. From -1.0 to 1.0. |
| `shine` | Stepped shine: spot for leather and lacquer, band for hair, metal for brass and steel. |
| `shineSize` | How large the spot or how wide the band is. From 0.0 to 1.0. |
| `shineStrength` | How bright the stepped shine is. From 0.0 to 1.0. |
| `softness` | 0 is a crisp edge between tones, 1 a wide blend. From 0.0 to 1.0. |
| `speckle` | Darker and lighter flecks as in stone, bark and rough plaster. From 0.0 to 1.0. |
| `speckleSize` | How large one fleck is, in meters. From 0.0001 to 10.0. |
| `tones` | 1 shows the plain color, 2 adds a shadow tone, 3 adds a deeper accent. |
| `wear` | Lighter, worn places along edges and ridges, found from the shape and broken up like brushwork. For leather, wood and painted things. 0 shows none. From 0.0 to 1.0. |
| `wearSize` | How wide the worn edge is, in meters. From 0.0001 to 10.0. |

**Color.** A drawn surface shows exactly the color you pick on its lit side, whichever film curve the scene uses. Only AgX cannot reach the very strongest colors and comes as close as it can. Realistic objects beside it keep the curve.

**Lights.** One light draws the shadow shape: the first sun with shadows, or else the strongest light. A second sun becomes the rim light. With `backLight`, a sun or lamp that stands behind the figure gives the rim its color and strength, as a golden evening sky does. The presets for faces and eyes start without a rim, and the one for cloth is faint, so raise `rim` where the light should catch. Lamps make stepped pools of light.

**Far away.** Haze makes lines paler and thinner along with their surfaces. Set it under Atmosphere in the scene's light, in the color of the sky, so that a distant castle lies back and the figure stands out.

**The whole picture.** The film look *Storybook* quiets all colors and lays one warm light over them. Scripts pass `colorLook` as `storybook` to `configure_post_process`, and `filmGrain` for the grain of paper.

**Paint the shadow.** The fourth value of a painted corner color moves the shadow edge and leaves the color alone: 1 is neutral, lower values pull the shadow over that place. Scripts pass four values per corner in `colors`.

**Final pictures.** The noise filter cleans the picture first, and the lines come on top, so they stay crisp. The color among the separate layers has them too. Depth, direction, base color and the light of single light groups stay without lines.

**Limits.** Above about 11,500 pixels in height, a line no longer grows with the picture and looks thinner. Exported game files carry the plain material, and the export report says so. Ray traced pictures keep the lines in mirrors and behind clear glass, a little softer the farther away the thing in the mirror is. The working view shows no lines there, and rough metal and frosted glass blur them away. Pictures for 360° or stereo have no lines. Close around a drawn figure, colored glass throws no shadow onto it in the working view.

## Your own lines

Mark edges as seams or as sharp in the mesh, then switch on `seamLines` or `sharpLines`. Every marked edge gets an inner line, also on a flat surface.

Paint how heavy the lines are with **On Points and Faces** on the Paint page: switch from Color to Line Weight and drag over the shape. 0% takes the lines away. Scripts and agents use `lineWeight` of `mesh_paint_colors`. The surface keeps its color. Narrow things such as single locks of hair get thinner lines on their own.

The preset `flat` draws no lines. Set `line` to 1 after it for a flat shape with an outline, such as an eye. A material without lines also gets none where it lies on another one.

## Cutout pictures

Lines go around everything that is at least half as opaque as the cutoff of the material. Draw the holes of lace a third opaque and only the outer edge of the lace gets a line. Give cutouts a crisp edge: around a wide, blurry one, the line sits slightly outside the visible shape.
