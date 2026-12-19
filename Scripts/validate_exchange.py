#!/usr/bin/env python3
"""
MacPoly independent exchange validator for glTF 2.0 (.glb) and Wavefront (.obj).

Completely independent of Swift/C++ implementation code (PLAN.md M4/M5/M8,
ACCEPTANCE.md §1, SPEC.md IO-01/IO-02).

Usage:
  validate_exchange.py glb <path> [--check-windmill-oracle] [--json]
  validate_exchange.py obj <path> [--expect-bounds minX minY minZ maxX maxY maxZ]
                                  [--bounds-tolerance 0.001]
                                  [--expect-positive-volume] [--json]
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import shutil
import struct
import subprocess
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

GLB_MAGIC = b"glTF"
GLB_VERSION = 2
CHUNK_TYPE_JSON = 0x4E4F534A  # "JSON"
CHUNK_TYPE_BIN = 0x004E4942   # "BIN\0"

PNG_MAGIC = b"\x89PNG\r\n\x1a\n"
JPEG_MAGIC = b"\xff\xd8\xff"

COMPONENT_INFO: Dict[int, Tuple[str, int, str]] = {
    5120: ("b", 1, "BYTE"),
    5121: ("B", 1, "UNSIGNED_BYTE"),
    5122: ("h", 2, "SHORT"),
    5123: ("H", 2, "UNSIGNED_SHORT"),
    5125: ("I", 4, "UNSIGNED_INT"),
    5126: ("f", 4, "FLOAT"),
}

ACCESSOR_TYPE_COMPONENTS: Dict[str, int] = {
    "SCALAR": 1,
    "VEC2": 2,
    "VEC3": 3,
    "VEC4": 4,
    "MAT2": 4,
    "MAT3": 9,
    "MAT4": 16,
}

WINDMILL_ORACLE_FRAMES = [0, 6, 12, 18, 24, 30, 36, 42, 48]
WINDMILL_FPS = 24.0
WINDMILL_POS_TOLERANCE_M = 0.0001  # 0.1 mm
WINDMILL_ANG_TOLERANCE_DEG = 0.1   # 0.1 deg


# ---------------------------------------------------------------------------
# Linear algebra helpers (right-handed, column-vector 4x4 matrices, XYZW quat)
# ---------------------------------------------------------------------------

def mat4_identity() -> List[float]:
    return [
        1.0, 0.0, 0.0, 0.0,
        0.0, 1.0, 0.0, 0.0,
        0.0, 0.0, 1.0, 0.0,
        0.0, 0.0, 0.0, 1.0,
    ]


def mat4_mul(a: Sequence[float], b: Sequence[float]) -> List[float]:
    """Multiply two row-major 4x4 matrices (column-vector convention: (a @ b) @ v)."""
    out = [0.0] * 16
    for r in range(4):
        r4 = r * 4
        for c in range(4):
            out[r4 + c] = (
                a[r4 + 0] * b[0 + c]
                + a[r4 + 1] * b[4 + c]
                + a[r4 + 2] * b[8 + c]
                + a[r4 + 3] * b[12 + c]
            )
    return out


def mat4_from_gltf_column_major(m: Sequence[float]) -> List[float]:
    """Convert glTF column-major 16-float list into row-major 4x4 matrix."""
    return [
        m[0], m[4], m[8], m[12],
        m[1], m[5], m[9], m[13],
        m[2], m[6], m[10], m[14],
        m[3], m[7], m[11], m[15],
    ]


def quat_normalize(q: Sequence[float]) -> Tuple[float, float, float, float]:
    x, y, z, w = float(q[0]), float(q[1]), float(q[2]), float(q[3])
    n = math.sqrt(x * x + y * y + z * z + w * w)
    if n <= 1e-15 or not math.isfinite(n):
        return (0.0, 0.0, 0.0, 1.0)
    return (x / n, y / n, z / n, w / n)


def quat_mul(a: Sequence[float], b: Sequence[float]) -> Tuple[float, float, float, float]:
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    )


def quat_slerp(
    q0: Sequence[float], q1: Sequence[float], t: float
) -> Tuple[float, float, float, float]:
    """Normalized shortest-arc spherical linear interpolation (XYZW)."""
    x0, y0, z0, w0 = quat_normalize(q0)
    x1, y1, z1, w1 = quat_normalize(q1)
    dot = x0 * x1 + y0 * y1 + z0 * z1 + w0 * w1
    if dot < 0.0:
        x1, y1, z1, w1 = -x1, -y1, -z1, -w1
        dot = -dot
    if dot > 0.999995:
        return quat_normalize((
            x0 + t * (x1 - x0),
            y0 + t * (y1 - y0),
            z0 + t * (z1 - z0),
            w0 + t * (w1 - w0),
        ))
    dot = max(-1.0, min(1.0, dot))
    theta_0 = math.acos(dot)
    sin_theta_0 = math.sin(theta_0)
    theta = theta_0 * t
    sin_theta = math.sin(theta)
    s0 = math.cos(theta) - dot * sin_theta / sin_theta_0
    s1 = sin_theta / sin_theta_0
    return quat_normalize((
        s0 * x0 + s1 * x1,
        s0 * y0 + s1 * y1,
        s0 * z0 + s1 * z1,
        s0 * w0 + s1 * w1,
    ))


def mat4_from_trs(
    t: Sequence[float], r: Sequence[float], s: Sequence[float]
) -> List[float]:
    """Build row-major 4x4 matrix T * R * S (column-vector convention)."""
    qx, qy, qz, qw = quat_normalize(r)
    sx, sy, sz = float(s[0]), float(s[1]), float(s[2])
    tx, ty, tz = float(t[0]), float(t[1]), float(t[2])

    xx, yy, zz = qx * qx, qy * qy, qz * qz
    xy, xz, yz = qx * qy, qx * qz, qy * qz
    wx, wy, wz = qw * qx, qw * qy, qw * qz

    r00 = 1.0 - 2.0 * (yy + zz)
    r01 = 2.0 * (xy - wz)
    r02 = 2.0 * (xz + wy)

    r10 = 2.0 * (xy + wz)
    r11 = 1.0 - 2.0 * (xx + zz)
    r12 = 2.0 * (yz - wx)

    r20 = 2.0 * (xz - wy)
    r21 = 2.0 * (yz + wx)
    r22 = 1.0 - 2.0 * (xx + yy)

    return [
        r00 * sx, r01 * sy, r02 * sz, tx,
        r10 * sx, r11 * sy, r12 * sz, ty,
        r20 * sx, r21 * sy, r22 * sz, tz,
        0.0,      0.0,      0.0,      1.0,
    ]


def mat4_transform_point(m: Sequence[float], p: Sequence[float]) -> Tuple[float, float, float]:
    x, y, z = float(p[0]), float(p[1]), float(p[2])
    return (
        m[0] * x + m[1] * y + m[2] * z + m[3],
        m[4] * x + m[5] * y + m[6] * z + m[7],
        m[8] * x + m[9] * y + m[10] * z + m[11],
    )


def mat4_to_rotation_quat(m: Sequence[float]) -> Tuple[float, float, float, float]:
    """Extract normalized rotation quaternion (XYZW) from upper-left 3x3 after removing column scales."""
    c0 = (m[0], m[4], m[8])
    c1 = (m[1], m[5], m[9])
    c2 = (m[2], m[6], m[10])
    s0 = math.sqrt(c0[0] ** 2 + c0[1] ** 2 + c0[2] ** 2) or 1.0
    s1 = math.sqrt(c1[0] ** 2 + c1[1] ** 2 + c1[2] ** 2) or 1.0
    s2 = math.sqrt(c2[0] ** 2 + c2[1] ** 2 + c2[2] ** 2) or 1.0

    r00, r10, r20 = c0[0] / s0, c0[1] / s0, c0[2] / s0
    r01, r11, r21 = c1[0] / s1, c1[1] / s1, c1[2] / s1
    r02, r12, r22 = c2[0] / s2, c2[1] / s2, c2[2] / s2

    # Handle reflection determinant < 0 by flipping third axis
    det = (
        r00 * (r11 * r22 - r12 * r21)
        - r01 * (r10 * r22 - r12 * r20)
        + r02 * (r10 * r21 - r11 * r20)
    )
    if det < 0.0:
        r02, r12, r22 = -r02, -r12, -r22

    trace = r00 + r11 + r22
    if trace > 0.0:
        s = 2.0 * math.sqrt(trace + 1.0)
        w = 0.25 * s
        x = (r21 - r12) / s
        y = (r02 - r20) / s
        z = (r10 - r01) / s
    elif r00 > r11 and r00 > r22:
        s = 2.0 * math.sqrt(1.0 + r00 - r11 - r22)
        w = (r21 - r12) / s
        x = 0.25 * s
        y = (r01 + r10) / s
        z = (r02 + r20) / s
    elif r11 > r22:
        s = 2.0 * math.sqrt(1.0 + r11 - r00 - r22)
        w = (r02 - r20) / s
        x = (r01 + r10) / s
        y = 0.25 * s
        z = (r12 + r21) / s
    else:
        s = 2.0 * math.sqrt(1.0 + r22 - r00 - r11)
        w = (r10 - r01) / s
        x = (r02 + r20) / s
        y = (r12 + r21) / s
        z = 0.25 * s
    return quat_normalize((x, y, z, w))


def quat_angular_error_deg(q0: Sequence[float], q1: Sequence[float]) -> float:
    """Shortest angular distance in degrees between two unit quaternions (sign-invariant)."""
    a = quat_normalize(q0)
    b = quat_normalize(q1)
    dot = abs(a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3])
    dot = min(1.0, max(0.0, dot))
    return math.degrees(2.0 * math.acos(dot))


def file_sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(65536)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


# ---------------------------------------------------------------------------
# GLB Validator & Windmill Oracle
# ---------------------------------------------------------------------------

def read_accessor_values(
    gltf: Dict[str, Any], bin_data: bytes, acc_idx: int
) -> List[Tuple[Any, ...]]:
    accessors = gltf.get("accessors", [])
    buffer_views = gltf.get("bufferViews", [])
    acc = accessors[acc_idx]
    comp_type = acc["componentType"]
    acc_type = acc["type"]
    count = acc["count"]
    fmt_char, comp_size, _ = COMPONENT_INFO[comp_type]
    num_comps = ACCESSOR_TYPE_COMPONENTS[acc_type]
    elem_size = comp_size * num_comps

    bv_idx = acc.get("bufferView")
    if bv_idx is None:
        zeros = tuple(0.0 if comp_type == 5126 else 0 for _ in range(num_comps))
        return [zeros] * count

    bv = buffer_views[bv_idx]
    bv_offset = bv.get("byteOffset", 0)
    acc_offset = acc.get("byteOffset", 0)
    stride = bv.get("byteStride", elem_size)
    base = bv_offset + acc_offset
    unpack_fmt = "<" + (fmt_char * num_comps)
    struct_obj = struct.Struct(unpack_fmt)

    values: List[Tuple[Any, ...]] = []
    for i in range(count):
        off = base + i * stride
        values.append(struct_obj.unpack_from(bin_data, off))
    return values


def evaluate_sampler(
    times: List[float],
    outputs: List[Tuple[float, ...]],
    interpolation: str,
    target_path: str,
    t: float,
) -> Tuple[float, ...]:
    if not times:
        raise ValueError("Animation sampler has no keyframes")

    if interpolation == "CUBICSPLINE":
        if t <= times[0]:
            return outputs[1]
        if t >= times[-1]:
            return outputs[(len(times) - 1) * 3 + 1]
        lo = 0
        hi = len(times) - 1
        while lo + 1 < hi:
            mid = (lo + hi) // 2
            if times[mid] <= t:
                lo = mid
            else:
                hi = mid
        t0, t1 = times[lo], times[lo + 1]
        dt = t1 - t0
        s = (t - t0) / dt if dt > 0.0 else 0.0
        s2 = s * s
        s3 = s2 * s
        v0 = outputs[lo * 3 + 1]
        b0 = outputs[lo * 3 + 2]
        a1 = outputs[(lo + 1) * 3 + 0]
        v1 = outputs[(lo + 1) * 3 + 1]
        res = tuple(
            (2 * s3 - 3 * s2 + 1) * v0[k]
            + dt * (s3 - 2 * s2 + s) * b0[k]
            + (-2 * s3 + 3 * s2) * v1[k]
            + dt * (s3 - s2) * a1[k]
            for k in range(len(v0))
        )
        if target_path == "rotation":
            return quat_normalize(res)
        return res

    # STEP or LINEAR
    if t <= times[0]:
        return quat_normalize(outputs[0]) if target_path == "rotation" else outputs[0]
    if t >= times[-1]:
        return quat_normalize(outputs[-1]) if target_path == "rotation" else outputs[-1]

    lo = 0
    hi = len(times) - 1
    while lo + 1 < hi:
        mid = (lo + hi) // 2
        if times[mid] <= t:
            lo = mid
        else:
            hi = mid

    if interpolation == "STEP":
        return quat_normalize(outputs[lo]) if target_path == "rotation" else outputs[lo]

    t0, t1 = times[lo], times[lo + 1]
    alpha = (t - t0) / (t1 - t0) if t1 > t0 else 0.0
    v0 = outputs[lo]
    v1 = outputs[lo + 1]
    if target_path == "rotation":
        return quat_slerp(v0, v1, alpha)
    return tuple(v0[k] + alpha * (v1[k] - v0[k]) for k in range(len(v0)))


def run_external_gltf_validator(path: Path) -> Dict[str, Any]:
    exe = shutil.which("gltf_validator")
    if not exe:
        return {"status": "not_installed"}

    try:
        proc = subprocess.run(
            [exe, "-o", str(path)],
            capture_output=True,
            text=True,
            check=False,
        )
    except OSError as exc:
        return {"status": "error", "error": str(exc)}

    raw = proc.stdout.strip() or proc.stderr.strip()
    try:
        parsed = json.loads(raw)
        issues = parsed.get("issues", {})
        return {
            "status": "ran",
            "executable": exe,
            "exitCode": proc.returncode,
            "numErrors": issues.get("numErrors", 0),
            "numWarnings": issues.get("numWarnings", 0),
            "numInfos": issues.get("numInfos", 0),
            "numHints": issues.get("numHints", 0),
            "messages": issues.get("messages", []),
            "validatorVersion": parsed.get("validatorVersion"),
        }
    except json.JSONDecodeError:
        return {
            "status": "ran",
            "executable": exe,
            "exitCode": proc.returncode,
            "numErrors": 0 if proc.returncode == 0 else 1,
            "rawOutput": raw[:4000],
        }


def validate_glb(path: Path, check_windmill_oracle: bool = False) -> Dict[str, Any]:
    errors: List[str] = []
    warnings: List[str] = []
    report: Dict[str, Any] = {
        "format": "glb",
        "path": str(path),
        "valid": False,
        "errors": errors,
        "warnings": warnings,
        "externalValidator": "not_installed",
    }

    if not path.is_file():
        errors.append(f"GLB file does not exist: {path}")
        return report

    data = path.read_bytes()
    file_size = len(data)
    report["bytes"] = file_size
    report["sha256"] = hashlib.sha256(data).hexdigest()

    # 1. GLB 12-byte header
    if file_size < 12:
        errors.append(f"File too small for GLB header ({file_size} < 12 bytes)")
        return report

    magic, version, total_length = struct.unpack_from("<4sII", data, 0)
    if magic != GLB_MAGIC:
        errors.append(f"Invalid GLB magic: {magic!r} (expected b'glTF')")
    if version != GLB_VERSION:
        errors.append(f"Unsupported GLB version: {version} (expected 2)")
    if total_length != file_size:
        errors.append(
            f"GLB header length mismatch: header={total_length}, actual={file_size}"
        )
    if file_size % 4 != 0:
        errors.append(f"GLB total file size ({file_size}) is not 4-byte aligned")

    if errors:
        return report

    # 2. Chunks
    offset = 12
    json_chunk: Optional[bytes] = None
    bin_chunk: Optional[bytes] = None
    chunk_index = 0

    while offset < file_size:
        if offset % 4 != 0:
            errors.append(f"Chunk {chunk_index} starts at unaligned offset {offset}")
            break
        if offset + 8 > file_size:
            errors.append(f"Truncated chunk header at offset {offset}")
            break
        chunk_length, chunk_type = struct.unpack_from("<II", data, offset)
        offset += 8
        if chunk_length % 4 != 0:
            errors.append(
                f"Chunk {chunk_index} length ({chunk_length}) is not 4-byte aligned"
            )
        if offset + chunk_length > file_size:
            errors.append(
                f"Chunk {chunk_index} exceeds file bounds ({offset + chunk_length} > {file_size})"
            )
            break
        chunk_bytes = data[offset : offset + chunk_length]
        offset += chunk_length

        if chunk_index == 0:
            if chunk_type != CHUNK_TYPE_JSON:
                errors.append(
                    f"First GLB chunk must be JSON (0x{CHUNK_TYPE_JSON:08X}), got 0x{chunk_type:08X}"
                )
            else:
                json_chunk = chunk_bytes
        elif chunk_index == 1 and chunk_type == CHUNK_TYPE_BIN:
            bin_chunk = chunk_bytes
        elif chunk_type == CHUNK_TYPE_BIN:
            errors.append("Multiple or misplaced BIN chunks detected")
        else:
            warnings.append(f"Ignored extra GLB chunk type 0x{chunk_type:08X} at index {chunk_index}")
        chunk_index += 1

    if offset != file_size:
        errors.append(f"Unparsed trailing bytes: offset={offset}, file_size={file_size}")

    if json_chunk is None:
        errors.append("Missing required JSON chunk")
        return report

    try:
        gltf = json.loads(json_chunk.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        errors.append(f"Invalid JSON chunk: {exc}")
        return report

    if not isinstance(gltf, dict):
        errors.append("glTF JSON root must be an object")
        return report

    bin_data = bin_chunk if bin_chunk is not None else b""

    # 3. Asset & extensions
    asset = gltf.get("asset")
    if not isinstance(asset, dict) or asset.get("version") != "2.0":
        errors.append(f"asset.version must be '2.0', got {asset!r}")

    # 4. Buffers & zero external URIs
    buffers = gltf.get("buffers", [])
    if not isinstance(buffers, list):
        errors.append("buffers must be an array")
        buffers = []
    for idx, buf in enumerate(buffers):
        if not isinstance(buf, dict):
            errors.append(f"buffers[{idx}] must be an object")
            continue
        if "uri" in buf and buf["uri"] is not None:
            errors.append(f"buffers[{idx}] has forbidden external/URI reference: {buf['uri']!r}")
        blen = buf.get("byteLength")
        if not isinstance(blen, int) or blen < 0:
            errors.append(f"buffers[{idx}].byteLength must be a non-negative integer")
        elif idx == 0:
            if bin_chunk is None and blen > 0:
                errors.append(f"buffers[0] declares byteLength={blen} but no BIN chunk exists")
            elif blen > len(bin_data):
                errors.append(
                    f"buffers[0].byteLength ({blen}) exceeds BIN chunk size ({len(bin_data)})"
                )
        else:
            errors.append(f"GLB should have at most 1 embedded buffer (found buffers[{idx}])")

    # 5. BufferViews
    buffer_views = gltf.get("bufferViews", [])
    if not isinstance(buffer_views, list):
        errors.append("bufferViews must be an array")
        buffer_views = []
    for idx, bv in enumerate(buffer_views):
        if not isinstance(bv, dict):
            errors.append(f"bufferViews[{idx}] must be an object")
            continue
        b_idx = bv.get("buffer")
        bv_offset = bv.get("byteOffset", 0)
        bv_length = bv.get("byteLength")
        bv_stride = bv.get("byteStride")
        if not isinstance(b_idx, int) or b_idx < 0 or b_idx >= len(buffers):
            errors.append(f"bufferViews[{idx}].buffer ({b_idx}) out of range")
            continue
        if not isinstance(bv_offset, int) or bv_offset < 0:
            errors.append(f"bufferViews[{idx}].byteOffset ({bv_offset}) invalid")
            continue
        if not isinstance(bv_length, int) or bv_length <= 0:
            errors.append(f"bufferViews[{idx}].byteLength ({bv_length}) must be > 0")
            continue
        buf_len = buffers[b_idx].get("byteLength", 0)
        if bv_offset + bv_length > buf_len or bv_offset + bv_length > len(bin_data):
            errors.append(
                f"bufferViews[{idx}] [{bv_offset}..{bv_offset + bv_length}] exceeds buffer/BIN bounds ({buf_len}/{len(bin_data)})"
            )
        if bv_stride is not None:
            if not isinstance(bv_stride, int) or bv_stride < 4 or bv_stride > 252 or bv_stride % 4 != 0:
                errors.append(f"bufferViews[{idx}].byteStride ({bv_stride}) invalid")

    # 6. Accessors
    accessors = gltf.get("accessors", [])
    if not isinstance(accessors, list):
        errors.append("accessors must be an array")
        accessors = []
    valid_accessor = [False] * len(accessors)
    for idx, acc in enumerate(accessors):
        if not isinstance(acc, dict):
            errors.append(f"accessors[{idx}] must be an object")
            continue
        if "sparse" in acc and acc["sparse"] is not None:
            errors.append(f"accessors[{idx}] uses unsupported sparse accessor")
            continue
        comp_type = acc.get("componentType")
        acc_type = acc.get("type")
        count = acc.get("count")
        if comp_type not in COMPONENT_INFO:
            errors.append(f"accessors[{idx}].componentType ({comp_type}) invalid")
            continue
        if acc_type not in ACCESSOR_TYPE_COMPONENTS:
            errors.append(f"accessors[{idx}].type ({acc_type!r}) invalid")
            continue
        if not isinstance(count, int) or count <= 0:
            errors.append(f"accessors[{idx}].count ({count}) must be > 0")
            continue

        _, comp_size, _ = COMPONENT_INFO[comp_type]
        num_comps = ACCESSOR_TYPE_COMPONENTS[acc_type]
        elem_size = comp_size * num_comps

        bv_idx = acc.get("bufferView")
        acc_offset = acc.get("byteOffset", 0)
        if not isinstance(acc_offset, int) or acc_offset < 0:
            errors.append(f"accessors[{idx}].byteOffset ({acc_offset}) invalid")
            continue
        if bv_idx is not None:
            if not isinstance(bv_idx, int) or bv_idx < 0 or bv_idx >= len(buffer_views):
                errors.append(f"accessors[{idx}].bufferView ({bv_idx}) out of range")
                continue
            bv = buffer_views[bv_idx]
            bv_offset = bv.get("byteOffset", 0)
            bv_length = bv.get("byteLength", 0)
            stride = bv.get("byteStride", elem_size)
            if stride < elem_size:
                errors.append(
                    f"accessors[{idx}] element size ({elem_size}) exceeds bufferView byteStride ({stride})"
                )
                continue
            if (bv_offset + acc_offset) % comp_size != 0:
                errors.append(
                    f"accessors[{idx}] byte offset ({bv_offset + acc_offset}) not aligned to component size ({comp_size})"
                )
                continue
            if acc_offset % comp_size != 0:
                errors.append(
                    f"accessors[{idx}].byteOffset ({acc_offset}) not aligned to component size ({comp_size})"
                )
                continue
            required_bytes = acc_offset + (count - 1) * stride + elem_size
            if required_bytes > bv_length:
                errors.append(
                    f"accessors[{idx}] requires {required_bytes} bytes in bufferViews[{bv_idx}] (byteLength={bv_length})"
                )
                continue
            if bv_offset + required_bytes > len(bin_data):
                errors.append(
                    f"accessors[{idx}] exceeds BIN chunk size ({bv_offset + required_bytes} > {len(bin_data)})"
                )
                continue
        valid_accessor[idx] = True

    # 7. Images (zero external URIs, valid mimeType & PNG/JPEG magic bytes)
    images = gltf.get("images", [])
    if not isinstance(images, list):
        errors.append("images must be an array")
        images = []
    for idx, img in enumerate(images):
        if not isinstance(img, dict):
            errors.append(f"images[{idx}] must be an object")
            continue
        if "uri" in img and img["uri"] is not None:
            errors.append(f"images[{idx}] has forbidden external/URI reference: {img['uri']!r}")
            continue
        mime = img.get("mimeType")
        bv_idx = img.get("bufferView")
        if mime not in ("image/png", "image/jpeg"):
            errors.append(f"images[{idx}].mimeType ({mime!r}) must be 'image/png' or 'image/jpeg'")
            continue
        if not isinstance(bv_idx, int) or bv_idx < 0 or bv_idx >= len(buffer_views):
            errors.append(f"images[{idx}].bufferView ({bv_idx}) out of range")
            continue
        bv = buffer_views[bv_idx]
        bv_off = bv.get("byteOffset", 0)
        bv_len = bv.get("byteLength", 0)
        img_bytes = bin_data[bv_off : bv_off + bv_len]
        if mime == "image/png" and not img_bytes.startswith(PNG_MAGIC):
            errors.append(f"images[{idx}] declared image/png but lacks PNG magic bytes")
        elif mime == "image/jpeg" and not img_bytes.startswith(JPEG_MAGIC):
            errors.append(f"images[{idx}] declared image/jpeg but lacks JPEG magic bytes")

    # 8. Materials
    materials = gltf.get("materials", [])
    if not isinstance(materials, list):
        errors.append("materials must be an array")
        materials = []

    # 9. Meshes & Nodes
    meshes = gltf.get("meshes", [])
    nodes = gltf.get("nodes", [])
    if not isinstance(meshes, list) or len(meshes) == 0:
        errors.append("GLB must contain at least one mesh")
        meshes = []
    if not isinstance(nodes, list) or len(nodes) == 0:
        errors.append("GLB must contain at least one node")
        nodes = []

    mesh_positions_cache: Dict[int, List[Tuple[float, float, float]]] = {}
    mesh_tri_counts: Dict[int, int] = {}
    checked_pos_accessors: set[int] = set()

    for m_idx, mesh in enumerate(meshes):
        if not isinstance(mesh, dict):
            errors.append(f"meshes[{m_idx}] must be an object")
            continue
        prims = mesh.get("primitives", [])
        if not isinstance(prims, list) or len(prims) == 0:
            errors.append(f"meshes[{m_idx}] has no primitives")
            continue

        m_positions: List[Tuple[float, float, float]] = []
        m_tris = 0

        for p_idx, prim in enumerate(prims):
            if not isinstance(prim, dict):
                errors.append(f"meshes[{m_idx}].primitives[{p_idx}] must be an object")
                continue
            mode = prim.get("mode", 4)
            if mode != 4:
                errors.append(
                    f"meshes[{m_idx}].primitives[{p_idx}].mode={mode} (expected 4 TRIANGLES)"
                )
            attrs = prim.get("attributes", {})
            if not isinstance(attrs, dict) or "POSITION" not in attrs:
                errors.append(f"meshes[{m_idx}].primitives[{p_idx}] missing POSITION attribute")
                continue

            pos_acc_idx = attrs["POSITION"]
            if not isinstance(pos_acc_idx, int) or pos_acc_idx < 0 or pos_acc_idx >= len(accessors) or not valid_accessor[pos_acc_idx]:
                errors.append(f"meshes[{m_idx}].primitives[{p_idx}] invalid POSITION accessor {pos_acc_idx}")
                continue

            pos_acc = accessors[pos_acc_idx]
            if pos_acc["type"] != "VEC3" or pos_acc["componentType"] != 5126:
                errors.append(
                    f"meshes[{m_idx}].primitives[{p_idx}] POSITION accessor {pos_acc_idx} must be VEC3 FLOAT"
                )
                continue

            vertex_count = pos_acc["count"]
            for attr_name, a_idx in attrs.items():
                if not isinstance(a_idx, int) or a_idx < 0 or a_idx >= len(accessors) or not valid_accessor[a_idx]:
                    errors.append(
                        f"meshes[{m_idx}].primitives[{p_idx}].attributes.{attr_name} invalid accessor {a_idx}"
                    )
                    continue
                if accessors[a_idx]["count"] != vertex_count:
                    errors.append(
                        f"meshes[{m_idx}].primitives[{p_idx}].attributes.{attr_name} count ({accessors[a_idx]['count']}) != POSITION count ({vertex_count})"
                    )

            positions = read_accessor_values(gltf, bin_data, pos_acc_idx)
            non_finite = False
            pmin = [math.inf, math.inf, math.inf]
            pmax = [-math.inf, -math.inf, -math.inf]
            for v in positions:
                if not (math.isfinite(v[0]) and math.isfinite(v[1]) and math.isfinite(v[2])):
                    non_finite = True
                    break
                for k in range(3):
                    if v[k] < pmin[k]:
                        pmin[k] = v[k]
                    if v[k] > pmax[k]:
                        pmax[k] = v[k]
                m_positions.append((v[0], v[1], v[2]))

            if non_finite:
                errors.append(f"POSITION accessor {pos_acc_idx} contains NaN/Inf values")
            elif pos_acc_idx not in checked_pos_accessors:
                checked_pos_accessors.add(pos_acc_idx)
                acc_min = pos_acc.get("min")
                acc_max = pos_acc.get("max")
                if not (isinstance(acc_min, list) and len(acc_min) == 3 and isinstance(acc_max, list) and len(acc_max) == 3):
                    errors.append(f"POSITION accessor {pos_acc_idx} missing required 3-element min/max")
                else:
                    for k in range(3):
                        if abs(float(acc_min[k]) - pmin[k]) > 1e-4:
                            errors.append(
                                f"POSITION accessor {pos_acc_idx} min[{k}] mismatch: declared={acc_min[k]}, actual={pmin[k]}"
                            )
                        if abs(float(acc_max[k]) - pmax[k]) > 1e-4:
                            errors.append(
                                f"POSITION accessor {pos_acc_idx} max[{k}] mismatch: declared={acc_max[k]}, actual={pmax[k]}"
                            )

            # Indices check
            idx_acc_idx = prim.get("indices")
            if idx_acc_idx is not None:
                if not isinstance(idx_acc_idx, int) or idx_acc_idx < 0 or idx_acc_idx >= len(accessors) or not valid_accessor[idx_acc_idx]:
                    errors.append(
                        f"meshes[{m_idx}].primitives[{p_idx}] invalid indices accessor {idx_acc_idx}"
                    )
                else:
                    idx_acc = accessors[idx_acc_idx]
                    if idx_acc["type"] != "SCALAR" or idx_acc["componentType"] not in (5121, 5123, 5125):
                        errors.append(
                            f"meshes[{m_idx}].primitives[{p_idx}] indices accessor {idx_acc_idx} must be SCALAR unsigned int"
                        )
                    else:
                        indices = [val[0] for val in read_accessor_values(gltf, bin_data, idx_acc_idx)]
                        if len(indices) % 3 != 0:
                            errors.append(
                                f"meshes[{m_idx}].primitives[{p_idx}] index count ({len(indices)}) not divisible by 3"
                            )
                        max_idx = max(indices) if indices else -1
                        if max_idx >= vertex_count:
                            errors.append(
                                f"meshes[{m_idx}].primitives[{p_idx}] triangle index {max_idx} >= vertexCount {vertex_count}"
                            )
                        m_tris += len(indices) // 3
            else:
                if vertex_count % 3 != 0:
                    errors.append(
                        f"meshes[{m_idx}].primitives[{p_idx}] non-indexed vertexCount ({vertex_count}) not divisible by 3"
                    )
                m_tris += vertex_count // 3

            mat_idx = prim.get("material")
            if mat_idx is not None:
                if not isinstance(mat_idx, int) or mat_idx < 0 or mat_idx >= len(materials):
                    errors.append(
                        f"meshes[{m_idx}].primitives[{p_idx}].material ({mat_idx}) out of range"
                    )

        mesh_positions_cache[m_idx] = m_positions
        mesh_tri_counts[m_idx] = m_tris

    # 10. Scene hierarchy & world bounds
    scenes = gltf.get("scenes", [])
    default_scene_idx = gltf.get("scene", 0)
    root_nodes: List[int] = []
    if isinstance(scenes, list) and len(scenes) > 0:
        if 0 <= default_scene_idx < len(scenes):
            root_nodes = list(scenes[default_scene_idx].get("nodes", []))
        else:
            errors.append(f"Default scene index {default_scene_idx} out of range")
    else:
        # Fallback if no scenes array: find unparented nodes
        children_set = {
            c for n in nodes if isinstance(n, dict) for c in n.get("children", [])
        }
        root_nodes = [i for i in range(len(nodes)) if i not in children_set]

    parent_of: Dict[int, Optional[int]] = {}

    def node_local_matrix(
        n_idx: int, overrides: Optional[Dict[int, Dict[str, Tuple[float, ...]]]] = None
    ) -> List[float]:
        node = nodes[n_idx]
        ov = overrides.get(n_idx, {}) if overrides else {}
        if "matrix" in node and not ov:
            return mat4_from_gltf_column_major(node["matrix"])
        t = ov.get("translation", tuple(node.get("translation", (0.0, 0.0, 0.0))))
        r = ov.get("rotation", tuple(node.get("rotation", (0.0, 0.0, 0.0, 1.0))))
        s = ov.get("scale", tuple(node.get("scale", (1.0, 1.0, 1.0))))
        return mat4_from_trs(t, r, s)

    world_matrices: Dict[int, List[float]] = {}
    mesh_ref_counts: Dict[int, int] = {}
    total_triangles = 0
    world_min = [math.inf, math.inf, math.inf]
    world_max = [-math.inf, -math.inf, -math.inf]
    visited_stack: set[int] = set()

    def traverse(n_idx: int, parent_world: List[float], parent_idx: Optional[int]) -> None:
        nonlocal total_triangles
        if n_idx < 0 or n_idx >= len(nodes):
            errors.append(f"Scene references invalid node index {n_idx}")
            return
        if n_idx in visited_stack:
            errors.append(f"Cycle detected in node hierarchy at node {n_idx}")
            return
        visited_stack.add(n_idx)
        parent_of[n_idx] = parent_idx
        local_m = node_local_matrix(n_idx)
        world_m = mat4_mul(parent_world, local_m)
        world_matrices[n_idx] = world_m

        node = nodes[n_idx]
        m_idx = node.get("mesh")
        if m_idx is not None:
            if not isinstance(m_idx, int) or m_idx < 0 or m_idx >= len(meshes):
                errors.append(f"nodes[{n_idx}].mesh ({m_idx}) out of range")
            else:
                mesh_ref_counts[m_idx] = mesh_ref_counts.get(m_idx, 0) + 1
                total_triangles += mesh_tri_counts.get(m_idx, 0)
                for p in mesh_positions_cache.get(m_idx, []):
                    wp = mat4_transform_point(world_m, p)
                    for k in range(3):
                        if wp[k] < world_min[k]:
                            world_min[k] = wp[k]
                        if wp[k] > world_max[k]:
                            world_max[k] = wp[k]

        for child in node.get("children", []):
            traverse(child, world_m, n_idx)
        visited_stack.remove(n_idx)

    ident = mat4_identity()
    for r_idx in root_nodes:
        traverse(r_idx, ident, None)

    # 11. Animations validation
    animations = gltf.get("animations", [])
    if not isinstance(animations, list):
        errors.append("animations must be an array")
        animations = []

    anim_summaries: List[Dict[str, Any]] = []
    for a_idx, anim in enumerate(animations):
        if not isinstance(anim, dict):
            errors.append(f"animations[{a_idx}] must be an object")
            continue
        samplers = anim.get("samplers", [])
        channels = anim.get("channels", [])
        if not isinstance(samplers, list) or not isinstance(channels, list):
            errors.append(f"animations[{a_idx}] must have samplers and channels arrays")
            continue

        anim_duration = 0.0
        sampler_times: List[List[float]] = []

        for s_idx, samp in enumerate(samplers):
            inp_idx = samp.get("input")
            out_idx = samp.get("output")
            interp = samp.get("interpolation", "LINEAR")
            if interp not in ("LINEAR", "STEP", "CUBICSPLINE"):
                errors.append(f"animations[{a_idx}].samplers[{s_idx}] invalid interpolation {interp!r}")
            if not isinstance(inp_idx, int) or inp_idx < 0 or inp_idx >= len(accessors) or not valid_accessor[inp_idx]:
                errors.append(f"animations[{a_idx}].samplers[{s_idx}] invalid input accessor {inp_idx}")
                sampler_times.append([])
                continue
            if not isinstance(out_idx, int) or out_idx < 0 or out_idx >= len(accessors) or not valid_accessor[out_idx]:
                errors.append(f"animations[{a_idx}].samplers[{s_idx}] invalid output accessor {out_idx}")
                sampler_times.append([])
                continue

            inp_acc = accessors[inp_idx]
            out_acc = accessors[out_idx]
            if inp_acc["type"] != "SCALAR" or inp_acc["componentType"] != 5126:
                errors.append(
                    f"animations[{a_idx}].samplers[{s_idx}].input must be SCALAR FLOAT"
                )
                sampler_times.append([])
                continue

            times = [v[0] for v in read_accessor_values(gltf, bin_data, inp_idx)]
            sampler_times.append(times)
            if not times:
                errors.append(f"animations[{a_idx}].samplers[{s_idx}] has empty input times")
                continue
            if any(not math.isfinite(tv) or tv < 0.0 for tv in times):
                errors.append(f"animations[{a_idx}].samplers[{s_idx}] has non-finite or negative timestamp")
            for k in range(1, len(times)):
                if not (times[k] > times[k - 1]):
                    errors.append(
                        f"animations[{a_idx}].samplers[{s_idx}] timestamps not strictly increasing at index {k}: {times[k-1]} -> {times[k]}"
                    )
                    break
            if times[-1] > anim_duration:
                anim_duration = times[-1]

            expected_out = len(times) * 3 if interp == "CUBICSPLINE" else len(times)
            if out_acc["count"] != expected_out:
                errors.append(
                    f"animations[{a_idx}].samplers[{s_idx}] output count ({out_acc['count']}) != expected ({expected_out})"
                )

        for c_idx, ch in enumerate(channels):
            s_idx = ch.get("sampler")
            target = ch.get("target", {})
            t_node = target.get("node")
            t_path = target.get("path")
            if not isinstance(s_idx, int) or s_idx < 0 or s_idx >= len(samplers):
                errors.append(f"animations[{a_idx}].channels[{c_idx}] invalid sampler {s_idx}")
                continue
            if t_node is not None and (not isinstance(t_node, int) or t_node < 0 or t_node >= len(nodes)):
                errors.append(f"animations[{a_idx}].channels[{c_idx}] invalid target.node {t_node}")
            if t_path not in ("translation", "rotation", "scale", "weights"):
                errors.append(f"animations[{a_idx}].channels[{c_idx}] invalid target.path {t_path!r}")
                continue

            out_idx = samplers[s_idx].get("output")
            if isinstance(out_idx, int) and 0 <= out_idx < len(accessors) and valid_accessor[out_idx]:
                out_acc = accessors[out_idx]
                expected_type = {
                    "translation": "VEC3",
                    "rotation": "VEC4",
                    "scale": "VEC3",
                    "weights": "SCALAR",
                }[t_path]
                if out_acc["type"] != expected_type:
                    errors.append(
                        f"animations[{a_idx}].channels[{c_idx}] path '{t_path}' expects {expected_type}, got {out_acc['type']}"
                    )
                if t_path == "rotation" and out_acc["componentType"] == 5126:
                    vals = read_accessor_values(gltf, bin_data, out_idx)
                    for q_i, q in enumerate(vals):
                        if any(not math.isfinite(c) for c in q):
                            errors.append(f"animations[{a_idx}].channels[{c_idx}] non-finite quaternion at {q_i}")
                            break
                        ql = math.sqrt(q[0] ** 2 + q[1] ** 2 + q[2] ** 2 + q[3] ** 2)
                        if abs(ql - 1.0) > 1e-2:
                            errors.append(
                                f"animations[{a_idx}].channels[{c_idx}] unnormalized quaternion (len={ql:.6f}) at {q_i}"
                            )
                            break

        anim_summaries.append({
            "name": anim.get("name", f"Animation_{a_idx}"),
            "channels": len(channels),
            "samplers": len(samplers),
            "durationSeconds": round(anim_duration, 6),
        })

    # 12. Independent metrics summary
    shared_meshes = sum(1 for c in mesh_ref_counts.values() if c > 1)
    shared_instances = sum(c for c in mesh_ref_counts.values() if c > 1)
    bounds_valid = all(math.isfinite(v) for v in world_min + world_max)
    report["metrics"] = {
        "worldBounds": {
            "valid": bounds_valid,
            "min": [round(v, 6) for v in world_min] if bounds_valid else None,
            "max": [round(v, 6) for v in world_max] if bounds_valid else None,
        },
        "triangleCount": total_triangles,
        "nodeCount": len(nodes),
        "uniqueMeshCount": len(meshes),
        "meshInstanceCount": sum(mesh_ref_counts.values()),
        "meshSharingCount": shared_meshes,
        "sharedMeshInstances": shared_instances,
        "materialCount": len(materials),
        "imageCount": len(images),
        "animationClips": anim_summaries,
    }

    # 13. Windmill Animation Oracle check (ACCEPTANCE.md §1)
    if check_windmill_oracle:
        oracle_result = verify_windmill_oracle(gltf, bin_data, nodes, root_nodes, valid_accessor)
        report["windmillOracle"] = oracle_result
        if not oracle_result["passed"]:
            for err in oracle_result["errors"]:
                errors.append(f"Windmill oracle: {err}")

    # 14. External Khronos gltf_validator (never fake a pass!)
    ext = run_external_gltf_validator(path)
    if ext["status"] == "not_installed":
        report["externalValidator"] = "not_installed"
    else:
        report["externalValidator"] = ext
        if ext.get("numErrors", 0) > 0:
            errors.append(
                f"External gltf_validator reported {ext.get('numErrors')} error(s)"
            )

    report["valid"] = len(errors) == 0
    return report


def verify_windmill_oracle(
    gltf: Dict[str, Any],
    bin_data: bytes,
    nodes: List[Dict[str, Any]],
    root_nodes: List[int],
    valid_accessor: List[bool],
) -> Dict[str, Any]:
    oracle_errors: List[str] = []
    samples_report: List[Dict[str, Any]] = []
    result: Dict[str, Any] = {
        "passed": False,
        "clipName": "Turn",
        "terminalKeySeconds": None,
        "maxPositionErrorMeters": 0.0,
        "maxAngularErrorDegrees": 0.0,
        "samples": samples_report,
        "errors": oracle_errors,
    }

    # Find Turn clip
    animations = gltf.get("animations", [])
    turn_anim = None
    for anim in animations:
        if isinstance(anim, dict) and anim.get("name") == "Turn":
            turn_anim = anim
            break
    if turn_anim is None:
        oracle_errors.append("Required animation clip 'Turn' not found")
        return result

    # Find Rotor and Tip nodes
    rotor_idx = None
    tip_idx = None
    for idx, n in enumerate(nodes):
        if not isinstance(n, dict):
            continue
        name = n.get("name")
        if name == "Rotor" and rotor_idx is None:
            rotor_idx = idx
        elif name == "Tip" and tip_idx is None:
            tip_idx = idx

    if rotor_idx is None:
        oracle_errors.append("Required node 'Rotor' not found")
    if tip_idx is None:
        oracle_errors.append("Required node 'Tip' not found")
    if oracle_errors:
        return result

    # Build parent lookup from scene graph
    parent_map: Dict[int, Optional[int]] = {}

    def map_parents(n_idx: int, parent: Optional[int]) -> None:
        parent_map[n_idx] = parent
        for ch in nodes[n_idx].get("children", []):
            if 0 <= ch < len(nodes):
                map_parents(ch, n_idx)

    for r in root_nodes:
        if 0 <= r < len(nodes):
            map_parents(r, None)

    # Check Tip is descendant of Rotor
    cur = tip_idx
    is_descendant = False
    depth = 0
    while cur is not None and depth < 512:
        if cur == rotor_idx:
            is_descendant = True
            break
        cur = parent_map.get(cur)
        depth += 1
    if not is_descendant:
        oracle_errors.append("Node 'Tip' is not a descendant of node 'Rotor'")
        return result

    # Decode Turn animation channels/samplers
    samplers = turn_anim.get("samplers", [])
    channels = turn_anim.get("channels", [])
    decoded_channels: List[Tuple[int, str, str, List[float], List[Tuple[float, ...]]]] = []
    rotor_rot_terminal_t: Optional[float] = None

    for ch in channels:
        s_idx = ch.get("sampler")
        target = ch.get("target", {})
        t_node = target.get("node")
        t_path = target.get("path")
        if not isinstance(s_idx, int) or s_idx < 0 or s_idx >= len(samplers):
            continue
        if not isinstance(t_node, int) or t_path not in ("translation", "rotation", "scale"):
            continue
        samp = samplers[s_idx]
        inp_idx = samp.get("input")
        out_idx = samp.get("output")
        interp = samp.get("interpolation", "LINEAR")
        if not (isinstance(inp_idx, int) and isinstance(out_idx, int)):
            continue
        if not (0 <= inp_idx < len(valid_accessor) and valid_accessor[inp_idx]):
            continue
        if not (0 <= out_idx < len(valid_accessor) and valid_accessor[out_idx]):
            continue
        times = [float(v[0]) for v in read_accessor_values(gltf, bin_data, inp_idx)]
        outputs = [tuple(float(x) for x in v) for v in read_accessor_values(gltf, bin_data, out_idx)]
        decoded_channels.append((t_node, t_path, interp, times, outputs))
        if t_node == rotor_idx and t_path == "rotation" and times:
            rotor_rot_terminal_t = times[-1]
            if abs(times[0] - 0.0) > 1e-5:
                oracle_errors.append(f"Rotor rotation first key at t={times[0]} s (expected 0.0 s)")

    if rotor_rot_terminal_t is None:
        oracle_errors.append("No rotation channel targeting 'Rotor' found in clip 'Turn'")
        return result

    result["terminalKeySeconds"] = round(rotor_rot_terminal_t, 6)
    if abs(rotor_rot_terminal_t - 2.0) > 1e-5:
        oracle_errors.append(
            f"Terminal key for Rotor rotation is at t={rotor_rot_terminal_t:.6f} s (expected 2.0 s)"
        )

    def chain_from_root(n_idx: int) -> List[int]:
        chain: List[int] = []
        c: Optional[int] = n_idx
        while c is not None:
            chain.append(c)
            c = parent_map.get(c)
        chain.reverse()
        return chain

    rotor_chain = chain_from_root(rotor_idx)
    tip_chain = chain_from_root(tip_idx)

    def eval_world_matrix(chain: List[int], overrides: Dict[int, Dict[str, Tuple[float, ...]]]) -> List[float]:
        wm = mat4_identity()
        for n_idx in chain:
            node = nodes[n_idx]
            ov = overrides.get(n_idx, {})
            if "matrix" in node and not ov:
                lm = mat4_from_gltf_column_major(node["matrix"])
            else:
                t_val = ov.get("translation", tuple(node.get("translation", (0.0, 0.0, 0.0))))
                r_val = ov.get("rotation", tuple(node.get("rotation", (0.0, 0.0, 0.0, 1.0))))
                s_val = ov.get("scale", tuple(node.get("scale", (1.0, 1.0, 1.0))))
                lm = mat4_from_trs(t_val, r_val, s_val)
            wm = mat4_mul(wm, lm)
        return wm

    max_pos_err = 0.0
    max_ang_err = 0.0

    for frame in WINDMILL_ORACLE_FRAMES:
        t_sec = frame / WINDMILL_FPS
        overrides: Dict[int, Dict[str, Tuple[float, ...]]] = {}
        for t_node, t_path, interp, times, outputs in decoded_channels:
            val = evaluate_sampler(times, outputs, interp, t_path, t_sec)
            overrides.setdefault(t_node, {})[t_path] = val

        rotor_world = eval_world_matrix(rotor_chain, overrides)
        tip_world = eval_world_matrix(tip_chain, overrides)
        actual_tip = mat4_transform_point(tip_world, (0.0, 0.0, 0.0))
        actual_rotor_q = mat4_to_rotation_quat(rotor_world)

        theta = 2.0 * math.pi * frame / 48.0
        exp_x = -2.25 * math.sin(theta)
        exp_y = 3.0 + 2.25 * math.cos(theta)
        exp_z = 1.25
        exp_q = (0.0, 0.0, math.sin(theta / 2.0), math.cos(theta / 2.0))

        pos_err = math.sqrt(
            (actual_tip[0] - exp_x) ** 2
            + (actual_tip[1] - exp_y) ** 2
            + (actual_tip[2] - exp_z) ** 2
        )
        ang_err = quat_angular_error_deg(actual_rotor_q, exp_q)
        max_pos_err = max(max_pos_err, pos_err)
        max_ang_err = max(max_ang_err, ang_err)

        frame_ok = (pos_err <= WINDMILL_POS_TOLERANCE_M) and (ang_err <= WINDMILL_ANG_TOLERANCE_DEG)
        if not frame_ok:
            oracle_errors.append(
                f"Frame {frame} (t={t_sec:.4f}s): actualTip=({actual_tip[0]:.6f}, {actual_tip[1]:.6f}, {actual_tip[2]:.6f}), "
                f"expected=({exp_x:.6f}, {exp_y:.6f}, {exp_z:.6f}), posErr={pos_err:.6f}m (limit {WINDMILL_POS_TOLERANCE_M}m), "
                f"angErr={ang_err:.4f}deg (limit {WINDMILL_ANG_TOLERANCE_DEG}deg)"
            )

        samples_report.append({
            "frame": frame,
            "seconds": round(t_sec, 6),
            "expectedTip": [round(exp_x, 6), round(exp_y, 6), round(exp_z, 6)],
            "actualTip": [round(actual_tip[0], 6), round(actual_tip[1], 6), round(actual_tip[2], 6)],
            "positionErrorMeters": round(pos_err, 8),
            "angularErrorDegrees": round(ang_err, 6),
            "passed": frame_ok,
        })

    result["maxPositionErrorMeters"] = round(max_pos_err, 8)
    result["maxAngularErrorDegrees"] = round(max_ang_err, 6)
    result["passed"] = len(oracle_errors) == 0
    return result


# ---------------------------------------------------------------------------
# Wavefront OBJ Validator
# ---------------------------------------------------------------------------

def _resolve_obj_index(raw: str, count: int, kind: str, line_no: int) -> Tuple[Optional[int], Optional[str]]:
    try:
        val = int(raw)
    except ValueError:
        return None, f"Line {line_no}: non-integer {kind} index {raw!r}"
    if val == 0:
        return None, f"Line {line_no}: {kind} index 0 is invalid in OBJ"
    idx = (val - 1) if val > 0 else (count + val)
    if idx < 0 or idx >= count:
        return None, f"Line {line_no}: {kind} index {val} out of bounds (count={count})"
    return idx, None


def validate_obj(
    path: Path,
    expect_bounds: Optional[Sequence[float]] = None,
    bounds_tolerance: float = 1e-3,
    expect_positive_volume: bool = False,
) -> Dict[str, Any]:
    errors: List[str] = []
    warnings: List[str] = []
    report: Dict[str, Any] = {
        "format": "obj",
        "path": str(path),
        "valid": False,
        "errors": errors,
        "warnings": warnings,
    }

    if not path.is_file():
        errors.append(f"OBJ file does not exist: {path}")
        return report

    raw_bytes = path.read_bytes()
    report["bytes"] = len(raw_bytes)
    report["sha256"] = hashlib.sha256(raw_bytes).hexdigest()

    try:
        text = raw_bytes.decode("utf-8")
    except UnicodeDecodeError as exc:
        errors.append(f"OBJ file is not valid UTF-8: {exc}")
        return report

    vertices: List[Tuple[float, float, float]] = []
    uvs: List[Tuple[float, float]] = []
    normals: List[Tuple[float, float, float]] = []
    groups: List[str] = []
    mtllibs: List[str] = []
    face_count = 0
    tri_count = 0
    signed_volume_6 = 0.0

    for line_no, raw_line in enumerate(text.splitlines(), start=1):
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        tag = parts[0]

        if tag == "v":
            if len(parts) < 4:
                errors.append(f"Line {line_no}: vertex 'v' requires at least 3 coordinates")
                continue
            try:
                x, y, z = float(parts[1]), float(parts[2]), float(parts[3])
            except ValueError:
                errors.append(f"Line {line_no}: invalid float in vertex 'v'")
                continue
            if not (math.isfinite(x) and math.isfinite(y) and math.isfinite(z)):
                errors.append(f"Line {line_no}: non-finite vertex coordinate")
                continue
            vertices.append((x, y, z))

        elif tag == "vt":
            if len(parts) < 2:
                errors.append(f"Line {line_no}: texture coordinate 'vt' missing values")
                continue
            try:
                u = float(parts[1])
                v = float(parts[2]) if len(parts) >= 3 else 0.0
            except ValueError:
                errors.append(f"Line {line_no}: invalid float in 'vt'")
                continue
            if not (math.isfinite(u) and math.isfinite(v)):
                errors.append(f"Line {line_no}: non-finite UV coordinate")
                continue
            uvs.append((u, v))

        elif tag == "vn":
            if len(parts) < 4:
                errors.append(f"Line {line_no}: normal 'vn' requires 3 components")
                continue
            try:
                nx, ny, nz = float(parts[1]), float(parts[2]), float(parts[3])
            except ValueError:
                errors.append(f"Line {line_no}: invalid float in 'vn'")
                continue
            if not (math.isfinite(nx) and math.isfinite(ny) and math.isfinite(nz)):
                errors.append(f"Line {line_no}: non-finite normal component")
                continue
            nlen = math.sqrt(nx * nx + ny * ny + nz * nz)
            if nlen < 1e-8:
                errors.append(f"Line {line_no}: zero-length normal")
                continue
            normals.append((nx, ny, nz))

        elif tag in ("g", "o"):
            gname = " ".join(parts[1:]) if len(parts) > 1 else "(default)"
            if gname not in groups:
                groups.append(gname)

        elif tag == "mtllib":
            lib_arg = line[len("mtllib"):].strip()
            mtllibs.append(lib_arg)
            if (
                "\x00" in lib_arg
                or lib_arg.startswith("/")
                or lib_arg.startswith("~")
                or "\\" in lib_arg
                or ".." in Path(lib_arg).parts
            ):
                errors.append(f"Line {line_no}: unsafe mtllib path traversal detected: {lib_arg!r}")
            else:
                warnings.append(f"Line {line_no}: mtllib reference present ({lib_arg!r}); external MTL not loaded")

        elif tag == "f":
            tokens = parts[1:]
            if len(tokens) < 3:
                errors.append(f"Line {line_no}: face has fewer than 3 vertices")
                continue
            face_v_indices: List[int] = []
            face_valid = True
            for tok in tokens:
                segs = tok.split("/")
                if len(segs) > 3 or not segs[0]:
                    errors.append(f"Line {line_no}: malformed face vertex token {tok!r}")
                    face_valid = False
                    continue
                v_idx, v_err = _resolve_obj_index(segs[0], len(vertices), "vertex", line_no)
                if v_err:
                    errors.append(v_err)
                    face_valid = False
                else:
                    assert v_idx is not None
                    face_v_indices.append(v_idx)

                if len(segs) >= 2 and segs[1]:
                    _, vt_err = _resolve_obj_index(segs[1], len(uvs), "UV", line_no)
                    if vt_err:
                        errors.append(vt_err)
                        face_valid = False

                if len(segs) == 3 and segs[2]:
                    _, vn_err = _resolve_obj_index(segs[2], len(normals), "normal", line_no)
                    if vn_err:
                        errors.append(vn_err)
                        face_valid = False

            if face_valid:
                face_count += 1
                v0 = vertices[face_v_indices[0]]
                for i in range(1, len(face_v_indices) - 1):
                    v1 = vertices[face_v_indices[i]]
                    v2 = vertices[face_v_indices[i + 1]]
                    # dot(v0, cross(v1, v2))
                    cx = v1[1] * v2[2] - v1[2] * v2[1]
                    cy = v1[2] * v2[0] - v1[0] * v2[2]
                    cz = v1[0] * v2[1] - v1[1] * v2[0]
                    signed_volume_6 += v0[0] * cx + v0[1] * cy + v0[2] * cz
                    tri_count += 1

    if not vertices:
        errors.append("OBJ contains no vertices")
    if face_count == 0:
        errors.append("OBJ contains no valid faces")

    if vertices:
        min_pt = [min(v[k] for v in vertices) for k in range(3)]
        max_pt = [max(v[k] for v in vertices) for k in range(3)]
    else:
        min_pt = [0.0, 0.0, 0.0]
        max_pt = [0.0, 0.0, 0.0]

    signed_volume = signed_volume_6 / 6.0

    uv_range = None
    if uvs:
        u_min = min(uv[0] for uv in uvs)
        u_max = max(uv[0] for uv in uvs)
        v_min = min(uv[1] for uv in uvs)
        v_max = max(uv[1] for uv in uvs)
        in_unit = (u_min >= -1e-5 and u_max <= 1.0 + 1e-5 and v_min >= -1e-5 and v_max <= 1.0 + 1e-5)
        uv_range = {
            "min": [round(u_min, 6), round(v_min, 6)],
            "max": [round(u_max, 6), round(v_max, 6)],
            "withinUnitSquare": in_unit,
        }
        if not in_unit:
            warnings.append(
                f"UV coordinates extend outside [0, 1]: U=[{u_min:.4f}, {u_max:.4f}], V=[{v_min:.4f}, {v_max:.4f}]"
            )

    if expect_positive_volume and signed_volume <= 0.0:
        errors.append(
            f"Signed enclosed volume is non-positive ({signed_volume:.6f} m^3) — possible inverted winding or open surface"
        )

    if expect_bounds is not None:
        exp_min = list(expect_bounds[:3])
        exp_max = list(expect_bounds[3:6])
        for k, axis in enumerate(("X", "Y", "Z")):
            if abs(min_pt[k] - exp_min[k]) > bounds_tolerance:
                errors.append(
                    f"Bounds min {axis} mismatch: actual={min_pt[k]:.6f}, expected={exp_min[k]:.6f} (tol={bounds_tolerance})"
                )
            if abs(max_pt[k] - exp_max[k]) > bounds_tolerance:
                errors.append(
                    f"Bounds max {axis} mismatch: actual={max_pt[k]:.6f}, expected={exp_max[k]:.6f} (tol={bounds_tolerance})"
                )

    report["metrics"] = {
        "vertexCount": len(vertices),
        "uvCount": len(uvs),
        "normalCount": len(normals),
        "faceCount": face_count,
        "triangleCount": tri_count,
        "groups": groups,
        "mtllibs": mtllibs,
        "worldBounds": {
            "valid": bool(vertices),
            "min": [round(x, 6) for x in min_pt],
            "max": [round(x, 6) for x in max_pt],
            "dimensions": [round(max_pt[k] - min_pt[k], 6) for k in range(3)],
        },
        "signedVolumeCubicMeters": round(signed_volume, 6),
        "uvRange": uv_range,
    }
    report["valid"] = len(errors) == 0
    return report


# ---------------------------------------------------------------------------
# CLI Entrypoint
# ---------------------------------------------------------------------------

def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="validate_exchange.py",
        description="Independent glTF 2.0 (.glb) and Wavefront (.obj) validator & Windmill animation oracle for MacPoly.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_glb = sub.add_parser("glb", help="Validate a binary glTF 2.0 (.glb) file")
    p_glb.add_argument("path", type=Path, help="Path to .glb file")
    p_glb.add_argument(
        "--check-windmill-oracle",
        action="store_true",
        help="Verify Windmill 'Turn' animation against independent numeric oracle at frames 0,6,12,18,24,30,36,42,48 and terminal key t=2.0s",
    )
    p_glb.add_argument("--json", action="store_true", help="Emit JSON validation report")

    p_obj = sub.add_parser("obj", help="Validate a Wavefront (.obj) file")
    p_obj.add_argument("path", type=Path, help="Path to .obj file")
    p_obj.add_argument(
        "--expect-bounds",
        nargs=6,
        type=float,
        metavar=("minX", "minY", "minZ", "maxX", "maxY", "maxZ"),
        help="Expected world AABB bounds in meters",
    )
    p_obj.add_argument(
        "--bounds-tolerance",
        type=float,
        default=1e-3,
        help="Bounds comparison tolerance in meters (default: 0.001)",
    )
    p_obj.add_argument(
        "--expect-positive-volume",
        action="store_true",
        help="Require positive signed enclosed volume (detects inverted winding)",
    )
    p_obj.add_argument("--json", action="store_true", help="Emit JSON validation report")

    return parser


def print_human_report(report: Dict[str, Any]) -> None:
    status = "PASS" if report["valid"] else "FAIL"
    print(f"[{status}] {report['format'].upper()} validation: {report['path']}")
    metrics = report.get("metrics", {})
    if report["format"] == "glb":
        if metrics:
            print(
                f"  Triangles: {metrics.get('triangleCount')} | Nodes: {metrics.get('nodeCount')} | "
                f"Meshes: {metrics.get('uniqueMeshCount')} (shared: {metrics.get('meshSharingCount')}) | "
                f"Materials: {metrics.get('materialCount')} | Images: {metrics.get('imageCount')}"
            )
            wb = metrics.get("worldBounds", {})
            if wb.get("valid"):
                print(f"  World bounds: min={wb['min']} max={wb['max']}")
            clips = metrics.get("animationClips", [])
            if clips:
                clip_desc = ", ".join(f"{c['name']}({c['durationSeconds']}s)" for c in clips)
                print(f"  Animations: {clip_desc}")
        ext = report.get("externalValidator")
        if ext == "not_installed":
            print("  External gltf_validator: not_installed")
        elif isinstance(ext, dict):
            print(
                f"  External gltf_validator: errors={ext.get('numErrors')} warnings={ext.get('numWarnings')}"
            )
        oracle = report.get("windmillOracle")
        if oracle:
            o_status = "PASS" if oracle["passed"] else "FAIL"
            print(
                f"  Windmill oracle [{o_status}]: terminalKey={oracle['terminalKeySeconds']}s, "
                f"maxPosErr={oracle['maxPositionErrorMeters']:.6f}m, "
                f"maxAngErr={oracle['maxAngularErrorDegrees']:.4f}deg"
            )
    else:
        if metrics:
            print(
                f"  Vertices: {metrics.get('vertexCount')} | Faces: {metrics.get('faceCount')} | "
                f"Triangles: {metrics.get('triangleCount')} | Signed volume: {metrics.get('signedVolumeCubicMeters')} m^3"
            )
            wb = metrics.get("worldBounds", {})
            if wb.get("valid"):
                print(f"  World bounds: min={wb['min']} max={wb['max']} dims={wb['dimensions']}")

    for w in report.get("warnings", []):
        print(f"  WARNING: {w}")
    for e in report.get("errors", []):
        print(f"  ERROR: {e}", file=sys.stderr)


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    if args.command == "glb":
        report = validate_glb(args.path, check_windmill_oracle=args.check_windmill_oracle)
    elif args.command == "obj":
        report = validate_obj(
            args.path,
            expect_bounds=args.expect_bounds,
            bounds_tolerance=args.bounds_tolerance,
            expect_positive_volume=args.expect_positive_volume,
        )
    else:
        parser.error(f"Unknown command: {args.command}")
        return 2

    if args.json:
        print(json.dumps(report, indent=2, sort_keys=True))
    else:
        print_human_report(report)

    return 0 if report["valid"] else 1


if __name__ == "__main__":
    sys.exit(main())
