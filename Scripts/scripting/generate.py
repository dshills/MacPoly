#!/usr/bin/env python3
"""Writes the commands and tools of every language from Schemas/scripting-v1.json and Schemas/tools-v1.json.

generate.py           write the files
generate.py --check   fail if they are not current

Another language needs one more function here and a small connection of its own.
The C++ library is a layer on the C one.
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
    if name == "workerIDs":
        return ["worker", "ids"]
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
      "points": "Sequence[float]", "settings": "Mapping[str, Any]", "records": "Sequence[Mapping[str, Any]]", "f64x3": "Sequence[float]", "f32x2": "Sequence[float]",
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
    out = [f'"""{NOTE}"""', "from __future__ import annotations", "from typing import Any, Literal, Mapping, Sequence, Tuple, Union", "",
           "Vector = Tuple[float, float, float]", "Quaternion = Tuple[float, float, float, float]",
           "Color = Union[Tuple[float, float, float], Tuple[float, float, float, float]]", "",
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
            '    """Mesh operations. Say the part in words, such as part="top rim", name it with faces, edges or vertices, or use target="result" for what the',
            '    last operation made. Without any of these, the operation works on the whole mesh."""', "",
            "    def edit(self, operation: str, settings: Mapping[str, Any], faces: Sequence[int] | None, edges: Sequence[int] | None,",
            "             vertices: Sequence[int] | None, target: str | None, part: str | None = None) -> dict:", "        raise NotImplementedError", ""]
    for operation in API["meshOperations"]:
        parts = {"face": ["faces"], "edge": ["edges"], "vertex": ["vertices"], "any": ["faces", "edges", "vertices"], "all": []}[operation["on"]]
        parameters = [p for p in py_parameters(operation["settings"])]
        required = [p for p in parameters if "= None" not in p]
        optional = [p for p in parameters if "= None" in p]
        keywords = optional + [f"{p}: Sequence[int] | None = None" for p in parts] + ([] if operation["on"] == "all" else ['target: Literal["all", "result"] | None = None', "part: str | None = None"])
        signature = "".join(", " + p for p in required) + (", *, " + ", ".join(keywords) if keywords else "")
        passed = ", ".join(p if p in parts else "None" for p in ("faces", "edges", "vertices"))
        target = "None" if operation["on"] == "all" else "target"
        out += [f"    def {snake(operation['name'])}(self{signature}) -> dict:", f'        """{operation["summary"]}"""',
                f"        return self.edit({operation['name']!r}, {py_values(operation['settings'])}, {passed}, {target}{'' if operation['on'] == 'all' else ', part'})", ""]
    out += ["", "class ModifierKinds:", '    """Adds modifiers. Settings that are left out use the values MacPoly starts with."""', "",
            "    def add(self, kind: str, settings: Mapping[str, Any], name: str | None) -> Any:", "        raise NotImplementedError", ""]
    for kind in API["modifiers"]:
        parameters = py_parameters(kind["settings"])
        required = "".join(", " + p for p in parameters if "= None" not in p)
        optional = "".join(", " + p for p in parameters if "= None" in p)
        out += [f"    def {snake(kind['name'])}(self{required}, *{optional}, name: str | None = None) -> Any:", f'        """{kind["summary"]}"""',
                f"        return self.add({kind['name']!r}, {py_values(kind['settings'])}, name)", ""]
    for kind in ("material", "light", "camera"):
        out += ["", f"{kind.upper()}_SETTINGS = {{", *[f"    {snake(f['name'])!r}: {f['name']!r}," for f in API[kind + "Settings"]], "}", ""]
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
    for name, fields in SETTINGS.items():
        out += go_struct(pascal(name), "can leave out settings, which then keep their values.", fields)
    out += go_model()
    return gofmt("\n".join(out))


def gofmt(text):
    if shutil.which("gofmt") is None:
        sys.exit("gofmt is needed to write the Go files. It comes with Go.")
    return subprocess.run(["gofmt"], input=text, capture_output=True, text=True, check=True).stdout


# The same model in every language

COMMANDS = {c["name"]: c for c in API["commands"]}
CONCEPTS = {c["name"]: c for c in API["model"]["concepts"]}
SETTINGS = {name: API[name] for name in ("materialSettings", "textureSettings", "lightSettings", "cameraSettings")}
PLACE = API["model"]["values"]["place"]


def fields_of(command):
    return {f["name"]: f for f in COMMANDS[command]["fields"]}


def arguments(method):
    """The bindings a script fills in, each with the field it goes to."""
    fields = fields_of(method["command"])
    return [{**b, "of": fields.get(b["field"])} for b in method["bindings"] if b["from"] in ("argument", "value")]


def listed():
    """The concepts that lists return together with a name."""
    kinds = {m["returns"]["type"]: 0 for c in CONCEPTS.values() for m in c["methods"] if m.get("returns", {}).get("kind") in ("pages", "list", "named")}
    return list(kinds)


GO_SELF = {"scene": ("s *Scene", "s", None, None), "object": ("o Object", "o.scene", "o.ID", None),
           "mesh": ("m Mesh", "m.object.scene", None, "m.object.ID"), "modifier": ("m Modifier", "m.object.scene", "m.ID", "m.object.ID"),
           "material": ("m Material", "m.scene", "m.ID", None), "collection": ("c Collection", "c.scene", "c.ID", None)}


def go_method(concept, method):
    receiver, scene, own, owner = GO_SELF[concept]
    command, fields = COMMANDS[method["command"]], fields_of(method["command"])
    reply = method.get("returns", {"kind": "none"})
    before, literal, parameters = [], [], []
    for b in method["bindings"]:
        if b["from"] == "value":
            parameters.append(f"{b['field']} {pascal(b['field'])}")
            if b["field"] == "place":
                literal += [f"{pascal(field)}: place.{pascal(name)}" for name, field in PLACE.items()]
            else:
                before.append("positions, counts, indices := geometry.pack()")
                literal += ["Positions: positions", "Counts: counts", "Indices: indices"]
            continue
        field = fields[b["field"]]
        if b["from"] == "argument":
            name, kind = b["argument"], b.get("type")
            if kind in CONCEPTS and b.get("list"):
                parameters.append(f"{name} ...{pascal(kind)}")
                before += [f"ids := make([]string, len({name}))", f"for i, item := range {name} {{", "ids[i] = item.ID", "}"]
                value = "ids"
            elif kind in CONCEPTS:
                parameters.append(f"{name} {pascal(kind)}")
                value = f"{name}.ID"
            elif kind:
                parameters.append(f"{name} {pascal(kind)}")
                value = name
            else:
                parameters.append(f"{name} {GO[field['type']]}")
                value = name
        else:
            value = {"self": own, "owner": owner, "new": "NewID()"}[b["from"]]
            if b.get("list"):
                value = f"[]string{{{value}}}"
        if not field["required"] and field["type"] in ("id", "text", "choice", "number", "integer", "flag", "vector3"):
            value = "&" + value
        literal.append(f"{pascal(field['name'])}: {value}")
    call = "".join(pascal(p) for p in command["name"].split("."))
    fields_literal = f"{call}Fields{{{', '.join(literal)}}}" if fields else ""

    def make(kind, id):
        inside = {"object": f"{id}, {scene}", "material": f"{id}, {scene}", "collection": f"{id}, {scene}", "modifier": f"{id}, {'o' if concept == 'object' else 'object'}"}[kind]
        return f"{pascal(kind)}{{{inside}}}"

    kind, result = reply["kind"], "error"
    if kind == "none":
        body = [f"_, err := {scene}.{call}({fields_literal})", "return err"] if command["result"] else [f"return {scene}.{call}({fields_literal})"]
    elif kind == "result":
        result, body = f"({call}Result, error)", [f"return {scene}.{call}({fields_literal})"]
    elif kind == "new":
        result = f"({pascal(reply['type'])}, error)"
        body = [f"made := {make(reply['type'], 'NewID()')}", f"_, err := {scene}.{call}({fields_literal.replace('NewID()', 'made.ID', 1)})", "return made, err"]
    elif kind == "ids":
        result = f"([]{pascal(reply['type'])}, error)"
        body = [f"result, err := {scene}.{call}({fields_literal})", f"items := make([]{pascal(reply['type'])}, len(result.{pascal(reply['field'])}))",
                f"for i, id := range result.{pascal(reply['field'])} {{", f"items[i] = {make(reply['type'], 'id')}", "}", "return items, err"]
    elif kind == "value":
        result = "(Geometry, error)"
        body = [f"result, err := {scene}.{call}({fields_literal})", "if err != nil {", "return Geometry{}, err", "}", "return unpackGeometry(result), nil"]
    else:
        name = "Named" + pascal(reply["type"])
        maker = f"func(id, name string) {name} {{ return {name}{{{make(reply['type'], 'id')}, name}} }}"
        if kind == "list":
            result = f"([]{name}, error)"
            body = [f"result, err := {scene}.{call}({fields_literal})", f"return named(result.{pascal(reply['field'])}, {maker}), err"]
        else:
            body = [f"items, err := pages(func(offset int) (int, []map[string]any, error) {{",
                    f"page, err := {scene}.{call}({call}Fields{{Offset: &offset, Count: Set(pageSize)}})", f"return page.Total, page.{pascal(reply['field'])}, err", f"}}, {maker})"]
            if kind == "pages":
                result, body = f"([]{name}, error)", body + ["return items, err"]
            else:
                parameters.append("name string")
                result = f"({pascal(reply['type'])}, error)"
                body += ["if err != nil {", f"return {pascal(reply['type'])}{{}}, err", "}", f"var found []{pascal(reply['type'])}", "for _, item := range items {",
                         "if item.Name == name {", f"found = append(found, item.{pascal(reply['type'])})", "}", "}",
                         "if len(found) != 1 {", f'return {pascal(reply["type"])}{{}}, wrongCount("{reply["type"]}s", name, found, func(item {pascal(reply["type"])}) string {{ return item.ID }})', "}", "return found[0], nil"]
    return [f"// {pascal(method['name'])}: {method['summary']}", f"func ({receiver}) {pascal(method['name'])}({', '.join(parameters)}) {result} {{", *before, *body, "}", ""]


def go_model():
    out = []
    for name, concept in CONCEPTS.items():
        if name != "scene":
            inside = (["\tID string"] if concept["hasID"] else []) + ["\tscene *Scene" if concept.get("owner") == "scene" else "\tobject Object"]
            out += [f"// {pascal(name)}: {concept['summary']}", f"type {pascal(name)} struct {{", *inside, "}", ""]
        if concept.get("owner") and not concept["hasID"]:
            out += [f"// {pascal(name)}: {concept['summary']}", f"func (o Object) {pascal(name)}() {pascal(name)} {{ return {pascal(name)}{{o}} }}", ""]
        for method in concept["methods"]:
            out += go_method(name, method)
    for name in listed():
        out += [f"// Named{pascal(name)} is one from a list, with its name.", f"type Named{pascal(name)} struct {{", f"\t{pascal(name)}", "\tName string", "}", ""]
    for operation in API["meshOperations"]:
        name, whole = pascal(operation["name"]), operation["on"] == "all"
        parameters = ([] if whole else ["parts Parts"]) + ([f"settings {name}Settings"] if operation["settings"] else [])
        if operation["settings"]:
            out += go_struct(name + "Settings", f"are for Mesh.{name}.", operation["settings"])
        out += [f"// {name}: {operation['summary']}", f"func (m Mesh) {name}({', '.join(parameters)}) error {{",
                f'\treturn m.edit({"Parts{}" if whole else "parts"}, "{operation["name"]}", {"settings" if operation["settings"] else "nil"})', "}", ""]
    for kind in API["modifiers"]:
        name = pascal(kind["name"])
        out += go_struct(name + "Modifier", f"is for Object.Add{name}. Settings that are left out use the values MacPoly starts with.", kind["settings"])
        out += [f"// Add{name} adds a modifier after the others. {kind['summary']}", f"func (o Object) Add{name}(settings {name}Modifier) (Modifier, error) {{",
                f'\treturn o.addModifier("{kind["name"]}", settings)', "}", ""]
    return out


# C

C = {"id": "const char *", "ids": "mp_texts ", "text": "const char *", "texts": "mp_texts ", "choice": "const char *", "number": "mp_number ",
     "integer": "mp_integer ", "flag": "mp_flag ", "integers": "mp_integers ", "vector3": "mp_vector ", "quaternion": "mp_quaternion ",
     "color": "mp_color ", "points": "mp_doubles ", "settings": "const char *", "record": "const mp_json *", "records": "const mp_json *",
     "f64x3": "mp_doubles ", "f32x2": "mp_floats ", "f32x4": "mp_floats ", "u32": "mp_uints ", "u32x2": "mp_uints "}
C_PLAIN = {"number": "double ", "integer": "long ", "flag": "bool "}
C_PARTS = {"vector3": "xyz", "quaternion": "xyzw", "color": ("red", "green", "blue", "opacity")}
C_ITEM = {"mp_doubles ": "double", "mp_floats ": "float", "mp_uints ": "uint32_t"}


def choices(field):
    return ", ".join(field["values"]) if field["type"] == "choice" and len(field["values"]) <= 8 else ""


def permission_names():
    return [("_".join(reversed(name.split("."))).upper(), name) for name in API["permissions"]]


def c_struct(name, fields, result=False):
    out = ["typedef struct {"]
    for field in fields:
        kind = C_PLAIN.get(field["type"], C[field["type"]]) if field["required"] else C[field["type"]]
        # A script writes a list of records as JSON text and reads one as parsed JSON.
        text = field["type"] == "records" and not result
        kind = "const char *" if text else kind
        notes = [choices(field)] if choices(field) else []
        if field["type"] == "settings" or text:
            notes.append("JSON")
        if not field["required"]:
            notes.append("optional")
        out.append(f"    {kind}{snake(field['name'])};" + (f" /* {', '.join(notes)} */" if notes else ""))
    return out + [f"}} {name};"]


def c_put(field, holder):
    kind, key, value, needed = field["type"], field["name"], f"{holder}.{snake(field['name'])}", field["required"]
    flag = "true" if needed else "false"
    if kind in C_PARTS:
        parts = ", ".join(f"{value}.{p}" for p in C_PARTS[kind])
        put = f'mp_put_numbers(&w, "{key}", (double[]){{{parts}}}, {len(C_PARTS[kind])});'
        return put if needed else f"if ({value}.set) {put}"
    if kind in C_PLAIN:
        call = {"number": "double", "integer": "long", "flag": "bool"}[kind]
        return f'mp_put_{call}(&w, "{key}", {value});' if needed else f'if ({value}.set) mp_put_{call}(&w, "{key}", {value}.value);'
    if kind in ("settings", "records"):
        return f'mp_put_json(&w, "{key}", {value});'
    if kind == "points":
        put = f'mp_put_numbers(&w, "{key}", {value}.items, {value}.count);'
        return put if needed else f"if ({value}.items) {put}"
    if C[kind] in C_ITEM:
        return f'mp_put_buffer(&w, "{key}", {value}.items, {value}.count * sizeof({C_ITEM[C[kind]]}), {flag});'
    return f'mp_put_{ {"ids": "texts", "texts": "texts", "integers": "integers"}.get(kind, "text")}(&w, "{key}", {value}, {flag});'


def c_take(field):
    kind, name = field["type"], snake(field["name"])
    value = f'mp_get(reply, "{field["name"]}")'
    if kind in ("id", "text", "choice"):
        return f"    result.{name} = mp_text({value});"
    if kind in ("ids", "texts"):
        return f"    result.{name} = mp_take_texts(scene, {value});"
    if kind in ("record", "records"):
        return f"    result.{name} = {value};"
    if kind in C_PLAIN and not field["required"]:
        # What the reply may leave out says whether it came.
        read = f"{value}->flag" if kind == "flag" else f"({C_PLAIN[kind].strip()})mp_value({value})"
        return f"    if ({value}) {{ result.{name}.value = {read}; result.{name}.set = true; }}"
    if kind == "flag":
        return f"    result.{name} = {value} && {value}->flag;"
    if kind in ("number", "integer"):
        return f"    result.{name} = ({C_PLAIN[kind].strip()})mp_value({value});"
    if kind in ("vector3", "quaternion"):
        return f"    result.{name} = mp_take_{'vector' if kind == 'vector3' else 'quaternion'}({value});"
    item = C_ITEM[C[kind]]
    return f"    result.{name}.items = mp_take_buffer(scene, {value}, sizeof({item}), &result.{name}.count);"


def c_function(command):
    """The signature, the type of the fields and the type of the result."""
    name = snake_command(command["name"])
    fields = f"mp_{name}_fields" if command["fields"] else None
    result = f"mp_{name}_result" if command["result"] else None
    return f"{result or 'void'} mp_cmd_{name}(mp_scene *scene" + (f", {fields} fields" if fields else "") + ")", fields, result


def c_edit(operation):
    name = snake(operation["name"])
    settings = f"mp_{name}_settings" if operation["settings"] else None
    whole = operation["on"] == "all"
    return f"void mp_{name}(mp_object object" + ("" if whole else ", mp_parts parts") + (f", {settings} settings" if settings else "") + ")", settings, whole


def c_modifier(kind):
    """The signature and the type of the settings. Standard C has no empty struct, so a modifier without settings takes none."""
    name = snake(kind["name"])
    settings = f"mp_{name}_modifier" if kind["settings"] else None
    return f"mp_modifier mp_add_{name}(mp_object object" + (f", {settings} settings" if settings else "") + ")", settings


def c_header():
    out = [f"/* {NOTE} */", "#ifndef MACPOLY_COMMANDS_H", "#define MACPOLY_COMMANDS_H", "", "#ifdef __cplusplus", 'extern "C" {', "#endif", "",
           f"#define MP_PROTOCOL {API['protocol']}", f"#define MP_BATCH {API['limits']['batchCommands']} /* The most steps of one mp_batch. */", "",
           "/* What a script can ask for. */", "enum {"]
    out += [f"    MP_{name} = 1 << {i}," for i, (name, _) in enumerate(permission_names())] + ["};", ""]
    out += ["/* Mesh operations. */", ""]
    for operation in API["meshOperations"]:
        signature, settings, _ = c_edit(operation)
        out += c_struct(settings, operation["settings"]) if settings else []
        out += [f"/* {operation['summary']} */", signature + ";", ""]
    out += ["/* Modifiers. Settings that are left out use the values MacPoly starts with. */", ""]
    for kind in API["modifiers"]:
        signature, settings = c_modifier(kind)
        out += c_struct(settings, kind["settings"]) if settings else []
        out += [f"/* {kind['summary']} */", signature + ";", ""]
    out += ["/* Materials. Settings that are left out keep their values. */", *c_struct("mp_material_settings", API["materialSettings"]),
            "mp_material mp_add_material(mp_scene *scene, const char *name, mp_material_settings settings);",
            "void mp_change_material(mp_material material, mp_material_settings settings);", "",
            "/* Lights and cameras are objects. They look at the middle of the scene until mp_look_at points them elsewhere.",
            "   A light is directional, point, spot or area. Pictures use the newest camera. */",
            *c_struct("mp_texture_settings", API["textureSettings"]), *c_struct("mp_light_settings", API["lightSettings"]), *c_struct("mp_camera_settings", API["cameraSettings"]),
            "mp_object mp_add_light(mp_scene *scene, const char *name, const char *kind, mp_light_settings settings);",
            "mp_object mp_add_camera(mp_scene *scene, const char *name, mp_camera_settings settings);",
            "/* Uses an image of the project as a texture. */",
            "void mp_set_texture(mp_material material, const char *channel, const char *image_id, mp_texture_settings settings);",
            "void mp_change_light(mp_object light, mp_light_settings settings);", "void mp_change_camera(mp_object camera, mp_camera_settings settings);", "",
            "/* Every command by its own name. */", ""]
    for command in API["commands"]:
        signature, fields, result = c_function(command)
        out += c_struct(fields, command["fields"]) if fields else []
        out += c_struct(result, command["result"], result=True) if result else []
        out += [f"/* {command['summary']} */", signature + ";", ""]
    return "\n".join(out + ["#ifdef __cplusplus", "}", "#endif", "#endif", ""])


def c_source():
    names = permission_names()
    out = [f"/* {NOTE} */", '#include "macpoly_private.h"', "",
           "const char *const mp_permission_names[] = {" + ", ".join(json.dumps(n) for _, n in names) + "};",
           f"const size_t mp_permission_count = {len(names)};", ""]
    for command in API["commands"]:
        signature, fields, result = c_function(command)
        out += [signature + " {"]
        if result:
            out.append(f"    {result} result = {{0}};")
        out += [f"    if (mp_failed(scene)) return{' result' if result else ''};", "    mp_writer w = mp_begin(scene);"]
        out += ["    " + c_put(f, "fields") for f in command["fields"]]
        call = f'mp_command(scene, "{command["name"]}", mp_end(&w));'
        out += [f"    const mp_json *reply = {call}", "    if (!reply) return result;", *[c_take(f) for f in command["result"]], "    return result;"] if result else ["    " + call]
        out += ["}", ""]

    def settings_json(fields):
        return ["    mp_writer w = mp_begin(scene);", *["    " + c_put(f, "settings") for f in fields]]

    out += ["static void edit(mp_object object, mp_parts parts, const char *operation, const char *settings) {",
            "    mp_cmd_mesh_edit(object.scene, (mp_mesh_edit_fields){.id = object.id, .operation = operation, .vertices = parts.vertices, .edges = parts.edges,",
            "        .faces = parts.faces, .target = parts.target, .part = parts.part, .settings = settings});", "}", ""]
    for operation in API["meshOperations"]:
        signature, settings, whole = c_edit(operation)
        out += [signature + " {"]
        if settings:
            out += ["    mp_scene *scene = object.scene;", "    if (mp_failed(scene)) return;", *settings_json(operation["settings"])]
        out += [f'    edit(object, {"(mp_parts){0}" if whole else "parts"}, "{operation["name"]}", {"mp_end(&w)" if settings else "NULL"});', "}", ""]
    out += ["static mp_modifier modifier(mp_object object, const char *kind, const char *settings) {",
            "    mp_modifier made = {.object = object};", "    mp_new_id(made.id);",
            "    mp_cmd_modifier_add(object.scene, (mp_modifier_add_fields){.id = object.id, .modifier_id = made.id, .kind = kind, .settings = settings});",
            "    return made;", "}", ""]
    for kind in API["modifiers"]:
        out += [c_modifier(kind)[0] + " {", "    mp_scene *scene = object.scene;",
                *settings_json(kind["settings"]), f'    return modifier(object, "{kind["name"]}", mp_end(&w));', "}", ""]
    out += ["static const char *surface(mp_scene *scene, mp_material_settings settings) {", *settings_json(API["materialSettings"]), "    return mp_end(&w);", "}", "",
            "mp_material mp_add_material(mp_scene *scene, const char *name, mp_material_settings settings) {",
            "    mp_material made = {.scene = scene};", "    mp_new_id(made.id);",
            "    mp_cmd_material_add(scene, (mp_material_add_fields){.material_id = made.id, .name = name, .settings = surface(scene, settings)});",
            "    return made;", "}", "", "void mp_change_material(mp_material material, mp_material_settings settings) {",
            "    mp_cmd_material_set(material.scene, (mp_material_set_fields){.material_id = material.id, .settings = surface(material.scene, settings)});", "}", ""]
    out += ["void mp_set_texture(mp_material material, const char *channel, const char *image_id, mp_texture_settings settings) {", "    mp_scene *scene = material.scene;",
            *settings_json(API["textureSettings"]),
            "    mp_cmd_material_texture(scene, (mp_material_texture_fields){.material_id = material.id, .channel = channel, .image_id = image_id, .settings = mp_end(&w)});", "}", ""]
    for kind, extra, passed in (("light", ", const char *kind", ".kind = kind, "), ("camera", "", "")):
        out += [f"static const char *{kind}_text(mp_scene *scene, mp_{kind}_settings settings) {{", *settings_json(API[kind + "Settings"]), "    return mp_end(&w);", "}", "",
                f"mp_object mp_add_{kind}(mp_scene *scene, const char *name{extra}, mp_{kind}_settings settings) {{",
                "    mp_object made = {.scene = scene};", "    mp_new_id(made.id);",
                f"    mp_cmd_{kind}_add(scene, (mp_{kind}_add_fields){{.id = made.id, .name = name, {passed}.settings = {kind}_text(scene, settings)}});",
                "    return made;", "}", "", f"void mp_change_{kind}(mp_object {kind}, mp_{kind}_settings settings) {{",
                f"    mp_cmd_{kind}_set({kind}.scene, (mp_{kind}_set_fields){{.id = {kind}.id, .settings = {kind}_text({kind}.scene, settings)}});", "}", ""]
    return "\n".join(out)


# C++

CPP_WORDS = {"delete", "union", "operator", "switch", "default"}


def cpp_name(name):
    return snake(name) + ("_" if snake(name) in CPP_WORDS else "")


def cpp():
    out = [f"// {NOTE}", "// Part of macpoly.hpp.", "#pragma once", ""]
    out += ["// What a script can ask for. Join them with |."]
    for name, permission in permission_names():
        verb, thing = name.split("_", 1)
        out.append(f"inline constexpr unsigned {verb.capitalize()}{pascal(permission.split('.')[0])} = MP_{name};")
    out += ["", "// Every command by its own name.", "class Commands {", "public:", "    mp_scene *raw = nullptr;", ""]
    for command in API["commands"]:
        _, fields, result = c_function(command)
        name = snake_command(command["name"])
        call = f"mp_cmd_{name}(raw{', fields' if fields else ''})"
        body = f"auto result = {call}; check(raw); return result;" if result else f"{call}; check(raw);"
        out += [f"    /// {command['summary']}", f"    {result or 'void'} {name}({fields + ' fields' if fields else ''}) const {{ {body} }}"]
    out += ["};", "", "/// A live change to an object's shape.", "struct Modifier {", "    mp_modifier raw;", "    std::string id() const { return raw.id; }",
            "    void rename(const std::string &name) const { mp_rename_modifier(raw, name.c_str()); check(raw.object.scene); }",
            "    /// Turns it on or off.", "    void enable(bool enabled = true) const { mp_enable_modifier(raw, enabled); check(raw.object.scene); }",
            "    /// Moves it to another place in the list, from 0.", "    void move(int index) const { mp_move_modifier(raw, index); check(raw.object.scene); }",
            "    /// Makes it, and those above it, part of the mesh.", "    void apply() const { mp_apply_modifier(raw); check(raw.object.scene); }",
            "    void remove() const { mp_remove_modifier(raw); check(raw.object.scene); }", "};", "",
            "// Mesh operations and modifiers.", "class Shape {", "public:", "    mp_object raw;", ""]
    for operation in API["meshOperations"]:
        _, settings, whole = c_edit(operation)
        optional = settings and not any(f["required"] for f in operation["settings"])
        parameters = ([] if whole else ["mp_parts parts"]) + ([f"{settings} settings" + (" = {}" if optional else "")] if settings else [])
        passed = ", ".join(["raw"] + ([] if whole else ["parts"]) + (["settings"] if settings else []))
        out += [f"    /// {operation['summary']}", f"    void {cpp_name(operation['name'])}({', '.join(parameters)}) const {{ mp_{snake(operation['name'])}({passed}); check(raw.scene); }}"]
    out.append("")
    for kind in API["modifiers"]:
        name = snake(kind["name"])
        _, settings = c_modifier(kind)
        parameter = settings + " settings" + ("" if any(f["required"] for f in kind["settings"]) else " = {}") if settings else ""
        passed = "raw, settings" if settings else "raw"
        out += [f"    /// {kind['summary']}", f"    Modifier add_{name}({parameter}) const {{ Modifier made{{mp_add_{name}({passed})}}; check(raw.scene); return made; }}"]
    return "\n".join(out + ["};", ""])


# Rust

RUST = {"id": "&'a str", "ids": "&'a [&'a str]", "text": "&'a str", "texts": "&'a [&'a str]", "choice": "&'a str", "number": "f64", "integer": "i64",
        "integers": "&'a [usize]", "flag": "bool", "vector3": "Vector", "quaternion": "Quaternion", "color": "Color", "points": "&'a [f64]",
        "settings": "&'a dyn Fields", "records": "&'a [Json]", "f64x3": "Buffer<'a>", "f32x2": "&'a [f32]", "f32x4": "&'a [f32]", "u32": "&'a [u32]", "u32x2": "&'a [u32]"}
RUST_RESULT = {"id": "String", "ids": "Vec<String>", "text": "String", "choice": "String", "texts": "Vec<String>", "number": "f64", "integer": "i64", "flag": "bool",
               "vector3": "Vector", "quaternion": "Quaternion", "record": "Json", "records": "Vec<Json>", "f64x3": "Vec<f64>", "f32x2": "Vec<f32>",
               "f32x4": "Vec<f32>", "u32": "Vec<u32>", "u32x2": "Vec<u32>"}


def rust_borrows(fields):
    return "<'a>" if any("'a" in RUST[f["type"]] for f in fields) else ""


def rust_struct(name, comment, fields):
    life = rust_borrows(fields)
    # A reference to settings has no default value.
    plain = all(f["type"] != "settings" or not f["required"] for f in fields)
    out = [f"/// {comment}", f"#[derive(Clone, Copy{', Default' if plain else ''})]", f"pub struct {name}{life} {{"]
    for field in fields:
        kind = RUST[field["type"]]
        if choices(field):
            out.append(f"    /// {choices(field)}")
        out.append(f"    pub {snake(field['name'])}: {kind if field['required'] else f'Option<{kind}>'},")
    out += ["}", "", f"impl Fields for {name}{life.replace(chr(39) + 'a', chr(39) + '_')} {{", f"    fn write(&self, {'out' if fields else '_'}: &mut Writer) {{"]
    out += [f'        out.{"field" if f["required"] else "optional"}("{f["name"]}", &self.{snake(f["name"])});' for f in fields]
    return out + ["    }", "}", ""]


def rust():
    out = [f"// {NOTE}", "", "use crate::*;", "", f"pub(crate) const PROTOCOL: i64 = {API['protocol']};",
           "/// The most steps of one batch.", f"pub const BATCH: usize = {API['limits']['batchCommands']};", "",
           "/// Something a script can ask for. Ask only for what it needs.", "#[derive(Clone, Copy, Debug, PartialEq, Eq)]", "pub enum Permission {"]
    names = [("".join(w.capitalize() for w in reversed(p.split("."))), p) for p in API["permissions"]]
    out += [f"    {n}," for n, _ in names] + ["}", "", "impl Permission {", "    pub fn name(self) -> &'static str {", "        match self {"]
    out += [f'            Permission::{n} => "{p}",' for n, p in names] + ["        }", "    }", "}", ""]
    methods = []
    for command in API["commands"]:
        name = "".join(pascal(p) for p in command["name"].split("."))
        if command["fields"]:
            out += rust_struct(name + "Fields", f"The fields of {command['name']}.", command["fields"])
        if command["result"]:
            out += [f"/// What {command['name']} returns.", "#[derive(Clone, Debug)]", f"pub struct {name}Result {{"]
            for f in command["result"]:
                kind = RUST_RESULT[f["type"]]
                out.append(f"    pub {snake(f['name'])}: {kind if f['required'] else f'Option<{kind}>'},")
            out += ["}", "", f"impl FromJson for {name}Result {{", "    fn from_json(json: &Json) -> Option<Self> {", f"        Some({name}Result {{"]
            out += [f'            {snake(f["name"])}: {"needed" if f["required"] else "maybe"}(json, "{f["name"]}")?,' for f in command["result"]]
            out += ["        })", "    }", "}", ""]
        parameter, passed = (f", fields: {name}Fields", "&fields") if command["fields"] else ("", "&NoFields")
        methods += [f"    /// {command['summary']}", f"    pub fn {snake_command(command['name'])}(&self{parameter}) -> Result<{name + 'Result' if command['result'] else '()'}> {{"]
        methods += [f'        self.command("{command["name"]}", {passed}){"" if command["result"] else ".map(|_: Json| ())"}', "    }", ""]
    out += ["/// Every command by its own name.", "impl Scene {", *methods[:-1], "}", ""]
    for group, suffix, trait, method in (("meshOperations", "", "MeshOperation", "Object::edit"), ("modifiers", "Modifier", "ModifierKind", "Object::add_modifier")):
        for item in API[group]:
            name = pascal(item["name"]) + suffix
            out += rust_struct(name, f"For `{method}`. {item['summary']}", item["settings"])
            life = rust_borrows(item["settings"]).replace("'a", "'_")
            out += [f"impl {trait} for {name}{life} {{", "    fn name(&self) -> &'static str {", f'        "{item["name"]}"', "    }", "}", ""]
    out += rust_struct("MaterialSettings", "Describes a surface. Settings that are left out keep their values.", API["materialSettings"])
    out += rust_struct("TextureSettings", "Describes how a texture lies on a surface.", API["textureSettings"])
    out += rust_struct("LightSettings", "Describes a light. Settings that are left out keep their values.", API["lightSettings"])
    out += rust_struct("CameraSettings", "Describes a camera. Settings that are left out keep their values.", API["cameraSettings"])
    return rustfmt("\n".join(out))


def rustfmt(text):
    if shutil.which("rustfmt") is None:
        sys.exit("rustfmt is needed to write the Rust files. It comes with Rust.")
    return subprocess.run(["rustfmt", "--edition", "2021", "--config", "max_width=140"], input=text, capture_output=True, text=True, check=True).stdout


# TypeScript

TS = {"id": "string", "ids": "readonly string[]", "text": "string", "texts": "readonly string[]", "number": "number", "integer": "number",
      "integers": "readonly number[]", "flag": "boolean", "vector3": "Vector", "quaternion": "Quaternion", "color": "Color",
      "points": "readonly number[]", "settings": "object", "record": "Json", "records": "Json[]", "f64x3": "Float64Array", "f32x2": "Float32Array",
      "f32x4": "Float32Array", "u32": "Uint32Array", "u32x2": "Uint32Array"}


def camel(name):
    return name[0].lower() + name[1:]


def ts_type(field):
    return " | ".join(json.dumps(v) for v in field["values"]) if field["type"] == "choice" else TS[field["type"]]


def ts_interface(name, comment, fields, result=False):
    # A script never changes a result in place, and lists it reads are its own.
    kinds = [(f["name"], ts_type(f).replace("readonly ", "") if result else ts_type(f), f["required"]) for f in fields]
    return [f"/** {comment} */", f"export interface {name} {{", *[f"  {n}{'' if r else '?'}: {k};" for n, k, r in kinds], "}", ""]


def ts_command(command):
    name = "".join(pascal(p) for p in command["name"].split("."))
    return camel(name), name + "Fields" if command["fields"] else None, name + "Result" if command["result"] else None


TS_SELF = {"scene": ("this", None, None), "object": ("this.scene", "this.id", None), "mesh": ("this.object.scene", None, "this.object.id"),
           "modifier": ("this.object.scene", "this.id", "this.object.id"), "material": ("this.scene", "this.id", None),
           "collection": ("this.scene", "this.id", None)}
TS_CLASS = {"object": "SceneObject"}


def ts_class(concept):
    return TS_CLASS.get(concept, pascal(concept))


def ts_method(concept, method):
    scene, own, owner = TS_SELF[concept]
    command, fields = COMMANDS[method["command"]], fields_of(method["command"])
    reply = method.get("returns", {"kind": "none"})
    literal, required, optional = [], [], []
    for b in method["bindings"]:
        if b["from"] == "value":
            required.append(f"{b['field']}: {pascal(b['field'])}")
            literal += [f"{field}: place.{name}" for name, field in PLACE.items()] if b["field"] == "place" else ["...pack(geometry)"]
            continue
        field = fields[b["field"]]
        if b["from"] == "argument":
            name, kind, needed = b["argument"], b.get("type"), field["required"] or b.get("required") or b.get("type") in CONCEPTS
            shape = (f"readonly {ts_class(kind)}[]" if b.get("list") else ts_class(kind)) if kind in CONCEPTS else pascal(kind) if kind else ts_type(field)
            value = name if kind not in CONCEPTS else f"{name}.map((item) => item.id)" if b.get("list") else f"{name}.id"
            (required if needed else optional).append(f"{name}{'' if needed else '?'}: {shape}")
        else:
            value = {"self": own, "owner": owner, "new": "newID()"}[b["from"]]
            value = f"[{value}]" if b.get("list") else value
        literal.append(field["name"] if value == field["name"] else f"{field['name']}: {value}")
    call = f"{scene}.{ts_command(command)[0]}"
    passed = "{ " + ", ".join(literal) + " }" if literal else ""

    def make(kind, id):
        return f"new {ts_class(kind)}({id}, {scene if CONCEPTS[kind]['owner'] == 'scene' else 'this'})"

    kind, result = reply["kind"], "void"
    if kind == "none":
        body = [f"await {call}({passed});"]
    elif kind == "result":
        result, body = ts_command(command)[2], [f"return {call}({passed});"]
    elif kind == "new":
        result = ts_class(reply["type"])
        body = [f"const made = {make(reply['type'], 'newID()')};", f"await {call}({passed.replace('newID()', 'made.id', 1)});", "return made;"]
        if method["command"] == "object.add":
            optional.append("place?: Place & { size?: Vector }")
            body[1] = body[1].replace(" }", ", size: place?.size }")
            body.insert(2, "if (place && (place.position || place.rotation || place.degrees || place.scale)) await made.place(place);")
        if method["command"] in ("light.add", "camera.add"):
            # Everything about it goes in one place, as for a shape.
            optional[-1] = optional[-1].replace("settings?: ", "options: ") + " & { position?: Vector; lookAt?: Vector } = {}"
            body[1] = body[1].replace(", settings }", ", settings, translation: position, lookAt }")
            body.insert(0, "const { position, lookAt, ...settings } = options;")
    elif kind == "ids":
        result, body = ts_class(reply["type"]) + "[]", [f"return (await {call}({passed})).{reply['field']}.map((id) => {make(reply['type'], 'id')});"]
    elif kind == "value":
        result, body = "Geometry", [f"return unpack(await {call}({passed}));"]
    else:
        many = f"(await {call}({passed})).{reply['field']}"
        if kind != "list":
            many = f"await pages(async (page) => {call}(page).then((found) => ({{ total: found.total, records: found.{reply['field']} }})))"
        if kind == "named":
            required.append("name: string")
            result, body = ts_class(reply["type"]), [f"const id = only({many}, {json.dumps(reply['type'])}, name);", f"return {make(reply['type'], 'id')};"]
        else:
            result, body = f"Named<{ts_class(reply['type'])}>[]", [f"return named({many}, (id) => {make(reply['type'], 'id')});"]
    return [f"  /** {method['summary']} */", f"  async {method['name']}({', '.join(required + optional)}): Promise<{result}> {{", *["    " + line for line in body], "  }", ""]


def ts():
    out = [f"// {NOTE}", 'import { type Color, decode, type Geometry, type Json, named, newID, only, pack, pages, type Parts, type Place, type Quaternion, Session, unpack, type Vector } from "./connection.ts";', "",
           f"export const protocol = {API['protocol']};", "/** What a script can ask for. Ask only for what it needs. */",
           "export type Permission = " + " | ".join(json.dumps(p) for p in API["permissions"]) + ";", "",
           "export type ErrorCode = " + " | ".join(json.dumps(e) for e in API["errors"]) + ";", "",
           "/** One from a list, with its name. */", "export type Named<T> = T & { readonly name: string };", ""]
    for command in API["commands"]:
        _, fields, result = ts_command(command)
        lines = ts_interface(fields, f"The fields of {command['name']}.", command["fields"]) if fields else []
        # This one also takes the degrees around x, y and z.
        out += [line.replace("rotation?: Quaternion", "rotation?: Vector | Quaternion") for line in lines] if command["name"] == "object.transform" else lines
        out += ts_interface(result, f"What {command['name']} returns.", command["result"], True) if result else []
    for name, fields in SETTINGS.items():
        out += ts_interface(pascal(name), "Settings that are left out keep their values.", fields)
    for operation in API["meshOperations"]:
        if operation["settings"]:
            out += ts_interface(pascal(operation["name"]) + "Settings", f"For mesh.{camel(operation['name'])}.", operation["settings"])
    for kind in API["modifiers"]:
        out += ts_interface(pascal(kind["name"]) + "Modifier", f"For object.add{pascal(kind['name'])}. Settings that are left out use the values MacPoly starts with.", kind["settings"])
    out += ["/** Every command by its own name. */", "export class Commands extends Session {"]
    for command in API["commands"]:
        name, fields, result = ts_command(command)
        empty = " = {}" if fields and not any(f["required"] for f in command["fields"]) else ""
        parameter, passed = (f"fields: {fields}{empty}", ", fields") if fields else ("", "")
        buffers = [f for f in command["result"] if re.match(r"[fu]\d", f["type"])]
        call = f'this.command("{command["name"]}"{passed})'
        if not result:
            body = [f"await {call};"]
        elif buffers:
            body = [f"const result = await {call};", "return {", "  ...result,", *[f'  {f["name"]}: decode(result.{f["name"]}, "{f["type"][:3]}"),' for f in buffers], f"}} as unknown as {result};"]
        else:
            body = [f"return (await {call}) as unknown as {result};"]
        out += [f"  /** {command['summary']} */", f"  async {name}({parameter}): Promise<{result or 'void'}> {{", *["    " + b for b in body], "  }", ""]
    out[-1] = "}"
    out.append("")
    for name, concept in CONCEPTS.items():
        # add takes the size among its options.
        methods = [line for method in concept["methods"] if method["name"] != "addSized" for line in ts_method(name, method)]
        out += [f"/** {concept['summary']} */"]
        if name == "scene":
            out += ["export class Scene extends Commands {", *methods[:-1], "}", ""]
            continue
        parts = ([("id", "string")] if concept["hasID"] else []) + [("scene", "Scene") if concept["owner"] == "scene" else ("object", "SceneObject")]
        out += [f"export class {ts_class(name)} {{", *[f"  readonly {n}: {k};" for n, k in parts], f"  constructor({', '.join(f'{n}: {k}' for n, k in parts)}) {{",
                *[f"    this.{n} = {n};" for n, _ in parts], "  }", ""]
        for part, other in CONCEPTS.items():
            if other.get("owner") == name and not other["hasID"]:
                out += [f"  /** {other['summary']} */", f"  get {part}(): {ts_class(part)} {{", f"    return new {ts_class(part)}(this);", "  }", ""]
        out += methods
        if name == "mesh":
            for operation in API["meshOperations"]:
                whole, settings = operation["on"] == "all", operation["settings"]
                optional = " = {}" if settings and not any(f["required"] for f in settings) else ""
                parameters = ([] if whole else ["parts: Parts"]) + ([f"settings: {pascal(operation['name'])}Settings{optional}"] if settings else [])
                literal = ["id: this.object.id", f'operation: "{operation["name"]}"'] + ([] if whole else ["...parts"]) + (["settings"] if settings else [])
                out += [f"  /** {operation['summary']} */", f"  async {operation['name']}({', '.join(parameters)}): Promise<void> {{",
                        f"    await this.object.scene.meshEdit({{ {', '.join(literal)} }});", "  }", ""]
        if name == "object":
            for kind in API["modifiers"]:
                optional = "" if any(f["required"] for f in kind["settings"]) else " = {}"
                out += [f"  /** Adds a modifier after the others. {kind['summary']} */",
                        f"  async add{pascal(kind['name'])}(settings: {pascal(kind['name'])}Modifier{optional}): Promise<Modifier> {{", "    const made = new Modifier(newID(), this);",
                        f'    await this.scene.modifierAdd({{ id: this.id, modifierID: made.id, kind: "{kind["name"]}", settings }});', "    return made;", "  }", ""]
        out[-1] = "}"
        out.append("")
    return "\n".join(out)


# Tools

TOOLS = json.loads((ROOT / "Schemas/tools-v1.json").read_text())
TOOLS_NOTE = NOTE.replace("scripting-v1", "tools-v1")


class Kind:
    """What one setting holds, from its JSON schema."""

    def __init__(self, schema):
        kinds = schema.get("type", "any")
        kinds = kinds if isinstance(kinds, list) else [kinds]
        self.empty = "null" in kinds
        self.kind = next(k for k in kinds if k != "null")
        self.about = " ".join(schema.get("description", "").split())
        self.values = schema.get("enum")
        self.item = Kind(schema["items"]) if "items" in schema else None
        low, high = schema.get("minItems"), schema.get("maxItems")
        self.size = low if low == high else None
        # An open native recipe may document a subset of its keys. Preserve
        # the map in typed clients so other recipe sections remain editable.
        self.fields = [] if schema.get("additionalProperties") is True else settings_of(schema)


def settings_of(schema):
    """Name, kind and whether it is needed. The needed ones come first."""
    needed = set(schema.get("required", []))
    fields = [(name, Kind(value), name in needed) for name, value in schema.get("properties", {}).items()]
    return sorted(fields, key=lambda f: (not f[2], f[0]))


def tool_words(name):
    return "".join(pascal(part) for part in name.split("_"))


def go_kind(kind, name, structs):
    if kind.kind == "object" and kind.fields:
        go_tool_struct(name, f"is one part of {name}.", kind.fields, structs)
        return name
    if kind.kind == "array":
        if kind.item is None or kind.item.kind == "any":
            return "[]any"
        if kind.item.kind == "number" and kind.size:
            return "Vector" if kind.size == 3 else f"[{kind.size}]float64"
        return "[]" + go_kind(kind.item, name, structs)
    return {"string": "string", "number": "float64", "integer": "int", "boolean": "bool", "object": "map[string]any"}.get(kind.kind, "any")


def go_tool_struct(name, about, fields, structs):
    lines = [f"// {name} {about}", f"type {name} struct {{"]
    for field, kind, needed in fields:
        inner = go_kind(kind, name.removesuffix("Tool") + pascal(field), structs)
        note = kind.about + (f" One of: {', '.join(map(str, kind.values))}." if kind.values else "")
        if kind.empty:
            inner, note = "any", note + " Null clears it."
        elif not needed and not inner.startswith(("[]", "map", "any")):
            inner = "*" + inner
        lines += [f"\t// {note.strip()}"] if note.strip() else []
        lines.append(f'\t{pascal(field)} {inner} `json:"{field}{"" if needed else ",omitempty"}"`')
    structs.append("\n".join(lines + ["}", ""]))


def go_tools():
    out = [f"// {TOOLS_NOTE.replace(' Do not edit.', '')}", "// Code generated by generate.py. DO NOT EDIT.", "", "package macpoly", "",
           "// Tools holds every tool that agents have. Scripts need the permission RunTools.", "// Objects are named by their ID or their name.",
           "type Tools struct{ scene *Scene }", ""]
    for tool in TOOLS["tools"]:
        name, fields = tool_words(tool["name"]), settings_of(tool["settings"])
        if fields:
            structs = []
            go_tool_struct(name + "Tool", f"holds the settings of Tools.{name}.", fields, structs)
            out += structs
        out += [f"// {name}: {' '.join(tool['summary'].split())}", f"func (t Tools) {name}({f'settings {name}Tool' if fields else ''}) (*ToolReply, error) {{",
                f'\treturn t.scene.Tool("{tool["name"]}", {"settings" if fields else "nil"})', "}", ""]
    return gofmt("\n".join(out))


def ts_kind(kind):
    if kind.values:
        text = " | ".join(json.dumps(v) for v in kind.values)
    elif kind.kind == "array":
        item = "unknown" if kind.item is None else ts_kind(kind.item)
        if kind.size and kind.item:
            text = "Vector" if kind.size == 3 and item == "number" else f"readonly [{', '.join([item] * kind.size)}]"
        else:
            text = f"readonly ({item})[]" if " " in item else f"readonly {item}[]"
    elif kind.kind == "object":
        text = "{ " + " ".join(f"readonly {n}{'' if needed else '?'}: {ts_kind(k)};" for n, k, needed in kind.fields) + " }" if kind.fields else "Json"
    else:
        text = {"string": "string", "number": "number", "integer": "number", "boolean": "boolean"}.get(kind.kind, "unknown")
    return text + (" | null" if kind.empty else "")


def ts_tools():
    def comment(text, indent="  "):
        return [f"{indent}/** {' '.join(text.split()).replace('*/', '* /')} */"] if text.strip() else []

    out = [f"// {TOOLS_NOTE}", 'import type { Json, Session, ToolReply, Vector } from "./connection.ts";', ""]
    methods = []
    for tool in TOOLS["tools"]:
        name, fields = tool_words(tool["name"]), settings_of(tool["settings"])
        parameter, passed = "", ""
        if fields:
            out += [f"export interface {name}Tool {{"]
            for field, kind, needed in fields:
                out += comment(kind.about) + [f"  readonly {field}{'' if needed else '?'}: {ts_kind(kind)};"]
            out += ["}", ""]
            parameter, passed = f"settings: {name}Tool{'' if any(f[2] for f in fields) else ' = {}'}", ", settings"
        methods += comment(tool["summary"]) + [f"  {camel_tool(name)}({parameter}): Promise<ToolReply> {{", f'    return this.session.tool("{tool["name"]}"{passed});', "  }", ""]
    out += ['/** Every tool that agents have. Scripts need the permission "tools.run". Objects are named by their ID or their name. */', "export class Tools {",
            "  private readonly session: Session;", "  constructor(session: Session) {", "    this.session = session;", "  }", "", *methods[:-1], "}", ""]
    return "\n".join(out)


def py_kind(kind):
    if kind.values:
        text = "Literal[" + ", ".join(json.dumps(v) for v in kind.values) + "]"
    elif kind.kind == "array":
        inner = "Any" if kind.item is None else py_kind(kind.item)
        text = "Vector" if kind.size == 3 and inner == "float" else f"Sequence[{inner}]"
    else:
        text = {"string": "str", "number": "float", "integer": "int", "boolean": "bool", "object": "Mapping[str, Any]"}.get(kind.kind, "Any")
    return text


def py_name(name):
    """from -> from_"""
    return snake(name) + ("_" if keyword.iskeyword(snake(name)) else "")


def python_tools():
    out = [f'"""{TOOLS_NOTE}"""', "from __future__ import annotations", "from typing import Any, Literal, Mapping, Sequence, Tuple", "",
           "Vector = Tuple[float, float, float]", "", "", "class Tools:",
           '    """Every tool that agents have. Scripts need the permission "tools.run".', "",
           '    Objects are named by their ID or their name. Use macpoly.NULL to clear a setting that can be empty.', '    """', "",
           "    def __init__(self, run: Any):", "        self._run = run", ""]
    for tool in TOOLS["tools"]:
        fields = settings_of(tool["settings"])
        parameters = [f"{py_name(n)}: {py_kind(k)}" + ("" if needed else " | None = None") for n, k, needed in fields]
        about = " ".join(tool["summary"].split()).replace("\\", "\\\\")
        out += [f"    def {tool['name']}(self{', *, ' if fields else ''}{', '.join(parameters)}) -> Any:", f'        """{about}', ""]
        out += [f"        {py_name(n)}: {k.about}".replace("\\", "\\\\") for n, k, _ in fields if k.about]
        out += ['        """', f"        return self._run({tool['name']!r}, " + "{" + ", ".join(f'"{n}": {py_name(n)}' for n, _, _ in fields) + "})", ""]
    return "\n".join(out)


def flat(kind):
    """The few shapes that C, C++ and Rust have a type for. Everything else is JSON."""
    if kind.empty or kind.fields:
        return "json"
    if kind.kind == "array" and kind.item:
        inner = flat(kind.item)
        if inner == "number":
            return "vector" if kind.size == 3 else "numbers"
        return {"text": "texts", "integer": "integers", "vector": "vectors"}.get(inner, "json")
    return {"string": "text", "number": "number", "integer": "integer", "boolean": "flag"}.get(kind.kind, "json")


C_TOOL = {"text": "const char *", "number": "mp_number ", "integer": "mp_integer ", "flag": "mp_flag ", "vector": "mp_vector ", "texts": "mp_texts ",
          "numbers": "mp_doubles ", "integers": "mp_integers ", "vectors": "mp_vectors ", "json": "const char *"}


def about_of(kind, empty="null clears it"):
    values = f" One of: {', '.join(map(str, kind.values))}." if kind.values else ""
    return (kind.about + values + (f" {empty}." if kind.empty else "")).replace("*/", "* /").replace("/*", "/ *")


def c_tools():
    out = [f"/* {TOOLS_NOTE}", "", "   Every tool that agents have. Scripts need MP_RUN_TOOLS. Objects are named by", "   their ID or their name. After macpoly.h:", "",
           '       #include "macpoly_tools.h"', "       mp_tool_object_add_light(scene, (mp_tool_object_add_light_settings){.kind = \"area\", .width = mp_num(2)});", "",
           "   A setting marked JSON takes its text, such as \"[1, 2]\". */", "#ifndef MACPOLY_TOOLS_H", "#define MACPOLY_TOOLS_H", '#include "macpoly_private.h"', ""]
    for tool in TOOLS["tools"]:
        name, fields = f"mp_tool_{tool['name']}", settings_of(tool["settings"])
        if fields:
            out += ["typedef struct {"]
            for n, kind, needed in fields:
                notes = " ".join(filter(None, ["Required." if needed else "", "JSON." if flat(kind) == "json" else "", about_of(kind)]))
                out.append(f"    {C_TOOL[flat(kind)]}{snake(n)};" + (f" /* {notes} */" if notes else ""))
            out += [f"}} {name}_settings;"]
        about = " ".join(tool["summary"].split()).replace("*/", "* /").replace("/*", "/ *")
        out += [f"/* {about} */", f"static inline mp_tool_reply {name}(mp_scene *scene{f', {name}_settings settings' if fields else ''}) {{"]
        if fields:
            # A failed script has nothing to write.
            out += ["    mp_writer w = mp_begin(scene);"]
            out += [f'    mp_set_{flat(kind)}(&w, "{n}", settings.{snake(n)});' for n, kind, needed in fields]
        out += [f'    return mp_tool(scene, "{tool["name"]}", {"mp_end(&w)" if fields else "NULL"});', "}", ""]
    return "\n".join(out + ["#endif", ""])


def cpp_tools():
    out = [f"// {TOOLS_NOTE}", "//", "// Every tool that agents have. Scripts need macpoly::RunTools. Objects are named by", "// their ID or their name. After macpoly.hpp:", "//",
           '//     #include "macpoly_tools.hpp"', '//     macpoly::Tools(scene).object_add_light({.kind = "area", .width = 2});', "//",
           "// Settings go in the order of their structure.", "#pragma once", "", '#include "macpoly_tools.h"', '#include "macpoly.hpp"', "", "namespace macpoly {", "",
           "class Tools {", "public:", "    mp_scene *raw;", "    explicit Tools(const Scene &scene) : raw(scene.raw) {}", ""]
    for tool in TOOLS["tools"]:
        name, fields = f"mp_tool_{tool['name']}", settings_of(tool["settings"])
        optional = "" if any(f[2] for f in fields) else " = {}"
        out += [f"    /// {' '.join(tool['summary'].split())}",
                f"    mp_tool_reply {cpp_name(tool['name'])}({f'{name}_settings settings{optional}' if fields else ''}) const {{ auto reply = {name}(raw{', settings' if fields else ''}); check(raw); return reply; }}"]
    return "\n".join(out + ["};", "", "} // namespace macpoly", ""])


RUST_TOOL = {"text": "&'a str", "number": "f64", "integer": "i64", "flag": "bool", "vector": "Vector", "texts": "&'a [&'a str]",
             "numbers": "&'a [f64]", "integers": "&'a [usize]", "vectors": "&'a [Vector]", "json": "&'a Json"}
RUST_WORDS = {"type", "loop", "ref", "use", "where", "move", "match", "box", "in", "as", "mod", "self"}


def rust_field(name):
    return ("r#" if snake(name) in RUST_WORDS - {"self"} else "") + snake(name)


def rust_tools():
    out = [f"// {TOOLS_NOTE}", "", "use crate::*;", "", "/// Every tool that agents have. Scripts need `Permission::RunTools`.", "/// Objects are named by their ID or their name.",
           "pub struct Tools<'s>(pub(crate) &'s Scene);", ""]
    methods = []
    for tool in TOOLS["tools"]:
        name, fields = tool_words(tool["name"]) + "Tool", settings_of(tool["settings"])
        about = " ".join(tool["summary"].split())
        if fields:
            kinds = [(n, flat(k), k, needed) for n, k, needed in fields]
            life = "<'a>" if any("'a" in RUST_TOOL[f] for _, f, _, _ in kinds) else ""
            # A reference to JSON has no default value.
            plain = not any(f == "json" and needed for _, f, _, needed in kinds)
            out += [f"/// The settings of `Tools::{tool['name']}`.", f"#[derive(Clone, Copy{', Default' if plain else ''})]", f"pub struct {name}{life} {{"]
            for n, f, kind, needed in kinds:
                note = about_of(kind, "`Json::Null` clears it")
                out += [f"    /// {note.replace('[', chr(92) + '[').replace(']', chr(92) + ']').replace('<', chr(92) + '<')}"] if note else []
                out.append(f"    pub {rust_field(n)}: {RUST_TOOL[f] if needed else f'Option<{RUST_TOOL[f]}>'},")
            out += ["}", f"impl Fields for {name}{life.replace(chr(39) + 'a', chr(39) + '_')} {{", "    fn write(&self, out: &mut Writer) {"]
            out += [f'        out.{"field" if needed else "optional"}("{n}", &self.{rust_field(n)});' for n, _, _, needed in kinds] + ["    }", "}", ""]
        methods += [f"    /// {about.replace('[', chr(92) + '[').replace(']', chr(92) + ']').replace('<', chr(92) + '<')}",
                    f"    pub fn {tool['name']}(&self{f', settings: {name}' if fields else ''}) -> Result<ToolReply> {{",
                    f'        self.0.tool("{tool["name"]}", {"&settings" if fields else "&NoFields"})', "    }", ""]
    return rustfmt("\n".join(out + ["impl Tools<'_> {", *methods[:-1], "}", ""]))


def camel_tool(name):
    """UVEdit -> uvEdit"""
    return re.sub(r"^([A-Z]+(?=[A-Z][a-z]|$)|[A-Z])", lambda m: m[0].lower(), name)


FILES = {"Scripts/Python/macpoly/_commands.py": python, "Scripts/Go/commands.go": go, "Scripts/C/macpoly_commands.h": c_header,
         "Scripts/C/macpoly_commands.c": c_source, "Scripts/Cpp/macpoly_commands.hpp": cpp, "Scripts/Rust/src/commands.rs": rust, "Scripts/TypeScript/commands.ts": ts,
         "Scripts/Go/tools.go": go_tools, "Scripts/TypeScript/tools.ts": ts_tools,
         "Scripts/Python/macpoly/_tools.py": python_tools, "Scripts/C/macpoly_tools.h": c_tools, "Scripts/Cpp/macpoly_tools.hpp": cpp_tools,
         "Scripts/Rust/src/tools.rs": rust_tools}


# Written by hand, these languages use the names of the model, with what their own habits ask for.
OWN_NAMES = {
    # The size is one of the options of add, and a script sets the selection like any other value.
    "python": {("scene", "addSized"): "add"},
    # Every kind of mesh operation goes through edit, and move is a word of the language.
    "rust": {("modifier", "move"): "move_to"},
    "c++": {("scene", "addSized"): "add", ("mesh", "read"): "read_mesh", ("mesh", "replace"): "replace_mesh"},
    # The name says what it is about, unless that is an object or the scene. mp_place is a type.
    "c": {("object", "place"): "mp_place_object", ("object", "modifiers"): "mp_list_modifiers", ("scene", "objects"): "mp_list_objects", ("scene", "materials"): "mp_list_materials",
          ("scene", "collections"): "mp_list_collections", ("material", "setTexture"): "mp_set_texture", ("material", "clearTexture"): "mp_clear_texture",
          ("collection", "setParent"): "mp_set_collection_parent"}
}


def missing_names():
    """The methods of the model that a library written by hand does not have."""
    def inside(path, kind, text=None):
        text = text or (ROOT / path).read_text()
        start = {"py": rf"^class {kind}\b.*$", "rs": rf"^impl(<'a>)? {kind}(<.*?>)? \{{$", "pp": rf"^(class|struct) {kind}\b.*\{{$"}[path[-2:]]
        return "\n".join(re.split(r"^(?:class |impl|struct |\}|#\[)", text[m.end():], maxsplit=1, flags=re.M)[0] for m in re.finditer(start, text, re.M))

    header = (ROOT / "Scripts/C/macpoly.h").read_text() + c_header()
    for concept, about in CONCEPTS.items():
        kind = pascal(concept)
        code = {"python": inside("Scripts/Python/macpoly/script.py", kind), "rust": inside("Scripts/Rust/src/lib.rs", kind),
                "c++": inside("Scripts/Cpp/macpoly.hpp", kind) + inside("Scripts/Cpp/macpoly_commands.hpp", kind, cpp())}
        if concept == "mesh":
            # Its operations are the object's own there, and Mesh holds points and faces.
            code["c++"] = inside("Scripts/Cpp/macpoly.hpp", "Object")
        for method in about["methods"]:
            plain, key = snake(method["name"]), (concept, method["name"])
            names = {language: OWN_NAMES[language].get(key, plain) for language in code}
            found = {"python": rf"def {names['python']}\b|self\.{names['python']} = ", "rust": rf"pub fn {names['rust']}\b", "c++": rf"\b{names['c++']}\("}
            for language, pattern in found.items():
                if not re.search(pattern, code[language]):
                    yield f"{language}: {kind}.{names[language]}"
            name = OWN_NAMES["c"].get(key, f"mp_{plain}" + (f"_{concept}" if concept not in ("scene", "object") else ""))
            if not re.search(rf"\b{name}\(", header):
                yield f"c: {name}"


def main():
    missing = list(missing_names())
    if missing:
        sys.exit("These libraries lack a method of the model: " + ", ".join(missing))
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
    print("wrote " + ", ".join(stale) if stale else "all current with the files in Schemas. check.py compares those files with MacPoly.")


if __name__ == "__main__":
    main()
