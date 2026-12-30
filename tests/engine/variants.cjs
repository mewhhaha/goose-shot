// Run after tests/variant_export.py. Install glTF Transform in build/variants-reader.
const {strict: assert} = require("node:assert");
const {createRequire} = require("node:module");
const {resolve} = require("node:path");
const local = createRequire(resolve("build/variants-reader/package.json"));
const {NodeIO, Logger} = local("@gltf-transform/core");
const {ALL_EXTENSIONS} = local("@gltf-transform/extensions");
const extension = "KHR_materials_variants";

function choose(primitive, name) {
    const mappings = primitive.getExtension(extension)?.listMappings() ?? [];
    const match = mappings.find(m => m.listVariants().some(v => v.getName() === name));
    return match?.getMaterial() ?? primitive.getMaterial();
}

async function check(path) {
    const basic = await new NodeIO().setLogger(new Logger(Logger.Verbosity.ERROR)).read(path);
    const plain = basic.getRoot().listMeshes().map(m => m.listPrimitives()[0].getMaterial().getName());
    assert.deepEqual(plain, ["Jade", "Brass"]);
    const doc = await new NodeIO().registerExtensions(ALL_EXTENSIONS).read(path);
    const root = doc.getRoot();
    const [face, rim] = root.listMeshes().map(m => m.listPrimitives()[0]);
    assert.equal(root.listTextures().length, 1);
    const tex = root.listTextures()[0];
    const variants = root.listExtensionsUsed().find(e => e.extensionName === extension);
    assert.deepEqual(variants.listVariants().map(v => v.getName()), ["Ember", "Tide"]);
    for (const [team, label, channel] of [["", "Jade", 1], ["Ember", "Vermilion", 0], ["Tide", "Ultramarine", 2]]) {
        const finish = choose(face, team);
        const rgb = finish.getBaseColorFactor().slice(0, 3);
        assert.equal(finish.getName(), label);
        assert.equal(Math.max(...rgb), rgb[channel]);
        assert.equal(finish.getBaseColorTexture(), tex);
        assert.equal(choose(rim, team), rim.getMaterial());
    }
    console.log(path, "glTF Transform resolved both variants, shared enamel texture and fallback");
}
(async () => {
    for (const path of ["build/variants/shield.glb", "build/variants/shield.gltf"]) await check(path);
})().catch(err => { console.error(err); process.exitCode = 1; });
