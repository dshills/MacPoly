/**
 * Scripts that change a MacPoly project. Node 22.18 or later, no other packages.
 *
 *     import { all, run } from "macpoly";
 *
 *     await run("Add a post", ["document.edit", "mesh.edit"], async (scene) => {
 *       const post = await scene.add("Post", "cube");
 *       await post.mesh.bevel(all, { width: 0.02 });
 *     });
 *
 * Everything happens on a copy. It becomes one undo step when the function
 * ends without an error. Run it in MacPoly or with "macpoly script run".
 */
import { Connection } from "./connection.ts";
import { type Permission, protocol, Scene } from "./commands.ts";

export { all, edges, faces, lastResult, newID, ScriptError, vertices } from "./connection.ts";
export type { Color, Geometry, Json, Parts, Place, Quaternion, Step, ToolReply, Vector } from "./connection.ts";
export * from "./commands.ts";
export * from "./tools.ts";

type Work = (scene: Scene) => Promise<void> | void;

/**
 * Opens the project MacPoly started this program for and calls `work`. The label names the undo step.
 * Without `needs`, MacPoly works out from the script what it needs.
 */
export async function run(label: string, needs: readonly Permission[], work: Work): Promise<void>;
export async function run(label: string, work: Work): Promise<void>;
export async function run(label: string, first: readonly Permission[] | Work, second?: Work): Promise<void> {
  const [needs, work] = typeof first === "function" ? [[], first] : [first, second!];
  const { MACPOLY_SOCKET: path, MACPOLY_TOKEN: token } = process.env;
  if (!path || !token) throw new Error("Run this script in MacPoly, or with: macpoly script run <script> --project <project> --preview");
  const connection = new Connection(path);
  try {
    await connection.call("session.open", { token, protocol, client: "typescript", ...(needs.length > 0 && { permissions: needs }) });
    await work(new Scene(connection));
    await connection.settle();
    await connection.call("session.finish", { label });
  } finally {
    // Without session.finish, MacPoly drops the copy.
    connection.close();
  }
}
