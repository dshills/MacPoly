# Anime look

Any material can be drawn as in a hand-drawn film: a few clean tones in place of soft light, and ink lines around shapes, in folds and between materials. The working view and final pictures use the same rules, so both show the same drawing.

**In the app:** Surface panel, **Anime Look**, switch on *Draw with clean tones and ink lines*, and pick a kind of surface under **Start From**.

**For scripts and agents:** `material_anime` with `materials`, `action` (`set`, `remove`, `inspect`), a `preset` and any of the settings below. `set` changes only what you pass.

| Preset | For |
|---|---|
| `cloth` | Three tones, shadows inside folds |
| `skin`, `face` | Two pale, soft tones. A face takes light as one smooth egg, so a nose throws no hard shadow |
| `hair` | A band of shine around the head |
| `leather` | A small, stepped spot in the color of the leather |
| `metal` | Dark, middle and bright steps |
| `scenery` | Quiet lines that get thinner with distance |
| `flat` | The plain color with lines, for eyes, glowing things and clouds |

| Setting | What it does |
|---|---|
| `accentColor` | The color is multiplied by this in the deepest places. Linear red, green and blue, 0 to 1. |
| `accentEdge` | Where the shadow turns into the deeper accent. Used with three tones. From -1.0 to 1.0. |
| `borders` | Draw a line where this material meets another one on the same object. Both materials have to allow it. |
| `calm` | Shades the part as one smooth egg, so that a nose or cheek throws no hard shadow. For faces. From 0.0 to 1.0. |
| `fade` | Lines get thinner beyond this distance from the camera in meters. 0 keeps them the same. From 0.0 to 1000.0. |
| `foldShade` | Narrow, pointed shadows where cloth folds inward. From 0.0 to 1.0. |
| `foldSize` | How wide a fold is, in meters. Wider values find broad folds, small ones find fine pleats. From 0.001 to 10.0. |
| `folds` | How easily folds and creases get a line. 0 draws none. From 0.0 to 1.0. |
| `gradient` | A quiet change of brightness inside each tone. 0 keeps every tone flat. From 0.0 to 1.0. |
| `inkColor` | The color of the lines. Linear red, green and blue, 0 to 1. |
| `innerLine` | Thickness of lines inside the shape, compared with the outer one. From 0.0 to 1.0. |
| `line` | Thickness of the outer ink line. 0 draws no lines. From 0.0 to 4.0. |
| `paper` | A quiet, uneven pigment as on paper. From 0.0 to 1.0. |
| `receivedShadow` | How strongly the shadows of other shapes fall on this one. From 0.0 to 1.0. |
| `rim` | A bright edge on the side away from the main light. From 0.0 to 1.0. |
| `rimWidth` | How far the rim light reaches in. From 0.0 to 1.0. |
| `shadowColor` | The color is multiplied by this in the shadow. Linear red, green and blue, 0 to 1. |
| `shadowEdge` | Where light turns into shadow. Higher values give more shadow. From -1.0 to 1.0. |
| `shine` | Stepped shine: spot for leather and lacquer, band for hair, metal for brass and steel. |
| `shineSize` | How large the spot or how wide the band is. From 0.0 to 1.0. |
| `shineStrength` | How bright the stepped shine is. From 0.0 to 1.0. |
| `softness` | 0 is a crisp edge between tones, 1 a wide blend. From 0.0 to 1.0. |
| `tones` | 1 shows the plain color, 2 adds a shadow tone, 3 adds a deeper accent. |

**Lights.** One light draws the shadow shape: the first sun with shadows, or else the strongest light. A second sun becomes the rim light. Lamps make stepped pools of light.

**Paint the shadow.** The fourth value of a painted corner color moves the shadow edge and leaves the color alone: 1 is neutral, lower values pull the shadow over that place. Scripts pass four values per corner in `colors`.

**Limits.** Exported game files carry the plain material, and the export report says so. Drawn surfaces do not appear with lines in reflections or behind glass, and pictures for 360° or stereo have no lines.
