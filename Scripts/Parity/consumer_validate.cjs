// Validate embedded GLB bytes. No external resource loader is registered.
const fs = require("node:fs");
const path = require("node:path");
const [library, input, output] = process.argv.slice(2);
const validator = require(library);

async function run() {
    const cases = JSON.parse(fs.readFileSync(path.join(output, "schedule.json")));
    for (const name of Object.keys(cases)) {
        const uri = name + ".glb";
        const bytes = fs.readFileSync(path.join(input, uri));
        const report = await validator.validateBytes(new Uint8Array(bytes), {uri, format: "glb"});
        fs.writeFileSync(path.join(output, name + "-khronos.json"), JSON.stringify(report, null, 2));
    }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
