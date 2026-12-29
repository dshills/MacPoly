"""Build a portable scorecard. Focused observations never qualify an acceptance gate."""
import argparse
from collections import Counter
import hashlib
import json
import math
from pathlib import Path
import re

from production_frames import ROOT, decode, require, validate, varied, verify_crop
from production_delivery import CROP, SCENES
from qualification import REFERENCES, REPORTS, REQUIRED, Verdict, expected_matrix

STREAMS = ("Rendering", "Modeling", "Geometry Nodes", "Blender exchange")
FOCUSED = ("passed", "failed", "unverified")
GATES = ("qualified", "failed", "unverified")
EXTRA = {
    "candidate": "Frozen release candidate", "review": "Independent review",
    "inventory": "Blender inventory", "walks": "Native interaction and accessibility",
    "demos": "Production demonstrations", "release": "Release evidence",
}


def digest(value, digits=64):
    require(isinstance(value, str) and re.fullmatch(f"[0-9a-f]{{{digits}}}", value), "Invalid hash")
    return value


def load(path):
    def unique(items):
        result = dict(items)
        require(len(result) == len(items), f"Duplicate key in {path.name}")
        return result
    return json.loads(path.read_text(), object_pairs_hook=unique)


def inventory():
    specs = ROOT / "specs"
    acceptance = (specs / "BLENDER_PARITY_ACCEPTANCE.md").read_text()
    original = (specs / "ACCEPTANCE.md").read_text()
    spec = (specs / "BLENDER_PARITY_SPEC.md").read_text()
    titles = dict(re.findall(r"^\*\*(B\d\d) · (.+?)\.\*\*", spec, re.M))
    rows = {}
    for gate, key, detail in re.findall(r"^\| (Q\d\d) \| (B\d\d) \| (.+) \|$", acceptance, re.M):
        rows[gate] = (titles[key], detail)
    for gate, name, detail in re.findall(r"^\| (W\d\d) · ([^|]+) \| (.+) \|$", acceptance, re.M):
        rows[gate] = (name.strip(), detail.replace(" | ", " "))
    for gate, name, detail in re.findall(r"^\| (T\d\d) \| ([^|]+) \| (.+) \|$", original, re.M):
        rows[gate] = (name.strip(), detail)
    for key, name in EXTRA.items():
        rows[key] = (name, "See the offline release qualification protocol in docs/PARITY_QUALIFICATION.md.")
    require(set(rows) == set(REQUIRED), f"Check protocol inventory {set(rows) ^ set(REQUIRED)}")
    return rows


def formal(report, revision):
    if report is None:
        return Verdict().finish()["gates"]
    # Only supply output from a trusted, independent qualification.py invocation.
    require(report["schema"] == 1 and report["candidate"]["commit"] == revision,
            "Qualification revision mismatch")
    rows = report["gates"]
    require(set(rows) == set(REQUIRED), "Incomplete qualification report")
    minima = Counter(gate for gate, *_ in expected_matrix())
    minima.update(candidate=1, review=5, inventory=1, release=len(REPORTS))
    for gate, row in rows.items():
        require(row["verdict"] in GATES and type(row["records"]) is int and row["records"] >= 0,
                f"Invalid gate {gate}")
        for key in ("failures", "missing"):
            require(isinstance(row[key], list) and all(isinstance(x, str) and x for x in row[key]),
                    f"Invalid diagnostics for {gate}")
        count = row["missingCount"]
        require(type(count) is int and count >= 0 and len(row["missing"]) == min(16, count),
                f"Invalid missing count for {gate}")
        expected = "failed" if row["failures"] else "unverified" if count else "qualified"
        require(expected == row["verdict"] and (count or row["records"] >= minima[gate]
                                                or expected == "failed"), f"Unsupported verdict for {gate}")
        if gate == "candidate" and expected == "qualified":
            candidate = report["candidate"]
            digest(candidate["sha256"])
            for product in ("app", "cli"):
                digest(candidate["products"][product])
            for role in REFERENCES:
                digest(candidate["references"][role]["sha256"])
        if gate not in ("candidate", "review") and row["verdict"] == "qualified":
            require(all(rows[k]["verdict"] == "qualified" for k in ("candidate", "review")),
                    "Missing prerequisites")
    counts = Counter(row["verdict"] for row in rows.values())
    state = "failed" if counts["failed"] else "unverified" if counts["unverified"] else "qualified"
    require(counts == report["summary"] and state == report["verdict"], "Contradictory qualification report")
    return rows


def delivery(path, revision):
    """Check a local production_delivery report before summarizing its measurements."""
    report = load(path)
    width = report["width"]
    require(type(width) is int and type(report["height"]) is int and report["schema"] == 1
            and report["checkout"] == revision and report["scene"] in SCENES
            and width in (3840, 7680) and report["height"] == width*9//16, "Unexpected delivery input")
    name = report["scene"] + (" · 4K" if width == 3840 else " · 8K")
    case = dict(stream="Rendering", gate="Q21", name=name, revision=revision, machine=report["machine"],
                evidence="production_delivery.py · " + report["macOS"], status=report["status"],
                cliSHA256=digest(report["cliSHA256"]), reportSHA256=hashlib.sha256(path.read_bytes()).hexdigest())
    if report["status"] == "failed":
        return dict(case, detail=f'{report["stage"]} failed. {report["error"]}')
    frames = report["renders"]
    require("error" not in report and report["status"] == "passed" and report["stage"] == "complete" and
            set(frames) == {"full", "repeat", "odd", "interrupt", "resume", "cached"}, "Incomplete delivery")
    require(frames["interrupt"] == {"exitCode": 130, "published": False}, "Bad interruption")
    document = digest(report["documentHash"])
    require(document == SCENES[report["scene"]], "Wrong fixture for delivery")
    cancelled = load(path.parent / "interrupt.json")
    progress = (path.parent / "interrupt.log").read_text().splitlines()
    require("Tiles 1/221, resumed 0" in progress, "Missing interruption progress")
    require(cancelled["command"] == "render" and cancelled["documentHash"] == document
            and cancelled["status"] == "cancelled"
            and cancelled["exitCode"] == 130 and cancelled["outputs"] == [] and cancelled["result"] is None
            and [e["code"] for e in cancelled["errors"]] == ["cli.tiles"] and not cancelled["warnings"]
            and not (path.parent / "interrupt.png").exists(), "Invalid cancellation receipt")
    region = [width//2-513, report["height"]//2-383, 1027, 769]
    for key in ("full", "repeat", "odd", "resume", "cached"):
        row = frames[key]
        cropped = key in ("resume", "cached")
        crop = region if cropped else list(CROP) if key == "odd" else None
        tile = 64 if cropped else 256
        require(row["crop"] == crop and row["tileSize"] == tile, "Unexpected crop or grid")
        w, h = crop[2:] if crop else (width, report["height"])
        png = path.parent / (key + ".png")
        receipt = load(png.with_suffix(".json"))
        require(receipt["command"] == "render" and receipt["documentHash"] == document
                and receipt["exitCode"] == 0 and not receipt["warnings"] and len(receipt["outputs"]) == 1
                and receipt["outputs"][0]["kind"] == "png", "Unexpected receipt")
        metrics = validate(receipt, png, (w, h), tile, cropped, partial=key == "resume")
        require(json.dumps(metrics, sort_keys=True, allow_nan=False) ==
                json.dumps(row["metrics"], sort_keys=True, allow_nan=False), "Metrics differ from receipt")
        seconds = row["wallSeconds"]
        require(type(seconds) in (float, int) and 0 < seconds < math.inf, "Bad timing")
        pixels = decode(png, w, h)
        require(hashlib.sha256(png.read_bytes()).hexdigest() == row["pngSHA256"]
                and hashlib.sha256(pixels).hexdigest() == row["rgbaSHA256"], "Unexpected image hash")
        if key == "full":
            require(varied(pixels), "Uniform full frame")
            reference = pixels
        elif crop:
            verify_crop(reference, width, *crop, pixels)
        for field in ("pngSHA256", "rgbaSHA256"):
            digest(row[field])
            if key in ("repeat", "cached"):
                require(row[field] == frames["full" if key == "repeat" else "resume"][field],
                        "Image changed on repeat")
    full, repeat = frames["full"], frames["repeat"]
    return dict(case, rgbaSHA256=full["rgbaSHA256"], pngSHA256=full["pngSHA256"],
                fullSeconds=[full["wallSeconds"], repeat["wallSeconds"]],
                detail=(f'Full frames matched at {full["wallSeconds"]:.2f} s and {repeat["wallSeconds"]:.2f} s. '
                        f'Odd crop and interrupted restart matched the full frame. '
                        f'Reused {frames["resume"]["metrics"]["resumedTiles"]} of 221 tiles, then all 221. Zero retries on completed renders.'))


def score(campaign, deliveries=(), qualification=None):
    revision = digest(campaign["base"], 40)
    checks = list(campaign["checks"]) + [delivery(path, revision) for path in deliveries]
    require(campaign["schema"] == 1 and set(campaign["next"]) == set(STREAMS), "Unexpected campaign")
    require(all(isinstance(v, str) and v.strip() for v in campaign["next"].values()), "Missing next step")
    seen = set()
    for item in checks:
        digest(item["revision"], 40)
        require(item["gate"] in REQUIRED and item["stream"] in STREAMS and item["status"] in FOCUSED,
                "Unknown check state or scope")
        require(all(isinstance(item[key], str) and item[key].strip()
                    for key in ("machine", "name", "detail", "evidence")), "Missing check evidence")
        for key, value in item.items():
            if key.endswith("SHA256"):
                digest(value)
        if "fullSeconds" in item:
            pair = item["fullSeconds"]
            require(item["stream"] == "Rendering" and isinstance(pair, list) and len(pair) == 2 and
                    all(type(x) in (int, float) and 0 < x < math.inf for x in pair), "Invalid render pair")
        key = tuple(item[k] for k in ("stream", "gate", "name", "machine", "revision"))
        require(key not in seen, f"Duplicate observation {key}")
        seen.add(key)
    index = inventory()
    gates = [dict(id=key, title=index[key][0], requirement=index[key][1], **row)
             for key, row in formal(qualification, revision).items()]
    return dict(schema=1, base=revision, checks=checks, next=campaign["next"], gates=gates,
                qualificationSupplied=qualification is not None)


def write(report, out):
    out.mkdir(parents=True, exist_ok=True)
    data = json.dumps(report, ensure_ascii=False, indent=2, allow_nan=False)
    page = Path(__file__).with_suffix(".html").read_text()
    require(page.count("__DATA__") == 1, "Missing scorecard template slot")
    # No executable markup from reports. The page uses textContent for all fields.
    html = page.replace("__DATA__", data.replace("<", "\\u003c"))
    for file, text in (("index.html", html), ("scorecard.json", data + "\n")):
        (out / file).write_text(text)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("campaign", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--delivery", action="append", type=Path, default=[])
    parser.add_argument("--qualification", type=Path, help="Trusted qualification.py result for this exact base")
    args = parser.parse_args()
    result = score(load(args.campaign), args.delivery, load(args.qualification) if args.qualification else None)
    write(result, args.out)
    print(len(result["checks"]), "focused observations", len(result["gates"]), "release gates")
