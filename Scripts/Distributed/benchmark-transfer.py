#!/usr/bin/env python3
"""Compare two authenticated downloads of the same leased film, including local fsync."""
import argparse
from contextlib import nullcontext
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import statistics
import sys
import tempfile
import time
import uuid

from transfer import Connection, ID


class BenchmarkError(Exception):
    pass


def check(condition, message):
    if not condition:
        raise BenchmarkError(message)


def verify(target, reference, size, digest):
    check(target.stat().st_size == size, "Downloaded film length changed")
    sha = hashlib.sha256()
    baseline = reference.open("rb") if target != reference else nullcontext(None)
    with baseline as original, target.open("rb") as film:
        for chunk in iter(lambda: film.read(1 << 20), b""):
            sha.update(chunk)
            if original:
                check(original.read(len(chunk)) == chunk, "Decoded films differ")
    check(sha.hexdigest() == digest, "Downloaded film digest changed")


class Benchmark(Connection):
    """Keep the normal upload, polling, cancellation and release around one replay."""

    def download(self, path, status, size, output):
        stream = status.get("filmStream")
        check(stream in ("rgb32f-opaque", "rgba32f"), "Worker lacks a supported film stream")
        digest = status["filmSHA256"]
        check(size > 0 and size % 16 == 0 and status["filmBytes"] == size
              and re.fullmatch("[0-9a-f]{64}", digest), "Invalid ready film metadata")
        check(not self.expected or self.expected == digest, "Unexpected worker film digest")
        legacy = dict(status)
        del legacy["filmStream"]
        modes = {"legacy": legacy, "optimized": status}
        timings = {mode: [] for mode in modes}
        metadata = {}
        # Warm up each method once, retaining the first film for exact comparisons.
        # Odd numbered measured rounds run legacy first, even rounds optimized first.
        for index in range(self.runs + 1):
            order = ("legacy", "optimized") if index % 2 else ("optimized", "legacy")
            for mode in order:
                target = output if index == 0 and mode == "optimized" else output.with_name("sample")
                start = time.perf_counter_ns()
                result = super().download(path, modes[mode], size, target)
                seconds = (time.perf_counter_ns() - start) / 1e9
                # Independent hash and byte comparisons are outside the timed interval.
                verify(target, output, size, digest)
                if target != output:
                    target.unlink()
                wire = size * 3 // 4 if mode == "optimized" and stream == "rgb32f-opaque" else size
                check(result["wireBytes"] == wire and seconds > 0, "Invalid transfer measurement")
                label = result["transport"]
                check(isinstance(label, str) and re.fullmatch("[a-zA-Z0-9._+-]{1,64}", label),
                      "Invalid transport label")
                record = dict(transport=label, wireBytes=wire)
                check(metadata.setdefault(mode, record) == record, "Transport changed between runs")
                if index:
                    timings[mode].append(seconds)
        check(metadata["legacy"]["transport"] != metadata["optimized"]["transport"],
              "Both runs used the same transport")
        summary = {}
        for method, measurements in timings.items():
            median = statistics.median(measurements)
            summary[method] = dict(**metadata[method], seconds=measurements, medianSeconds=median,
                                   decodedMiBPerSecond=size / (1 << 20) / median)
        self.report = dict(filmStream=stream, filmSHA256=digest, decodedBytes=size, byteIdentical=True,
                           runsPerMethod=self.runs, warmupsPerMethod=1, firstMeasured="legacy", alternating=True,
                           speedup=summary["legacy"]["medianSeconds"] / summary["optimized"]["medianSeconds"],
                           **summary)
        return metadata["optimized"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("config", "cli", "package"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--runs", type=int, default=4, help="Timed downloads per method after one warmup each")
    parser.add_argument("--expected-sha256", help="Optional SHA-256 of the decoded RGBA film")
    args = parser.parse_args()
    check(callable(getattr(Connection, "download", None)), "Use the transfer helper with film stream support")
    check(args.runs > 0, "Choose a positive number of runs")
    expected = args.expected_sha256
    check(expected is None or re.fullmatch("[a-fA-F0-9]{64}", expected), "Invalid expected SHA-256")
    pairing = json.loads(args.config.read_bytes())
    check(ID.fullmatch(pairing["id"]), "Invalid worker identity")
    args.job = "benchmark-" + uuid.uuid4().hex
    args.attempt = uuid.uuid4().hex
    args.epoch = "1"
    args.cli = args.cli.resolve(strict=True)
    manifest = args.package / "scene.json"
    check(not manifest.is_symlink() and manifest.stat().st_size <= 8 << 20, "Invalid scene manifest")
    args.digest = hashlib.sha256(manifest.read_bytes()).hexdigest()
    with tempfile.TemporaryDirectory(prefix="macpoly-benchmark-") as scratch:
        args.output = Path(scratch) / "film"
        args.heartbeat = Path(scratch) / "heartbeat"
        connection = Benchmark(pairing, args.epoch, args.heartbeat)
        connection.runs = args.runs
        connection.expected = expected.lower() if expected else None
        connection.transfer(args)
    print(json.dumps(dict(backend=connection.backend, scene=args.digest, **connection.report),
                     allow_nan=False, sort_keys=True))


if __name__ == "__main__":
    os.umask(0o077)
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    try:
        main()
    except BenchmarkError as error:
        sys.exit(str(error))
    except KeyboardInterrupt:
        sys.exit("Benchmark cancelled")
    except Exception:
        # Exceptions from local configuration, CLI and TLS may contain private paths.
        sys.exit("Benchmark failed. Check pairing, scene, CLI and worker availability.")
