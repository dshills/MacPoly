# Scripting cookbook

A script can build the same arrangement with a different parameter every time. In **File → New Empty Scene**, start a new project. Open **Edit → Scripts…**, choose an example from the file menu or paste a Python recipe into a new script. Review what it asks to do, then choose **Run**. A successful run makes one undo step.

![A script open in the editor beside MacPoly’s canvas](shots/scripts-new.webp)

## Compare five finishes

![Five copper spheres on a dark table, polished on the left and increasingly rough on the right](shots/finishes.webp)

Run [finishes.py](../../Examples/Scripting/finishes.py) in an empty scene. Select the *Counter* camera and render frame 0 in **Realistic** quality. The image above uses 50 samples at 1280 × 720 in the command-line renderer.

The script changes one material property across five equally sized spheres. The values run from **0.08** to **0.85**. Look at the rectangular window reflection. Its edges spread as the surface gets rougher. Try replacing the tuple with five copies of **0.38**. Any remaining differences come from the placement and lighting.

From a repository checkout, run these commands with the helper from your app. The temporary directory keeps repeated trials separate.

```sh
cli="/Applications/MacPoly.app/Contents/Helpers/macpoly"
out="$(mktemp -d)"
"$cli" script run Examples/Scripting/finishes.py \
  --output "$out/Finishes.macpoly" --allow document.edit,material.edit
"$cli" render "$out/Finishes.macpoly" --frame 0 --engine pathtracer \
  --spp 50 --width 1280 --height 720 --output "$out/Finishes.png"
echo "$out"
```

## Give a stool another leg

Open [stool.py](../../Examples/Scripting/stool.py). The loop spaces the legs by dividing a full turn by their count. Run it once with three, undo and try four. From the same shell as above, pass the count after the double dash.

```sh
"$cli" script run Examples/Scripting/stool.py --output "$out/Stool.macpoly" \
  --allow document.edit,mesh.read,mesh.edit,material.edit,modifier.edit -- 4
```

Check the Scene list for one seat and four legs. The inset uses the top face. The recessed seat and beveled edge are good places to inspect under side lighting.

## Repeat a set of crates

Open [crates.py](../../Examples/Scripting/crates.py). Add `random.seed(42)` after the imports so successive runs use the same sizes and colors. Generate one set, undo, then change the spacing from 1.5 to 2 in both position expressions. Compare the rows from above. Keep the seed fixed until you have chosen the spacing.

## Diagnose a stopped run

Use **Show Line** for an error. Check the object name, the requested permissions and the project you started from. On the command line, **--preview** runs without saving the project. Scripts that explicitly write files can still do so. Give those scripts a fresh output folder. Review a script from an agent before allowing it to run.

[Direct an AI](creator.md) · [Permissions and language libraries](../SCRIPTING.md) · [Recipes in six languages](../../Examples/Scripting/)
