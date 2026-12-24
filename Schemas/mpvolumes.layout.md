# MacPoly Binary Volume Layout (`.mpvolumes` v1.0)

**Applies to:** `.macpoly/volumes/<object uuid>.mpvolumes`

One member holds the baked smoke or fire of one object, over a range of frames. All numbers are little-endian. There is no padding between the parts.

| Offset | Size | Type | Field |
| --- | --- | --- | --- |
| 0 | 4 | `char[4]` | `MPVB` |
| 4 | 2 | `uint16` | Major version, `1` |
| 6 | 2 | `uint16` | Minor version, `0` |
| 8 | 12 | `uint32[3]` | Cells along x, y and z. At most 256 each and 2,097,152 in all |
| 20 | 4 | `uint32` | Frame count `F`, from 1 to 2,000 |
| 24 | 8 | `int64` | First frame |
| 32 | 8 | `float64` | Frames per second |
| 40 | 8 | `uint64` | Length of the whole file in bytes, at most 480 MiB. All bakes of a project take at most 1 GiB |
| 48 | 32 | `uint8[32]` | SHA-256 of everything the bake read |
| 80 | 16 × F | `uint64[2]` | Offset from the start of the file and size of each frame |
| 80 + 16 × F | | | The frames, one after the other |

A frame starts with one bit for each brick of 8 × 8 × 8 cells, low bit first, rounded up to whole bytes. A set bit means that the brick follows, with 2,048 bytes. Bricks and cells run along x first, then y, then z. Cells outside the box are zero.

A cell is a half-float density, then an 8-bit temperature and an 8-bit flame that stand for 0 to 1.

`scene.json` lists each bake in `volumeBakes` with the SHA-256 of the file. A reader leaves out a bake that is missing, not listed, malformed or different, names its object, and opens the rest of the project.
