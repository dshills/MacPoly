import { run } from "macpoly";

await run("Light and picture", async (scene) => {
  await scene.add("Floor", "plane", { size: [20, 0, 20] });
  const ball = await scene.add("Ball", "sphere", { position: [0, 1, 0] });
  await ball.setMaterial(await scene.addMaterial("Red", { baseColor: [0.8, 0.1, 0.1], roughness: 0.3 }));
  await scene.tools.environmentSet({ preset: "studio" });
  await scene.addLight("Key", "area", { position: [2, 3, 2], lookAt: [0, 1, 0], intensity: 20 });
  const camera = await scene.addCamera("Picture", { position: [0, 2, 6], lookAt: [0, 1, 0], focalLength: 50 });
  const { result: picture } = await scene.tools.renderFrame({ camera: camera.id, outputPath: "picture.png", width: 1280, height: 800 });
  console.log("Wrote", picture.outputPath);
});
