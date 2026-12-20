// Read only the generated local buffer for each glTF fixture.
const fs = require("node:fs"), path = require("node:path");
const validator = require("gltf-validator");
const base = path.resolve(process.argv[2]);
(async () => {
  const files = process.argv.length > 3 ? process.argv.slice(3) : ["Pane.glb", "Pane.gltf", "Arm.glb", "Arm.gltf"];
  for (const uri of files) {
    if (!/^[a-z0-9_-]+\.gl(?:b|tf)$/i.test(uri)) throw new Error(uri);
    const report = await validator.validateBytes(new Uint8Array(fs.readFileSync(path.join(base, uri))), {
      uri,
      externalResourceFunction: async name => {
        if (!/^Assets-[A-F0-9-]+\/Scene\.bin$/i.test(name)) throw new Error(name);
        return new Uint8Array(fs.readFileSync(path.join(base, name)));
      }
    });
    fs.writeFileSync(path.join(base, uri + ".validation.json"), JSON.stringify(report, null, 2));
    console.log(uri, report.issues.numErrors, report.issues.numWarnings);
    if (report.issues.numErrors || report.issues.numWarnings) {
      console.error(report.issues.messages.filter(m => m.severity <= 1));
      process.exitCode = 1;
    }
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
