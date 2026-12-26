# Game assets

The Kenney and Quaternius catalogs ship with MacPoly. Models and motion files download on demand. Both creators publish the included assets under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). MacPoly keeps the creator, original page and source revision with the imported objects so users can trace them back to the creators.

## Kenney

The catalog includes 858 models from 14 kits, including 24 skinned characters. The three Animated Characters kits cover [Protagonists](https://kenney.nl/assets/animated-characters-protagonists), Retro and Survivors. The other kits are Mini Forest, Mini Dungeon, Mini Arcade, Mini Arena, Car, Castle, Fantasy Town, Pirate, Platformer, Space and Survival.

[Kenney's support page](https://kenney.nl/support) describes the game asset license. The [pinned mirror license](https://github.com/Hidencod/tge-assets/blob/910146fb1a9e598f9eafd3bf0fa6ef8294d5f693/LICENSE) also covers the self-contained GLB conversions and WebP thumbnails. MacPoly uses one GLB per model and retains embedded animation clips. Each GLB has its own measured size and SHA-256 in the generated index. Thumbnails come from the same Git revision. Displayed dimensions estimate the resting bounds of the meshes in metres.

## Quaternius

[Universal Animation Library](https://quaternius.com/packs/universalanimationlibrary.html) and [Universal Animation Library 2](https://quaternius.com/packs/universalanimationlibrary2.html) supply two rigged mannequins and 43 named clips each, including one T-pose reference per library. MacPoly uses the free Standard editions without baked root motion. A character entry imports a mannequin in its rest pose. Each animation entry includes the original rigged mannequin with just that clip. The male and female mannequins are separate character entries. Preview colors distinguish the two libraries and do not alter the downloaded models.

The [pinned mirror manifest](https://github.com/WaviestSun/atelier-packs/blob/d48d10b1d1cd3dbfdbec0acd790cd72ebb1d9154/README.md) lists the original releases and their checksums. The [first release license](https://github.com/WaviestSun/atelier-packs/releases/download/characters-1/License.txt) and `Universal Animation Library 2[Standard]/License.txt` inside the second ZIP both identify Quaternius and CC0 1.0.

| Library | Download bytes | SHA-256 |
| --- | ---: | --- |
| [UAL 1 GLB](https://github.com/WaviestSun/atelier-packs/releases/download/characters-1/UAL1_Standard.glb) | 7,618,436 | `69591853d817488edaa8fd9bf8fc1d821eaeaf789f8627b3cd23b41c4ed67997` |
| [UAL 2 ZIP](https://github.com/WaviestSun/atelier-packs/releases/download/packs-2/Universal-Animation-Library-2-Standard.zip) | 18,735,003 | `4008ea208a604773a2b2177d965f0f5d3195498b5bf838c3f5785d68e95f2a68` |

The first item in each library downloads the shared file. Further installs reuse the verified copy in the user's `Caches/MacPoly/GamePacks` directory until eviction. The ZIP reader selects only the named GLBs for the second motion library and female mannequin. It never writes archive paths to disk. MacPoly filters the GLB animation list while preserving the binary buffer offsets.

## Rebuilding the index

Run from the repository root with Python 3 and Blender 5.3. The large source files and individual previews stay under `.build`. Review the upstream licenses and checksums again before changing a revision.

```sh
folder=.build/gamepacks
mkdir -p "$folder"
curl -L --fail https://codeload.github.com/Hidencod/tge-assets/zip/910146fb1a9e598f9eafd3bf0fa6ef8294d5f693 -o "$folder/source.zip"
curl -L --fail https://github.com/WaviestSun/atelier-packs/releases/download/characters-1/UAL1_Standard.glb -o "$folder/ual.glb"
curl -L --fail https://github.com/WaviestSun/atelier-packs/releases/download/packs-2/Universal-Animation-Library-2-Standard.zip -o "$folder/ual2.zip"
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup --disable-autoexec --python-exit-code 1 -P Scripts/game_pack_poses.py -- "$folder"
python3 Scripts/game_pack_catalog.py "$folder"
```

The generator verifies the selected kits, GLB metadata, checksums and all 88 transparent preview images. Its output is `Sources/PolyJobs/GamePackCatalog.swift`. The app does not need Blender or Python.

## Integration checks

Run `PolyJobsTests/GameAssetProviderTests` with `MACPOLY_GAME_PACK_LIVE=1` in the test environment to fetch a Kenney adventurer and both Quaternius libraries into a temporary cache. To run the same checks offline, put the mirror's `packs/animated-characters-protagonists/adventurer.glb` under the folder alongside `ual.glb` and `ual2.zip`, then set `MACPOLY_GAME_PACK_FIXTURES` to that folder's absolute path. The test checks both rest rigs and samples the walking and harvesting clips on the native meshes. The remaining tests run without a network connection or fixtures.
