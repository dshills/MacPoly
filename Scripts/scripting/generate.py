#!/usr/bin/env python3
"""Writes the Python and Go commands from Schemas/scripting-v1.json.

generate.py           write the files
generate.py --check   fail if they are not current

Another language needs one more function here and a small connection of its own.
"""
import json
import keyword
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
API = json.loads((ROOT / "Schemas/scripting-v1.json").read_text())
NOTE = "Written by Scripts/scripting/generate.py from Schemas/scripting-v1.json. Do not edit."


def words(name):
    """meshID -> mesh, id   iridescenceThicknessNM -> iridescence, thickness, nm"""
    return [w.lower() for w in re.findall(r"UVs|[A-Z]+(?![a-z])|[A-Z]?[a-z0-9]+", name)]


def snake(name):
    name = "_".join(words(name))
    return name + "_" if keyword.iskeyword(name) else name


def pascal(name):
    return "".join({"id": "ID", "ids": "IDs", "uv": "UV", "uvs": "UVs"}.get(w, w.capitalize()) for w in words(name))


def ordered(fields):
    return sorted(fields, key=lambda f: not f["required"])


# Python

PY = {"id": "str", "ids": "Sequence[str]", "text": "str", "texts": "Sequence[str]", "number": "float", "integer": "int",
      "integers": "Sequence[int]", "flag": "bool", "vector3": "Vector", "quaternion": "Quaternion", "color": "Color",
      "points": "Sequence[float]", "settings": "Mapping[str, Any]", "f64x3": "Sequence[float]", "f32x2": "Sequence[float]",
      "f32x4": "Sequence[float]", "u32": "Sequence[int]", "u32x2": "Sequence[int]"}


def py_type(field):
    if field["type"] == "choice":
        return "Literal[" + ", ".join(json.dumps(v) for v in field["values"]) + "]"
    return PY[field["type"]]


def py_parameters(fields):
    return [f"{snake(f['name'])}: {py_type(f)}" + ("" if f["required"] else " | None = None") for f in ordered(fields)]


def py_values(fields):
    return "{" + ", ".join(f'"{f["name"]}": {snake(f["name"])}' for f in fields) + "}"


def python():
    out = [f'"""{NOTE}"""', "from __future__ import annotations", "from typing import Any, Literal, Mapping, Sequence, Tuple", "",
           "Vector = Tuple[float, float, float]", "Quaternion = Tuple[float, float, float, float]",
           "Color = Tuple[float, float, float, float]", "",
           f"PROTOCOL = {API['protocol']}", f"PERMISSIONS = {tuple(API['permissions'])!r}",
           f"BATCH = {API['limits']['batchCommands']}", "",
           "# The buffer fields of each command, which travel as base64.",
           "BUFFERS = {"]
    for command in API["commands"]:
        for part in ("fields", "result"):
            buffers = {f["name"]: f["type"] for f in command[part] if re.match(r"[fu]\d", f["type"])}
            if buffers:
                out.append(f"    ({command['name']!r}, {part!r}): {buffers!r},")
    out += ["}", "", "", "class Commands:", '    """Every command by its own name. Each one returns the result as a dictionary."""', "",
            "    def command(self, op: str, **fields: Any) -> dict:", "        raise NotImplementedError", ""]
    for command in API["commands"]:
        fields = command["fields"]
        star = ", *" if fields else ""
        parameters = "".join(", " + p for p in py_parameters(fields))
        out += [f"    def {snake_command(command['name'])}(self{star}{parameters}) -> dict:",
                f'        """{command["summary"]}"""',
                f"        return self.command({command['name']!r}, **{py_values(fields)})", ""]
    out += ["", "class MeshOperations:",
            '    """Mesh operations. Name the part with faces, edges or vertices, or use target="result" for what the',
            '    last operation made. Without any of these, the operation works on the whole mesh."""', "",
            "    def edit(self, operation: str, settings: Mapping[str, Any], faces: Sequence[int] | None, edges: Sequence[int] | None,",
            "             vertices: Sequence[int] | None, target: str | None) -> dict:", "        raise NotImplementedError", ""]
    for operation in API["meshOperations"]:
        parts = {"face": ["faces"], "edge": ["edges"], "vertex": ["vertices"], "any": ["faces", "edges", "vertices"], "all": []}[operation["on"]]
        parameters = [p for p in py_parameters(operation["settings"])]
        required = [p for p in parameters if "= None" not in p]
        optional = [p for p in parameters if "= None" in p]
        keywords = optional + [f"{p}: Sequence[int] | None = None" for p in parts] + ([] if operation["on"] == "all" else ['target: Literal["all", "result"] | None = None'])
        signature = "".join(", " + p for p in required) + (", *, " + ", ".join(keywords) if keywords else "")
        passed = ", ".join(p if p in parts else "None" for p in ("faces", "edges", "vertices"))
        target = "None" if operation["on"] == "all" else "target"
        out += [f"    def {snake(operation['name'])}(self{signature}) -> dict:", f'        """{operation["summary"]}"""',
                f"        return self.edit({operation['name']!r}, {py_values(operation['settings'])}, {passed}, {target})", ""]
    out += ["", "class ModifierKinds:", '    """Adds modifiers. Settings that are left out use the values MacPoly starts with."""', "",
            "    def add(self, kind: str, settings: Mapping[str, Any], name: str | None) -> Any:", "        raise NotImplementedError", ""]
    for kind in API["modifiers"]:
        parameters = py_parameters(kind["settings"])
        required = "".join(", " + p for p in parameters if "= None" not in p)
        optional = "".join(", " + p for p in parameters if "= None" in p)
        out += [f"    def {snake(kind['name'])}(self{required}, *{optional}, name: str | None = None) -> Any:", f'        """{kind["summary"]}"""',
                f"        return self.add({kind['name']!r}, {py_values(kind['settings'])}, name)", ""]
    settings = API["materialSettings"]
    out += ["", f"MATERIAL_SETTINGS = {{", *[f"    {snake(f['name'])!r}: {f['name']!r}," for f in settings], "}", ""]
    return "\n".join(out)


def snake_command(name):
    return "_".join(snake(part) for part in name.split("."))


# Go

GO = {"id": "string", "ids": "[]string", "text": "string", "texts": "[]string", "number": "float64", "integer": "int", "integers": "[]int",
      "flag": "bool", "choice": "string", "vector3": "Vector", "quaternion": "Quaternion", "color": "Color", "points": "[]float64",
      "settings": "any", "record": "map[string]any", "records": "[]map[string]any", "f64x3": "Float64s", "f32x2": "Float32s",
      "f32x4": "Float32s", "u32": "Uint32s", "u32x2": "Uint32s"}


def go_struct(name, comment, fields):
    lines = [f"// {name} {comment}", f"type {name} struct {{"]
    for field in fields:
        kind = GO[field["type"]]
        optional = not field["required"]
        if optional and not kind.startswith(("[]", "map", "any", "Float", "Uint")):
            kind = "*" + kind
        note = f" // {', '.join(field['values'])}" if field["type"] == "choice" and len(field["values"]) <= 8 else ""
        lines.append(f'\t{pascal(field["name"])} {kind} `json:"{field["name"]}{",omitempty" if optional else ""}"`{note}')
    return lines + ["}", ""]


def go():
    out = [f"// {NOTE.replace(' Do not edit.', '')}", "// Code generated by generate.py. DO NOT EDIT.", "", "package macpoly", "",
           f"const protocol = {API['protocol']}", "", "// What a script can ask for.", "const ("]
    for name in API["permissions"]:
        thing, verb = name.split(".")
        out.append(f'\t{verb.capitalize()}{pascal(thing)} Permission = "{name}"')
    out += [")", ""]
    for command in API["commands"]:
        name = "".join(pascal(p) for p in command["name"].split("."))
        parameters, call = "", "struct{}{}"
        if command["fields"]:
            out += go_struct(name + "Fields", f"are the fields of {command['name']}.", command["fields"])
            parameters, call = f"fields {name}Fields", "fields"
        if command["result"]:
            out += go_struct(name + "Result", f"is what {command['name']} returns.", command["result"])
            out += [f"// {name}: {command['summary']}", f"func (s *Scene) {name}({parameters}) ({name}Result, error) {{",
                    f"\tvar result {name}Result", f'\terr := s.Command("{command["name"]}", {call}, &result)', "\treturn result, err", "}", ""]
        else:
            out += [f"// {name}: {command['summary']}", f"func (s *Scene) {name}({parameters}) error {{",
                    f'\treturn s.Command("{command["name"]}", {call}, nil)', "}", ""]
    for operation in API["meshOperations"]:
        name = pascal(operation["name"])
        out += go_struct(name, f"is a mesh operation for Object.Edit. {operation['summary']}", operation["settings"])
        out += [f'func ({name}) operation() string {{ return "{operation["name"]}" }}', ""]
    for kind in API["modifiers"]:
        name = pascal(kind["name"]) + "Modifier"
        out += go_struct(name, f"is for Object.AddModifier. {kind['summary']}", kind["settings"])
        out += [f'func ({name}) modifier() string {{ return "{kind["name"]}" }}', ""]
    out += go_struct("MaterialSettings", "describe a surface. Settings that are left out keep their values.", API["materialSettings"])
    text = "\n".join(out)
    if shutil.which("gofmt") is None:
        sys.exit("gofmt is needed to write the Go file. It comes with Go.")
    return subprocess.run(["gofmt"], input=text, capture_output=True, text=True, check=True).stdout


FILES = {"Scripts/Python/macpoly/_commands.py": python, "Scripts/Go/commands.go": go}


def main():
    stale = []
    for path, make in FILES.items():
        text, file = make(), ROOT / path
        if file.exists() and file.read_text() == text:
            continue
        stale.append(path)
        if "--check" not in sys.argv:
            file.write_text(text)
    if stale and "--check" in sys.argv:
        sys.exit("Not current: " + ", ".join(stale) + ". Run Scripts/scripting/generate.py.")
    print("wrote " + ", ".join(stale) if stale else "all current")


if __name__ == "__main__":
    main()
