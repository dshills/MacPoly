"""Film response validation and interruption tests without a listener."""
from contextlib import contextmanager
import hashlib
from http.client import HTTPMessage
import io
from pathlib import Path
import tempfile
import unittest
from unittest import mock
import weakref

from transfer import CHUNK, Connection


class Download(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.output = Path(scratch.name) / "film"
        self.client = Connection.__new__(Connection)
        self.client.heartbeat = self.output.with_name("beat")
        self.body = bytes(range(32))
        self.ready = dict(filmBytes=len(self.body), filmStream="rgba32f",
                          filmSHA256=hashlib.sha256(self.body).hexdigest())
        self.reset_response()

    def reset_response(self):
        self.reply = io.BytesIO(self.body)
        self.addCleanup(self.reply.close)
        self.reply.headers = HTTPMessage()
        self.reply.headers["Content-Length"] = str(len(self.body))
        self.reply.headers["Content-Type"] = "application/octet-stream"

        @contextmanager
        def response(method, path):
            self.assertEqual((method, path), ("GET", "lease/film"))
            with self.reply:
                yield self.reply

        self.client.response = response
        self.client.request = mock.Mock(side_effect=AssertionError("Unexpected fallback"))

    def download(self):
        return self.client.download("lease/", self.ready, len(self.body), self.output)

    def test_short_reads(self):
        self.reply.read1 = lambda n: self.reply.read(min(n, 3))
        self.assertEqual(self.download(), dict(transport="rgba32f", wireBytes=32))
        self.assertEqual(self.output.read_bytes(), self.body)
        self.assertTrue(self.client.heartbeat.exists())
        self.assertTrue(self.reply.closed)

    def test_reject_conflicting_headers(self):
        for key, value in [("Content-Length", "32"), ("Content-Type", "text/plain"),
                           ("Transfer-Encoding", "chunked"), ("Content-Encoding", "gzip")]:
            with self.subTest(header=key):
                self.reset_response()
                self.reply.headers[key] = value
                with self.assertRaisesRegex(ValueError, "Invalid film response"):
                    self.download()
                self.assertTrue(self.reply.closed)
                self.assertFalse(self.output.exists())

    def test_no_fallback_on_unknown_encoding(self):
        for encoding in (None, "chunks", "unrecognized"):
            self.ready["filmStream"] = encoding
            with self.assertRaisesRegex(ValueError, "Unsupported film stream"):
                self.download()
            self.assertFalse(self.output.exists())

    def test_early_eof(self):
        self.reply.truncate(31)
        with self.assertRaisesRegex(ValueError, "Incomplete result"):
            self.download()
        self.assertFalse(self.output.exists())

    def test_wrong_digest(self):
        self.ready["filmSHA256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "Incorrect film digest"):
            self.download()
        self.assertFalse(self.output.exists())

    def test_existing_file(self):
        self.output.write_bytes(b"keep")
        with self.assertRaises(FileExistsError):
            self.download()
        self.assertEqual(self.output.read_bytes(), b"keep")

    def test_cancelled_body(self):
        self.reply.read1 = mock.Mock(side_effect=[self.body[:3], KeyboardInterrupt()])
        with self.assertRaises(KeyboardInterrupt):
            self.download()
        self.assertTrue(self.reply.closed)
        self.assertFalse(self.output.exists())

    def test_old_worker(self):
        self.body = b"x" * CHUNK + self.body
        self.ready = dict(filmBytes=len(self.body), filmSHA256=hashlib.sha256(self.body).hexdigest())
        self.client.request.side_effect = [self.body[:CHUNK], self.body[CHUNK:]]
        self.assertEqual(self.download(), dict(transport="chunks", wireBytes=len(self.body)))
        self.assertEqual(self.client.request.call_args_list, [
            mock.call("GET", "lease/film/0", binary=True),
            mock.call("GET", f"lease/film/{CHUNK}", binary=True)])
        self.assertEqual(self.output.read_bytes(), self.body)

    def test_interrupt_releases_connect_socket_before_cleanup(self):
        # Model socket.create_connection retaining its local socket in a traceback.
        class Pending:
            pass

        def interrupt():
            pending = Pending()
            self.pending = weakref.ref(pending)
            raise KeyboardInterrupt()

        self.client.config = dict(host="localhost", port=1)
        self.client.tls = None
        del self.client.response
        with mock.patch("transfer.http.client.HTTPSConnection") as connection:
            connection.return_value.connect.side_effect = interrupt
            try:
                self.download()
            except KeyboardInterrupt:
                self.assertIsNone(self.pending())
            else:
                self.fail("Interrupted connect succeeded")
            connection.return_value.close.assert_called_once()
        self.assertFalse(self.output.exists())


if __name__ == "__main__":
    unittest.main()
