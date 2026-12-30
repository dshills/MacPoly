# Last Train · Rain Check

This shot revisits the Night Shift street, counter and umbrella portraits with the same five cameras. Priya grips the umbrella and bag. The coat has raglan seams and rain beads, and the scarf uses a rib knit. The actors have baked expressions, separate hair grooms and camera-specific modeled catchlights. The clothing and hands are posed for stills.

## View the local gallery

Open **Last Train.html** beside the five PNGs. Keys 1–5 select the camera. Zooming into Street or Wide brings in the Rain and Bar frames. **Compare.html** uses the earlier Priya, Supper and Umbrella PNGs in the gallery's Before folder. Drag the divider to compare the two shots.

The private Studio library, assembled MacPoly document, image outputs and local input textures stay outside Git. Gallery.sha256 identifies the approved frames, original package manifest and texture files. To check the saved gallery, set GALLERY to its absolute path and run these commands from the repository root.

```sh
shot="$PWD/Scripts/Shots/LastTrain"
(cd "$GALLERY" && shasum -a 256 -c "$shot/Gallery.sha256")
python3 "$shot/Workshop/verify.py" "$GALLERY"
node "$shot/Workshop/check-projection.js" "$GALLERY"
```

The projection check samples how the close-up frames align with the wider cameras. The two Swift checks, qa.swift and compare.swift, open the local pages in offscreen WebKit views. Compile each with `xcrun swiftc -parse-as-library -swift-version 5` and pass the gallery path when running from a scratch directory. They save screenshots there.

## Rebuild on Apple silicon

Use Xcode, Python 3 and a matching MacPoly Release build. Set PORTRAITS to the local Character Studio directory containing the four named .macpoly portraits. Set PRODUCTS and GEOMETRY_HEADERS if the libraries and geometry headers live outside the default checkout locations. The original build used the Release libraries from 6ecb3a129. MACPOLY_BIN can select a CLI in place of the installed helper.

Start from the repository root. The four local JPGs are the color and OpenGL normal maps for Poly Haven's [Asphalt Track](https://polyhaven.com/a/asphalt_track) and [Concrete Wall 005](https://polyhaven.com/a/concrete_wall_005). The included sign atlas and layout can optionally be regenerated together using typecase.py, Pillow and the local Japanese fonts.

```sh
set -e
export MACPOLY_ROOT="$PWD"
shot="$PWD/Scripts/Shots/LastTrain"
work=$(mktemp -d "$PWD/.build/RainCheck.XXXXXXXX")
cp -R "$shot/Workshop/." "$work/"
cp "$GALLERY"/Workshop/*.jpg "$shot"/*.html "$work/"
cp -R "$GALLERY/Before" "$work/"
cd "$work"
clang -O3 -dynamiclib rough.c -o rough.dylib
clang -O3 surface.c -lz -o surface
./surface
clang -O3 weave.c -lz -o weave
./weave
bash actor.sh
./Actor Priya Kenji Amara Evan
bash eyes.sh
./Eyes
bash compile.sh
bash run
bash render.sh
python3 verify.py .
node check-projection.js .
```

The generators create fresh identifiers. Use the checksums for the original gallery and the structural checks for rebuilds.
