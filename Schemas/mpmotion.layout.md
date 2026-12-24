# MacPoly Binary Motion Layout (`.mpmotion` v1.0)

**Applies to:** `.macpoly/motions/<object uuid>.mpmotion` (solved physics) and `.macpoly/caches/<object uuid>.mpmotion` (recorded or imported motion)

One member holds the vertex positions of one mesh object in its local space, over a range of frames. All numbers are little-endian. There is no padding between the three parts.

| Offset | Size | Type | Field |
| --- | --- | --- | --- |
| 0 | 4 | `char[4]` | `MPMO` |
| 4 | 2 | `uint16` | Major version, `1` |
| 6 | 2 | `uint16` | Minor version, `0` |
| 8 | 4 | `uint32` | Flags. Must be `0`. The samples are not compressed |
| 12 | 4 | `uint32` | Frame count `F`, from 1 to 10,000 |
| 16 | 16 | `uint8[16]` | Object UUID in RFC 4122 order. Must match the file name |
| 32 | 8 | `uint64` | Length of the whole file in bytes |
| 40 | 8 | `float64` | Frames per second |
| 48 | 8 | `int64` | First frame |
| 56 | 4 | `uint32` | Vertex count `V`, from 1 to 4,000,000 |
| 60 | 4 | `uint32` | Reserved. Must be `0` |
| 64 | 32 | `uint8[32]` | SHA-256 of the vertex IDs and faces that the motion was made for |
| 96 | 24 × F | `float32[6]` | Lower and upper corner of each frame's bounds, as x, y, z, x, y, z |
| 96 + 24 × F | 6 × V × F | `uint16[3]` | x, y and z of each vertex, frame after frame |

A stored value `n` stands for `lower + n / 65535 × (upper - lower)`. Vertices follow the order of the base mesh. The samples take at most 1 GiB.

`scene.json` lists each motion in `meshMotions` or `meshCaches` with a digest of its contents. A reader refuses a package when a listed file is missing, when a file is not listed, or when either digest differs.
