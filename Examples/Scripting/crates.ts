import { all, lastResult, run } from "macpoly";

const between = (low: number, high: number) => low + Math.random() * (high - low);

await run("Ten crates", ["document.edit", "mesh.edit", "material.edit", "modifier.edit"], async (scene) => {
  for (let i = 0; i < 10; i++) {
    const size = between(0.6, 1.1);
    const crate = await scene.add(`Crate ${i + 1}`, "cube", {
      position: [(i % 5) * 1.5, size / 2, Math.floor(i / 5) * 1.5],
      rotation: [0, between(0, 90), 0],
      // A cube is 2 m wide, so half the size is the scale.
      scale: [size / 2, size / 2, size / 2],
    });
    // A sunken panel on every side.
    await crate.mesh.inset(all, { thickness: 0.1, individual: true });
    await crate.mesh.extrude(lastResult, { distance: -0.04, individual: true });
    await crate.addBevel({ width: 0.01 });
    const shade = between(0.8, 1.2);
    await crate.setMaterial(await scene.addMaterial(`Wood ${i + 1}`, {
      surfacePattern: "woodGrain", baseColor: [0.55 * shade, 0.35 * shade, 0.2 * shade],
    }));
  }
  console.log("Made 10 crates");
});
