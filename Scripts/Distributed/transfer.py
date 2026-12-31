#!/usr/bin/env python3
"""One opt-in transfer to a pre-paired worker. The Swift coordinator owns the lease."""
import argparse
from contextlib import closing, contextmanager
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import signal
import ssl
import subprocess
import sys
import time
import traceback

CHUNK = 4 << 20
STREAM_BLOCK = 512 << 10
BACKENDS = ("metal", "cudaOptix")
ID = re.compile(r"[A-Za-z0-9_-]{1,64}")


def require(condition, message):
    if not condition:
        raise ValueError(message)


class CapacityError(Exception):
    """A replay needs more GPU memory before its pinned frame can resume."""


class Connection:
    def __init__(self, config, epoch, heartbeat=None):
        self.heartbeat = heartbeat
        self.config = config
        self.backend = config.get("backend", "metal")
        require(self.backend in BACKENDS, "Unsupported paired backend")
        self.epoch = str(epoch)
        self.tls = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        self.tls.minimum_version = ssl.TLSVersion.TLSv1_3
        # The certificate is the paired identity. The LAN address can change.
        self.tls.check_hostname = False
        peer = Path(config["peer"]).read_bytes()
        self.pin = hashlib.sha256(peer).hexdigest()
        self.tls.load_verify_locations(cadata=peer.decode("ascii"))
        self.tls.load_cert_chain(config["cert"], config["key"])
        self.peer = ssl.PEM_cert_to_DER_cert(peer.decode("ascii"))

    @contextmanager
    def response(self, method, path, data=None):
        conn = http.client.HTTPSConnection(self.config["host"], self.config["port"], context=self.tls, timeout=15)
        try:
            try:
                conn.connect()
            except KeyboardInterrupt as error:
                # A SIGTERM during socket.create_connection can leave the new
                # socket owned solely by its traceback. Drop it before the
                # single-client worker can receive our cancel and release.
                traceback.clear_frames(error.__traceback__)
                raise
            require(conn.sock.getpeercert(binary_form=True) == self.peer, "Worker certificate changed")
            conn.request(method, "/v1/" + path, body=data, headers={"X-MacPoly-Epoch": self.epoch})
            with conn.getresponse() as reply:
                require(reply.status == 200, f"Worker refused operation ({reply.status})")
                yield reply
        finally:
            conn.close()

    def request(self, method, path, data=None, binary=False):
        with self.response(method, path, data) as reply:
            maximum = CHUNK if binary else 1 << 20
            body = reply.read(maximum + 1)
            require(0 < len(body) <= maximum, "Invalid reply length")
            if self.heartbeat:
                Path(self.heartbeat).touch(mode=0o600)
            return body if binary else json.loads(body)

    def film_blocks(self, path, size, encoding):
        if encoding == "chunks":
            for offset in range(0, size, CHUNK):
                chunk = self.request("GET", path + f"film/{offset}", binary=True)
                require(len(chunk) == min(CHUNK, size - offset), "Incomplete result")
                yield chunk
            return

        opaque = encoding == "rgb32f-opaque"
        wire = size // 16 * 12 if opaque else size
        with self.response("GET", path + "film") as reply:
            require(reply.headers.get_all("Content-Length") == [str(wire)] and
                    reply.headers.get_all("Content-Type") == ["application/octet-stream"] and
                    "Transfer-Encoding" not in reply.headers and "Content-Encoding" not in reply.headers,
                    "Invalid film response")
            next_beat = 0
            for offset in range(0, size, STREAM_BLOCK):
                count = min(STREAM_BLOCK, size - offset)
                needed = count // 16 * 12 if opaque else count
                chunk = bytearray()
                while len(chunk) < needed:
                    part = reply.read1(needed - len(chunk))
                    require(part, "Incomplete result")
                    chunk.extend(part)
                    if self.heartbeat and time.monotonic() >= next_beat:
                        Path(self.heartbeat).touch(mode=0o600)
                        next_beat = time.monotonic() + 0.5
                if opaque:
                    # Copy bytes, including signed zero, without float conversion.
                    pixels = bytearray(b"\x00" * 14 + b"\x80\x3f") * (count // 16)
                    for i in range(12):
                        pixels[i::16] = chunk[i::12]
                    yield pixels
                else:
                    yield chunk

    def download(self, path, status, size, output):
        require(type(size) is int and 0 < size <= 4096**2 * 16 and size % 16 == 0
                and status["filmBytes"] == size, "Incorrect film size")
        encoding = "chunks"
        if "filmStream" in status:
            encoding = status["filmStream"]
            require(encoding in ("rgba32f", "rgb32f-opaque"), "Unsupported film stream")
        sha = hashlib.sha256()
        with output.open("xb") as stream:
            try:
                with closing(self.film_blocks(path, size, encoding)) as blocks:
                    for chunk in blocks:
                        sha.update(chunk)
                        stream.write(chunk)
                require(stream.tell() == size and status["filmSHA256"] == sha.hexdigest(), "Incorrect film digest")
                stream.flush()
                os.fsync(stream.fileno())
            except BaseException:
                output.unlink(missing_ok=True)
                raise
        return dict(transport=encoding, wireBytes=size // 16 * 12 if encoding == "rgb32f-opaque" else size)

    def info(self):
        info = self.request("GET", "info")
        require(info["version"] == 1 and info["profile"] == "surface-1" and
                info["backend"] == self.backend and info["workerID"] == self.config["id"] and
                info["build"] == self.config["build"], "Worker identity or profile mismatch")
        require(type(info["busy"]) is bool and type(info["maxBytes"]) is int and
                0 < info["maxBytes"] <= 65536 << 20 and isinstance(info["build"], str)
                and 0 < len(info["build"].encode()) <= 128, "Bad worker limits")
        fields = ("version", "profile", "backend", "workerID", "build", "busy", "maxBytes")
        if self.backend == "cudaOptix":
            require(info.get("qualified") is True and info.get("enabled") is True
                    and re.fullmatch("[a-f0-9]{64}", info["build"]), "Unqualified CUDA worker")
            fields += ("qualified", "enabled")
        if "tracerRevision" in info:
            revision = info["tracerRevision"]
            require(self.backend == "cudaOptix" and type(revision) is int and revision == 2,
                    "Unsupported worker tracer revision")
            fields += ("tracerRevision",)
        return {key: info[key] for key in fields}

    def transfer(self, args):
        start = time.monotonic()
        info = self.info()
        require(not info["busy"], "Worker busy")
        package = Path(args.package)
        manifest = package / "scene.json"
        require(not manifest.is_symlink() and manifest.stat().st_size <= 8 << 20, "Bad manifest")
        scene = manifest.read_bytes()
        require(hashlib.sha256(scene).hexdigest() == args.digest, "Reviewed scene changed")
        inspect = subprocess.run([args.cli, "distributed", "inspect", str(manifest)],
                                 capture_output=True, check=True, timeout=20)
        inventory = json.loads(inspect.stdout)
        require(inventory["scene"] == args.digest, "Reviewed scene changed")
        files, size = inventory["blobs"], inventory["filmBytes"]
        require(sum(files.values()) + size <= info["maxBytes"], "Worker transfer budget exceeded")
        path = f"jobs/{args.job}/attempts/{args.attempt}/"
        offered = False
        done = False
        try:
            offer = self.request("PUT", path + "scene", scene)
            offered = True
            require(offer["scene"] == args.digest and offer["filmBytes"] == size, "Wrong task response")
            missing = offer["missing"]
            require(len(missing) == len(set(missing)) and set(missing) <= files.keys(), "Unexpected asset request")
            uploaded = 0
            for name in missing:
                file = package / "blobs" / name
                require(not file.is_symlink() and file.is_file() and file.stat().st_size == files[name],
                        "Changed asset length")
                # Hash the very bytes being sent. Never allow a peer to choose a local file.
                with file.open("rb") as stream:
                    blob = stream.read(files[name] + 1)
                require(hashlib.sha256(blob).hexdigest() == name, "Changed asset")
                for offset in range(0, len(blob), CHUNK):
                    chunk = blob[offset:offset + CHUNK]
                    response = self.request("PUT", path + f"blobs/{name}/{offset}", chunk)
                    require(response["received"] == offset + len(chunk), "Incorrect chunk receipt")
                    uploaded += len(chunk)
            tracing = time.monotonic()
            self.request("POST", path + "start")
            while True:
                status = self.request("GET", path + "status")
                if status["state"] == "ready":
                    break
                if (self.backend == "cudaOptix" and status["state"] == "failed"
                        and status.get("code") == "NO_CAPACITY" and status.get("exitCode") == 75):
                    raise CapacityError(f"NO_CAPACITY: Free GPU memory on {info['workerID']}, then resume the job.")
                require(status["state"] == "running", "Worker failed to render")
                time.sleep(min(2, 0.1 + (time.monotonic() - tracing) / 20))
            returning = time.monotonic()
            transport = self.download(path, status, size, Path(args.output))
            done = True
            receipt = dict(sha256=status["filmSHA256"], scene=args.digest, workerID=info["workerID"],
                           backend=info["backend"], epoch=args.epoch, attempt=args.attempt, uploaded=uploaded, returned=size,
                           prepareSeconds=tracing-start, renderSeconds=returning-tracing,
                           returnSeconds=time.monotonic()-returning, **transport)
            if "tracerRevision" in info:
                receipt["tracerRevision"] = info["tracerRevision"]
            return receipt
        finally:
            if offered:
                try:
                    if not done:
                        self.request("POST", path + "cancel")
                    self.request("POST", path + "release")
                except Exception:
                    # The server also expires abandoned leases and purges their cache.
                    print("Worker cleanup pending lease expiry", file=sys.stderr)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("operation", choices=["info", "transfer", "purge"])
    for key in ("config", "job", "epoch"):
        p.add_argument("--" + key, required=True)
    for key in ("attempt", "cli", "package", "digest", "output", "heartbeat", "expected-peer", "expected-id", "expected-build"):
        p.add_argument("--" + key)
    p.add_argument("--expected-backend", choices=BACKENDS)
    args = p.parse_args()
    require(ID.fullmatch(args.job) and ID.fullmatch(args.epoch), "Invalid job or epoch")
    config = json.loads(Path(args.config).read_text())
    require(ID.fullmatch(config["id"]), "Invalid worker ID")
    conn = Connection(config, args.epoch, args.heartbeat)
    if args.expected_backend or args.expected_peer:
        # A legacy reviewed request was always for Metal.
        require(conn.backend == (args.expected_backend or "metal"), "Reviewed backend changed")
    if args.expected_peer:
        require(conn.pin == args.expected_peer and config["id"] == args.expected_id
                and config["build"] == args.expected_build, "Reviewed pairing changed")
    if args.operation == "info":
        result = conn.info()
    elif args.operation == "purge":
        conn.info()
        result = conn.request("POST", f"jobs/{args.job}/purge")
    else:
        require(args.attempt and ID.fullmatch(args.attempt), "Invalid attempt")
        result = conn.transfer(args)
    print(json.dumps(result, allow_nan=False))


if __name__ == "__main__":
    os.umask(0o077)
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    try:
        main()
    except CapacityError as error:
        print(str(error), file=sys.stderr)
        sys.exit(75)
    except (Exception, KeyboardInterrupt) as error:
        print(f"Transfer failed: {error}", file=sys.stderr)
        sys.exit(1)
