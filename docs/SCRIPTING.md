# Scripts

A script can build and change a scene in any language. Python, TypeScript, Go, Rust, C++ and C come with a library. Every script is one undo step.

[Render Network](DISTRIBUTED_RENDERING.md) uses frozen shot lists. Submitting a job is an external operation and remains active after the script exits. Use the queue to cancel it.

## In the app

Choose **Edit → Scripts…**. The window stays beside your scene.

1. Pick a new script or an example from the file name menu.
2. Click **Run** (⌘R).
3. Read what the script asks for, then click **Allow**. A new script that you have not changed runs right away.

MacPoly tells you what changed and offers **Undo**. If a script stops with an error, nothing in the project changes, and **Show Line** takes you to the problem. **Stop** (⌘.) ends a script that takes too long.

If you change the project while a script runs, MacPoly leaves the script's changes out. Run it again.

You can edit a saved script in another app. Run always uses the newest version. A script with its own file is saved before it runs.

## What scripts may do

MacPoly reads what a script will need from its text and asks you once, before it runs. What you allow covers the project only. A script is a full program that can read and change files on your Mac, so run only scripts you trust. MacPoly asks once before it runs a file you opened.

Safe mode in **Edit → Extensions…** also stops scripts.

A script can also hold the list itself, as the examples below do. Then it gets exactly that list. Write it out in the opening call, such as `needs=["document.edit", "mesh.edit"]`, and not as something the script works out, because MacPoly shows it before anything runs. Whatever is not on the list stops the script, nothing changes, and the message names all that is missing.

## Sizes, turns and colors

- Lengths are in meters and Y is up. An object's position is its origin, which is the middle of a basic shape.
- A basic shape takes its size as width, height and depth. A crate with the size `(1, 1, 1)` is 1 m wide, and at a height of 0.5 it stands on the floor. A plane and a circle have the height 0. Without a size, a shape is **2 m** wide.
- Give a shape its size instead of scaling it, so that insets and bevels come out as wide as you ask for.
- `degrees` turns a thing around X, Y and Z, such as `(0, 90, 0)`. If you have a quaternion, give it as `rotation`: x, y, z, w.
- Colors are linear red, green and blue from 0 to 1, not 0 to 255. A fourth number is the opacity.
- A name that is taken gets a number: a second `Crate` becomes `Crate.001`. The reply holds the name. When two things already share a name, use the ID.
- Every language has the same names, written the way it writes names: `set_material` in Python, Rust and C++, `setMaterial` in TypeScript and `SetMaterial` in Go. Settings follow the same rule, such as `base_color` and `baseColor`.

## Parts of a mesh in words

`mesh.edit` and the mesh operations take a `part` in words. The words are looked up on the shape as it is at that step, so a script still works after an earlier size or step changed. Numbers from `mesh.read` would then point somewhere else.

| Words | What they mean |
| --- | --- |
| `top`, `bottom`, `left`, `right`, `front`, `back` | The faces that look that way and reach the end of the mesh there. In a cup, `top` is the rim and not the floor inside. |
| `sides` | Faces that look neither up nor down |
| `facing up`, `facing front` and so on | All faces that look that way, within 35 degrees |
| `top rim`, `outer rim of top`, `inner rim of top` | The edges around a part, or only around its outside or its holes |
| `vertical edges`, `horizontal edges`, `sharp edges`, `smooth edges`, `open edges`, `seams` | Edges by direction or kind. Vertical and horizontal mean corners. With `all` in front, lines inside a flat or round surface count too. |
| `edges between top and sides` | Edges where two parts meet |
| `upper half`, `left third`, `above 80%`, `below 0.3` | A place in the mesh. A number without % is a height in meters. |
| `material Oak`, `group Lip`, `bone Head` | Faces by name. The name alone is enough when only one thing has it. |
| `near Handle within 0.02` | Where another object is close. Without a distance it is 2% of the mesh. |
| `result` | What the previous operation on the object made |

Join parts with `and`, narrow them with `on`, and leave something out with `except`: `vertical edges on the left`, `sides except front`. `edges of`, `points of` and `faces` say what kind you want. Directions are those of the object itself, with the front at +Z.

Words that could mean several things are refused, and the message lists what works on this mesh, such as `"top rim" (48 edges)` or `"all top edges" (72 edges)`.

```python
crate.mesh.inset(thickness=0.08, part="sides")
crate.mesh.bevel(width=0.01, part="top rim")
```

The other languages have `Parts::Named("top rim")` in Rust, `Part("top rim")` in Go, `part("top rim")` in TypeScript and C++, and `mp_part("top rim")` in C.

## What everything can do

| Thing | How you get one | What it can do |
| --- | --- | --- |
| Scene | The script starts with it | `add`, `add_mesh`, `add_light`, `add_camera`, `add_material`, `add_collection`, `objects`, `materials`, `collections`, `find`, `find_material`, `find_collection`, `remove_unused_materials`, `selection`, `select` |
| Object | `scene.add`, `scene.find` | `read`, `place`, `look_at`, `rename`, `show`, `lock`, `set_parent`, `clear_parent`, `set_collection`, `set_material`, `clear_material`, `change_light`, `change_camera`, `modifiers`, `remove` |
| Mesh | `object.mesh` | `read`, `replace`, `reduce` to a number of triangles, and every mesh operation, such as `bevel` |
| Modifier | `object.modifiers`, or adding one | `rename`, `enable`, `move`, `apply`, `remove` |
| Material | `scene.add_material`, `scene.find_material` | `change`, `rename`, `set_texture`, `clear_texture`, `copy`, `remove` |
| Collection | `scene.add_collection`, `scene.find_collection` | `rename`, `show`, `lock`, `set_parent` |

A few names differ, because the language needs it:

- Python also reads and sets `name`, `position`, `degrees`, `rotation`, `scale` and `scene.selection` directly. `object.modifiers` lists with `list()` and adds with methods such as `bevel()`.
- Rust says `move_to` for a modifier, and runs mesh operations with `edit`.
- C++ calls mesh operations on the object itself, and has `read_mesh`, `replace_mesh` and `reduce`.
- C has functions such as `mp_set_material(object, material)`. For anything but objects and the scene, the name ends with what it is about: `mp_rename_material`, `mp_apply_modifier`. An object is placed with `mp_place_object`, and lists start with `mp_list_`.

Names from before, such as `mp_move`, `move` in C++ and `set` in Python, keep working.

## Lights and cameras

Lights and cameras are objects like any other, so you can place, rename and select them.

```python
key = scene.add_light("Key", "area", position=(2, 3, 2), look_at=(0, 1, 0), intensity=20)
key.change_light(color=(1, 0.9, 0.8))
camera = scene.add_camera("Picture", position=(0, 2, 6), look_at=(0, 1, 0), focal_length=50)
```

- A light is `directional`, `point`, `spot` or `area`. Its strength is not in watts: 5 is usual for a directional light, 50 for a point, 80 for a spot and 18 for an area.
- Both look at the middle of the scene until you point them somewhere else, and `look_at` does so at any time.
- Pictures use the newest camera.
- In Go, Rust, C++ and C, add the light first, then place it and point it: `LookAt`, `look_at` or `mp_look_at`.

## All of MacPoly's tools

Commands cover objects, lights, cameras, meshes, materials, modifiers, smoke, fire and fog, compositing, particles, forces, shattering, and the keys, curves and markers of animation. For everything else, such as animation strips, physics, sculpting, paint, rigs, UV maps, nodes and rendering, a script can use the same tools as AI agents. Every language has a typed function for each one:

```python
with macpoly.script("Light the room", needs=["tools.run"]) as scene:
    scene.tools.object_add_light(kind="area", name="Window", position=(2, 3, 2), width=2)
    scene.tools.render_frame(output_path="room.png", width=1280, height=720)
```

- [Save a Blender scene copy](PARITY_BLEND.md#save-a-new-blender-scene) with `scene.tools.export_blend()` for the report and `scene.tools.export_blend(output_path="Study.blend", accept_losses=True)` after approval. A confined script can only request the report. In CLI preview mode, `export_*` tools refuse an output path, even with folder access.
- `light_layers` splits a finished picture into matte light, reflections, glow, shadow and more for compositing: `scene.tools.light_layers(output_path="layers.exr", layers=["reflections", "glow"])`.
- Ask for `tools.run`. It covers every tool, so MacPoly tells the person that the script can change anything in the project.
- Name objects by their ID or their name.
- A reply holds the tool's own `result`, any `notes`, `pictures` and the `selection`.
- When a tool reads or writes a file, MacPoly asks for its folder first. A short path starts in the script's own folder.
- Tools and commands mix freely, and the whole script is still one undo step. Undo does not bring back files that a tool replaced.
- Tools that open, save or step through projects are left out.
- [Character Studio](CHARACTER_STUDIO_MCP.md) can create, edit, open and save recipes. [Compare two portraits](CHARACTER_STUDIO_MCP.md#preview-and-measure-before-insertion) or [review a GLB](CHARACTER_STUDIO_MCP.md#review-a-rigged-glb) directly from a recipe. Use `character_studio_add`, `character_studio_edit` and `character_studio_bake` for changes on the script’s scene copy.

| Language | How to reach the tools |
| --- | --- |
| Python | `scene.tools.object_add_light(kind="area")` |
| TypeScript | `scene.tools.objectAddLight({ kind: "area" })` |
| Go | `scene.Tools().ObjectAddLight(macpoly.ObjectAddLightTool{Kind: macpoly.Set("area")})` |
| Rust | `scene.tools().object_add_light(ObjectAddLightTool { kind: Some("area"), ..Default::default() })` |
| C++ | `macpoly::Tools(scene).object_add_light({.kind = "area"})`, with `macpoly_tools.hpp` |
| C | `mp_tool_object_add_light(scene, (mp_tool_object_add_light_settings){.kind = "area"})`, with `macpoly_tools.h` |

The **light** example does the same work in all six.

Three more examples, in Python and TypeScript, are good places to start:

- **crates** makes ten wooden crates of different sizes, turns and shades.
- **hero** adds a character with a walk and writes it for Godot.
- **picture** sets up a floor, a ball, a light and a camera, and renders a picture.

## Scripts that an AI agent writes

A script you run yourself is a normal program with your own rights. A script that an agent writes runs in a sandbox instead. It can work on the project, and that is all:

- It has no network, and it cannot see your home folder, other programs or their keys.
- It writes only in a temporary folder of its own, which is gone when the script ends. It cannot start other programs.
- MacPoly's tools work on the project. Tools and settings that use files are refused. `render_frame` still answers with its picture.
- It ends after two minutes, 4 GB of memory or 2 GB of files, and you can stop it at any time.

It can read the language it is written in, the parts of macOS that every program needs, and the name of this Mac.

## Python

Scripts use a Python on your Mac, version 3.9 or later. MacPoly finds the one from Apple and newer ones, such as Homebrew's. Pick one from the **Python** menu at the top of the window, or choose **Other…** for one in a virtual environment. **Automatic** prefers one you installed over Apple's.

If there is no Python on your Mac, you can get it from [python.org](https://www.python.org).

```python
import macpoly

with macpoly.script("Make a table", needs=["document.edit", "material.edit"]) as scene:
    oak = scene.add_material("Oak", base_color=(0.62, 0.42, 0.24, 1), roughness=0.5)
    top = scene.add("Top", "cube", position=(0, 0.75, 0), size=(1.2, 0.04, 0.7))
    top.set_material(oak)
```

## TypeScript

Scripts use the Node on your Mac, version 22.18 or later. You can get it from [nodejs.org](https://nodejs.org).

```ts
import { run } from "macpoly";

await run("Make a table", ["document.edit"], async (scene) => {
  await scene.add("Top", "cube", { position: [0, 0.75, 0], size: [1.2, 0.04, 0.7] });
});
```

## Go

Scripts use the Go on your Mac, version 1.22 or later. You can get it from [go.dev](https://go.dev).

```go
package main

import macpoly "macpoly.com/scripting"

func main() {
	macpoly.Main("Make a table", build, macpoly.EditDocument)
}

func build(scene *macpoly.Scene) error {
	top, err := scene.AddSized("Top", "cube", macpoly.Vector{1.2, 0.04, 0.7})
	if err != nil {
		return err
	}
	return top.Place(macpoly.Place{Position: &macpoly.Vector{0, 0.75, 0}})
}
```

## Rust

Scripts use the Rust on your Mac, version 1.88 or later. You can get it from [rust-lang.org](https://www.rust-lang.org). A script is one file and needs no Cargo project.

```rust
use macpoly::*;

fn main() {
    run("Make a table", &[Permission::EditDocument], |scene| {
        let top = scene.add_sized("Top", "cube", [1.2, 0.04, 0.7])?;
        top.place(Place { position: Some([0.0, 0.75, 0.0]), ..Default::default() })
    });
}
```

## C++

Scripts use C++20 and Apple's developer tools. To install them, run `xcode-select --install` in Terminal. A refused command throws `macpoly::Error`.

```cpp
#include "macpoly.hpp"

int main() {
    return macpoly::run("Make a table", macpoly::EditDocument, [](macpoly::Scene &scene) {
        scene.add("Top", "cube", {1.2, 0.04, 0.7}).place({.position = {0, 0.75, 0}});
    });
}
```

## C

C needs the same tools as C++. After an error every later call does nothing, and `mp_finish` prints the error, so a script checks once at the end.

```c
#include "macpoly.h"

int main(void) {
    mp_scene *scene = mp_open(MP_EDIT_DOCUMENT);
    mp_object top = mp_add_sized(scene, "Top", "cube", mp_vec(1.2, 0.04, 0.7));
    mp_place_object(top, (mp_place){.position = mp_vec(0, 0.75, 0)});
    return mp_finish(scene, "Make a table");
}
```

MacPoly compiles a Rust, C++ or C script each time you run it, which takes up to a few seconds. For a larger program, build it yourself with the libraries in `MacPoly.app/Contents/Resources/Scripting` and run the finished program as a script.

## From the command line

The tool is inside the app, at `MacPoly.app/Contents/Helpers/macpoly`. It works on a copy and never changes the project you name. Without `--project`, the script starts with an empty project, without a camera or a light.

```bash
macpoly script run stool.py --project room.macpoly --output room-with-stool.macpoly \
  --allow document.edit,mesh.read,mesh.edit,material.edit,modifier.edit -- 4
```

Everything after `--` goes to the script. `--files <folder>` lets tools read and write files in that folder. `--preview` runs it without saving. `--python` names the Python to use. A script that fails or is not allowed exits with code 3.

## Other languages

An executable file with a first line such as `#!/usr/bin/env ruby` runs as it is. MacPoly gives it two environment variables, `MACPOLY_SOCKET` and `MACPOLY_TOKEN`. The script connects to that Unix socket and sends one JSON-RPC 2.0 message on each line:

```json
{"jsonrpc":"2.0","id":1,"method":"session.open","params":{"token":"…","protocol":1,"permissions":["document.edit"]}}
{"jsonrpc":"2.0","id":2,"method":"session.run","params":{"commands":[{"op":"object.add","id":"…","meshID":"…","name":"Ball","primitive":"sphere"}]}}
{"jsonrpc":"2.0","id":3,"method":"session.tool","params":{"tool":"object_add_light","settings":{"kind":"area"}}}
{"jsonrpc":"2.0","id":4,"method":"session.finish","params":{}}
```

The changes are made after `session.finish`, once the script has ended without an error. The socket is private to you and exists only while the script runs.

[scripting-v1.json](../Schemas/scripting-v1.json) describes every command, its fields and its permission. IDs are UUIDs, and MacPoly answers with them in lowercase. `macpoly script describe` prints the same. [tools-v1.json](../Schemas/tools-v1.json) does so for the tools, and `macpoly script describe --tools` prints it. The commands of every language are written from it by `Scripts/scripting/generate.py`. The [design](../specs/SCRIPTING_SPEC.md) has the details.
