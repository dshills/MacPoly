"""CPU-only Q30 SPZ exchange check. Optionally include a local external SPZ scan."""
import argparse
import gzip
import json
import os
from pathlib import Path
import struct
import subprocess

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent


def tiny(version):
    xyz = (1.25, -2.5, 3.75, -1.5, 4.0, -6.0)
    positions = b"".join(int(v * 4096).to_bytes(3, "little", signed=True) for v in xyz)
    rotations = (bytes([128, 128, 128, 170, 128, 203]) if version == 2
                 else struct.pack("<II", 3 << 30, (3 << 30) | (0x224 << 20) | (0x40 << 10) | 0xd2))
    streams = [positions, bytes([255, 128]), bytes([192,128,96,106,154,99]), bytes([160,144,122,130,125,110]),
               rotations, bytes([140,125,136,121,127,134,128,129,111]) * 2]
    header = struct.pack("<4sIIBBBB", b"NGSP", version, 2, 1, 12, 1, 0 if version < 4 else len(streams))
    if version < 4:
        return gzip.compress(header + b"".join(streams), mtime=0)
    # Standard one-segment Zstandard frames with a single final raw block.
    frames = [struct.pack("<IBB", 0xfd2fb528, 0x20, len(b)) + (8 * len(b) + 1).to_bytes(3, "little") + b
              for b in streams]
    toc = b"".join(struct.pack("<QQ", len(a), len(b)) for a, b in zip(frames, streams))
    return header + struct.pack("<I12x", 32) + toc + b"".join(frames)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("run", type=Path)
    parser.add_argument("products", type=Path)
    parser.add_argument("--scan", type=Path)
    parser.add_argument("--blender", default="/Applications/Blender.app/Contents/MacOS/Blender")
    args = parser.parse_args()
    run = args.run.resolve()
    run.mkdir()
    tools = args.products.resolve()
    cli = Path(os.getenv("MACPOLY_CLI", tools / "macpoly"))
    subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macos15.0",
                    "-module-cache-path", run / "cache", "-I", tools, "-L", tools,
                    "-I", ROOT / "Sources/PolyGeometry/include", "-lPolyExchange", "-lPolyEvaluation",
                    "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz", HERE / "splats.swift", "-o", run / "probe"], check=True)
    files = []
    for version in (2, 3, 4):
        file = run / f"v{version}.spz"
        file.write_bytes(tiny(version))
        files.append(file)
    if args.scan:
        scan = args.scan.resolve()
        if scan.stat().st_size > (32 << 20):
            raise ValueError("Use an external scan up to 32 MiB.")
        local = run / "scan.spz"
        local.write_bytes(scan.read_bytes())
        files.append(local)
    for file in files:
        subprocess.run([run / "probe", file, file.with_suffix(".json")], check=True)
        package = file.with_suffix(".macpoly")
        subprocess.run([cli, "exchange", "import", file, "--output", package], check=True)
        manifest = json.loads((package / "manifest.json").read_bytes())
        if "spz-cloud.v1" not in manifest["requiredFeatures"] or manifest["minimumReaderVersion"] != "1.12.0":
            raise RuntimeError("Missing SPZ reader gate")
        copy = run / (file.stem + "-reopened.spz")
        subprocess.run([cli, "splats", package, copy], check=True)
        if copy.read_bytes() != file.read_bytes():
            raise RuntimeError("SPZ data changed during native round trip")
        subprocess.run([cli, "splats", package, file.with_suffix(".png"), "--width", "512", "--height", "384",
                        "--pitch", "20"], check=True)
    profile = run / "profile"
    profile.mkdir()
    subprocess.run([args.blender, "--background", "--threads", "1", "--disable-autoexec", "--factory-startup",
                    "--python-exit-code", "1", "--python", HERE / "splats_blender.py", "--", run, *files], check=True,
                   env=dict(os.environ, HOME=str(profile), TMPDIR=str(profile), BLENDER_USER_RESOURCES=str(profile)))


if __name__ == "__main__":
    main()
