import { run } from "macpoly";

await run("Light and sculpt", ["document.edit", "tools.run"], async (scene) => {
  const ball = await scene.add("Clay ball", "sphere");
  const light = await scene.tools.objectAddLight({ kind: "area", name: "Window", position: [2, 3, 2], width: 2 });
  await scene.tools.meshSculptStroke({ object: ball.id, brush: "draw", points: [[0, 0, 0.5], [0.15, 0, 0.45]], radius: 0.2, strength: 0.8 });
  await scene.tools.objectPhysics({ action: "apply", objects: [ball.id], kind: "rigid", mass: 2 });
  console.log("light", light.selection.length, "selected");
});
