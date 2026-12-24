#!/usr/bin/env python3
"""conformance.py <macpoly> <package.macpoly>  Runs the shared tests in every language and compares them.

Every language must print the same lines, get the same error codes and save the
same scene. IDs are random, so each becomes a number in the order it appears.
Uses no graphics.
"""
import json
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import check
import scenarios

UUID = re.compile(r"[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}")


def tidy(value):
    if isinstance(value, dict):
        return {k: tidy(v) for k, v in value.items() if v is not None}
    return [tidy(v) for v in value] if isinstance(value, list) else value


def lines(text):
    seen = {}
    text = UUID.sub(lambda m: f"id-{seen.setdefault(m[0].lower(), len(seen))}", text)
    return [tidy(json.loads(line)) for line in text.splitlines() if line.startswith(("{", "[", '"'))]


def main():
    allow = ",".join(scenarios.API["permissions"])
    with tempfile.TemporaryDirectory() as place, ThreadPoolExecutor(4) as pool:
        place = Path(place)
        programs = scenarios.write(place)
        jobs = {(name, kind): pool.submit(check.script, program, place / f"{name}-{kind}.macpoly", name, allow=allow)
                for name in scenarios.SCENARIOS for kind, program in programs.items()}
        for name, scenario in scenarios.SCENARIOS.items():
            results = {}
            for kind in programs:
                done, package = jobs[name, kind].result(), place / f"{name}-{kind}.macpoly"
                fails = scenario.get("fails", False)
                assert (done.returncode == 3) == fails and package.exists() != fails, (name, kind, done.stdout[-600:], done.stderr[-1500:])
                results[kind] = (lines(done.stderr), None if fails else check.shape(package, named=False))
            first, *others = results
            printed = results[first][0]
            expected = [step["error"] for step in scenario["steps"] if "error" in step]
            assert [line["error"] for line in printed if isinstance(line, dict) and "error" in line] == expected, (name, printed)
            for kind in others:
                for i, (a, b) in enumerate(zip(printed, results[kind][0])):
                    assert a == b, f"{name}: line {i + 1} differs.\n{first}: {str(a)[:400]}\n{kind}: {str(b)[:400]}"
                assert results[kind] == results[first], f"{name}: {first} and {kind} differ"
            print(f"{name}: {', '.join(results)} agree on {len(printed)} lines")


main()
