# Character reference study

## Optional local illustration

Use a built Veyra checkout with a working local FLUX.2 klein 4B installation.
The script builds VeyraCore in MacPoly's scratch directory. It uses the
managed runtime in Veyra's .build/Veyra.app/Contents/Resources. Set
VEYRA_RESOURCES to use another copy of that resources folder.

From the MacPoly checkout, supply a new output folder under an existing parent.

```sh
Scripts/ReferenceFigure/generate.sh /path/to/Veyra "/path/to/FLUX.2 klein 4B" \
    Scripts/ReferenceFigure/Alice.json /tmp/MyReferences
```

The result includes Stand.png and References.veyraproject with the attempt
history. Edit a copy of Alice.json to try other prompts and seeds. Each run
can have one to eight requests with distinct names. Inspect the picture
before using it. A model can draw an impossible grip or a hidden joint.
