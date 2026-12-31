"""Exercise the proof worker without a Metal device or MacPoly build."""
import argparse
import hashlib
import http.client
import json
import os
from pathlib import Path
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

import proof
import worker

DRIVER = Path(__file__).resolve().parents[2] / "Scripts" / "Distributed" / "transfer.py"
QUALIFIED = dict(backend="cudaOptix", enabled=True, qualified=True, profile="surface-1", tracerRevision=2)
BLOB = b"test input"
NAME = hashlib.sha256(BLOB).hexdigest()
FILM = b"test film" * 512
BASE = "/v1/jobs/test/attempts/"
FAKE = f"""#!/usr/bin/env python3
from pathlib import Path
import hashlib, json, os, sys, time
if sys.argv[1:] == ["--self-test"]:
    print(json.dumps({QUALIFIED!r}))
    sys.exit(0)
assert sys.argv[1] == "distributed"
path = Path(sys.argv[3])
scene = (path if sys.argv[2] == "inspect" else path / "scene.json").read_bytes()
fixture = Path(__file__).with_name(scene.decode() + ".rgba") if scene in (b"opaque", b"almost", b"signed") else None
if sys.argv[2] == "inspect":
    assert len(sys.argv) == 4
    size = fixture.stat().st_size if fixture else {len(FILM)}
    print(json.dumps(dict(scene=hashlib.sha256(scene).hexdigest(),
                          filmBytes=size, blobs={{{NAME!r}: {len(BLOB)}}})))
else:
    assert sys.argv[2] == "replay" and len(sys.argv) == 5
    assert (path / "blobs" / {NAME!r}).read_bytes() == {BLOB!r}
    if scene in (b"cuda-oom", b"metal-oom"):
        if scene == b"cuda-oom":
            assert os.getenv("MACPOLY_WORKER_PID") == str(os.getppid())
        else:
            assert os.getenv("MACPOLY_WORKER_PID") is None
        sys.exit(75)
    if scene == b"failed":
        sys.exit(1)
    if scene == b"slow":
        time.sleep(120)
    Path(sys.argv[4]).write_bytes(fixture.read_bytes() if fixture else {FILM!r})
"""


class Proof(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(dir=".")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        cli = self.root / "fake"
        cli.write_text(FAKE)
        cli.chmod(0o700)
        args = argparse.Namespace(cli=str(cli), id="mock", build="test", cache_mib=1)
        self.device = worker.Device(args, self.root)
        self.addCleanup(self.device.stop, "cancelled")

    def call(self, method, path, data=b"", epoch="epoch"):
        return self.device.route(method, BASE + path, epoch, data)

    def gpu(self):
        directory = self.root / "gpu"
        directory.mkdir(exist_ok=True)
        args = argparse.Namespace(**vars(self.device.args), backend="cudaOptix")
        args.build = worker.digest(Path(args.cli))
        with mock.patch("worker.platform.system", return_value="Linux"), \
                mock.patch("worker.platform.machine", return_value="x86_64"):
            self.device = worker.Device(args, directory)
        self.addCleanup(self.device.stop, "cancelled")

    def test_legacy_proof_pair(self):
        if sys.platform != "darwin":
            with self.assertRaisesRegex(RuntimeError, "stopped during startup"):
                with proof.worker(self.device.args.cli, scratch=self.root):
                    self.fail("Metal listener started outside macOS")
            return
        with proof.worker(self.device.args.cli, scratch=self.root) as path:
            config = json.loads(path.read_text())
            self.assertEqual(config["backend"], "metal")
            info = proof.invoke([sys.executable, "-IB", DRIVER, "info", "--job", "test", "--epoch", "one",
                                 "--config", path, "--expected-backend", config["backend"]])
            self.assertEqual(info["backend"], "metal")
            self.assertEqual(info["build"], worker.digest(Path(self.device.args.cli)))
        self.assertFalse(path.exists())

    def test_tracer_revision_is_a_qualified_cuda_claim(self):
        self.assertNotIn("tracerRevision", self.device.info())
        for invalid in [None, False, "2", 1, 2.0, 3, -2]:
            with self.subTest(revision=invalid), mock.patch("worker.subprocess.run") as run:
                run.return_value.stdout = json.dumps(dict(QUALIFIED, tracerRevision=invalid)).encode()
                with self.assertRaisesRegex(worker.Refusal, "Unsupported CUDA tracer revision"):
                    self.gpu()
        with mock.patch("worker.subprocess.run") as run:
            legacy = QUALIFIED.copy()
            del legacy["tracerRevision"]
            run.return_value.stdout = json.dumps(legacy).encode()
            self.gpu()
        self.assertNotIn("tracerRevision", self.device.info())

    def test_cuda_qualification(self):
        args = self.device.args
        with mock.patch("worker.platform.system", return_value="Darwin"):
            with self.assertRaisesRegex(worker.Refusal, "Linux x86_64"):
                worker.qualify_cuda(args)
        with mock.patch("worker.platform.system", return_value="Linux"), \
                mock.patch("worker.platform.machine", return_value="x86_64"):
            with self.assertRaisesRegex(worker.Refusal, "SHA-256"):
                worker.qualify_cuda(args)
            for report in [None, {}, dict(QUALIFIED, enabled=False), dict(QUALIFIED, qualified=1),
                           dict(QUALIFIED, backend="metal"), dict(QUALIFIED, profile="future"),
                           dict(backend="cudaOptix", status="PREFLIGHT_ONLY", qualified=False, enabled=False)]:
                with self.subTest(report=report), mock.patch("worker.subprocess.run") as run:
                    run.return_value.stdout = json.dumps(report).encode()
                    with self.assertRaisesRegex(worker.Refusal, "did not qualify"):
                        self.gpu()
            with mock.patch("worker.subprocess.run") as run:
                for failure in [subprocess.CalledProcessError(1, "cli"), subprocess.TimeoutExpired("cli", 120)]:
                    run.side_effect = failure
                    with self.assertRaisesRegex(worker.Refusal, "self-test failed"):
                        self.gpu()
        self.gpu()
        self.assertEqual(self.device.info()["backend"], "cudaOptix")
        self.call("PUT", "a/scene", b"scene")
        self.call("PUT", f"a/blobs/{NAME}/0", BLOB)
        Path(self.device.args.cli).write_text("# changed")
        with self.assertRaisesRegex(worker.Refusal, "executable changed"):
            self.device.info()
        with self.assertRaisesRegex(worker.Refusal, "executable changed"):
            self.call("POST", "a/start")
        self.assertIsNone(self.device.process)
        self.call("POST", "a/release")

    def test_roundtrip(self):
        self.assertEqual(self.call("PUT", "a/scene", b"scene")["missing"], [NAME])
        with self.assertRaises(worker.Refusal):
            self.call("POST", "a/start")
        with self.assertRaises(worker.Refusal):
            self.call("GET", "a/status", epoch="stale")
        with self.assertRaises(worker.Refusal):
            self.call("PUT", "b/scene", b"scene")
        prefix = f"a/blobs/{NAME}/"
        with self.assertRaises(worker.Refusal):
            self.call("PUT", prefix + "1", BLOB[1:])
        with self.assertRaises(worker.Refusal):
            self.call("PUT", prefix + "0", bytes(len(BLOB)))
        self.call("PUT", prefix + "0", BLOB[:3])
        self.call("PUT", prefix + "0", BLOB[:3])
        self.call("PUT", prefix + "3", BLOB[3:])
        self.call("POST", "a/start")
        self.device.process.wait(timeout=5)
        self.assertEqual(self.call("GET", "a/status")["filmSHA256"], hashlib.sha256(FILM).hexdigest())
        self.assertEqual(self.call("GET", "a/film/3"), FILM[3:])
        self.call("POST", "a/release")
        self.call("POST", "a/release")
        self.assertEqual(self.call("PUT", "b/scene", b"other")["missing"], [])
        self.call("POST", "b/release")
        self.device.route("POST", "/v1/jobs/test/purge", "epoch", b"")
        self.assertEqual(list(self.device.cache.iterdir()), [])

    def test_lease(self):
        self.check_lease()

    def test_cuda_lease(self):
        self.gpu()
        self.check_lease()

    def check_lease(self):
        self.call("PUT", "a/scene", b"slow")
        self.call("PUT", f"a/blobs/{NAME}/0", BLOB)
        self.call("POST", "a/start")
        process = self.device.process
        self.call("POST", "a/cancel")
        self.assertIsNotNone(process.poll())
        self.call("POST", "a/release")
        self.assertEqual(self.call("PUT", "b/scene", b"slow", epoch="new")["missing"], [NAME])
        self.call("PUT", f"b/blobs/{NAME}/0", BLOB, epoch="new")
        self.call("POST", "b/start", epoch="new")
        process = self.device.process
        with mock.patch("worker.time.monotonic", return_value=self.device.deadline + 1):
            self.device.update()
            self.assertIsNone(self.device.active)
            self.assertIsNotNone(process.poll())
            with self.assertRaises(worker.Refusal):
                self.call("PUT", "b/scene", b"slow", epoch="new")
        with mock.patch("worker.time.monotonic", return_value=self.device.cache_deadline + 1):
            self.device.update()
            self.assertEqual(list(self.device.cache.iterdir()), [])

    def test_tls(self):
        self.check_tls(sys.executable)

    @unittest.skipUnless(os.getenv("MACPOLY_TEST_SYSTEM_TLS"), "Optional macOS system TLS extension")
    def test_system_tls(self):
        self.check_tls("/usr/bin/python3", "--tls-extension",
                       str(Path(os.environ["MACPOLY_TEST_SYSTEM_TLS"]).resolve(strict=True)))

    def certificates(self):
        for name in ("worker", "client"):
            subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes",
                            "-days", "1", "-subj", "/CN=" + name, "-keyout", name + ".key",
                            "-out", name + ".pem"], cwd=self.root, check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def test_metal_transfer(self):
        self.transfer("metal")

    def test_cuda_transfer(self):
        self.gpu()
        self.transfer("cudaOptix")

    def transfer(self, backend):
        self.certificates()
        args = self.device.args
        args.cache_mib = 8  # includes the 601 × 601 RGBA transfer fixtures
        args.bind, args.port, args.tls_extension = "127.0.0.1", 0, None
        args.cert, args.key, args.peer = (str(self.root / name) for name in ("worker.pem", "worker.key", "client.pem"))
        server = worker.Server(self.device)
        self.addCleanup(server.server_close)
        thread = threading.Thread(target=server.serve_forever, args=(0.02,), daemon=True)
        thread.start()
        self.addCleanup(thread.join, 5)
        self.addCleanup(server.shutdown)
        config = self.root / "pair.json"
        pair = dict(id=args.id, build=args.build, host=args.bind, port=server.server_port,
                    cert=args.peer, key=str(self.root / "client.key"), peer=args.cert)
        if backend == "cudaOptix":
            pair["backend"] = backend
        config.write_text(json.dumps(pair))

        def invoke(action, *flags, refusal=None, exit_code=1):
            result = subprocess.run([sys.executable, "-IB", DRIVER, action, "--job", "test", "--epoch", "one",
                                     "--config", config, *flags], cwd=self.root, capture_output=True,
                                    text=True, timeout=15)
            if refusal:
                self.assertEqual(result.returncode, exit_code, result.stderr)
                self.assertIn(refusal, result.stderr)
                return
            self.assertEqual(result.returncode, 0, result.stderr)
            return json.loads(result.stdout)

        info = invoke("info")
        self.assertEqual(info["backend"], backend)
        if backend == "cudaOptix":
            self.assertEqual(info["tracerRevision"], 2)
            legacy = self.device.info()
            del legacy["tracerRevision"]
            with mock.patch.object(self.device, "info", return_value=legacy):
                self.assertNotIn("tracerRevision", invoke("info"))
        else:
            self.assertNotIn("tracerRevision", info)
        for revision in ([None, True, "2", 1, 2.0, 3] if backend == "cudaOptix" else [2]):
            bad = dict(self.device.info(), tracerRevision=revision)
            with mock.patch.object(self.device, "info", return_value=bad):
                invoke("info", refusal="Unsupported worker tracer revision")
        other = "metal" if backend == "cudaOptix" else "cudaOptix"
        invoke("info", "--expected-backend", other, refusal="Reviewed backend changed")
        config.write_text(json.dumps(dict(pair, backend=other)))
        invoke("info", refusal="profile mismatch")
        config.write_text(json.dumps(pair))
        if backend == "cudaOptix":
            bad = dict(self.device.info(), qualified=False)
            with mock.patch.object(self.device, "info", return_value=bad):
                invoke("transfer", "--attempt", "bad", refusal="Unqualified CUDA")
            self.assertIsNone(self.device.active)

        package = self.root / "package"
        (package / "blobs").mkdir(parents=True)
        (package / "scene.json").write_bytes(b"scene")
        (package / "blobs" / NAME).write_bytes(BLOB)
        heartbeat = self.root / "heartbeat"
        checked = ["--expected-peer", worker.digest(Path(args.cert)), "--expected-id", args.id,
                   "--expected-build", args.build]
        if backend == "cudaOptix":
            invoke("info", *checked, refusal="Reviewed backend changed")
            checked += ["--expected-backend", backend]
        for attempt, uploaded in [("cold", len(BLOB)), ("warm", 0), ("opaque", 0), ("signed", 0)]:
            expected = FILM
            if attempt in ("opaque", "signed"):
                expected, _ = self.stream_fixture(attempt, 1.0 if attempt == "opaque" else -0.0)
                (package / "scene.json").write_text(attempt)
            film = self.root / attempt
            receipt = invoke("transfer", *checked, "--attempt", attempt, "--cli", args.cli,
                             "--digest", worker.digest(package / "scene.json"), "--package", package,
                             "--output", film, "--heartbeat", heartbeat)
            self.assertEqual(receipt["backend"], backend)
            if backend == "cudaOptix":
                self.assertEqual(receipt["tracerRevision"], 2)
            else:
                self.assertNotIn("tracerRevision", receipt)
            self.assertEqual(receipt["uploaded"], uploaded)
            self.assertEqual(receipt["returned"], len(expected))
            opaque = attempt == "opaque"
            self.assertEqual(receipt["transport"], "rgb32f-opaque" if opaque else "rgba32f")
            self.assertEqual(receipt["wireBytes"], len(expected) * 3 // 4 if opaque else len(expected))
            self.assertEqual(receipt["sha256"], worker.digest(film))
            self.assertTrue(film.read_bytes() == expected, f"{attempt} did not reconstruct RGBA bytes")
            self.assertTrue(heartbeat.is_file())
            self.assertIsNone(self.device.active)
        # Only CUDA exit 75 should become a retryable capacity exclusion.
        cuda = backend == "cudaOptix"
        for scene in ("failed", "cuda-oom" if cuda else "metal-oom"):
            (package / "scene.json").write_text(scene)
            output = self.root / scene
            oom = cuda and scene == "cuda-oom"
            invoke("transfer", *checked, "--attempt", scene, "--cli", args.cli,
                   "--digest", worker.digest(package / "scene.json"), "--package", package, "--output", output,
                   refusal="NO_CAPACITY: Free GPU memory on mock, then resume" if oom else "Worker failed to render",
                   exit_code=75 if oom else 1)
            self.assertFalse(output.exists())
            self.assertIsNone(self.device.active)
        # The coordinator stops an in-progress transfer with SIGTERM. Even a
        # slow replay must be killed and released without publishing a film.
        (package / "scene.json").write_bytes(b"slow")
        partial = self.root / "partial"
        command = [sys.executable, "-IB", DRIVER, "transfer", "--job", "test", "--epoch", "one",
                   "--config", config, *checked, "--attempt", "slow", "--cli", args.cli,
                   "--digest", worker.digest(package / "scene.json"), "--package", package, "--output", partial]
        with subprocess.Popen(command, cwd=self.root, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as transfer:
            try:
                deadline = time.monotonic() + 5
                while self.device.process is None and time.monotonic() < deadline and transfer.poll() is None:
                    time.sleep(0.01)
                replay = self.device.process
                self.assertIsNotNone(replay)
                transfer.terminate()
                transfer.wait(timeout=5)
                self.assertNotEqual(transfer.returncode, 0)
                self.assertIsNone(self.device.active)
                self.assertIsNotNone(replay.poll())
                self.assertFalse(partial.exists())
            finally:
                if transfer.poll() is None:
                    transfer.kill()
        self.assertEqual(invoke("purge")["state"], "purged")

    def stream_fixture(self, name, last_alpha):
        # Both formats span multiple 4 MiB chunks with a partial tail. Use
        # nonidentical RGB channels, HDR and signed zero to check raw bytes.
        row = [struct.pack("<3f", i / 256, (600 - i) / 256, -0.0) for i in range(601)]
        rgb = b"".join(row) * 601
        rgba = b"".join(pixel + struct.pack("<f", 1.0) for pixel in row) * 601
        if last_alpha != 1.0:
            rgba = rgba[:-16] + struct.pack("<4f", 0, 0, 0, last_alpha)
        (self.root / (name + ".rgba")).write_bytes(rgba)
        return rgba, rgb

    def check_film_streams(self, conn):
        def request(method, suffix, body=b"", expected=200):
            conn.request(method, BASE + name + "/" + suffix, body, {"X-MacPoly-Epoch": "one"})
            response = conn.getresponse()
            self.assertEqual(response.status, expected, suffix)
            return response

        def check_body(suffix, expected):
            response = request("GET", suffix)
            self.assertEqual(response.getheader("Content-Type"), "application/octet-stream")
            self.assertEqual(response.headers.get_all("Content-Length"), [str(len(expected))])
            self.assertNotIn("Transfer-Encoding", response.headers)
            self.assertNotIn("Content-Encoding", response.headers)
            self.assertTrue(response.read() == expected, f"{name} {suffix} bytes differ")

        # A single final alpha one Float32 step below 1 must disable packing.
        for name, alpha in [("opaque", 1.0), ("almost", 1 - 2**-24), ("signed", -0.0)]:
            with self.subTest(film=name):
                rgba, rgb = self.stream_fixture(name, alpha)
                offer = json.load(request("PUT", "scene", name.encode()))
                self.assertEqual(offer["filmBytes"], len(rgba))
                request("GET", "film", expected=409).read()
                for blob in offer["missing"]:
                    self.assertEqual(blob, NAME)
                    request("PUT", f"blobs/{blob}/0", BLOB).read()
                request("POST", "start").read()
                deadline = time.monotonic() + 5
                status = json.load(request("GET", "status"))
                while status["state"] == "running" and time.monotonic() < deadline:
                    time.sleep(.02)
                    status = json.load(request("GET", "status"))
                self.assertEqual(status["state"], "ready")
                self.assertEqual(status["filmBytes"], len(rgba))
                self.assertEqual(status["filmSHA256"], hashlib.sha256(rgba).hexdigest())
                self.assertEqual(status["filmStream"], "rgb32f-opaque" if name == "opaque" else "rgba32f")
                check_body("film", rgb if name == "opaque" else rgba)
                chunk = 4 << 20
                check_body("film/0", rgba[:chunk])
                check_body(f"film/{chunk}", rgba[chunk:])
                request("POST", "release").read()
                request("GET", "film", expected=409).read()

    def check_tls(self, python, *options):
        self.certificates()
        command = [python, str(Path(worker.__file__).resolve()), *options, "--id", "test", "--build", "cpu",
                   "--cli", self.device.args.cli, "--cert", "worker.pem", "--key", "worker.key",
                   "--peer", "client.pem", "--root", "scratch"]
        if sys.platform != "darwin":
            # Exercise a simulated Metal CLI without permitting a production
            # Linux process to advertise itself as a Metal worker.
            command[1:1] = ["-c", "import runpy,sys,platform; sys.argv.pop(0); "
                             "platform.system=lambda:'Darwin'; runpy.run_path(sys.argv[0],run_name='__main__')"]
        with subprocess.Popen(command, cwd=self.root, stdout=subprocess.PIPE) as process:
            try:
                port = json.loads(process.stdout.readline())["port"]
                ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
                ctx.minimum_version = ssl.TLSVersion.TLSv1_3
                ctx.check_hostname = False
                ctx.load_verify_locations(cafile=str(self.root / "worker.pem"))
                conn = http.client.HTTPSConnection("127.0.0.1", port, timeout=5, context=ctx)
                with self.assertRaises((ssl.SSLError, ConnectionError, http.client.RemoteDisconnected)):
                    conn.request("GET", "/v1/info")
                    conn.getresponse()
                conn.close()
                ctx.load_cert_chain(self.root / "client.pem", self.root / "client.key")
                conn = http.client.HTTPSConnection("127.0.0.1", port, timeout=5, context=ctx)
                conn.connect()
                self.assertEqual(conn.sock.version(), "TLSv1.3")
                expected = ssl.PEM_cert_to_DER_cert((self.root / "worker.pem").read_text())
                self.assertEqual(conn.sock.getpeercert(binary_form=True), expected)
                conn.request("GET", "/v1/info")
                self.assertEqual(json.load(conn.getresponse())["workerID"], "test")
                conn.request("PUT", BASE + "a/scene", b"scene", {"X-MacPoly-Epoch": "one"})
                self.assertEqual(json.load(conn.getresponse())["missing"], [NAME])
                for suffix, body in [(f"blobs/{NAME}/0", BLOB), ("start", b""), ("release", b"")]:
                    method = "PUT" if body else "POST"
                    conn.request(method, BASE + "a/" + suffix, body, {"X-MacPoly-Epoch": "one"})
                    response = conn.getresponse()
                    self.assertEqual(response.status, 200)
                    response.read()
                self.check_film_streams(conn)
                conn.close()
                old = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
                old.maximum_version = ssl.TLSVersion.TLSv1_2
                old.check_hostname = False
                old.load_verify_locations(cafile=str(self.root / "worker.pem"))
                old.load_cert_chain(self.root / "client.pem", self.root / "client.key")
                conn = http.client.HTTPSConnection("127.0.0.1", port, timeout=5, context=old)
                with self.assertRaises((ssl.SSLError, ConnectionError)):
                    conn.connect()
                conn.close()
            finally:
                process.terminate()
                process.wait(timeout=5)


if __name__ == "__main__":
    unittest.main()
