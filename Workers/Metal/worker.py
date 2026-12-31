#!/usr/bin/env python3
"""Opt-in, single-device Metal or CUDA/OptiX worker. No listener is installed by MacPoly."""
import argparse
import array
import fcntl
import hashlib
import http.server
import importlib.util
import io
import json
import os
from pathlib import Path
import platform
import re
import shutil
import signal
import ssl
import subprocess
import tempfile
import threading
import time

CHUNK = 4 << 20
STREAM_BLOCK = 512 << 10
MANIFEST = 8 << 20
LEASE = 30
CACHE_TTL = 120
IDENTIFIER = r"[A-Za-z0-9_-]{1,64}"
HASH = r"[a-f0-9]{64}"


class Refusal(Exception):
    def __init__(self, code, message):
        self.code = code
        super().__init__(message)


def require(condition, message, code=400):
    if not condition:
        raise Refusal(code, message)


def digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(CHUNK), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


def inspect_film(path):
    """Hash the original bytes and check for exactly +1.0 in every alpha lane."""
    checksum = hashlib.sha256()
    opaque = True
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(STREAM_BLOCK), b""):
            checksum.update(chunk)
            if opaque:
                opaque = len(chunk) % 16 == 0 and all(
                    chunk[12+i::16] == bytes([value]) * (len(chunk) // 16)
                    for i, value in enumerate(b"\x00\x00\x80\x3f"))
    return checksum.hexdigest(), "rgb32f-opaque" if opaque else "rgba32f"


class FilmStream:
    """Stream a ready lease without holding its lock during socket writes."""
    def __init__(self, device, key):
        self.device = device
        self.key = key
        self.size = device.inventory["filmBytes"]
        self.opaque = device.encoding == "rgb32f-opaque"
        self.length = self.size // 16 * 12 if self.opaque else self.size

    def write(self, output):
        device = self.device
        with device.film.open("rb") as source:
            for offset in range(0, self.size, STREAM_BLOCK):
                with device.lock:
                    device.update()
                    if device.active != self.key or device.state != "ready":
                        return
                    device.deadline = time.monotonic() + LEASE
                count = min(STREAM_BLOCK, self.size - offset)
                data = source.read(count)
                if len(data) != count:
                    return  # Client rejects a truncated response.
                if self.opaque:
                    # Move words without converting or rounding float payloads.
                    words = array.array("I", data)
                    del words[3::4]
                    data = words.tobytes()
                output.write(data)


def executable_id(cli):
    info = os.stat(cli)
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns


def qualify_cuda(args):
    """A driver probe alone cannot qualify a renderer. Run the pinned build's own render test."""
    require(platform.system() == "Linux" and platform.machine() == "x86_64",
            "cudaOptix requires Linux x86_64")
    build = executable_id(args.cli)
    require(digest(Path(args.cli)) == args.build, "CUDA build must match the executable SHA-256")
    try:
        result = subprocess.run([args.cli, "--self-test"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, timeout=120, check=True)
        report = json.loads(result.stdout)
    except (ValueError, OSError, subprocess.SubprocessError):
        raise Refusal(503, "CUDA render self-test failed. Run the local executable with --self-test for details.") from None
    require(isinstance(report, dict) and report.get("backend") == "cudaOptix"
            and report.get("profile") == "surface-1" and report.get("qualified") is True
            and report.get("enabled") is True, "CUDA renderer did not qualify for surface-1", 503)
    revision = report.get("tracerRevision")
    if "tracerRevision" in report:
        require(type(revision) is int and revision == 2, "Unsupported CUDA tracer revision", 503)
    require(executable_id(args.cli) == build, "CUDA executable changed during qualification", 503)
    return build, revision


class Device:
    """Serialize lease transitions against expiry, cancellation and publication."""

    def __init__(self, args, directory):
        self.args = args
        self.backend = getattr(args, "backend", "metal")
        require(self.backend in ("metal", "cudaOptix"), "Unsupported render backend")
        if self.backend == "cudaOptix":
            self.qualified_build, self.tracer_revision = qualify_cuda(args)
        self.directory = directory
        self.cache = directory / "cache"
        self.cache.mkdir()
        self.attempt = directory / "attempt"
        self.scene = self.attempt / "scene"
        self.blobs = self.scene / "blobs"
        self.film = self.attempt / "film.rgba"
        self.lock = threading.Lock()
        self.owner = None
        self.active = None
        self.process = None
        self.deadline = self.cache_deadline = 0
        self.retired = set()

    def check_build(self):
        if self.backend == "cudaOptix":
            require(self.qualified_build == executable_id(self.args.cli),
                    "CUDA executable changed. Restart to requalify.", 503)

    def info(self):
        self.check_build()
        info = dict(version=1, profile="surface-1", backend=self.backend, workerID=self.args.id,
                    build=self.args.build, maxBytes=min(self.args.cache_mib, 512) << 20, busy=self.active is not None)
        if self.backend == "cudaOptix":
            info.update(qualified=True, enabled=True)
            if self.tracer_revision is not None:
                info["tracerRevision"] = self.tracer_revision
        return info

    def purge(self):
        require(not self.active, "Busy", 409)
        shutil.rmtree(self.cache)
        self.cache.mkdir()
        self.owner = None

    def stop(self, state):
        if self.process is not None:
            self.process.kill()
            self.process.wait()
            self.process = None
        self.state = state

    def release(self):
        self.stop("released")
        self.retired.add(self.active)
        self.active = None
        shutil.rmtree(self.attempt)
        self.cache_deadline = time.monotonic() + CACHE_TTL

    def update(self):
        if not self.active:
            if self.owner and time.monotonic() >= self.cache_deadline:
                self.purge()
            return
        if time.monotonic() >= self.deadline:
            self.release()
        elif self.process is not None and self.process.poll() is not None:
            code = self.process.returncode
            self.out_of_memory = self.backend == "cudaOptix" and code == 75
            self.process = None
            self.state = "failed"
            if (code == 0 and self.film.is_file() and not self.film.is_symlink()
                    and self.film.stat().st_size == self.inventory["filmBytes"]):
                self.film_hash, self.encoding = inspect_film(self.film)
                self.state = "ready"

    def inspect(self, data):
        self.check_build()
        path = self.scene / "scene.json"
        path.write_bytes(data)
        try:
            result = subprocess.run([self.args.cli, "distributed", "inspect", str(path)],
                                    stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                    check=True, timeout=15)
            info = json.loads(result.stdout)
        except (ValueError, subprocess.SubprocessError):
            raise Refusal(422, "Invalid scene") from None
        require(isinstance(info, dict) and info.get("scene") == hashlib.sha256(data).hexdigest(),
                "Scene digest mismatch")
        files = info.get("blobs")
        require(isinstance(files, dict) and files and all(
            re.fullmatch(HASH, k) and type(n) is int and 0 < n <= 512 << 20
            for k, n in files.items()), "Invalid inventory")
        size = info.get("filmBytes")
        require(type(size) is int and 0 < size <= 4096**2 * 16, "Invalid film dimensions")
        total = sum(files.values())
        limit = self.args.cache_mib << 20
        require(total <= min(limit, 512 << 20), "No cache capacity", 507)
        retained = 0
        for item in self.cache.iterdir():
            if item.name not in files:
                continue
            if item.stat().st_size != files[item.name] or digest(item) != item.name:
                item.unlink()
                continue
            os.link(item, self.blobs / item.name)
            retained += files[item.name]
        # Bound cache across frames. Active inputs are pinned by their hard links.
        extra = limit - total
        for item in self.cache.iterdir():
            if item.name not in files:
                n = item.stat().st_size
                if n <= extra:
                    extra -= n
                else:
                    item.unlink()
        require(shutil.disk_usage(self.directory).free >= total - retained + size + (16 << 20),
                "Insufficient disk space", 507)
        return info

    def offer(self, key, data):
        if self.active:
            require(self.active == key, "Busy", 409)
            require(hashlib.sha256(data).hexdigest() == self.inventory["scene"], "Attempt conflict", 409)
        else:
            require(key not in self.retired, "Stale attempt", 409)
            require(len(self.retired) < 100000, "Restart worker to renew attempt journal", 503)
            if self.owner and key[:2] != self.owner:
                self.purge()
            self.blobs.mkdir(parents=True)
            try:
                self.inventory = self.inspect(data)
            except Exception:
                shutil.rmtree(self.attempt)
                raise
            self.owner = key[:2]
            self.active = key
            self.state = "uploading"
        self.deadline = time.monotonic() + LEASE
        missing = [k for k in self.inventory["blobs"] if not (self.blobs / k).exists()]
        return dict(scene=self.inventory["scene"], missing=missing, filmBytes=self.inventory["filmBytes"])

    def upload(self, name, offset, data):
        require(self.state == "uploading" and name in self.inventory["blobs"], "Unexpected blob")
        size = self.inventory["blobs"][name]
        require(data and offset + len(data) <= size, "Invalid chunk length")
        target = self.blobs / name
        part = self.attempt / name
        current = target if target.exists() else part
        length = current.stat().st_size if current.exists() else 0
        if offset < length:
            with current.open("rb") as f:
                f.seek(offset)
                require(f.read(len(data)) == data, "Conflicting chunk", 409)
            return dict(received=offset + len(data))
        require(offset == length, "Invalid offset", 409)
        with part.open("ab") as f:
            f.write(data)
        length += len(data)
        if length == size:
            if digest(part) != name:
                part.unlink()
                raise Refusal(422, "Blob digest mismatch")
            part.rename(self.cache / name)
            os.link(self.cache / name, target)
        return dict(received=length)

    def route(self, method, path, epoch, data):
        self.update()
        if (method, path) == ("GET", "/v1/info"):
            return self.info()
        require(re.fullmatch(IDENTIFIER, epoch), "Missing or invalid epoch")
        purge = re.fullmatch(rf"/v1/jobs/({IDENTIFIER})/purge", path)
        if method == "POST" and purge:
            require(self.owner in (None, (purge[1], epoch)), "Stale job", 409)
            self.purge()
            return dict(state="purged")
        match = re.fullmatch(rf"/v1/jobs/({IDENTIFIER})/attempts/({IDENTIFIER})/(.*)", path)
        require(match, "Unknown operation", 404)
        key, action = (match[1], epoch, match[2]), match[3]
        if method == "PUT" and action == "scene":
            require(0 < len(data) <= MANIFEST, "Invalid manifest size")
            return self.offer(key, data)
        if key in self.retired and method == "POST" and action in ("release", "cancel"):
            return dict(state="released")
        require(self.active == key, "Stale attempt", 409)
        upload = re.fullmatch(rf"blobs/({HASH})/([0-9]{{1,10}})", action)
        film = re.fullmatch(r"film/([0-9]{1,10})", action)
        if method == "PUT" and upload:
            require(0 < len(data) <= CHUNK, "Invalid chunk size")
            response = self.upload(upload[1], int(upload[2]), data)
        elif method == "POST" and action == "start":
            if self.state == "uploading":
                require(all((self.blobs / k).is_file() for k in self.inventory["blobs"]), "Missing blobs")
                self.check_build()
                # The Linux adapter uses this parent identity to stop if its worker dies.
                env = dict(os.environ, MACPOLY_WORKER_PID=str(os.getpid())) if self.backend == "cudaOptix" else None
                self.process = subprocess.Popen(
                    [self.args.cli, "distributed", "replay", str(self.scene), str(self.film)],
                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
                self.state = "running"
            response = dict(state=self.state)
        elif method == "GET" and action == "status":
            response = dict(state=self.state, filmBytes=self.inventory["filmBytes"],
                            progress=1 if self.state == "ready" else 0)
            if self.state == "ready":
                response["filmSHA256"] = self.film_hash
                response["filmStream"] = self.encoding
            if self.state == "failed":
                if self.out_of_memory:
                    response.update(code="NO_CAPACITY", exitCode=75, error="CUDA device memory exhausted")
                else:
                    response["error"] = "Replay failed"
        elif method == "GET" and action == "film":
            require(self.state == "ready", "Film unavailable", 409)
            response = FilmStream(self, key)
        elif method == "GET" and film:
            offset = int(film[1])
            require(self.state == "ready" and offset < self.inventory["filmBytes"], "Film unavailable", 409)
            with self.film.open("rb") as f:
                f.seek(offset)
                response = f.read(CHUNK)
        elif method == "POST" and action == "cancel":
            self.stop("cancelled")
            response = dict(state=self.state)
        elif method == "POST" and action == "release":
            self.release()
            return dict(state="released")
        else:
            raise Refusal(404, "Unknown operation")
        self.deadline = time.monotonic() + LEASE
        return response


class Request(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        code = 200
        try:
            require("Transfer-Encoding" not in self.headers, "Use Content-Length")
            lengths = self.headers.get_all("Content-Length", [])
            if self.command == "GET" and not lengths:
                lengths = ["0"]
            require(len(lengths) == 1 and re.fullmatch("[0-9]{1,10}", lengths[0]), "Invalid length")
            length = int(lengths[0])
            limit = (MANIFEST if self.path.endswith("/scene") else CHUNK) if self.command == "PUT" else 0
            require(length <= limit, "Payload too large", 413)
            data = self.rfile.read(length)
            require(len(data) == length, "Short request")
            device = self.server.device
            with device.lock:
                reply = device.route(self.command, self.path, self.headers.get("X-MacPoly-Epoch", ""), data)
        except Refusal as error:
            code, reply = error.code, dict(error=str(error))
        except OSError:
            code, reply = 500, dict(error="Worker I/O failure")
        is_binary = isinstance(reply, (bytes, FilmStream))
        payload = reply if is_binary else json.dumps(reply).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/octet-stream" if is_binary else "application/json")
        self.send_header("Content-Length", str(payload.length if isinstance(payload, FilmStream) else len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if isinstance(payload, FilmStream):
            payload.write(self.wfile)
        else:
            self.wfile.write(payload)

    do_POST = do_PUT = do_GET


class TLSReader(io.RawIOBase):
    def __init__(self, adapter, connection):
        self.adapter = adapter
        self.connection = connection

    def readable(self):
        return True

    def readinto(self, buffer):
        return self.adapter.read_into(self.connection, buffer)


class OpenSSLRequest:
    """Adapt an authenticated OpenSSL socket to BaseHTTPRequestHandler."""

    def __init__(self, sock, adapter, context, peer):
        self.sock = sock
        self.adapter = adapter
        sock.setblocking(True)
        self.connection = adapter.accept_pinned(context, sock.fileno(), peer)

    def makefile(self, mode, buffering):
        if mode != "rb":
            raise OSError("Expected a read stream")
        return io.BufferedReader(TLSReader(self.adapter, self.connection))

    def sendall(self, data):
        self.adapter.send_all(self.connection, data)

    def shutdown(self, how):
        self.adapter.finish(self.connection)
        self.sock.shutdown(how)

    def close(self):
        self.sock.close()


class Server(http.server.HTTPServer):
    def __init__(self, device):
        self.device = device
        args = device.args
        self.peer = ssl.PEM_cert_to_DER_cert(Path(args.peer).read_text())
        self.adapter = None
        if args.tls_extension:
            spec = importlib.util.spec_from_file_location("metal_tls", args.tls_extension)
            self.adapter = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(self.adapter)
            self.tls = self.adapter.context(args.cert, args.key, args.peer)
        else:
            self.tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            self.tls.minimum_version = ssl.TLSVersion.TLSv1_3
            self.tls.verify_mode = ssl.CERT_REQUIRED
            self.tls.load_cert_chain(args.cert, args.key)
            self.tls.load_verify_locations(cafile=args.peer)
        super().__init__((args.bind, args.port), Request)

    def get_request(self):
        sock, address = super().get_request()
        sock.settimeout(10)
        try:
            if self.adapter:
                return OpenSSLRequest(sock, self.adapter, self.tls, self.peer), address
            sock = self.tls.wrap_socket(sock, server_side=True)
            if sock.getpeercert(binary_form=True) != self.peer:
                raise ssl.SSLError("Unpaired coordinator")
            return sock, address
        except Exception:
            sock.close()
            raise

    def handle_error(self, *args):
        # A lost client must not reveal paths or request contents.
        pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--backend", choices=("metal", "cudaOptix"), default="metal",
                        help="cudaOptix requires Linux x86_64 and a qualified macpoly-portable executable")
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=0)
    parser.add_argument("--tls-extension", type=Path, help="Local metal_tls.so for macOS system Python")
    parser.add_argument("--cache-mib", type=int, default=1024)
    for field in ("id", "build", "cli", "cert", "key", "peer", "root"):
        parser.add_argument("--" + field, required=True)
    args = parser.parse_args()
    if not re.fullmatch(IDENTIFIER, args.id) or not 1 <= args.cache_mib <= 65536:
        parser.error("Invalid worker ID or cache size")
    if args.tls_extension:
        args.tls_extension = args.tls_extension.resolve(strict=True)
        if args.tls_extension.suffix != ".so":
            parser.error("Expected a local metal_tls.so")
    elif not ssl.HAS_TLSv1_3:
        parser.error("Use a Python build with TLS 1.3 support or supply --tls-extension")
    os.umask(0o077)
    args.cli = str(Path(args.cli).resolve(strict=True))
    if not os.access(args.cli, os.X_OK) or not Path(args.cli).is_file():
        parser.error("Expected a local executable")
    if args.backend == "cudaOptix":
        # Keep the driver initialized while this opt-in listener lives. No
        # retained primary context or allocations. Each frame runs in its own
        # cancellable process and releases all scene resources on exit.
        import ctypes
        try:
            driver = ctypes.CDLL("libcuda.so.1")
            status = driver.cuInit(0)
        except (OSError, AttributeError) as error:
            parser.error(f"Cannot initialize the CUDA driver: {error}")
        if status:
            parser.error(f"cuInit failed ({status}). Check nvidia-smi and --probe-nvidia.")
    elif platform.system() != "Darwin":
        parser.error("Metal requires macOS. Select --backend cudaOptix for Linux RTX.")
    root = Path(args.root).absolute()
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = root.stat()
    if root.is_symlink() or info.st_uid != os.getuid() or info.st_mode & 0o077:
        parser.error("Use a private worker directory owned by this account (0700)")
    with (root / ".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        # Remove only abandoned, worker-created sessions under this dedicated root.
        for old in root.glob("session-*"):
            if not old.is_symlink() and (old / ".macpoly-metal-worker").is_file():
                shutil.rmtree(old)
        with tempfile.TemporaryDirectory(dir=root, prefix="session-") as directory:
            (Path(directory) / ".macpoly-metal-worker").touch()
            try:
                device = Device(args, Path(directory))
            except Refusal as error:
                parser.error(str(error))
            stopped = threading.Event()

            def watchdog():
                try:
                    while not stopped.wait(0.25):
                        with device.lock:
                            device.update()
                except OSError:
                    # A worker without a functioning expiry clock cannot serve.
                    server.shutdown()

            with Server(device) as server:
                thread = threading.Thread(target=watchdog, daemon=True)
                thread.start()
                signal.signal(signal.SIGTERM, signal.default_int_handler)
                print(json.dumps(dict(workerID=args.id, backend=device.backend, port=server.server_port)), flush=True)
                try:
                    server.serve_forever()
                except KeyboardInterrupt:
                    pass
                finally:
                    stopped.set()
                    thread.join()
                    if device.active:
                        device.release()


if __name__ == "__main__":
    main()
