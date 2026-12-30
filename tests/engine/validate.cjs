const {readFileSync} = require("node:fs");
const {createRequire} = require("node:module");
const {resolve} = require("node:path");
const local = createRequire(resolve("build/engine/package.json"));
const [expected, ...paths] = process.argv.slice(2);
if (local("gltf-validator/package.json").version !== expected)
    throw Error("Install gltf-validator@" + expected + " under build/engine");
const validator = local("gltf-validator");
async function check() {
    for (const path of paths) {
        const {issues} = await validator.validateBytes(new Uint8Array(readFileSync(path)), {uri: path});
        console.log(path, issues.numErrors, "errors,", issues.numWarnings, "warnings");
        if (issues.numErrors || issues.numWarnings)
            throw Error(JSON.stringify(issues.messages.filter(item => item.severity <= 1)));
    }
}
check().catch(error => { console.error(error); process.exitCode = 1; });
