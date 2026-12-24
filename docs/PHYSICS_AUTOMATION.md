# Physics from Tools and the Command Line

Objects can fall, stack, hang from joints, drape as cloth or squash as soft bodies. This page covers physics through MCP and the `macpoly` command. Both use the same settings and the same solver as the app.

Lengths are in meters, masses in kilograms and forces in newtons. Angles are in degrees.

## MCP tools

| Tool | Actions |
|---|---|
| `object_physics` | `apply`, `remove`, `inspect` |
| `physics_joint` | `add`, `update`, `remove`, `list` |
| `physics_scene` | `set`, `inspect` |
| `physics_simulate` | `run`, `remove`, `status` |

Every change is one undo step. Only the fields you pass change. A misspelled field or a value of the wrong type is refused, and nothing changes. Fields that can be switched off, such as `releaseFrame` or `breakForce`, take `null`.

### Drop a stack of crates

```json
{"name": "object_physics", "arguments": {"action": "apply", "objects": ["Crate A", "Crate B"], "mass": 20}}
{"name": "object_physics", "arguments": {"action": "apply", "objects": ["Table"], "kind": "obstacle"}}
{"name": "physics_simulate", "arguments": {"action": "run"}}
```

`run` stores the motion as a clip and makes it the active clip. Running again replaces it. `remove` brings the authored animation back and keeps the settings.

### Hang a flag

```json
{"name": "object_physics", "arguments": {"action": "apply", "objects": ["Flag"], "kind": "cloth", "fabric": "silk", "pinRule": "left"}}
{"name": "physics_scene", "arguments": {"action": "set", "wind": [4, 0, 1], "endFrame": 240}}
```

Fabrics are `cotton`, `silk`, `denim`, `leather`, `rubber` and `jelly`. Single values such as `bend` win over the fabric.

Points are pinned with `pins`, a list of vertex IDs from `mesh_inspect`, or with `pinRule`:

| Rule | Points |
|---|---|
| `top`, `bottom`, `left`, `right`, `front`, `back` | The outermost points on that side in the world. Left is -X and front is +Z. |
| `topCorners` | The two ends of the top edge |
| `corners` | The four corners of a sheet, however it is turned |
| `openEdges` | Every open edge |
| `none` | No points |

A sheet that lies flat has no top edge. Use `corners` or a side there. `pinTarget` names an object that carries the pinned points.

### Hinge a door

```json
{"name": "physics_joint", "arguments": {"action": "add", "kind": "hinge", "first": "Door", "second": "Frame",
  "position": [0.45, 1, 0], "axis": [0, 1, 0], "lowerLimit": 0, "upperLimit": 110, "motorSpeed": 45}}
```

`position` and `axis` are in world space at the first physics frame. The joint is then stored with the first object and follows it when you move it. Without a position the joint goes where the two objects touch, or to the middle of the gap between them. Leave out `second` to attach an object to the world.

| Kind | Limits | Motor |
|---|---|---|
| `hinge` | `lowerLimit` and `upperLimit` in degrees | `motorSpeed` in degrees per second |
| `ball` | `upperLimit`, how far it swings from the axis, in degrees | None |
| `slider` | Both in meters | `motorSpeed` in meters per second |
| `distance` | Both in meters | None |
| `spring`, `fixed` | None | None |

Spring and distance joints hold each object at its own point. `position` is the point on the first object and defaults to its center. `secondPosition` is the point on the second object, or a fixed point in the world without one, also in world space. Leave it out, or pass `null`, for the second object's center of mass. The starting length is the distance between the two points, so give `secondPosition` when you hang an object from the world. If you give either end another object, that end goes back to its default unless you pass its point.

```json
{"name": "physics_joint", "arguments": {"action": "add", "kind": "distance", "first": "Lamp", "secondPosition": [0, 3, 0]}}
```

Changing the kind of a joint clears its limits and motor speed, because their units differ.

### When a run is refused

`run` answers with `PHYSICS_PROBLEM` and one entry for each object that needs attention. `physics_scene` with `inspect` lists the same problems beforehand. `status` is `empty` when nothing can move, `neverRun`, `current` or `outOfDate`. If the document changes during a run, the result is not applied.

`physics_simulate_rigid_bodies` and `physics_simulate_cloth` are older tools with their own simple solver. They work as before and do not use these settings.

## Command line

```bash
macpoly physics Scene.macpoly status
macpoly physics Scene.macpoly run --output Solved.macpoly --frames 0:119
macpoly physics Solved.macpoly remove --output Plain.macpoly
```

`run` and `remove` always write a new project and leave the source as it was. The new project is read back and compared before it appears under its name. `--frames` sets the first and last frame and is saved with the project. `--clip` names the clip that animates obstacles and held bodies.

Progress goes to standard error. Interrupting the command stops the solver and writes nothing. With `--json`, standard output holds one object that follows `Schemas/cli-result.schema.json`.

| Exit code | Meaning |
|---|---|
| 0 | Done |
| 2 | Wrong options |
| 3 | Nothing to solve or remove, a problem with an object, or a damaged project |
| 5 | The project is missing, or the output exists or cannot be written |
| 130 | Interrupted |
