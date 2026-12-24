import { run } from "macpoly";

await run("Light and picture", ["document.edit", "material.edit", "tools.run"], async (scene) => {
  await scene.add("Floor", "plane", { scale: [10, 1, 10] });
  const ball = await scene.add("Ball", "sphere", { position: [0, 1, 0] });
  await ball.setMaterial(await scene.addMaterial("Red", { baseColor: [0.8, 0.1, 0.1], roughness: 0.3 }));
  await scene.tools.environmentSet({ preset: "studio" });
  await scene.tools.objectAddLight({ kind: "area", name: "Key", position: [2, 3, 2], target: [0, 1, 0], intensity: 20 });
  const { result: camera } = await scene.tools.objectAddCamera({ name: "Picture", position: [0, 2, 6], target: [0, 1, 0] });
  const { result: picture } = await scene.tools.renderFrame({ camera: camera.name, outputPath: "picture.png", width: 1280, height: 800 });
  console.log("Wrote", picture.outputPath);
});
