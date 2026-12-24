import { run } from "macpoly";

await run("Walking hero", ["tools.run"], async (scene) => {
  const { result: hero } = await scene.tools.characterAdd({ name: "Robin", moves: ["walk"] });
  const { result: game } = await scene.tools.gameAssetExport({
    objects: [hero.objectID], engine: "godot", clips: [hero.clips[0].clip], outputPath: "robin.glb", overwrite: true,
  });
  console.log("Wrote", game.files[0].path);
});
