#!/usr/bin/env python3
"""Exercise two loopback replays and verify all returned film bytes."""
import argparse
from contextlib import contextmanager
import hashlib
import json
from pathlib import Path
import select
import ssl
import struct
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
SCRATCH = HERE.parents[1] / ".build" / "distributed-rendering"


def check(condition, message):
    if not condition:
        raise RuntimeError(message)


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        for data in iter(lambda: stream.read(1 << 20), b""):
            sha.update(data)
    return sha.hexdigest()


@contextmanager
def worker(cli, worker_id="loopback", build=None, *, scratch=None, tls_extension=None, backend="metal"):
    """Provide one paired, independently disposable worker configuration."""
    check(ssl.HAS_TLSv1_3, "Use Python with TLS 1.3 support")
    cli = Path(cli).resolve(strict=True)
    scratch = Path(scratch or SCRATCH).resolve()
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="proof-", dir=scratch) as directory:
        root = Path(directory)
        for name in ("worker", "client"):
            subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes",
                            "-days", "1", "-subj", "/CN=" + name, "-keyout", name + ".key",
                            "-out", name + ".pem"], cwd=root, check=True, timeout=20,
                           stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        build = build or digest(cli)
        command = [sys.executable, HERE / "worker.py", "--id", worker_id, "--build", build,
                   "--backend", backend, "--cli", cli, "--cert", "worker.pem", "--key", "worker.key",
                   "--peer", "client.pem", "--root", "scratch", "--bind", "127.0.0.1", "--port", "0"]
        if tls_extension:
            command[0] = "/usr/bin/python3"
            command.extend(["--tls-extension", Path(tls_extension).resolve(strict=True)])
        with subprocess.Popen(command, cwd=root, stdout=subprocess.PIPE) as proc:
            try:
                check(select.select([proc.stdout], [], [], 135 if backend == "cudaOptix" else 15)[0], "Worker startup timed out")
                line = proc.stdout.readline()
                check(line, "Worker stopped during startup")
                ready = json.loads(line)
                check(ready["workerID"] == worker_id and ready["backend"] == backend
                      and 0 < ready["port"] <= 65535, "Unexpected worker")
                config = root / "pair.json"
                config.write_text(json.dumps(dict(id=worker_id, build=build, backend=backend, host="127.0.0.1",
                                                  port=ready["port"], cert=str(root / "client.pem"),
                                                  key=str(root / "client.key"), peer=str(root / "worker.pem"))))
                yield config
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=15)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()
                        raise
            check(proc.returncode == 0, "Worker did not shut down cleanly")
            check(not list((root / "scratch").glob("session-*")), "Worker left a session on disk")


def verify_exr(path, film, width, height):
    """Independently read the EXRFilmWriter uncompressed FLOAT scanline format."""
    def label(stream):
        chars = bytearray()
        for _ in range(256):
            c = stream.read(1)
            check(c, "Truncated EXR header")
            if c == b"\0":
                return bytes(chars)
            chars.extend(c)
        raise RuntimeError("Oversized EXR label")

    with path.open("rb") as exr, film.open("rb") as raw:
        magic, version = struct.unpack("<II", exr.read(8))
        check(magic == 20000630 and version in (2, 0x402), "Invalid EXR header")
        attrs = {}
        while name := label(exr):
            label(exr)
            size, = struct.unpack("<I", exr.read(4))
            check(size <= 16 << 20 and name not in attrs, "Invalid EXR attribute")
            attrs[name] = exr.read(size)
        window = struct.pack("<4i", 0, 0, width - 1, height - 1)
        check(attrs[b"dataWindow"] == attrs[b"displayWindow"] == window, "Wrong EXR dimensions")
        check(attrs[b"compression"] == b"\0" and attrs[b"macpoly/alpha"] == b"premultiplied"
              and attrs[b"macpoly/workingSpace"] == b"Linear Rec.709", "Wrong EXR metadata")
        channels = b"".join(bytes([name, 0]) + struct.pack("<4I", 2, 0, 1, 1) for name in b"ABGR")
        check(attrs[b"channels"] == channels + b"\0", "Wrong EXR channels")
        offsets = struct.unpack(f"<{height}Q", exr.read(8 * height))
        for y, offset in enumerate(offsets):
            exr.seek(offset)
            check(struct.unpack("<II", exr.read(8)) == (y, width * 16), "Wrong scanline")
            rgba = raw.read(width * 16)
            for index in (3, 2, 1, 0):
                plane = exr.read(width * 4)
                check(len(plane) == width * 4 and all(
                    plane[k::4] == rgba[index * 4 + k::16] for k in range(4)
                ), f"EXR channel {index} changed on row {y}")
        check(not raw.read(1), "Unexpected film tail")


def invoke(command, *, refusal=None):
    result = subprocess.run(command, capture_output=True, text=True, timeout=180)
    if refusal is not None:
        check(result.returncode > 0 and refusal.lower() in result.stderr.lower(),
              f"Expected refusal ({refusal}), got {result.returncode}: {result.stderr}")
        return
    check(result.returncode == 0, f"Command failed ({result.returncode}): {result.stderr}")
    return json.loads(result.stdout)


def proof(cli, driver, fixture, *, tls_extension=None, backend="metal", worker_cli=None):
    scene = fixture / "scene.json"
    manifest = json.loads(scene.read_bytes())
    width, height = manifest["width"], manifest["height"]
    reviewed = digest(scene)
    inventory = invoke([cli, "distributed", "inspect", scene])
    cold_bytes = sum(inventory["blobs"].values())
    check(cold_bytes > 0 and inventory["scene"] == reviewed and inventory["filmBytes"] == width * height * 16,
          "Unexpected scene inventory")
    with worker(worker_cli or cli, tls_extension=tls_extension, backend=backend) as config:
        root = config.parent
        pair = json.loads(config.read_text())

        def client(operation, *args, pairing=config, refusal=None):
            return invoke([sys.executable, driver, operation, "--config", pairing, "--job", "chart",
                           "--epoch", "1", "--expected-backend", backend, *args], refusal=refusal)

        info = client("info")
        check(info["busy"] is False and info["backend"] == backend, "Worker busy or backend mismatch")
        changed = root / "changed-backend.json"
        changed.write_text(json.dumps(dict(pair, backend="cudaOptix" if backend == "metal" else "metal")))
        client("info", pairing=changed, refusal="Reviewed backend changed")
        unpaired = root / "wrong.json"
        unpaired.write_text(json.dumps(dict(pair, peer=pair["cert"])))
        client("info", pairing=unpaired, refusal="certificate")
        refused = root / "refused.rgba"
        client("transfer", "--attempt", "changed", "--cli", cli, "--package", fixture,
               "--digest", "0" * 64, "--output", refused, refusal="Reviewed scene changed")
        check(not refused.exists() and not client("info")["busy"], "Refused submission left work")
        receipts = {}
        for attempt, expected in [("cold", cold_bytes), ("warm", 0)]:
            film = root / (attempt + ".rgba")
            record = client("transfer", "--attempt", attempt, "--cli", cli, "--package", fixture,
                            "--digest", reviewed, "--output", film)
            check(record["backend"] == backend and record["attempt"] == attempt and record["workerID"] == pair["id"]
                  and record["epoch"] == "1" and record["scene"] == reviewed, "Wrong task receipt")
            check(record["uploaded"] == expected, f"Expected {expected} asset bytes for {attempt}")
            check(record["returned"] == film.stat().st_size == width * height * 16
                  and record["sha256"] == digest(film), "Wrong film receipt")
            receipts[attempt] = record
        check(receipts["cold"]["sha256"] == receipts["warm"]["sha256"], "Replay films differ")
        check(client("purge")["state"] == "purged" and not client("info")["busy"], "Cleanup failed")
        check(not any((root / "scratch").glob("session-*/cache/*")), "Cache purge left assets")
        refusals = ["certificate", "changedScene", "changedBackend"]
        fingerprint = None
        # A Linux-only proof has no MacPoly EXR resolver.
        if backend == "metal" or (worker_cli and worker_cli != cli):
            exr = root / "resolved.exr"
            cmd = [cli, "distributed", "resolve", fixture, film, exr]
            resolved = invoke(cmd)
            check(resolved["sha256"] == receipts["warm"]["sha256"] and resolved["scene"] == reviewed,
                  "Resolve receipt did not match replay")
            verify_exr(exr, film, width, height)
            before = exr.stat()
            fingerprint = digest(exr)
            invoke(cmd, refusal="distributed:")
            after = exr.stat()
            check((before.st_ino, before.st_mtime_ns) == (after.st_ino, after.st_mtime_ns)
                  and digest(exr) == fingerprint, "Existing output changed")
            refusals.append("existingOutput")
    check(not root.exists(), "Temporary keys or output remain")
    return dict(backend=backend, transfers=receipts, exrSHA256=fingerprint,
                checkedPixels=width * height if fingerprint else 0, refusals=refusals, cleaned=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("cli", "driver", "fixture"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--backend", choices=("metal", "cudaOptix"), default="metal")
    parser.add_argument("--worker-cli", type=Path, help="Separate replay executable. The first CLI resolves EXRs.")
    parser.add_argument("--tls-extension", type=Path, help="Run worker with /usr/bin/python3 and this TLS module")
    args = parser.parse_args()
    print(json.dumps(proof(args.cli.resolve(), args.driver.resolve(), args.fixture.resolve(),
                           tls_extension=args.tls_extension, backend=args.backend,
                           worker_cli=args.worker_cli.resolve() if args.worker_cli else None), indent=2))
