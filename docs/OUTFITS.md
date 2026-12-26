# Outfits

Dress a character in clothes that fit its body. The same outfit fits every build, from low-poly to detailed. The clothes bend with the character and go into game files with it.

## Dress a character

Select a character and open **Outfit** in the inspector. Click a whole outfit, or put on single pieces. You can also drag a tile onto a character in the 3D view. A whole outfit replaces what the character wears, and a single piece joins it.

| Outfit | Pieces |
| --- | --- |
| Everyday | T-shirt, trousers, low boots |
| Explorer | Trousers, shirt, boots, jacket, hat |
| Rider | Close trousers, shirt, tall boots, red jacket |
| Winter | Wide trousers, shirt, wide boots, thick jacket |

Click a piece that is worn to change it.

| Setting | What it does |
| --- | --- |
| Looseness | From close to the body to wide |
| Length | The hem of a shirt or jacket, or the legs of trousers. For boots it is the height, for a hat the brim, and for gloves how far they reach up the arm. |
| Sleeves | For a shirt or jacket, from short to the wrist. For gloves it is **Fingers**: free from the first joint on, up to covered tips |
| Colors | One for the cloth and one for the collar, waistband, sole or band |

The clothes follow a slider while you drag it. If fitting a detailed character takes too long for that, they follow when you let go.

New clothes take the colors of the project palette when the project has one. Clothes that you gave a color of your own keep it.

A drawn character gets drawn clothes: new pieces take the [anime look](ANIME_LOOK.md) of cloth or leather in their own colors. On a realistic character they stay realistic. A look that you set on a piece by hand stays when you change its size or color.

## Fit Again

The clothes are fitted to the body as it is at that moment. After you change the body, click **Fit Again**. It also plays through the clips of the character and lists the moments where something shows through. Click a line to see that moment. More looseness usually helps. Use it after you add a recorded move too, because recorded moves can bend further than the ready ones.

## Triangles

The panel shows how many triangles the clothes have. **Limit** sets the most that all pieces together may have. If the number is too small, MacPoly names the smallest one that works.

## In game files

Each piece is a mesh of its own on the bones of the character. The skin under the clothes is left out, so it cannot show through and costs no triangles. Take a piece off and the skin comes back.

Skirts, overskirts, collars, puffed sleeves and cuffs are made as ruffles. They follow the bones and are no moving cloth. There are no capes or shorts among the ready pieces.

Agents use `character_dress`, and scripts use `character.dress`. Leave out a setting to keep it. Ruffles have `character_ruffle` and `character.ruffle`, see [the agent guide](MCP.md).

Shirts and jackets have a waist, folds at elbow, armpit and waist, and a hem that falls in soft waves. Figures with few triangles stay plain. Collars end below the chin, so mouth and chin stay free on every body.
