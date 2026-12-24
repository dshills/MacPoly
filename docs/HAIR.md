# Hair

Give a character a hairstyle in one click, or groom hair and fur by hand on any mesh. Both stay adjustable.

## A hairstyle for a character

Select a character and open **Hair** in the inspector. Choose Short, Swept, Spiky, Curly, Bob, Long, Ponytail, Bun or Braid. The hair is measured to the head, so it also fits an imported character whose bones have common names.

| Setting | What it does |
| --- | --- |
| Finish | **Locks** are solid shapes for low-poly characters. **Cards** are thin strips with a drawn picture of strands, for detailed characters. **Strands** are single hairs for close-ups. |
| Length, Volume | How long the hair is and how far it stands off the head |
| Part | Where the hair divides, from one side to the other |
| Curl, Mess | How much it winds, and how untidy it is |
| Density | More or fewer locks, which also changes the triangle count |
| Color | Also colors the painted scalp of a MacPoly character |
| Shuffle | The same style with locks in other places |

The panel shows how many triangles the hair has. You can change the style and every setting at any time, also after saving and opening the project.

The hair is a mesh of its own that follows the head bone. Long hair also follows the chest a little. It goes out with the character to GLB, glTF and FBX. Single strands do not go into those files, so choose Locks or Cards for games.

Agents use `character_hair`, and scripts use `character.hair`. Leave out a setting to keep it.

## Groomed hair and fur

Bind guides to a mesh under **Hair and Fur** and comb them on the canvas. These settings change how the finished hair looks and leave the combed guides alone, so you can turn them up, down or off later.

| Setting | What it does |
| --- | --- |
| Extra Hairs | Hairs around each guide |
| Clump | Pulls the tips of those hairs to their guide |
| Curl | From loose waves to tight ringlets |
| Frizz | Lets each hair wander on its own |
| Braid | Plaits the hairs of each guide into three strands. Use at least 5 extra hairs, and few long guides. |

Curled, frizzy and braided hair needs more pieces for each hair. A layer holds up to 500,000 pieces. Agents set the same values with `configure` in `mesh_groom`.
