"""Writes the shared tests, scenarios.json, as one program in each language.

A program runs the scenario it is given and prints one JSON line for each step
that returns or refuses something. conformance.py compares the lines and scenes.
"""
import json
import subprocess
from pathlib import Path

from generate import API, CONCEPTS, NOTE, SETTINGS, TS_CLASS, camel, fields_of, pascal

HERE = Path(__file__).parent
SCENARIOS = json.loads((HERE / "scenarios.json").read_text())
OPERATIONS = {o["name"]: o for o in API["meshOperations"]}
KINDS = {"add" + pascal(m["name"]): m for m in API["modifiers"]}


def explain(step, types):
    """The method, its arguments as (type, value, field) and the way to show its result."""
    on, call = step["on"].split(".")[0], step["call"]
    concept = "mesh" if step["on"].endswith(".mesh") else types[on]
    if concept == "mesh" and call in OPERATIONS:
        operation = OPERATIONS[call]
        values = ([] if operation["on"] == "all" else [("parts", step["parts"], None)])
        if operation["settings"]:
            values.append((call + "Settings", step["settings"], operation["settings"]))
        return values, None
    if concept == "object" and call in KINDS:
        return [(KINDS[call]["name"] + "Modifier", step["settings"], KINDS[call]["settings"])], {"kind": "new", "type": "modifier"}
    method = next(m for m in CONCEPTS[concept]["methods"] if m["name"] == call)
    values, fields = [], fields_of(method["command"])
    for b in method["bindings"]:
        if b["from"] == "value":
            values.append((b["field"], step["with"][b["field"]], None))
        elif b["from"] == "argument":
            kind = b.get("type")
            values.append((("list" if b.get("list") else "handle") if kind in CONCEPTS else kind or fields[b["field"]]["type"], step["with"][b["argument"]], SETTINGS.get(kind)))
    if method.get("returns", {}).get("kind") == "named":
        values.append(("text", step["with"]["name"], None))
    return values, method.get("returns")


def needs(scenario):
    return API["permissions"] if scenario["needs"] == "all" else scenario["needs"]


# Go

def go_value(kind, value, fields, optional=False):
    if kind in ("handle", "id"):
        text = value + (".ID" if kind == "id" else "")
    elif kind == "list":
        return ", ".join(value)
    elif kind == "parts":
        if isinstance(value, str):
            return {"all": "macpoly.All", "result": "macpoly.LastResult"}[value]
        (part, numbers), = value.items()
        return f"macpoly.{pascal(part)}({', '.join(map(str, numbers))})"
    elif kind == "place":
        return "macpoly.Place{" + ", ".join(f"{pascal(k)}: &macpoly.{'Quaternion' if k == 'rotation' else 'Vector'}{go_numbers(v)}" for k, v in value.items()) + "}"
    elif kind == "geometry":
        if "grid" in value:
            return f"grid({value['grid']})"
        points = ", ".join(go_numbers(p) for p in value["points"])
        faces = ", ".join("{" + ", ".join(map(str, f)) + "}" for f in value["faces"])
        return f"macpoly.Geometry{{Points: []macpoly.Vector{{{points}}}, Faces: [][]int{{{faces}}}}}"
    elif fields is not None:
        known = {f["name"]: f for f in fields}
        return f"macpoly.{pascal(kind)}{{" + ", ".join(f"{pascal(k)}: {go_value(known[k]['type'], v, None, not known[k]['required'])}" for k, v in value.items()) + "}"
    elif kind in ("vector3", "color", "quaternion"):
        return ("&" if optional else "") + "macpoly." + {"vector3": "Vector"}.get(kind, pascal(kind)) + go_numbers(value)
    elif kind == "number":
        text = repr(float(value))
    else:
        text = json.dumps(value, ensure_ascii=False)
    return f"macpoly.Set({text})" if optional else text


def go_numbers(values):
    return "{" + ", ".join("math.Inf(1)" if v == "endless" else repr(v) for v in values) + "}"


def go():
    out = [f"// {NOTE.replace('generate.py', 'scenarios.py').replace('Schemas/scripting-v1.json', 'scenarios.json')}", "package main", "",
           "import (", '"encoding/json"', '"errors"', '"fmt"', '"math"', '"os"', "", 'macpoly "macpoly.com/scripting"', ")", "",
           "func show(value any) {", "line, err := json.Marshal(value)", "if err != nil {", "panic(err)", "}", "fmt.Println(string(line))", "}", "",
           "func refused(err error) {", 'code := "nothing"', "var refusal *macpoly.Error", "if errors.As(err, &refusal) {", "code = refusal.Code",
           "} else if err != nil {", 'code = "script"', "}", 'show(map[string]string{"error": code})', "}", "",
           "func grid(size int) (shape macpoly.Geometry) {", "for i := range size * size {",
           "shape.Points = append(shape.Points, macpoly.Vector{float64(i%size) / 7, float64(i%5) / 3, float64(i/size) / 7})",
           "if i%size > 0 && i >= size {", "shape.Faces = append(shape.Faces, []int{i - size - 1, i - 1, i, i - size})", "}", "}", "return shape", "}", "",
           "var _ = math.Inf", "", "func main() {", "switch os.Args[1] {"]
    for name, scenario in SCENARIOS.items():
        out += [f'case "{name}":', f'macpoly.Main("{name}", {name}, ' + ", ".join(json.dumps(n) for n in needs(scenario)) + ")"]
    out += ["}", "}", ""]
    for name, scenario in SCENARIOS.items():
        types = {"scene": "scene"}
        out += [f"// {scenario['about']}", f"func {name}(scene *macpoly.Scene) error {{"]
        for i, step in enumerate(scenario["steps"]):
            values, returns = explain(step, types)
            target = step["on"].replace(".mesh", ".Mesh()")
            call = f"{target}.{pascal(step['call'])}({', '.join(go_value(*v) for v in values)})"
            if "error" in step:
                out += ["{", f"{'_, ' if returns else ''}err := {call}", "refused(err)", "}"]
                continue
            if not returns:
                out += [f"if err := {call}; err != nil {{", "return err", "}"]
                continue
            result = step.get("as", f"result{i}")
            out += [f"{result}, err := {call}", "if err != nil {", "return err", "}"]
            kind = returns["kind"]
            if kind in ("new", "named"):
                types[result] = returns["type"]
                out.append(f'show({result}.ID)')
            elif kind in ("pages", "list", "ids"):
                item = "item.ID" if kind == "ids" else "[]string{item.Name, item.ID}"
                out += [f"for _, item := range {result} {{", f"show({item})", "}"]
            else:
                out.append(f"show({result})")
        out += ['return errors.New("stop here")' if scenario.get("fails") else "return nil", "}", ""]
    return subprocess.run(["gofmt"], input="\n".join(out), capture_output=True, text=True, check=True).stdout


# TypeScript

def ts_value(kind, value, fields, inside=False):
    if kind == "handle":
        return value
    if kind == "id":
        return value + ".id"
    if kind == "list":
        return "[" + ", ".join(value) + "]"
    if kind == "parts":
        if isinstance(value, str):
            return {"all": "all", "result": "lastResult"}[value]
        (part, numbers), = value.items()
        return f"{part}({', '.join(map(str, numbers))})"
    if kind == "geometry" and "grid" in value:
        return f"grid({value['grid']})"
    if fields is not None:
        known = {f["name"]: f for f in fields}
        return "{ " + ", ".join(f"{k}: {ts_value(known[k]['type'], v, None)}" for k, v in value.items()) + " }"
    text = json.dumps(value, ensure_ascii=False).replace('"endless"', "Infinity")
    return f"{text} as never" if value == "blob" else text


def ts():
    out = [f"// {NOTE.replace('generate.py', 'scenarios.py').replace('Schemas/scripting-v1.json', 'scenarios.json')}",
           'import { all, edges, faces, type Geometry, lastResult, type Permission, run, type Scene, ScriptError, type Vector, vertices } from "macpoly";', "",
           "const show = (value: unknown) => console.log(JSON.stringify(value));", "",
           "async function refused(work: () => Promise<unknown>) {", '  let error = "nothing";', "  try {", "    await work();", "  } catch (problem) {",
           '    error = problem instanceof ScriptError ? problem.code : "script";', "  }", "  show({ error });", "}", "",
           "function grid(size: number): Geometry {", "  const points: Vector[] = [], faces: number[][] = [];", "  for (let i = 0; i < size * size; i++) {",
           "    points.push([(i % size) / 7, (i % 5) / 3, Math.floor(i / size) / 7]);",
           "    if (i % size > 0 && i >= size) faces.push([i - size - 1, i - 1, i, i - size]);", "  }", "  return { points, faces };", "}", "",
           "const scenarios: Record<string, { needs: Permission[]; work: (scene: Scene) => Promise<void> }> = {"]
    for name, scenario in SCENARIOS.items():
        types = {"scene": "scene"}
        out += [f"  /** {scenario['about']} */", f"  {name}: {{", f"    needs: {json.dumps(needs(scenario))},", "    async work(scene) {"]
        for i, step in enumerate(scenario["steps"]):
            values, returns = explain(step, types)
            call = f"{step['on']}.{step['call']}({', '.join(ts_value(*v) for v in values)})"
            if "error" in step:
                out.append(f"      await refused(() => {call});")
                continue
            if not returns:
                out.append(f"      await {call};")
                continue
            result, kind = step.get("as", f"result{i}"), returns["kind"]
            out.append(f"      const {result} = await {call};")
            if kind in ("new", "named"):
                types[result] = returns["type"]
                out.append(f"      show({result}.id);")
            elif kind in ("pages", "list", "ids"):
                out.append(f"      for (const item of {result}) show({'item.id' if kind == 'ids' else '[item.name, item.id]'});")
            else:
                out.append(f"      show({result});")
        out += ['      throw new Error("stop here");'] if scenario.get("fails") else []
        out += ["    },", "  },"]
    out += ["};", "", "const name = process.argv[2]!;", "await run(name, scenarios[name]!.needs, scenarios[name]!.work);", ""]
    return "\n".join(out)


FILES = {"go": go, "ts": ts}


def write(folder):
    """Writes the programs into a folder and returns their paths."""
    paths = {kind: Path(folder) / f"scenarios.{kind}" for kind in FILES}
    for kind, path in paths.items():
        path.write_text(FILES[kind]())
    return paths
