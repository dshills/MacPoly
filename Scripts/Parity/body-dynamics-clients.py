"""Run each generated Studio client against a private MacPoly CLI."""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
cases = {
    'py': '''import macpoly
with macpoly.script("Natural", needs=["tools.run"]) as scene:
    reply = scene.tools.character_studio_recipe(preset="Theo", changes={"dynamicsPreset": "natural-v1"})
    recipe = reply.result["recipe"]
    assert recipe["version"] == 5 and all(recipe[k]["enabled"] for k in
        ("breastDynamics", "lowerBodyDynamics", "upperBodyDynamics"))
''',
    'ts': '''import { run } from "macpoly";
await run("Natural", ["tools.run"], async (scene) => {
    const r = await scene.tools.characterStudioRecipe({preset: "Theo", changes: {dynamicsPreset: "natural-v1"}});
    if ((r.result as any).recipe.version !== 5) throw Error("Wrong version");
});
''',
    'go': '''package main
import ("fmt"; "macpoly.com/scripting"; "encoding/json")
func main() {
    macpoly.Main("Natural", func(s *macpoly.Scene) error {
        r, err := s.Tools().CharacterStudioRecipe(macpoly.CharacterStudioRecipeTool{
            Preset: macpoly.Set("Theo"), Changes: map[string]any{"dynamicsPreset":"natural-v1"},
        })
        if err != nil { return err }
        var v struct{Recipe struct{Version int}}
        if json.Unmarshal(r.Result, &v) != nil || v.Recipe.Version != 5 { return fmt.Errorf("wrong version") }
        return nil
    }, macpoly.RunTools)
}
''',
    'rs': '''use macpoly::*;
fn main() {
    run("Natural", &[Permission::RunTools], |s| {
        let patch = Json::parse(r#"{"dynamicsPreset":"natural-v1"}"#)?;
        let r = s.tools().character_studio_recipe(CharacterStudioRecipeTool {
            changes: Some(&patch), preset: Some("Theo"), ..Default::default()
        })?;
        assert_eq!(r.result.get("recipe").unwrap().get("version").unwrap().number(), Some(5.0));
        Ok(())
    });
}
''',
    'c': r'''#include "macpoly.h"
#include "macpoly_tools.h"
int main(void) {
    mp_scene *s = mp_open(MP_RUN_TOOLS);
    mp_tool_reply r = mp_tool_character_studio_recipe(s, (mp_tool_character_studio_recipe_settings){
        .changes="{\"dynamicsPreset\":\"natural-v1\"}", .preset="Theo"});
    if (mp_failed(s) || mp_value(mp_get(mp_get(r.result, "recipe"), "version")) != 5) return 1;
    return mp_finish(s,"Natural");
}
''',
    'cpp': '''#include "macpoly.hpp"
#include "macpoly_tools.hpp"
#include <stdexcept>
int main() {
    return macpoly::run("Natural", macpoly::RunTools, [](macpoly::Scene &s) {
        auto r = macpoly::Tools(s).character_studio_recipe({.changes=R"({"dynamicsPreset":"natural-v1"})", .preset="Theo"});
        if (mp_value(mp_get(mp_get(r.result, "recipe"), "version")) != 5) throw std::runtime_error("wrong version");
    });
}
''',
}

failed = []
for ext in sys.argv[2:] or cases:
    with tempfile.TemporaryDirectory(prefix="studio-motion-") as folder:
        source = Path(folder) / ("natural." + ext)
        source.write_text(cases[ext])
        result = subprocess.run([sys.argv[1], "script", "run", source, "--output", Path(folder) / "made.macpoly",
                                 "--libraries", root / "Scripts", "--json", "--allow", "tools.run"],
                                capture_output=True, text=True)
        if result.returncode:
            print(ext, result.stdout, result.stderr, flush=True)
            failed.append(ext)
        else:
            print(ext, "PASS Natural v1", flush=True)
if failed:
    sys.exit("Check " + ", ".join(failed))
