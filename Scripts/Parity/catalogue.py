"""Generate and check the P00 Blender reference catalogue. Standard library only."""
import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT / "Fixtures/Parity/Catalogue"
WORK = ROOT / ".build/parity/catalogue"
BLENDER = os.environ.get("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender")
REGISTRY = "Sources/PolyCore/CommandRegistry.swift"
# Keep the historical paths in the pinned reviews and P00 output. Translate only on lookup.
RELOCATED_SOURCES = {
    f"Sources/PolyCore/{name}.swift": f"Sources/PolyAutomation/{name}.swift"
    for name in ("CommandRegistry", "AutomationRegistry", "ExtensionManifest", "ExtensionHost", "PythonConsole")
}
MENUS = "Sources/MacPoly/MainMenuBuilder.swift"
PLAN = "specs/BLENDER_PARITY_PLAN.md"
TESTS = "specs/BLENDER_PARITY_ACCEPTANCE.md"


def current_source(path):
    return RELOCATED_SOURCES.get(path, path)


def no_duplicates(pairs):
    result = {}
    for key, val in pairs:
        if key in result:
            raise ValueError(f"duplicate key {key}")
        result[key] = val
    return result


def load(path):
    return json.loads(path.read_text(), object_pairs_hook=no_duplicates)


def canonical(obj):
    return json.dumps(obj, separators=(',', ':'), sort_keys=True, allow_nan=False).encode()


def digest(obj):
    return hashlib.sha256(canonical(obj)).hexdigest()


def capture(blender, folder):
    with tempfile.TemporaryDirectory(dir=folder) as work:
        base = Path(work)
        path = base / "reference.json"
        env = {k: v for k, v in os.environ.items() if not k.startswith(("BLENDER_", "PYTHON"))}
        for key in ("BLENDER_USER_CONFIG", "BLENDER_USER_SCRIPTS", "BLENDER_USER_DATAFILES",
                    "BLENDER_USER_EXTENSIONS", "TMPDIR"):
            subdir = base / key
            subdir.mkdir()
            env[key] = str(subdir)
        script = Path(__file__).with_name("catalogue_blender.py").resolve()
        run = subprocess.run([blender, "-b", "--factory-startup", "--disable-autoexec",
                              "--python-exit-code", "1", "-P", script, "--", path],
                             cwd=base, env=env, capture_output=True, text=True, timeout=180)
        if run.returncode != 0 or not path.is_file():
            raise ValueError(f"Blender inventory failed ({run.returncode}): {run.stdout[-1200:]} {run.stderr[-1200:]}")
        ref = load(path)
        # Preserve Blender's metadata warnings for review without embedding local paths.
        warnings = [line.split("WARNING ", 1)[1] for line in run.stdout.splitlines()
                    if "WARNING " in line and "bpy.rna" in line]
        ref["rnaWarnings"] = sorted(set(warnings))
        return ref


def delta(a, b):
    old, new = a["entries"], b["entries"]
    return dict(before=[a["version"], a["build"]], after=[b["version"], b["build"]],
                added=sorted(new.keys() - old.keys()), removed=sorted(old.keys() - new.keys()),
                changed=sorted(k for k in old.keys() & new.keys() if old[k] != new[k]),
                referenceChanged=digest(a) != digest(b))


# Ordered routing for open work. A family match never awards coverage.
GROUPS = {
    "Q19": "armature pose poselib",
    "Q20": "action anim graph marker nla",
    "Q03": "constraint",
    "Q09": "view3d view2d gizmogroup",
    "Q11": "mesh lattice transform object",
    "Q12": "curve curves surface mball collection outliner scene font pointcloud",
    "Q13": "node geometry spreadsheet",
    "Q15": "image uv paint paintcurve palette",
    "Q16": "material texture world",
    "Q17": "brush sculpt",
    "Q18": "sculpt_curves",
    "Q21": "camera cycles render",
    "Q25": "rigidbody cloth boid particle ptcache dpaint",
    "Q26": "fluid",
    "Q27": "clip mask grease_pencil gpencil",
    "Q28": "sequencer sound",
    "Q29": "asset file project",
    "Q30": "cachefile export_anim import_anim export_scene import_scene import_curve",
    "Q31": "console extensions script text text_editor",
}
OPERATOR_TEST = {group: test for test, groups in GROUPS.items() for group in groups.split()}
FAMILIES = [
    ("Q32", "mainfile"),
    ("Q30", "import|export|cachefile"),
    ("Q27", "grease.?pencil|gpencil|movieclip|mask|^clip"),
    ("Q19", "bone|armature|pose|skinning|weightpaint"),
    ("Q03", "constraint"),
    ("Q20", "action|timeline|animation|dopesheet|nla|fcurve|driver|^graph"),
    ("Q14", "instance"),
    ("Q23", "composit"),
    ("Q16", "shader|material|world|texture"),
    ("Q13", "node|spreadsheet"),
    ("Q18", "sculpt.?curves|hair"),
    ("Q17", "brush|sculpt|multires"),
    ("Q15", "image|uv|paint"),
    ("Q26", "fluid|volume|smoke"),
    ("Q25", "cloth|particle|rigid.?body|soft.?body|physics|collision|dynamic.?paint"),
    ("Q28", "sequenc|sound|strip|audio"),
    ("Q29", "library|filebrowser|asset|project"),
    ("Q31", "console|texteditor|script|extension|addon"),
    ("Q21", "render|cycles|camera|light|eevee"),
    ("Q12", "curve|metaball|surface|font|outliner|collection|scene"),
    ("Q08", "modifier|subsurf|bevel|mirror|array"),
    ("Q11", "mesh|lattice|object|transform"),
    ("Q09", "view3d|3d view|view_3d"),
]
FAMILIES = [(q, re.compile(expr, re.I)) for q, expr in FAMILIES]


def route(key, metadata):
    kind, name = key.split(":", 1)
    if kind == "constraint":
        return "Q03"
    if kind == "gesture":
        name = metadata["action"]
    if kind in ("operator", "option", "gesture"):
        if name.startswith("screen.animation"):
            return "Q20"
        test = OPERATOR_TEST.get(name.split(".")[0])
        if test:
            return test
    for test, pattern in FAMILIES:
        if pattern.search(name):
            return test
    return "Q11" if kind == "modifier" else "Q33"


def assignments():
    tests = {}
    for line in (ROOT / TESTS).read_text().splitlines():
        if re.match(r"^\| Q\d\d \|", line):
            test, requirement, oracle = [v.strip() for v in line.split("|")[1:-1]]
            tests[test] = dict(requirement=requirement, oracle=oracle)
    for line in (ROOT / PLAN).read_text().splitlines():
        if re.match(r"^\| P\d\d \|", line):
            phase, _, owner, _, numbers, _ = [v.strip() for v in line.split("|")[1:-1]]
            for test in numbers.split(", "):
                tests[test].update(phase=phase, testOwner=owner)
    return tests


def reviewed(ref, review):
    entries = ref["entries"]
    editors = {k.split(":", 1)[1] for k in entries if k.startswith("editor:")}
    menu_ops = {op for direction in ("import", "export") for method, op, _ in
                entries["menu:TOPBAR_MT_file_" + direction]["factoryLayout"]
                if method.startswith("operator")}
    for kind, expected in [("editors", editors), ("fileMenu", menu_ops)]:
        drift = expected ^ set(review[kind])
        if drift:
            raise ValueError(f"{kind} needs manual reconciliation: {sorted(drift)}")
    result = {}

    def record(key, test, action, constraints, source):
        if key in result or key not in entries or not constraints or not (ROOT / current_source(source)).is_file():
            raise ValueError(f"missing, stale or duplicate map: {key}")
        result[key] = (test, action, constraints, source)

    for key, (test, action, note) in review["editors"].items():
        source = f"Sources/MacPoly/{action}.swift" if action and action != "File menu" else MENUS
        record("editor:" + key, test, action, note, source)
    menu = (ROOT / MENUS).read_text()
    for op, action in review["fileMenu"].items():
        if action and f".{action}(" not in menu:
            raise ValueError("missing menu action: " + action)
        note = ("Check the documented subset, editability and denied losses in an independent consumer."
                if action else "No verified file-menu counterpart. Check preservation and unsupported channels.")
        record("operator:" + op, "Q30", action, note, MENUS)
    registry = (ROOT / current_source(REGISTRY)).read_text()
    for key, (test, action, note) in review["commands"].items():
        if f'id: "{action}"' not in registry:
            raise ValueError("missing command: " + action)
        record(key, test, action, note, REGISTRY)
    for key, args in review["cases"].items():
        record(key, *args)
    return result


def catalogue(ref, review):
    explicit, tests = reviewed(ref, review), assignments()
    rows = {}
    for key, metadata in ref["entries"].items():
        if key in explicit:
            test, action, note, source = explicit[key]
            state = "candidate" if action else "gap"
        else:
            test = route(key, metadata)
            action, state, source = None, "unreviewed", TESTS
            note = "No reviewed equivalent. Check factory options, selection, errors and editable output."
        assignment = tests[test]
        rows[key] = dict(state=state, action=action, constraints=note, evidence=source,
                         test=test, phase=assignment["phase"], testOwner=assignment["testOwner"],
                         requirement=assignment["requirement"], dataOwner=data_owner(test))
    # No automatic passes. Prioritize delivery defects, then measured performance
    # failures, then gaps and outstanding checks in phase order.
    def priority(key):
        row = rows[key]
        test = row["test"]
        impact = 0 if test in ("Q03", "Q04") else 1 if test in ("Q08", "Q09", "Q10") else 2
        return (impact, row["phase"], ("gap", "candidate", "unreviewed").index(row["state"]), key)

    return dict(schema=1, reference=digest(ref), review=digest(review), tests=tests,
                rows=rows, queue=sorted(rows, key=priority))


def data_owner(test):
    n = int(test[1:])
    for domain, cases in {
        "PolyExchange": (4, 30, 32), "PolyEvaluation": (3, 6, 8, 13, 14, 19, 20, 25, 26),
        "PolyStorage": (5, 29), "PolyGeometry": (7, 11, 12, 15, 17, 18),
        "PolyMetal": (9, 16, 21, 22, 23), "PolyJobs": (24, 28), "PolyMCP": (31,),
    }.items():
        if n in cases:
            return domain
    return "MacPoly"


def manifest(ref, cat):
    return dict(schema=1, version=ref["version"], build=ref["build"], platform=ref["platform"],
                reference=digest(ref), mapping=digest(cat),
                kinds=dict(Counter(k.split(':')[0] for k in ref["entries"])),
                states=dict(Counter(v["state"] for v in cat["rows"].values())))


def verify(ref, cat, lock, review):
    if manifest(ref, cat) != lock:
        raise ValueError("snapshot or mapping differs from the reviewed lock")
    if cat != catalogue(ref, review):
        raise ValueError("catalogue is incomplete, stale or reassigned")
    return f"Verified inventory integrity for {len(cat['rows'])} records. No qualification inferred."


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    cmds = parser.add_subparsers(dest="cmd", required=True)
    for name in ("capture", "check"):
        cmd = cmds.add_parser(name, help="capture one reference" if name == "capture"
                              else "enumerate twice and verify against the reviewed lock")
        cmd.add_argument("--blender", default=BLENDER)
        cmd.add_argument("--out", type=Path, help="new output directory")
    for name in ("map", "verify"):
        cmds.add_parser(name).add_argument("directory", type=Path)
    diff = cmds.add_parser("diff")
    diff.add_argument("old", type=Path)
    diff.add_argument("new", type=Path)
    args = parser.parse_args()
    if args.cmd == "diff":
        report = delta(load(args.old), load(args.new))
        print(json.dumps(report, indent=2))
        return int(report["referenceChanged"])
    if args.cmd in ("capture", "check"):
        if args.out:
            args.out.mkdir(parents=True, exist_ok=False)
            out = args.out.resolve()
        else:
            WORK.mkdir(parents=True, exist_ok=True)
            out = Path(tempfile.mkdtemp(dir=WORK))
        print(f"Evidence directory {out}", flush=True)
        ref = capture(args.blender, out)
        (out / "reference.json").write_bytes(canonical(ref))
        if args.cmd == "capture":
            return 0
        repeat = capture(args.blender, out)
        if ref != repeat:
            (out / "repeat.json").write_bytes(canonical(repeat))
            (out / "drift.json").write_bytes(canonical(delta(ref, repeat)))
            raise ValueError("clean profiles disagree, see drift.json")
    else:
        out = args.directory
        ref = load(out / "reference.json")
    review = load(FIXTURES / "review.json")
    path = out / "catalogue.json"
    if args.cmd == "verify":
        cat = load(path)
    else:
        cat = catalogue(ref, review)
        with path.open("xb") as file:
            file.write(canonical(cat))
        candidate = json.dumps(manifest(ref, cat), indent=2, sort_keys=True)
        with (out / "candidate.json").open("x") as file:
            file.write(candidate + "\n")
        print(candidate)
        if args.cmd == "map":
            return 0
    print(verify(ref, cat, load(FIXTURES / "lock.json"), review))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError) as error:
        sys.exit(f"Catalogue check failed: {error}")
