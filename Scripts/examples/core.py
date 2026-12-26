"""Builds MacPoly's example scenes in high detail. Python 3.10+, standard library only.

    python3 Scripts/examples/build.py Name [Name ...]            draft picture in .build/examples
    python3 Scripts/examples/build.py --final Name [Name ...]    replace Examples/Name.{macpoly,usdz,png}

Each scenes/<Name>.py defines build(scene). See README.md.
"""
from __future__ import annotations
from array import array
from base64 import b64encode
from pathlib import Path
import contextlib
import fcntl
import importlib.util
import json
import os
import shutil
import subprocess
import tempfile
import time
import uuid

import motion

ROOT = Path(__file__).resolve().parents[2]
EXAMPLES = ROOT / "Examples"
DRAFTS = ROOT / ".build/examples"
BINARY = os.environ.get("MACPOLY_BIN", "/Applications/MacPoly.app/Contents/Helpers/macpoly")
# The last commit that holds the first versions of the examples.
FIRST_VERSIONS = "400bcd2"
FINISHERS = {"scene_save", "export_usdz", "export_stl", "render_frame"}


def b64(code, values):
    return b64encode(array(code, values).tobytes()).decode("ascii")


@contextlib.contextmanager
def turn(kind):
    """Wait in line, first come first served, so that scenes built side by side leave the Mac usable.
    Only one picture renders at a time: two together can stall the graphics chip, and macOS then resets it for
    every open app. A "draft" is short, so it goes ahead of each waiting "final". A "check" makes no picture."""
    DRAFTS.mkdir(parents=True, exist_ok=True)
    lane, slots = ("turn", 2) if kind == "check" else ("final", 1)
    order = f"{'00' if kind == 'draft' else '0'}{time.time_ns():019d}"
    ticket = DRAFTS / f"{lane}-wait-{order}-{os.getpid()}"
    # A ticket counts only while its owner holds its lock, so a stopped build cannot block the line.
    held = open(ticket, "w")
    fcntl.flock(held, fcntl.LOCK_EX)
    files = [open(DRAFTS / f"{lane}-{i}.lock", "w") for i in range(slots)]
    try:
        while True:
            if not any(_locked(other) for other in DRAFTS.glob(f"{lane}-wait-*") if other.name < ticket.name):
                for file in files:
                    with contextlib.suppress(BlockingIOError):
                        fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
                        ticket.unlink(missing_ok=True)
                        held.close()
                        yield
                        return
            time.sleep(0.2)
    finally:
        ticket.unlink(missing_ok=True)
        for file in (held, *files):
            file.close()


def _locked(path):
    try:
        with open(path) as file:
            fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return False
    except FileNotFoundError:
        return False
    except BlockingIOError:
        return True


_first_calls = None


def first_calls(name):
    """The tool calls that made the first version, or None when no script made it."""
    global _first_calls
    if _first_calls is None:
        spec = importlib.util.spec_from_file_location("generate_examples", ROOT / "Scripts/generate_examples.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        _first_calls = {}
        module.run_mcp_session = lambda title, calls: _first_calls.setdefault(title, calls)
        for key, value in list(vars(module).items()):
            if key.startswith("build_") and callable(value):
                value()
    return _first_calls.get(name)


class Scene:
    def __init__(self, name):
        self.name = name
        self.calls = []
        self.camera = None
        self.width, self.height = 2560, 1600
        self.usdz_animation = True  # False exports one pose, for motion that USDZ cannot hold (IK, particles)
        self.light_motion = False  # True keeps only the keys and digits of a simulation that anybody could see
        self.spp, self.bounces = 320, 8
        # MacPoly's own denoiser also removes fine surface patterns, so pictures use more samples instead.
        self.denoise = False
        self.fstop, self.focus = 0.0, 6.0
        self.stl = None
        self._temp = Path(tempfile.mkdtemp(prefix="macpoly-example-"))

    # ---- Starting points -------------------------------------------------
    def base(self, drop=(), change=None):
        """Replay the first version. `drop` removes calls by object name or by tool name.
        `change` maps an object or material name to arguments that override the original ones."""
        drop, change = set(drop), dict(change or {})
        calls = first_calls(self.name)
        if calls is None:
            return self.base_package(drop, change)
        used = set()
        for tool, args in calls:
            if tool == "render_frame":
                self._render_defaults(args)
            if tool in FINISHERS:
                continue
            label = args.get("name") or args.get("namePrefix") or args.get("object")
            if tool in drop or label in drop:
                used |= {tool, label}
                continue
            if label in change:
                used.add(label)
                args = {**args, **change[label]}
            self.tool(tool, **args)
        self._check_names(drop | set(change), used)
        return self

    def base_package(self, drop, change):
        """Open the first version from git, for examples that no script made."""
        archive = subprocess.run(["git", "-C", str(ROOT), "archive", FIRST_VERSIONS, f"Examples/{self.name}.macpoly"],
                                 capture_output=True, check=True).stdout
        subprocess.run(["tar", "-x", "-C", str(self._temp)], input=archive, check=True)
        self.tool("scene_open", path=str(self._temp / f"Examples/{self.name}.macpoly"))
        self.height = 1440
        for name in drop:
            self.tool("object_delete", object=name)
        for name, args in change.items():
            self.tool("object_transform", object=name, **args)
        return self

    def _check_names(self, asked, used):
        unknown = asked - used
        if unknown:
            raise ValueError(f"{self.name}: not in the first version: {sorted(unknown)}")

    def _render_defaults(self, args):
        self.camera = args.get("camera", self.camera)
        self.bounces = max(8, args.get("bounces", 8))
        self.fstop = args.get("apertureFStop", 0.0)
        self.focus = args.get("focusDistance", 6.0)
        if abs(args["width"] / args["height"] - 16 / 9) < 0.01:
            self.height = 1440

    # ---- Building --------------------------------------------------------
    def tool(self, tool, **args):
        self.calls.append((tool, args))
        return args.get("name")

    def material(self, name, color, rough=0.5, metal=0.0, **more):
        color = list(color) + ([1.0] if len(color) == 3 else [])
        return self.tool("material_create", name=name, baseColor=color, roughness=rough, metallic=metal, **more)

    def mesh(self, name, mesh, materials, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
        """Add a kit.Mesh. `materials` is one name, or one name for each slot the mesh uses."""
        if isinstance(materials, str):
            materials = [materials]
        mesh.clean()
        if not mesh.faces:
            raise ValueError(f"{name}: empty mesh")
        if max(mesh.slots) >= len(materials):
            raise ValueError(f"{name}: uses {max(mesh.slots) + 1} slots but got {len(materials)} materials")
        object_id = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{self.name}/{name}"))
        add = {"op": "mesh.add", "id": object_id, "meshID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{self.name}/{name}/mesh")),
               "name": name,
               "positions": b64("d", (v for p in mesh.points for v in p)),
               "counts": b64("I", (len(f) for f in mesh.faces)),
               "indices": b64("I", (i for f in mesh.faces for i in f)),
               "uvs": b64("f", mesh.corner_uvs()),
               "materials": b64("I", mesh.slots)}
        commands = [add]
        smooth = [i for i, s in enumerate(mesh.smooth) if s]
        if smooth:
            chosen = {"target": "all"} if len(smooth) == len(mesh.faces) else {"faces": smooth}
            commands.append({"op": "mesh.edit", "id": object_id, "operation": "shadeSmooth", **chosen})
        self.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": commands}, separators=(",", ":")))
        for slot, material in enumerate(materials):
            self.tool("material_assign", object=name, material=material, slot=slot)
        self.place(name, at, rot, scale)
        return name

    def place(self, name, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
        if isinstance(scale, (int, float)):
            scale = (scale,) * 3
        self.tool("object_transform", object=name, translation=list(at), rotationDegrees=list(rot), scale=list(scale))

    def instance(self, source, name, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
        """A copy that shares its mesh, so it adds almost nothing to the package."""
        self.tool("object_duplicate", object=source, linked=True, newName=name)
        self.place(name, at, rot, scale)
        return name

    def modifier(self, name, kind, **settings):
        self.tool("modifier_add", object=name, kind=kind, **settings)

    # ---- Output ----------------------------------------------------------
    def _run(self, calls, timeout, kind=None):
        kind = kind or ("draft" if any(tool == "render_frame" for tool, _ in calls) else "check")
        requests = [{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
            "protocolVersion": "2025-03-26", "clientInfo": {"name": "MacPolyExamples", "version": "3.0"}}}]
        requests += [{"jsonrpc": "2.0", "id": i, "method": "tools/call", "params": {"name": t, "arguments": a}}
                     for i, (t, a) in enumerate(calls, 2)]
        text = "\n".join(map(json.dumps, requests)) + "\n"
        with turn(kind):
            done = subprocess.run([BINARY, "mcp"], input=text, text=True, capture_output=True, timeout=timeout)
        replies = {}
        for line in done.stdout.splitlines():
            reply = json.loads(line)
            replies[reply.get("id")] = reply
        problems = []
        for i, (tool, args) in enumerate(calls, 2):
            reply = replies.get(i)
            result = (reply or {}).get("result", {})
            if reply is None or "error" in reply or result.get("isError"):
                text = result["content"][0]["text"] if result.get("content") else str(reply)
                shown = {k: v for k, v in args.items() if k != "request"}
                problems.append(f"{tool} {json.dumps(shown)[:200]}\n    {text[:400]}")
        if problems:
            raise RuntimeError(f"{self.name}: {len(problems)} failed calls\n  " + "\n  ".join(problems[:6]) + "\n" + done.stderr[-400:])
        texts = [replies[i]["result"]["content"][0]["text"] for i in range(2, len(calls) + 2)]
        return [json.loads(t) if t.startswith("{") else t for t in texts]

    def _render(self, path, width, height, spp):
        args = {"engine": "pathtracer", "width": width, "height": height, "spp": spp, "bounces": self.bounces,
                "denoise": self.denoise, "outputPath": str(path), "includeBase64Image": False,
                "apertureFStop": self.fstop, "focusDistance": self.focus}
        if self.camera:
            args["camera"] = self.camera
        return ("render_frame", args)

    def draft(self, scale=0.5, spp=64, camera=None):
        """A quick picture. `camera` is (position, target, focal length) for a look from elsewhere."""
        DRAFTS.mkdir(parents=True, exist_ok=True)
        picture = DRAFTS / f"{self.name}{'-look' if camera else ''}.png"
        package = self._temp / f"{self.name}.macpoly"
        calls = list(self.calls)
        render = self._render(picture, int(self.width * scale), int(self.height * scale), spp)
        if camera:
            calls.append(("object_add_camera", {"name": "Look", "position": list(camera[0]), "target": list(camera[1]),
                                                "focalLengthMM": camera[2], "setActive": False}))
            render[1]["camera"] = "Look"
        replies = self._run(calls + [("scene_inspect", {}), ("scene_save", {"path": str(package)}), render], 600, "draft")
        counts = replies[-3]["counts"]
        print(f"{self.name}: {picture}  {counts['visibleTriangles']:,} triangles, {counts['objects']} objects, "
              f"package {size(package) / 1e6:.1f} MB")
        shutil.rmtree(self._temp, ignore_errors=True)

    def _outputs(self, package, usdz):
        return [("scene_validate", {}), ("scene_save", {"path": str(package)}),
                ("export_usdz", {"outputPath": str(usdz), "allowLoss": ["all"], "includeAnimation": self.usdz_animation})]

    def check(self):
        """Save and export without a picture. Drafts skip the export, so run this before a final."""
        package, usdz = self._temp / f"{self.name}.macpoly", self._temp / f"{self.name}.usdz"
        self._run(self.calls + self._outputs(package, usdz), 900, "check")
        if self.light_motion: motion.lighten(package)
        check = subprocess.run([BINARY, "validate", str(package)], capture_output=True, text=True)
        if check.returncode:
            raise RuntimeError(f"{self.name}: {check.stdout}{check.stderr}")
        megabytes = size(package) / 1e6
        shrink_usdz(usdz)
        print(f"{self.name}: {'ok' if megabytes <= 10 else 'OVER 10 MB'}, package {megabytes:.2f} MB, usdz {size(usdz) / 1e6:.1f} MB", flush=True)
        shutil.rmtree(self._temp, ignore_errors=True)

    def final(self):
        package, usdz, picture = (self._temp / f"{self.name}.{e}" for e in ("macpoly", "usdz", "png"))
        calls = self.calls + self._outputs(package, usdz)
        if self.stl:
            calls.append(("export_stl", {**self.stl, "outputPath": str(self._temp / f"{self.name}.stl")}))
        # The graphics chip sometimes resets and drops the picture. Nothing outside the temporary folder has changed yet.
        for attempt in range(3):
            try:
                self._run(calls + [self._render(picture, self.width, self.height, self.spp)], 5400, "final")
                break
            except RuntimeError as error:
                if "kIOGPU" not in str(error) or attempt == 2:
                    raise
                print(f"{self.name}: the graphics chip reset, trying again", flush=True)
                for partial in self._temp.glob(f"{self.name}.*"):
                    shutil.rmtree(partial) if partial.is_dir() else partial.unlink()
        if self.light_motion: motion.lighten(package)
        check = subprocess.run([BINARY, "validate", str(package)], capture_output=True, text=True)
        if check.returncode:
            raise RuntimeError(f"{self.name}: {check.stdout}{check.stderr}")
        shrink_usdz(usdz)
        for extension in ("macpoly", "usdz", "png", "stl"):
            made, kept = self._temp / f"{self.name}.{extension}", EXAMPLES / f"{self.name}.{extension}"
            if made.exists():
                if kept.is_dir():
                    shutil.rmtree(kept)
                shutil.move(str(made), str(kept))
        print(f"{self.name}: package {size(EXAMPLES / package.name) / 1e6:.1f} MB, usdz {size(EXAMPLES / usdz.name) / 1e6:.1f} MB, "
              f"picture {size(EXAMPLES / picture.name) / 1e6:.1f} MB")
        shutil.rmtree(self._temp, ignore_errors=True)


def size(path):
    return path.stat().st_size if path.is_file() else sum(f.stat().st_size for f in path.rglob("*") if f.is_file())


def shrink_usdz(path):
    """Store the USD layer as a crate, which is about six times smaller than text."""
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        subprocess.run(["unzip", "-oq", str(path), "-d", str(folder)], check=True)
        text = folder / "scene.usda"
        subprocess.run(["/usr/bin/usdcat", str(text), "-o", str(folder / "scene.usdc")], check=True)
        text.unlink()
        others = sorted(str(f.relative_to(folder)) for f in folder.rglob("*") if f.is_file() and f.name != "scene.usdc")
        path.unlink()
        subprocess.run(["/usr/bin/usdzip", str(path), "scene.usdc", *others], cwd=folder, check=True, capture_output=True)
