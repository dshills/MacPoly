"""MacPoly for Python, standard library only.

Write scripts with `macpoly.script`. `Client` and `Transaction` send one
document request at a time through the command line tool.
"""
from __future__ import annotations
from array import array
from base64 import b64decode, b64encode
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable, Mapping, Sequence
from uuid import UUID, uuid4
import json
import subprocess
import sys

VERSION = 1
MAX_BYTES = 24 << 20
Point = tuple[float, float, float]
Action = dict[str, Any]


def _encode(code: str, values: Iterable[float] | Iterable[int]) -> str:
    raw = array(code, values)
    if raw.itemsize != {"I": 4, "d": 8}[code]:
        raise RuntimeError("Platform cannot provide the requested bulk type")
    if sys.byteorder != "little":
        raw.byteswap()
    return b64encode(raw.tobytes()).decode("ascii")


def _decode(code: str, value: str) -> array:
    raw = array(code)
    raw.frombytes(b64decode(value, validate=True))
    if sys.byteorder != "little":
        raw.byteswap()
    return raw


@dataclass(frozen=True)
class Mesh:
    """Polygon counts and indices use zero-based referencing."""
    positions: Sequence[Point]
    faces: Sequence[Sequence[int]]

    def fields(self) -> Action:
        if not (0 < len(self.positions) <= 500_000 and 0 < len(self.faces) <= 500_000):
            raise ValueError("Out-of-budget vertex or polygon count")
        if any(len(p) != 3 for p in self.positions) or any(not 3 <= len(f) <= 4096 for f in self.faces):
            raise ValueError("Expected 3D positions and 3...4096 corners per face")
        if sum(map(len, self.faces)) > 2_000_000:
            raise ValueError("Face corner budget exceeded")
        return {"positions": _encode("d", (v for p in self.positions for v in p)),
                "counts": _encode("I", map(len, self.faces)),
                "indices": _encode("I", (v for f in self.faces for v in f))}

    @classmethod
    def from_reply(cls, row: Mapping[str, Any]) -> Mesh:
        coords = _decode("d", row["positions"])
        counts = _decode("I", row["counts"])
        indices = _decode("I", row["indices"])
        if len(coords) % 3 or sum(counts) != len(indices):
            raise ValueError("Inconsistent bulk reply")
        points = [(coords[i], coords[i+1], coords[i+2]) for i in range(0, len(coords), 3)]
        faces: list[tuple[int, ...]] = []
        start = 0
        for count in counts:
            faces.append(tuple(indices[start:start+count]))
            start += count
        return cls(points, faces)


@dataclass
class Transaction:
    label: str = "Python"
    document_id: UUID | None = None
    revision: int | None = None
    commands: list[Action] = field(default_factory=list)

    def call(self, op: str, **fields: Any) -> Transaction:
        self.commands.append({"op": op, **fields})
        return self

    def add(self, name: str, primitive: str = "cube", *, object_id: UUID | None = None,
            mesh_id: UUID | None = None, mesh: Mesh | None = None) -> UUID:
        obj = object_id or uuid4()
        data = {"id":str(obj), "meshID":str(mesh_id or uuid4()), "name":name}
        if mesh is None:
            self.call("object.add", **data, primitive=primitive)
        else:
            self.call("mesh.add", **data, **mesh.fields())
        return obj

    def transform(self, obj: UUID, *, translation: Point | None = None, scale: Point | None = None,
                  rotation: tuple[float,float,float,float] | None = None) -> Transaction:
        fields = {"translation":translation, "scale":scale, "rotation":rotation}
        return self.call("object.transform", id=str(obj), **{k:v for k,v in fields.items() if v is not None})

    def select(self, objects: Iterable[UUID]) -> Transaction:
        return self.call("selection.set", ids=[str(o) for o in objects])

    def set_property(self, obj: UUID, prop: str, value: float) -> Transaction:
        return self.call("property.set", id=str(obj), property=prop, value=value)

    def replace_positions(self, obj: UUID, points: Sequence[Point]) -> Transaction:
        if any(len(point) != 3 for point in points):
            raise ValueError("Expected 3D positions")
        return self.call("mesh.positions", id=str(obj), positions=_encode("d", (v for p in points for v in p)))

    def payload(self) -> bytes:
        value: Action = {"version": VERSION, "commands":self.commands, "label":self.label}
        if self.document_id is not None:
            value["documentID"] = str(self.document_id)
        if self.revision is not None:
            value["revision"] = self.revision
        encoded = json.dumps(value, allow_nan=False, separators=(",",":")).encode()
        if len(encoded) > MAX_BYTES or not 1 <= len(self.commands) <= 512:
            raise ValueError("Request exceeds v1 limits")
        return encoded


@dataclass(frozen=True)
class Reply:
    semantic_hash: str
    document_id: UUID
    revision: int
    results: list[Action]
    events: list[Action]
    selection: tuple[UUID, ...]
    undo_steps: int
    preview: bool


class AutomationError(RuntimeError):
    def __init__(self, code: int, message: str):
        super().__init__(message)
        self.code = code


@dataclass(frozen=True)
class Client:
    """No implicit binary lookup, shell evaluation, extension loading or in-place save."""
    executable: Path
    timeout: float = 60

    def run(self, source: Path, tx: Transaction, *, output: Path | None = None, preview: bool = False) -> Reply:
        if preview and output is not None:
            raise ValueError("Preview is mutually exclusive with output")
        command = [str(self.executable.resolve(strict=True)), "automate", str(source.resolve(strict=True)),
                   "--json", "--request", "-"]
        if preview:
            command.append("--preview")
        if output is not None:
            command.extend(("--output", str(output.absolute())))
        run = subprocess.run(command, input=tx.payload(), capture_output=True, timeout=self.timeout, check=False)
        try:
            envelope = json.loads(run.stdout)
        except (ValueError, UnicodeError) as err:
            raise AutomationError(run.returncode, "No valid automation response") from err
        if run.returncode or envelope["exitCode"]:
            message = "; ".join(e["message"] for e in envelope.get("errors", []))
            raise AutomationError(run.returncode or envelope["exitCode"], message)
        result = envelope["result"]
        reply = result["reply"]
        if reply["version"] != VERSION:
            raise AutomationError(4, "Unsupported automation API version")
        return Reply(envelope["documentHash"], UUID(reply["documentID"]), reply["revision"], reply["results"],
                     reply["events"], tuple(map(UUID, reply["selection"])), reply["undoSteps"], result["preview"])

    def mesh(self, source: Path, obj: UUID) -> Mesh:
        reply = self.run(source, Transaction().call("mesh.read", id=str(obj)))
        return Mesh.from_reply(reply.results[0])


from .script import NULL, Material, Object, Picture, Scene, ScriptError, ToolReply, script  # noqa: E402
