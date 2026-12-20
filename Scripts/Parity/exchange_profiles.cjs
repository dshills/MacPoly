// Read only the generated local buffer for each glTF fixture.
const fs = require("node:fs"), path = require("node:path");
const validator = require("gltf-validator");
const base = path.resolve(process.argv[2]);
(async () => {
  for (const uri of ["Pane.glb", "Pane.gltf", "Arm.glb", "Arm.gltf"]) {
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
