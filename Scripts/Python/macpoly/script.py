"""Scripts that change a MacPoly project. Python 3.9 or later, standard library only.

    import macpoly

    with macpoly.script("Add a post", needs=["document.edit", "mesh.edit"]) as scene:
        post = scene.add("Post", "cube", scale=(0.1, 1, 0.1))
        post.mesh.bevel(0.02)

Everything happens on a copy. It becomes one undo step when the script ends
without an error. Run it in MacPoly or with `macpoly script run`.
"""
from __future__ import annotations
from array import array
from base64 import b64decode, b64encode
from contextlib import contextmanager
from dataclasses import dataclass
from difflib import get_close_matches
from typing import TYPE_CHECKING, Any, Iterator, Mapping, Sequence
from uuid import uuid4
import json
import os
import socket
import sys

from ._commands import BATCH, BUFFERS, CAMERA_SETTINGS, LIGHT_SETTINGS, MATERIAL_SETTINGS, PERMISSIONS, PROTOCOL, Commands, MeshOperations, ModifierKinds, Vector

if TYPE_CHECKING:
    from ._tools import Tools


class ScriptError(RuntimeError):
    """A refused command. `code` is a stable name, such as "invalid_command"."""

    def __init__(self, code: str, message: str, command: int | None = None):
        super().__init__(message)
        self.code = code
        self.command = command


def _pack(kind: str, values: Sequence[Any]) -> str:
    raw = array({"f64": "d", "f32": "f", "u32": "I"}[kind[:3]], values)
    if sys.byteorder != "little":
        raw.byteswap()
    return b64encode(raw.tobytes()).decode("ascii")


def _unpack(kind: str, text: str) -> array:
    raw = array({"f64": "d", "f32": "f", "u32": "I"}[kind[:3]])
    raw.frombytes(b64decode(text))
    if sys.byteorder != "little":
        raw.byteswap()
    return raw


@dataclass(frozen=True)
class Picture:
    """An image a tool made. `type` is a kind such as "image/png"."""
    type: str
    data: bytes


@dataclass(frozen=True)
class ToolReply:
    """What a tool answers. `result` is its own JSON, and `selection` holds the IDs of the selected objects."""
    result: Any
    notes: list
    pictures: list
    selection: list

    def __getitem__(self, key: Any) -> Any:
        return self.result[key]


class _Null:
    """Clears a tool's setting that can be empty. None leaves it as it is."""

    def __repr__(self) -> str:
        return "macpoly.NULL"


NULL = _Null()


class _Connection:
    def __init__(self, path: str):
        self.socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.socket.connect(path)
        self.reader = self.socket.makefile("rb")
        self.count = 0

    def call(self, method: str, params: Mapping[str, Any]) -> dict:
        self.count += 1
        message = {"jsonrpc": "2.0", "id": self.count, "method": method, "params": params}
        try:
            text = json.dumps(message, allow_nan=False, separators=(",", ":"), default=_plain)
        except ValueError as error:
            raise ScriptError("invalid_command", "Numbers must be finite.") from error
        self.socket.sendall(text.encode() + b"\n")
        line = self.reader.readline()
        if not line:
            raise ScriptError("cancelled", "MacPoly closed the connection.")
        reply = json.loads(line)
        if "error" in reply:
            data = reply["error"].get("data", {})
            raise ScriptError(data.get("code", ""), reply["error"]["message"], data.get("command"))
        return reply["result"]


def _plain(value: Any) -> str:
    """Lets a tool take an object or a material where it wants a name or an ID."""
    if isinstance(value, (Object, Material, Collection)):
        return value.id
    raise TypeError(f"{type(value).__name__} cannot be sent to MacPoly.")


def _id(value: Any, kind: type) -> str:
    if isinstance(value, kind):
        return value.id
    word, find = {Object: ("an object", "scene.find"), Material: ("a material", "scene.find_material"), Collection: ("a collection", "scene.find_collection")}[kind]
    raise TypeError(f"This needs {word}, not {value!r}. To get one by name, use {find}(name).")


class Material:
    def __init__(self, scene: Scene, id: str):
        self.scene, self.id = scene, id

    def set(self, name: str | None = None, **settings: Any) -> Material:
        """Changes settings such as base_color, metallic and roughness."""
        self.scene.material_set(material_id=self.id, name=name, settings=_material(settings) or None)
        return self

    def change(self, **settings: Any) -> None:
        """Changes settings such as base_color, metallic and roughness."""
        self.set(**settings)

    def rename(self, name: str) -> None:
        self.set(name)

    def set_texture(self, channel: str, image_id: str, **settings: Any) -> None:
        """Uses an image of the project as a texture. Settings use the names in the command reference."""
        self.scene.material_texture(material_id=self.id, channel=channel, image_id=image_id, settings=settings or None)

    def clear_texture(self, channel: str) -> None:
        self.scene.material_clear_texture(material_id=self.id, channel=channel)

    def copy(self) -> Material:
        id = str(uuid4())
        self.scene.material_copy(material_id=self.id, new_material_id=id)
        return Material(self.scene, id)

    def remove(self) -> None:
        """Deletes it. No object may use it."""
        self.scene.material_remove(material_id=self.id)


class Collection:
    """A named group of objects."""

    def __init__(self, scene: Scene, id: str):
        self.scene, self.id = scene, id

    def rename(self, name: str) -> None:
        self.scene.collection_set(collection_id=self.id, name=name)

    def show(self, visible: bool = True) -> None:
        self.scene.collection_set(collection_id=self.id, visible=visible)

    def lock(self, locked: bool = True) -> None:
        self.scene.collection_set(collection_id=self.id, locked=locked)

    def set_parent(self, parent: Collection) -> None:
        """Puts it inside another collection."""
        self.scene.collection_set(collection_id=self.id, parent_collection_id=_id(parent, Collection))


def _settings(settings: Mapping[str, Any], known: Mapping[str, str], kind: str) -> dict:
    unknown = set(settings) - set(known)
    if unknown:
        name = min(unknown)
        close = [key for key in known if name in key] or get_close_matches(name, known)
        raise TypeError(f"Unknown {kind} setting {name!r}. " + (f"Did you mean {close[0]}?" if close else f"Use some of: {', '.join(known)}."))
    return {known[key]: value for key, value in settings.items()}


def _material(settings: Mapping[str, Any]) -> dict:
    return _settings(settings, MATERIAL_SETTINGS, "material")


class Modifier:
    def __init__(self, object: Object, id: str):
        self.object, self.id = object, id

    def set(self, *, name: str | None = None, enabled: bool | None = None, **settings: Any) -> Modifier:
        """Changes settings by the names in the command reference, such as angleDegrees."""
        self.object.scene.modifier_set(id=self.object.id, modifier_id=self.id, name=name, enabled=enabled, settings=settings or None)
        return self

    def rename(self, name: str) -> None:
        self.set(name=name)

    def enable(self, enabled: bool = True) -> None:
        self.set(enabled=enabled)

    def move(self, index: int) -> None:
        """Moves it to another place in the list, from 0."""
        self.object.scene.modifier_move(id=self.object.id, modifier_id=self.id, index=index)

    def apply(self) -> None:
        """Makes this modifier, and those above it, part of the mesh."""
        self.object.scene.modifier_apply(id=self.object.id, modifier_id=self.id)

    def remove(self) -> None:
        self.object.scene.modifier_remove(id=self.object.id, modifier_id=self.id)


class Modifiers(ModifierKinds):
    def __init__(self, object: Object):
        self.object = object

    def add(self, kind: str, settings: Mapping[str, Any], name: str | None = None) -> Modifier:
        id = str(uuid4())
        chosen = {key: value.id if isinstance(value, Object) else value for key, value in settings.items() if value is not None}
        self.object.scene.modifier_add(id=self.object.id, modifier_id=id, kind=kind, name=name, settings=chosen or None)
        return Modifier(self.object, id)

    def list(self) -> list:
        return self.object.scene.modifiers_list(id=self.object.id)["modifiers"]


class Mesh(MeshOperations):
    def __init__(self, object: Object):
        self.object = object

    def edit(self, operation: str, settings: Mapping[str, Any], faces: Sequence[int] | None = None, edges: Sequence[int] | None = None,
             vertices: Sequence[int] | None = None, target: str | None = None, part: str | None = None) -> dict:
        if faces is None and edges is None and vertices is None and target is None and part is None:
            target = "all"
        chosen = {key: value for key, value in settings.items() if value is not None}
        return self.object.scene.mesh_edit(id=self.object.id, operation=operation, faces=faces, edges=edges, vertices=vertices,
                                           target=target, part=part, settings=chosen or None)

    def read(self) -> tuple:
        """The points as (x, y, z) and the faces as lists of point numbers."""
        data = self.object.scene.mesh_read(id=self.object.id)
        numbers, indices = data["positions"], data["indices"]
        points = [tuple(numbers[i:i + 3]) for i in range(0, len(numbers), 3)]
        faces, start = [], 0
        for count in data["counts"]:
            faces.append(list(indices[start:start + count]))
            start += count
        return points, faces

    def replace(self, points: Sequence[Vector], faces: Sequence[Sequence[int]]) -> None:
        self.object.scene.mesh_replace(id=self.object.id, **_geometry(points, faces))

    def reduce(self, triangles: int, *, protect: Sequence[str] | None = None, protection: float | None = None, symmetric: bool | None = None) -> dict:
        """Brings it down to a number of triangles. Vertex groups or bones named in `protect` keep more detail."""
        return self.object.scene.mesh_reduce(id=self.object.id, triangles=triangles, protect=protect, protection=protection, symmetric=symmetric)


def _geometry(points: Sequence[Vector], faces: Sequence[Sequence[int]]) -> dict:
    if any(len(point) != 3 for point in points):
        raise ValueError("Each point needs x, y and z")
    return {"positions": [value for point in points for value in point], "counts": [len(face) for face in faces],
            "indices": [index for face in faces for index in face]}


class Object:
    """An object in the scene. Two of them are equal when they mean the same object."""

    def __init__(self, scene: Scene, id: str):
        self.scene, self.id = scene, id
        self.mesh = Mesh(self)
        self.modifiers = Modifiers(self)

    def __eq__(self, other: Any) -> bool:
        return isinstance(other, Object) and other.id == self.id

    def __hash__(self) -> int:
        return hash(self.id)

    def _get(self, key: str) -> Any:
        return self.scene.object_get(id=self.id).get(key)

    def _transform(self, **values: Any) -> None:
        self.scene.object_transform(id=self.id, **values)

    name = property(lambda self: self._get("name"), lambda self, value: self.scene.object_rename(id=self.id, name=value) and None)
    position = property(lambda self: tuple(self._get("translation")), lambda self, value: self._transform(translation=value),
                        doc="x, y, z in meters. Y is up.")
    rotation = property(lambda self: tuple(self._get("rotation")), lambda self, value: self._transform(rotation=value),
                        doc="A quaternion: x, y, z, w. You can also set the degrees around x, y and z.")
    degrees = property(lambda self: tuple(self._get("degrees")), lambda self, value: self._transform(degrees=value),
                       doc="The rotation in degrees around x, y and z.")
    scale = property(lambda self: tuple(self._get("scale")), lambda self, value: self._transform(scale=value))

    def read(self) -> dict:
        """Its name, translation, rotation, degrees, scale and parent."""
        return self.scene.object_get(id=self.id)

    def place(self, *, position: Vector | None = None, rotation: Any = None, degrees: Vector | None = None, scale: Vector | None = None) -> None:
        """Moves, turns or scales it in one step. Parts that are left out stay as they are."""
        self._transform(translation=position, rotation=rotation, degrees=degrees, scale=scale)

    def rename(self, name: str) -> None:
        self.name = name

    def set_collection(self, collection: Collection) -> None:
        self.scene.object_collection(ids=[self.id], collection_id=_id(collection, Collection))

    def set_material(self, material: Material, slot: int = 0) -> None:
        """Takes what add_material returned, or scene.find_material(name)."""
        self.scene.material_assign(id=self.id, slot=slot, material_id=_id(material, Material))

    def clear_material(self) -> None:
        """Empties the first material slot."""
        self.scene.material_unassign(id=self.id)

    def look_at(self, point: Vector) -> None:
        """Points it at a place. Lights and cameras shine and look there."""
        self.scene.object_look_at(id=self.id, look_at=point)

    def change_light(self, **settings: Any) -> None:
        """Changes a light, such as its intensity or color."""
        self.scene.light_set(id=self.id, settings=_settings(settings, LIGHT_SETTINGS, "light"))

    def change_camera(self, **settings: Any) -> None:
        """Changes a camera, such as its focal_length."""
        self.scene.camera_set(id=self.id, settings=_settings(settings, CAMERA_SETTINGS, "camera"))

    def set_parent(self, parent: Object | None, keep_place: bool = True) -> None:
        self.scene.object_parent(id=self.id, parent_id=None if parent is None else _id(parent, Object), preserve_world=keep_place)

    def clear_parent(self) -> None:
        """Takes it out of its parent without moving it."""
        self.set_parent(None)

    def lock(self, locked: bool = True) -> None:
        self.scene.object_lock(ids=[self.id], locked=locked)

    def show(self, visible: bool = True) -> None:
        self.scene.object_visibility(ids=[self.id], visible=visible)

    def remove(self) -> None:
        self.scene.object_remove(ids=[self.id])


class Scene(Commands):
    """The project's scene, on a copy that belongs to this script."""

    def __init__(self, connection: _Connection, project: Mapping[str, Any]):
        self._connection = connection
        self.project = project
        self.label: str | None = None

    def command(self, op: str, **fields: Any) -> dict:
        return self.run([{"op": op, **fields}])[0]

    @property
    def tools(self) -> Tools:
        """Every tool that agents have, by name."""
        # Only scripts that use them need to load them.
        from ._tools import Tools
        return Tools(self.tool)

    def tool(self, name: str, settings: Mapping[str, Any] = {}) -> ToolReply:
        """Runs one tool by its own name and waits until it is done. The methods of `tools` call it."""
        given = {key: None if value is NULL else value for key, value in settings.items() if value is not None}
        reply = self._connection.call("session.tool", {"tool": name, "settings": given})
        pictures = [Picture(item["type"], b64decode(item["data"])) for item in reply["pictures"]]
        return ToolReply(reply["result"], reply["notes"], pictures, reply["selection"])

    def run(self, commands: Sequence[Mapping[str, Any]]) -> list:
        """Runs up to 512 commands that succeed or fail together."""
        batch = []
        for command in commands:
            kinds = BUFFERS.get((command.get("op"), "fields"), {})
            batch.append({key: _pack(kinds[key], value) if key in kinds else value for key, value in command.items() if value is not None})
        if len(batch) > BATCH:
            raise ScriptError("limit_exceeded", f"A batch holds at most {BATCH} commands.")
        results = self._connection.call("session.run", {"commands": batch})["results"]
        for command, result in zip(batch, results):
            for key, kind in BUFFERS.get((command["op"], "result"), {}).items():
                if key in result:
                    result[key] = _unpack(kind, result[key])
        return results

    def add(self, name: str, shape: str = "cube", *, position: Vector | None = None, rotation: Any = None, scale: Vector | None = None,
            size: Vector | float | None = None, degrees: Vector | None = None) -> Object:
        """Adds a cube, plane, sphere, cylinder, cone or torus.

        `size` is the width, height and depth in meters, or one number for all three. Without it, each is 2 m wide.
        A plane and a circle have the height 0.
        `position` is in meters, with y up. `degrees` turn it around x, y and z. `rotation` takes those degrees or a quaternion.
        """
        if isinstance(size, (int, float)):
            size = (size, 0 if shape in ("plane", "circle") else size, size)
        id = str(uuid4())
        commands = [{"op": "object.add", "id": id, "meshID": str(uuid4()), "name": name, "primitive": shape, "size": size}]
        if any(part is not None for part in (position, rotation, degrees, scale)):
            commands.append({"op": "object.transform", "id": id, "translation": position, "rotation": rotation, "degrees": degrees, "scale": scale})
        self.run(commands)
        return Object(self, id)

    def add_mesh(self, name: str, points: Sequence[Vector], faces: Sequence[Sequence[int]]) -> Object:
        id = str(uuid4())
        self.mesh_add(id=id, mesh_id=str(uuid4()), name=name, **_geometry(points, faces))
        return Object(self, id)

    def add_material(self, name: str, **settings: Any) -> Material:
        """Settings use names such as base_color, metallic and roughness."""
        id = str(uuid4())
        self.material_add(material_id=id, name=name, settings=_material(settings) or None)
        return Material(self, id)

    def add_light(self, name: str, kind: str = "area", *, position: Vector | None = None, look_at: Vector | None = None, **settings: Any) -> Object:
        """Adds a directional, point, spot or area light. It looks at the middle of the scene unless you say where.

        Settings use names such as color, intensity, width and height. The strength is not in watts: 5 is
        usual for a directional light, 50 for a point, 80 for a spot and 18 for an area.
        """
        id = str(uuid4())
        self.light_add(id=id, name=name, kind=kind, translation=position, look_at=look_at, settings=_settings(settings, LIGHT_SETTINGS, "light") or None)
        return Object(self, id)

    def add_camera(self, name: str = "Camera", *, position: Vector | None = None, look_at: Vector | None = None, **settings: Any) -> Object:
        """Adds a camera that pictures use from then on. It looks at the middle of the scene unless you say where.

        Settings use names such as focal_length and f_stop.
        """
        id = str(uuid4())
        self.camera_add(id=id, name=name, translation=position, look_at=look_at, settings=_settings(settings, CAMERA_SETTINGS, "camera") or None)
        return Object(self, id)

    def objects(self) -> list:
        return [Object(self, item["id"]) for item in self._pages(self.objects_list, "objects")]

    def materials(self) -> list:
        return [Material(self, item["id"]) for item in self._pages(self.materials_list, "materials")]

    def find(self, name: str) -> Object:
        """The one object with this name."""
        return Object(self, self._named(self.objects_list, "objects", name))

    def find_material(self, name: str) -> Material:
        """The one material with this name."""
        return Material(self, self._named(self.materials_list, "materials", name))

    def add_collection(self, name: str) -> Collection:
        id = str(uuid4())
        self.collection_add(collection_id=id, name=name)
        return Collection(self, id)

    def collections(self) -> list:
        return [Collection(self, item["id"]) for item in self._pages(self.collections_list, "collections")]

    def find_collection(self, name: str) -> Collection:
        """The one collection with this name."""
        return Collection(self, self._named(self.collections_list, "collections", name))

    def remove_unused_materials(self) -> None:
        """Deletes every material that no object uses."""
        self.materials_remove_unused()

    def select(self, objects: Sequence[Object]) -> None:
        """Selects objects. The last one becomes active."""
        self.selection = objects

    @staticmethod
    def _pages(command: Any, kind: str) -> list:
        found, total = [], None
        while total is None or len(found) < total:
            page = command(offset=len(found), count=1024)
            total = page["total"]
            found += page[kind]
        return found

    def _named(self, command: Any, kind: str, name: str) -> str:
        items = self._pages(command, kind)
        matches = [item["id"] for item in items if item["name"] == name]
        if len(matches) != 1:
            close = get_close_matches(name, [item["name"] for item in items], 1)
            hint = f" Use the ID of the one you mean: {', '.join(matches[:8])}" if matches else f" Did you mean {close[0]!r}?" if close else ""
            raise LookupError(f"{len(matches) or 'No'} {kind} are named {name!r}.{hint}")
        return matches[0]

    @property
    def selection(self) -> list:
        return [Object(self, id) for id in self.selection_get()["ids"]]

    @selection.setter
    def selection(self, objects: Sequence[Object]) -> None:
        self.selection_set(ids=[_id(item, Object) for item in objects])


@contextmanager
def script(label: str, needs: Sequence[str] = ()) -> Iterator[Scene]:
    """Opens the project MacPoly started this script for.

    `label` names the undo step. `needs` lists permissions, such as "mesh.edit".
    Leave it out, and MacPoly works the list out from the script.
    """
    unknown = set(needs) - set(PERMISSIONS)
    if unknown:
        raise ValueError(f"Unknown permission {min(unknown)!r}. Use some of: {', '.join(PERMISSIONS)}")
    path, token = os.environ.get("MACPOLY_SOCKET"), os.environ.get("MACPOLY_TOKEN")
    if not path or not token:
        raise SystemExit("Run this script in MacPoly, or with: macpoly script run <script> --project <project> --preview")
    connection = _Connection(path)
    try:
        asked = {"permissions": list(needs)} if needs else {}
        opened = connection.call("session.open", {"token": token, "protocol": PROTOCOL, "client": "python", **asked})
        yield Scene(connection, opened["project"])
        connection.call("session.finish", {"label": label})
    except (ScriptError, LookupError, TypeError) as error:
        # The last line of the traceback is then the script's own.
        step = error.__traceback__
        while step and step.tb_next:
            if os.path.dirname(step.tb_next.tb_frame.f_code.co_filename) == os.path.dirname(__file__):
                step.tb_next = None
            step = step.tb_next
        raise
    finally:
        # Without session.finish, MacPoly drops the copy.
        connection.reader.close()
        connection.socket.close()
