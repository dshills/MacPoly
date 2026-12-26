# Smithsonian museum models

Open **Library > Online**, choose **Smithsonian** and leave resolution on **Auto**. Try “Wright Flyer” in **Air and Space**, “Morse” in **American History**, or “Woolly mammoth” in **Fossils**. You can also search by Smithsonian record ID. Each model has one fixed download size. Museum and department names group related models.

The bundled index covers 323 textured models across 19 categories. Search works offline. Thumbnails and uncached models need a network connection. MacPoly fetches the selected binary glTF file directly from the Smithsonian. No Smithsonian or Hugging Face account is required.

## Sources and rights

Each model links to its [Smithsonian Voyager](https://3d.si.edu/) package. Credits retain its museum or department, source URL, CC0 designation and revision. The revision combines the source file's SHA-256 digest with the unit used during import.

The generator reads the [pinned Smithsonian Open Access 3D metadata snapshot](https://huggingface.co/datasets/hugging-3d/smithsonian-open-access-3d/tree/5440d125d315272083a991c232d1158eb2038932). It checks for [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) on the individual 3D media entry in the included Smithsonian record and matches the exact download URL to its listed resources. A public record or image alone cannot qualify a model. The [Smithsonian Open Access FAQ](https://www.si.edu/openaccess/faq) explains reuse, suggested credit and possible third-party rights.

## Import and scale

The selection uses textured, low-resolution GLBs without Draco compression, up to 300,000 faces and 40 MiB per file. The generator limits repeated titles and similar zoological specimens. It omits models with known ambiguous units. The provider verifies the advertised byte count and SHA-256 before writing the file. Changed downloads fail verification until the catalog is reviewed and updated.

Dimensions are estimated X, Y and Z mesh extents in metres. They describe the scan, which can include a mount, gaps or several parts. Measurements in the source catalog and transformed scene bounds may differ. For centimetre, millimetre and inch exports, MacPoly adds a scaled parent to each glTF scene, keeping vertex data and textures intact. The [1903 Wright Flyer](https://3d-api.si.edu/voyager/3d_package:d8c62e5e-4ebc-11ea-b77f-2e728ce88125) already spans 12.29 metres in the GLB despite a centimetre label. It retains its original scale.

## Rebuild and verify

From the repository root, run the following commands with Python 3 and curl available.

```sh
python3 -m venv .build/smithsonian-venv
.build/smithsonian-venv/bin/python -m pip install duckdb
.build/smithsonian-venv/bin/python Scripts/smithsonian_catalog.py
```

The generator downloads only metadata shards, checks their SHA-256 digests, caches them in `.build/Smithsonian` and writes `Sources/PolyJobs/SmithsonianCatalog.swift`. To update the snapshot, review the source revision, shard digests, licenses, scale exceptions and selection together.

Run `SmithsonianProviderTests` for offline catalog, integrity and GLB conversion checks. Set `MACPOLY_SMITHSONIAN_LIVE=1` in the test process to fetch the Morse-Vail telegraph key, verify the source bytes and check its millimetre-to-metre scale.
