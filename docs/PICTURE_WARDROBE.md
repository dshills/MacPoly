# Fit hair and a skirt from a picture

Open **Character from Picture** with a full-length front view. Choose **Fit hair and skirt…** in the figure settings. You can fit just the hair or just the skirt.

1. Place the teal dot just inside an outer hair tip below eye level. Choose **From length** for a short layered cut or long flowing locks. You can instead choose braids, a ponytail or another cut and change the curl of the locks.
2. For a skirt, turn on **Skirt hem** and place the orange dot just inside an outer bottom corner between the hips and feet. Mark the lower skirt, leaving the train of a storybook dress out of the measurement.
3. Check the hair, top and skirt swatches. Turn off **Take colors from picture** to keep the current palette. A clear sample leaves the current color unchanged.
4. Click **Fit**, turn the preview and try **Walk**. Adjust the colors with the eyedropper or the cut with the Hair picker. **Adjust hair and skirt…** reopens the marks. **Clear fit** restores the preset dimensions and keeps the current color and outfit choices.
5. Add the character. The generated hair guides, garment layers and motion keys belong to the character. Edit them with the existing hair and clothing tools. You can discard the picture.

## How the fit works

The hair mark gives half-width and drop relative to the eye midpoint in units of head height. The skirt mark gives half-width about the hip center and height above the soles as fractions of figure height. Each measurement accounts for the picture's aspect ratio. Five samples inward from a mark give a median linear color. The top uses the middle of the torso.

The fit mirrors one side. A front view with little perspective and the tips visible works best. The character's head, shoulders, hips, garment layers and existing motion solver determine the depth. Very short or long measurements stop at the safe limits for the cut and the hem. With a base outfit the skirt mark adds a folded tiered skirt. Printed and storybook outfits keep their separate lace, print and train choices. Motion uses the same body clearance and collision approximations as the other hair and skirt tools. Check turns and extreme poses for clipping.

## Integration

Call `reference.wardrobe(hairTip:hem:curl:)` using points from zero to one, measured from the top left. Leave either point nil to skip that measurement. Merge `fit.colors` into the body if wanted. Pass `fit.hair` or a chosen cut, the chosen skirt and `wardrobe: fit` to `NewFigure.add`. Include the effect of these options in preview caches. The original method defaults keep earlier workflows unchanged.

### Rowan comparison

A pin on the hair and one on the skirt measure both sides by symmetry. A short, narrow unprinted skirt uses a single pleated layer. Three columns of color samples reduce the effect of buttons along a center seam. This models silhouette and color. It does not recreate every seam or fastener from pixels.

For the 1.72 m test character the marked skirt width was 42.39 cm, with the bottom 71.14 cm above the ground. In Blender 5.3.0, at frame zero of the imported walk, the skirt width changed from 77.56 to 50.02 cm. The lowest point rose from 32.79 to 66.87 cm. The mesh needs room for leg movement, and the animated pose affects the outline. Neither measurement is an exact match.
