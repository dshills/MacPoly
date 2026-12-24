/** Builds a stool. Give a number of legs to get something other than three. */
import { faces, type Geometry, lastResult, run, type Scene } from "macpoly";

const front = 2; // meters from the middle of the scene, toward you
const legs = Number(process.argv[2] ?? 3);

await run("Make a stool", ["document.edit", "mesh.read", "mesh.edit", "material.edit", "modifier.edit"], stool);

async function stool(scene: Scene) {
  const oak = await scene.addMaterial("Oak", { baseColor: [0.62, 0.42, 0.24, 1], roughness: 0.55, surfacePattern: "woodGrain" });

  const seat = await scene.add("Seat", "cylinder");
  await seat.place({ position: [0, 0.46, front], scale: [0.18, 0.02, 0.18] });
  await seat.mesh.inset(faces(highest(await seat.mesh.read())), { thickness: 0.15 });
  await seat.mesh.extrude(lastResult, { distance: -0.4 });
  await seat.addBevel({ width: 0.05, segments: 3 });
  await seat.setMaterial(oak);

  const parts = [seat];
  for (let number = 0; number < legs; number++) {
    const turn = (2 * Math.PI * number) / legs;
    const [x, z] = [Math.cos(turn), Math.sin(turn)];
    const lean = (8 * Math.PI) / 180;
    const leg = await scene.add(`Leg ${number + 1}`, "cylinder");
    await leg.place({
      position: [0.14 * x, 0.22, front + 0.14 * z],
      rotation: [z * Math.sin(lean / 2), 0, -x * Math.sin(lean / 2), Math.cos(lean / 2)],
      scale: [0.014, 0.225, 0.014],
    });
    await leg.setMaterial(oak);
    parts.push(leg);
  }
  await scene.select(parts);
  console.log(`Made a stool with ${legs} legs`);
}

function highest({ points, faces }: Geometry): number {
  const height = (face: readonly number[]) => face.reduce((sum, point) => sum + points[point]![1], 0) / face.length;
  return faces.reduce((best, face, i) => (height(face) > height(faces[best]!) ? i : best), 0);
}
