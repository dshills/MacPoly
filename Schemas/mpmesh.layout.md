# MacPoly Binary Mesh Layout (`.mpmesh` v1.0)

**Status:** Frozen baseline 1.0 (`DOC-01`, `DOC-02`, `GEO-01`)
**Applies to:** `.macpoly/meshes/<uuid>.mpmesh`
**C ABI Reference:** `Sources/PolyGeometry/include/poly_geometry.h`

---

## 1. Overview and Endianness

`.mpmesh` is a deterministic, bounds-checked, little-endian binary format storing the authoritative editable topology and per-element attributes of a MacPoly base mesh:

- **Byte order:** Little-endian for all multi-byte integers (`uint16`, `uint32`, `uint64`) and IEEE-754 floating-point values (`float32`, `float64`).
- **UUID byte order:** Raw 16-byte RFC 4122 big-endian wire order (identical to `uuid_t` / `pg_mesh_get_uuid`).
- **Alignment:** Every section directory entry and every section payload begins on an **8-byte boundary**. Every record stride is a multiple of 8 bytes. All reserved/padding fields MUST be `0`.
- **Reconstructed data:** Half-edge twins, vertex fans, derived smooth/flat normals, tangents, display triangulation, and GPU draw buffers are **not** stored in `.mpmesh`; they are deterministically rebuilt on load.
- **Coordinate conventions:** Right-handed, meters, +Y up, counterclockwise front faces (`SCN-01`). UV coordinates use top-left `(0, 0)` image origin (`SURF-01`).

---

## 2. File Structure

```text
+-------------------------------------------------------+ 0x0000
| File Header (48 bytes)                                |
+-------------------------------------------------------+ 0x0030
| Section Directory (sectionCount * 32 bytes)           |
+-------------------------------------------------------+ 0x0030 + 32*N (8-byte aligned)
| Section 0 Payload (VERTICES, stride 40)               |
+-------------------------------------------------------+
| Section 1 Payload (EDGES,    stride 32)               |
+-------------------------------------------------------+
| Section 2 Payload (FACES,    stride 24)               |
+-------------------------------------------------------+
| Section 3 Payload (CORNERS,  stride 48)               |
+-------------------------------------------------------+ fileByteLength
```

Canonical writers emit sections in ascending `sectionType` order (`1`, `2`, `3`, `4`) packed back-to-back starting immediately after the Section Directory (`0x00B0` for a 4-section v1.0 file) with zero inter-section gaps. Readers MUST honor the offsets in the Section Directory while enforcing alignment, bounds, and non-overlap checks.

---

## 3. File Header (48 Bytes)

| Offset | Size | Type | Field | Description |
| --- | --- | --- | --- | --- |
| `0x00` | 4 | `char[4]` | `magic` | Exact ASCII bytes `"MPMS"` (`0x4D 0x50 0x4D 0x53`). |
| `0x04` | 2 | `uint16` | `versionMajor` | Format major version. Must be `1` for v1.x readers. |
| `0x06` | 2 | `uint16` | `versionMinor` | Format minor version. Baseline 1.0 uses `0`. |
| `0x08` | 4 | `uint32` | `headerFlags` | Bitmask of file-level flags. Must be `0` in v1.0; unknown non-zero bits MUST be rejected. |
| `0x0C` | 4 | `uint32` | `sectionCount` | Number of entries in the Section Directory. Must be `>= 4` and `<= 64`. Standard v1.0 files have `4`. |
| `0x10` | 16 | `uint8[16]` | `meshUUID` | RFC 4122 mesh UUID matching the package filename `meshes/<uuid>.mpmesh`. |
| `0x20` | 8 | `uint64` | `nextElementID` | Next unallocated 64-bit element ID. Must be `>= 1` and strictly greater than every vertex, edge, face, and corner ID in the file. |
| `0x28` | 8 | `uint64` | `fileByteLength` | Total expected file length in bytes. Must equal the actual byte length of the file buffer on read. |

---

## 4. Section Directory (32 Bytes per Entry)

Starts at offset `0x30` immediately after the File Header. Contains `sectionCount` consecutive entries.

| Offset | Size | Type | Field | Description |
| --- | --- | --- | --- | --- |
| `+0x00` | 4 | `uint32` | `sectionType` | Section type enum tag (see table below). Duplicate types are invalid. |
| `+0x04` | 4 | `uint32` | `sectionFlags` | Bitmask of section flags. Must be `0` in v1.0. |
| `+0x08` | 8 | `uint64` | `byteOffset` | Absolute byte offset from start of file. Must be 8-byte aligned (`byteOffset % 8 == 0`) and `>= 48 + sectionCount * 32`. |
| `+0x10` | 8 | `uint64` | `elementCount` | Number of fixed-stride records in this section. |
| `+0x18` | 4 | `uint32` | `elementStride` | Byte size of each record. Must equal the frozen stride for the given `sectionType`. |
| `+0x1C` | 4 | `uint32` | `reserved` | Must be `0`. |

### Frozen Section Type Tags (`v1.0`)

| Tag (`uint32`) | Name | Required | Frozen Stride (bytes) |
| --- | --- | --- | --- |
| `1` (`0x00000001`) | `VERTICES` | Yes | `40` (`0x28`) |
| `2` (`0x00000002`) | `EDGES` | Yes | `32` (`0x20`) |
| `3` (`0x00000003`) | `FACES` | Yes | `24` (`0x18`) |
| `4` (`0x00000004`) | `CORNERS` | Yes | `48` (`0x30`) |

Unknown section types with `versionMajor == 1` and `versionMinor == 0` MUST be rejected.

---

## 5. Section Record Layouts

### 5.1 `VERTICES` (`sectionType = 1`, stride = 40 bytes)

Matches `PGVertexRecord` in `poly_geometry.h` plus explicit 4-byte tail zero padding.

| Offset | Size | Type | Field | Constraints |
| --- | --- | --- | --- | --- |
| `+0x00` | 8 | `uint64` | `id` | Unique non-zero persistent vertex ID (`1 <= id < nextElementID`). |
| `+0x08` | 8 | `float64` | `posX` | Finite IEEE-754 double X coordinate in meters. |
| `+0x10` | 8 | `float64` | `posY` | Finite IEEE-754 double Y coordinate in meters. |
| `+0x18` | 8 | `float64` | `posZ` | Finite IEEE-754 double Z coordinate in meters. |
| `+0x20` | 4 | `float32` | `mask` | Sculpt mask weight in `[0.0, 1.0]`, finite. |
| `+0x24` | 4 | `uint32` | `reserved` | Must be `0`. |

Canonical ordering: ascending `id`.

### 5.2 `EDGES` (`sectionType = 2`, stride = 28 bytes)

The wire record stores the fields of `PGEdgeRecord` without ABI tail padding.

| Offset | Size | Type | Field | Constraints |
| --- | --- | --- | --- | --- |
| `+0x00` | 8 | `uint64` | `id` | Unique non-zero persistent edge ID (`1 <= id < nextElementID`). |
| `+0x08` | 8 | `uint64` | `v0` | Endpoint vertex ID (must exist in `VERTICES`). |
| `+0x10` | 8 | `uint64` | `v1` | Endpoint vertex ID (must exist in `VERTICES`, `v1 != v0`). |
| `+0x18` | 4 | `uint32` | `flags` | Two edge marks and a 30-bit crease code. |

#### `PGEdgeFlag` Bitmask

| Bit | Value | Constant | Meaning |
| --- | --- | --- | --- |
| 0 | `0x00000001` | `PG_EDGE_SHARP` | Edge breaks smooth shading across incident faces. |
| 1 | `0x00000002` | `PG_EDGE_SEAM` | UV chart seam boundary edge. |
| 2–31 | `flags >> 2` | Crease code | 0 is smooth and 1 is fully creased (legacy `PG_EDGE_CREASE`). |

For a fractional weight, the code is the unsigned IEEE 754 binary32 bit pattern plus one, occupying bits 2–31. Valid fractional codes range from `2` through `0x3f800000`. Packages containing them require `weighted-creases.v1`. Use `pg_edge_crease_weight` to decode all three cases.

Canonical ordering: ascending `id`.

### 5.3 `FACES` (`sectionType = 3`, stride = 24 bytes)

Matches `PGFaceRecord` in `poly_geometry.h`.

| Offset | Size | Type | Field | Constraints |
| --- | --- | --- | --- | --- |
| `+0x00` | 8 | `uint64` | `id` | Unique non-zero persistent face ID (`1 <= id < nextElementID`). |
| `+0x08` | 4 | `uint32` | `cornerStart` | Start index into the `CORNERS` section array. |
| `+0x0C` | 4 | `uint32` | `cornerCount` | Number of consecutive corners in this face's single boundary loop (`>= 3`). |
| `+0x10` | 4 | `uint32` | `materialSlot` | Zero-based index into the owning mesh object's `materialSlots` table. |
| `+0x14` | 4 | `uint32` | `flags` | Bitmask of `PGFaceFlag`. Unknown bits outside `0x00000001` are invalid. |

#### `PGFaceFlag` Bitmask

| Bit | Value | Constant | Meaning |
| --- | --- | --- | --- |
| 0 | `0x00000001` | `PG_FACE_SMOOTH` | Face participates in smooth normal averaging across non-sharp edges. |

Invariants:
- For every face, `uint64(cornerStart) + uint64(cornerCount) <= corners.elementCount` (overflow-checked).
- Every corner in `CORNERS` MUST be referenced by exactly one face (disjoint, complete partition of `0 .. corners.elementCount - 1`).
- Canonical ordering: ascending `id`, with `cornerStart` monotonically covering `CORNERS`.

### 5.4 `CORNERS` (`sectionType = 4`, stride = 48 bytes)

Matches `PGCornerRecord` in `poly_geometry.h`. A corner represents one face's directed use of a vertex and its outgoing half-edge in counterclockwise winding order.

| Offset | Size | Type | Field | Constraints |
| --- | --- | --- | --- | --- |
| `+0x00` | 8 | `uint64` | `id` | Unique non-zero persistent corner ID (`1 <= id < nextElementID`). |
| `+0x08` | 8 | `uint64` | `vertexID` | Vertex ID referenced by this corner (must exist in `VERTICES`). |
| `+0x10` | 8 | `uint64` | `edgeID` | Outgoing undirected edge ID from `vertexID` to the next corner's `vertexID` in the same face (must exist in `EDGES`). |
| `+0x18` | 4 | `float32` | `u` | Finite horizontal UV coordinate (top-left origin `(0, 0)`). |
| `+0x1C` | 4 | `float32` | `v` | Finite vertical UV coordinate (top-left origin `(0, 0)`). |
| `+0x20` | 4 | `float32` | `splitNormalX` | Authored split normal X (must be finite; `0.0` when `PG_CORNER_HAS_SPLIT_NORMAL` is unset). |
| `+0x24` | 4 | `float32` | `splitNormalY` | Authored split normal Y (must be finite; `0.0` when `PG_CORNER_HAS_SPLIT_NORMAL` is unset). |
| `+0x28` | 4 | `float32` | `splitNormalZ` | Authored split normal Z (must be finite; `0.0` when `PG_CORNER_HAS_SPLIT_NORMAL` is unset). |
| `+0x2C` | 4 | `uint32` | `flags` | Bitmask of `PGCornerFlag`. Unknown bits outside `0x00000007` are invalid. |

#### `PGCornerFlag` Bitmask

| Bit | Value | Constant | Meaning |
| --- | --- | --- | --- |
| 0 | `0x00000001` | `PG_CORNER_HAS_SPLIT_NORMAL` | Corner carries an authored unit split normal in `splitNormal[XYZ]`. |
| 1 | `0x00000002` | `PG_CORNER_UNMAPPED_UV` | Corner was created by a topology edit and is flagged for UV editing (`GEO-02`). |
| 2 | `0x00000004` | `PG_CORNER_UV_PINNED` | Corner UV coordinate is pinned during unwrap and island packing (`SURF-01`). |

---

## 6. Decoding & Validation Rules (`DOC-02`, `GEO-01`)

Decoders MUST treat every `.mpmesh` payload as untrusted and perform checks in the following order **before** heap allocation:

1. **Header bounds:** `bufferSize >= 48`; `magic == "MPMS"`; `versionMajor == 1`; `headerFlags == 0`; `fileByteLength == bufferSize`; `4 <= sectionCount <= 64`.
2. **Directory bounds:** `48 + uint64(sectionCount) * 32 <= fileByteLength` (overflow-safe).
3. **Section validation:** For each entry:
   - Known `sectionType`, no duplicates, all four required sections (`1..4`) present.
   - `sectionFlags == 0`, `reserved == 0`, `elementStride` matches frozen stride.
   - `byteOffset % 8 == 0` and `byteOffset >= 48 + sectionCount * 32`.
   - Overflow-safe `sectionBytes = elementCount * elementStride`, `byteOffset + sectionBytes <= fileByteLength`.
   - Intervals `[byteOffset, byteOffset + sectionBytes)` do not overlap (verified after sorting by `byteOffset`).
   - Element counts respect device memory bounds before allocation.
4. **Record validation:**
   - All reserved fields are `0`; all flag fields contain only defined bits.
   - All `float64` / `float32` values are finite (`!isnan && !isinf`); `mask` in `[0, 1]`; authored split normals have non-zero length.
   - All element IDs are non-zero, unique, and `< nextElementID`.
5. **Topology validation (`GEO-01`):**
   - Every edge connects two distinct existing vertices with length `>= max(1e-9 m, boundsDiagonal * 1e-10)`.
   - Every face loop has `>= 3` distinct vertices, no repeated vertices, no self-crossing outline, non-zero area, and each corner's `edgeID` matches the undirected pair `(corner[i].vertexID, corner[(i+1) % n].vertexID)`.
   - Half-edge twin reconstruction verifies orientable two-manifold invariants: at most two incident faces per edge, opposing half-edge directions on shared edges, single connected fan per vertex, and no duplicate faces.
   - If binary parsing succeeds and triangles are readable but manifold validation fails, callers with `allowReadOnlyFallback = true` receive `PG_ERR_NON_MANIFOLD` plus a labeled read-only preview mesh and full `PGDiagnosticList`. Malformed binary records are always rejected before preview (`PG_ERR_MALFORMED_BINARY`).

---

## 7. Frozen Test Vector (1-Triangle Mesh)

This canonical 1-triangle test vector encodes an asymmetric right triangle in the XY plane facing `+Z` (CCW winding):

- **Mesh UUID:** `00112233-4455-6677-8899-aabbccddeeff`
- **Version:** `1.0` (`versionMajor = 1`, `versionMinor = 0`, `headerFlags = 0`, `sectionCount = 4`)
- **`nextElementID`:** `11` (`0x0B`)
- **Total Size:** `560` bytes (`0x0230`)
- **SHA-256:** `032a20bf26e0c29a0943a028e4664ed4111d0e689b79157bdcb40db357ba73c5`

### Logical Contents

| Section | Offset | Count | Stride | Records |
| --- | --- | --- | --- | --- |
| `VERTICES` (1) | `0x00B0` (176) | 3 | 40 | `id=1 (0,0,0) mask=0.0`; `id=2 (1,0,0) mask=0.0`; `id=3 (0,2,0) mask=0.5` |
| `EDGES` (2) | `0x0128` (296) | 3 | 32 | `id=4 (1,2) SEAM(0x2)`; `id=5 (2,3) SHARP(0x1)`; `id=6 (3,1) NONE(0x0)` |
| `FACES` (3) | `0x0188` (392) | 1 | 24 | `id=7 cornerStart=0 cornerCount=3 materialSlot=0 flags=0x0` |
| `CORNERS` (4) | `0x01A0` (416) | 3 | 48 | `id=8 v=1 e=4 uv=(0,1) n=(0,0,1) flags=0x5`; `id=9 v=2 e=5 uv=(1,1) n=(0,0,1) flags=0x1`; `id=10 v=3 e=6 uv=(0,0) n=(0,0,1) flags=0x1` |

### Exact Byte Dump (560 Bytes)

```text
0000: 4d 50 4d 53 01 00 00 00 00 00 00 00 04 00 00 00
0010: 00 11 22 33 44 55 66 77 88 99 aa bb cc dd ee ff
0020: 0b 00 00 00 00 00 00 00 30 02 00 00 00 00 00 00
0030: 01 00 00 00 00 00 00 00 b0 00 00 00 00 00 00 00
0040: 03 00 00 00 00 00 00 00 28 00 00 00 00 00 00 00
0050: 02 00 00 00 00 00 00 00 28 01 00 00 00 00 00 00
0060: 03 00 00 00 00 00 00 00 20 00 00 00 00 00 00 00
0070: 03 00 00 00 00 00 00 00 88 01 00 00 00 00 00 00
0080: 01 00 00 00 00 00 00 00 18 00 00 00 00 00 00 00
0090: 04 00 00 00 00 00 00 00 a0 01 00 00 00 00 00 00
00a0: 03 00 00 00 00 00 00 00 30 00 00 00 00 00 00 00
00b0: 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00c0: 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
00d0: 00 00 00 00 00 00 00 00 02 00 00 00 00 00 00 00
00e0: 00 00 00 00 00 00 f0 3f 00 00 00 00 00 00 00 00
00f0: 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
0100: 03 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
0110: 00 00 00 00 00 00 00 40 00 00 00 00 00 00 00 00
0120: 00 00 00 3f 00 00 00 00 04 00 00 00 00 00 00 00
0130: 01 00 00 00 00 00 00 00 02 00 00 00 00 00 00 00
0140: 02 00 00 00 00 00 00 00 05 00 00 00 00 00 00 00
0150: 02 00 00 00 00 00 00 00 03 00 00 00 00 00 00 00
0160: 01 00 00 00 00 00 00 00 06 00 00 00 00 00 00 00
0170: 03 00 00 00 00 00 00 00 01 00 00 00 00 00 00 00
0180: 00 00 00 00 00 00 00 00 07 00 00 00 00 00 00 00
0190: 00 00 00 00 03 00 00 00 00 00 00 00 00 00 00 00
01a0: 08 00 00 00 00 00 00 00 01 00 00 00 00 00 00 00
01b0: 04 00 00 00 00 00 00 00 00 00 00 00 00 00 80 3f
01c0: 00 00 00 00 00 00 00 00 00 00 80 3f 05 00 00 00
01d0: 09 00 00 00 00 00 00 00 02 00 00 00 00 00 00 00
01e0: 05 00 00 00 00 00 00 00 00 00 80 3f 00 00 80 3f
01f0: 00 00 00 00 00 00 00 00 00 00 80 3f 01 00 00 00
0200: 0a 00 00 00 00 00 00 00 03 00 00 00 00 00 00 00
0210: 06 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
0220: 00 00 00 00 00 00 00 00 00 00 80 3f 01 00 00 00
```
