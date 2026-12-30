"""Exercise the proof worker without a Metal device or MacPoly build."""
import argparse
import hashlib
import http.client
import json
import os
from pathlib import Path
import ssl
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

import worker

BLOB = b"test input"
NAME = hashlib.sha256(BLOB).hexdigest()
FILM = b"test film" * 512
BASE = "/v1/jobs/test/attempts/"
FAKE = f"""#!/usr/bin/env python3
from pathlib import Path
import hashlib, json, sys, time
assert sys.argv[1] == "distributed"
path = Path(sys.argv[3])
if sys.argv[2] == "inspect":
    assert len(sys.argv) == 4
    print(json.dumps(dict(scene=hashlib.sha256(path.read_bytes()).hexdigest(),
                          filmBytes={len(FILM)}, blobs={{{NAME!r}: {len(BLOB)}}})))
else:
    assert sys.argv[2] == "replay" and len(sys.argv) == 5
    assert (path / "blobs" / {NAME!r}).read_bytes() == {BLOB!r}
    if (path / "scene.json").read_bytes() == b"slow":
        time.sleep(120)
    Path(sys.argv[4]).write_bytes({FILM!r})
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

    def check_tls(self, python, *options):
        for name in ("worker", "client"):
            subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-sha256", "-nodes",
                            "-days", "1", "-subj", "/CN=" + name, "-keyout", name + ".key",
                            "-out", name + ".pem"], cwd=self.root, check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        command = [python, str(Path(worker.__file__).resolve()), *options, "--id", "test", "--build", "cpu",
                   "--cli", self.device.args.cli, "--cert", "worker.pem", "--key", "worker.key",
                   "--peer", "client.pem", "--root", "scratch"]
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
                    self.assertEqual(conn.getresponse().status, 200)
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
