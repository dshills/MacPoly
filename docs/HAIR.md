# Hair

Give a character a hairstyle in one click, or groom hair and fur by hand on any mesh. Both stay adjustable.

## A hairstyle for a character

Select a character and open **Hair** in the inspector. Choose Short, Swept, Spiky, Curly, Bob, Long, Ponytail, Bun or Braid. The hair is measured to the head, so it also fits an imported character whose bones have common names.

| Setting | What it does |
| --- | --- |
| Finish | **Locks** are solid shapes for low-poly characters. **Cards** are thin strips with a drawn picture of strands, for detailed characters. **Strands** are single hairs for close-ups. While you work, the view shows a share of very full hair, each hair a little wider. Final pictures show all of it. |
| Length, Volume | How long the hair is and how far it stands off the head |
| Part | Where the hair divides, from one side to the other |
| Curl, Mess | How much it winds, and how untidy it is |
| Density | More or fewer locks, which also changes the triangle count |
| Color | Also colors the painted scalp of a MacPoly character. The brows take a slightly darker shade, until you give their material a color of its own. A fringe ends above them, also when the character raises its brows. Hair follows the color **Hair** of the palette, in every finish and look, until you choose another color |
| Shuffle | The same style with locks in other places |

The panel shows how many triangles the hair has. You can change the style and every setting at any time, also after saving and opening the project.

The hair is a mesh of its own that follows the head bone. Long hair also follows the chest a little. It goes out with the character to GLB, glTF and FBX. Single strands do not go into those files, so choose Locks or Cards for games.

Agents use `character_hair`, and scripts use `character.hair`. Leave out a setting to keep it.

## Hair drawn in layers

For anime and game characters, choose **Twin Braids**, **Flowing**, **Layered** or **High Ponytail** under **Drawn in Layers**. This hair is made of solid, pointed locks and plaited braids that follow guide curves around the head. Each part is a layer, such as the fringe, the back or the braids. Choose a layer to change its settings, or add, duplicate, rename and remove layers. Every change is one undo step.

| Setting | What it does |
| --- | --- |
| Locks | How many locks follow each guide |
| Width, Thickness | The size of a lock or a whole braid |
| Taper | From a wide lock with a short point to one that narrows all the way |
| Bend, Twist, Curl | A swing to one side and back, turns of the lock around itself, and ringlets. On a braid, Twist turns its front to one side |
| Fine Lines | How densely fine drawn lines run along each strand of a braid. They are part of the picture on the hair, so they add no triangles |
| Roundness | For braids: how round the links are. Low values take fewer triangles, for games. High values are for pictures from close by |
| Split Tips | Into how many points the tip of a lock divides |
| Loose Strands | Fine strands that go their own way |
| Spread, Bunch | How far locks lie apart at the root, and how far they come together at the tip |
| Mess | How far the locks differ in length and place |
| Depth | How much of the hair takes the darker tone |
| Length | How long the hair is, as a share of its guides |
| Shine | How tall a painted band of light across the locks is. The ready styles leave it at 0, because their look brings a soft band |
| Plaits, Loose End | For braids: how often the strands cross, and how long the end is |
| Ribbon | Ties the end of a braid, or the roots of locks such as a ponytail, with a bow |
| On Both Sides | Also grows the layer on the other side of the head |

**Swing** and **Stiffness** are for all layers together. Braids and long locks have bones of their own under the head bone, and these settings decide how the bones trail behind the motion of the head. The swing is written into the clips of the figure as ordinary keys, whenever the hair changes and when ready moves are added. A clip in which you keyed a bone of the hair yourself stays as it is. In a still pose the hair settles as well: when you turn the head, braids hang down beside the body and its clothes, in the same undo step. A strand that you posed yourself stays. With Swing at 0 the hair has no bones and follows the head and chest. When a figure wears two pieces of drawn hair, only the first has bones. The loose ends of a braid have a bone each: they fan out in fast air and lie together again at rest.

**Over the Eyes** says how much of the eyes the hair may cover. At 0 every lock that would hide an eye ends above it, and long locks bend around it. At 1 the hair falls exactly as drawn. It looks at the head that wears the hair, so a fringe made for one face also fits another with larger or lower eyes. Single fine hairs may cross the eyes, unless the setting is 0. New drawn styles start at 0.3, and scripts and agents set it with `overEyes`.

**Three clear tones:** drawn hair has a dark tone, the color of the hair and a band of light. **Gaps** in each layer opens dark gaps between its locks, which begin wide at the root and run out toward the tip. **Shine** in each layer is how wide the band of light is there. For all layers together, **Shine Height** moves the band up or down, **Shine Strength** makes it brighter, and **Dark Tone** deepens gaps, roots and undersides. Scripts and agents set them with `gaps` and `shine` in a layer and `shineHeight`, `shineStrength` and `darkness` for the hair.

**Hats and clothes:** when you dress a figure, its drawn hair follows by itself, in the same undo step. Under a hat it lies flat inside the crown and comes out below the brim. Braids and long locks lie on top of a jacket, and their bones go along, so they swing over it. Take the hat or the jacket off, and the hair is back as it was. Hair whose shape you changed by hand stays as you made it.

Drawn hair starts with clean tones and ink lines, as in a hand-drawn film. Change or switch that off under **Anime Look** in the Surface panel. **Ribbon** picks the color of all ribbons, and scripts and agents set it with `ribbonColor`.

The band of light and the darker tone are materials of their own, **Hair Shine** and **Hair Shade**. They follow the hair color, also through the palette, until you give them another color. They are part of the shape and not a picture, so they stay sharp from close by and go into game files.

Every lock also carries fine lines and quiet tones that run along it, as from a pen, and a darker root. They come from one small picture, **Hair Lines**, which takes on any hair color.

Agents and scripts choose `twin_braids`, `flowing`, `layered` or `high_ponytail` as the style. The reply lists the layers. `layers` then changes them by name, for example `[{"name": "Fringe", "locks": 4, "width": 0.05}]`. A new name makes a layer, from `guides` or from the layer named in `like`. `character_hair` with only `character` lists the layers and changes nothing.

To draw a lock yourself, click **Draw Locks** above the list of layers and drag in the 3D view from the head to the tip. The lock lies on the head and hangs free below it. All drawn locks share the layer Drawn Locks, so its settings change them together. Undo takes the last lock back, and Escape stops drawing. To trace a picture, choose **File > Add Reference Pictures**, turn the view until the head stands like the painted one, and click **Use This View**. Then choose **Set Size from Two Points**, click between the painted brows and on the chin, and click **Match the Head**. The picture takes the place, the size and the lean of the head.

To bend a lock, click **Shape Locks** beside it. The guides of the chosen layer show in the view, and you drag any of their points. The points beside it follow softly, the root slides over the skin, and nothing sinks into the head. Click a lock of another layer to choose that layer. **Delete** removes the lock you touched last, and **Esc** stops.

To draw hair after a picture, agents and scripts say with `picture` where the head stands in it: `center` in pixels from the upper left corner, `size` in pixels from chin to crown, and `turn`, `nod` and `lean` in degrees. A layer then takes `traced` instead of `guides`: lines over the picture from root to tip. A point is `[x, y]`, which lies a little over the skin, or `[x, y, lift]`, where 1 is the height of the head, or `[x, y, lift, depth]` for hair that hangs free, with the depth toward the viewer from the middle of the head.

## Groomed hair and fur

Bind guides to a mesh under **Hair and Fur**, or on a character under **Hair**, in **Comb by Hand** or **Fur on the Body**. Then turn on **Brush in viewport** and drag on the mesh. The finished hair shows while you brush. A stroke is one undo step, and Esc cancels it.

| Brush | What it does | Inverted |
| --- | --- | --- |
| Comb | Lays hair along the stroke | Against the stroke |
| Grab | Pulls only the part of the hair under the brush | Pushes it |
| Slide | Moves the roots along the surface | The other way |
| Pinch | Gathers hair toward the brush | Spreads it |
| Puff | Raises hair from the surface | Lays it flat |
| Smooth | Takes kinks out | |
| Grow, Trim | Longer or shorter hair | The opposite |
| Density, Thickness | More hair, thicker hair | Less, finer |

Comb, Grab, Slide, Pinch and Puff keep the length of each hair, and combed hair stays out of the body.

These settings change how the finished hair looks and leave the combed guides alone, so you can turn them up, down or off later.

| Setting | What it does |
| --- | --- |
| Extra Hairs | Hairs around each guide |
| Clump | Pulls the tips of those hairs to their guide |
| Curl | From loose waves to tight ringlets |
| Frizz | Lets each hair wander on its own |
| Braid | Plaits the hairs of each guide into three strands. Use at least 5 extra hairs, and few long guides. |

Curled, frizzy and braided hair needs more pieces for each hair. A layer holds up to 500,000 pieces. Agents set the same values with `configure` in `mesh_groom`.
