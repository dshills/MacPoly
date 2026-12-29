// With ajv 8 and ajv-formats on NODE_PATH, run node Scripts/Parity/grid_fill_parts.cjs /path/to/macpoly
const assert = require("node:assert/strict");
const {spawnSync} = require("node:child_process");
const path = require("node:path");
const Ajv = require("ajv/dist/2020");
const ajv = new Ajv({strict: false});
require("ajv-formats")(ajv);
const validate = ajv.compile(require("../../Schemas/automation-v1.schema.json"));
const source = path.resolve(__dirname, "../../Examples/StarterProp.macpoly");
const {points, faces} = require("../scripting/scenarios.json").duct.steps[0].with.geometry;
// Close the far end of the existing duct so "open edges" denotes just its near rim.
const walls = [...faces, [4, 7, 6, 5]];
const id = "1caa9808-617c-4a75-8f61-9543ea41b7d3";
const blob = values => Buffer.from(values.buffer).toString("base64");
const duct = {
  op: "mesh.add", id, meshID: "ad647972-4031-4724-a217-da0af7ce127a", name: "Duct",
  positions: blob(new Float64Array(points.flat())), counts: blob(new Uint32Array(walls.map(f => f.length))),
  indices: blob(new Uint32Array(walls.flat()))
};

function check(selector, valid) {
  const edit = {op: "mesh.edit", id, operation: "gridFill", settings: {span: 1, offset: -1, simple: false}, ...selector};
  const request = {version: 1, commands: [duct, edit, {op: "mesh.read", id, include: ["edges", "uvs", "materials"]}]};
  const run = spawnSync(process.argv[2], ["automate", source, "--request", "-", "--preview", "--json"],
                        {input: JSON.stringify(request), encoding: "utf8", timeout: 30000});
  assert.equal(run.status, valid ? 0 : 3, run.stderr || run.stdout);
  const reply = JSON.parse(run.stdout);
  assert.equal(reply.status, valid ? "ok" : "error");
  assert.equal(validate(request), valid, JSON.stringify(selector));
  if (!valid) return;
  const [, patch, mesh] = reply.result.reply.results;
  assert.equal(patch.resultCount, 1);
  assert.equal(patch.faceCount, 6);
  return mesh;
}

const indices = {edges: [3, 6, 9, 11]};
const named = {part: "open edges"};
assert.deepEqual(check(indices, true), check(named, true));
for (const other of [indices, {faces: [0]}, {vertices: [0]}, {target: "all"}]) {
  check({...named, ...other}, false);
}
for (const invalid of [{}, {part: ""}, {part: " "}, {part: 1}, {part: "x".repeat(501)}]) check(invalid, false);
console.log("Grid Fill matched by part and edge indices. Schema and CLI rejected all nine invalid requests.");
