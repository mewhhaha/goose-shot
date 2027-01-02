# Team colors on a shared shield

The [compass shield](../examples/game/shield.goose) has a painted face and
a brass relief. Swap the enamel without making a second mesh. Each finish
uses the same engraved texture. This comparison renders the exported GLB.

| Default | Ember | Tide |
| --- | --- | --- |
| ![Jade enamel](shield-Jade.png) | ![Vermilion enamel](shield-Ember.png) | ![Ultramarine enamel](shield-Tide.png) |

```sh
scripts/build examples/game/shield.goose
build/shield --allow-files . -- --at f0 --export build/shield.glb
build/shield --allow-files . -- --at f0 --spp 48 --input build/shield.glb --still build/jade.png
build/shield --allow-files . -- --at f0 --spp 48 --input build/shield.glb --variant Ember --still build/ember.png
build/shield --allow-files . -- --at f0 --spp 48 --input build/shield.glb --variant Tide --still build/tide.png
```

For a runtime team switch with chipped paint and a baked relief, see [Wayfinder in Godot](wayfinder.md).

## Name and bind a look

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var plate = Mesh {};
    box(plate,v(1,1,0.07));
    let plain = add_material(s,Material {});
    let red = add_material(s,Material { albedo:v(0.79,0.044,0.028) });
    assert(name_material(s,plain,"Steel") == "");
    assert(name_material(s,red,"Vermilion") == "");
    let id = add_mesh(s,plate);
    instance(s,id,Transform {},plain);
    instance(s,id,at(v(2,0,0)),plain);
    assert(add_variant(s,"Ember") == "");
    assert(bind_variant(s,0,"Ember",red) == "");
    assert(select_variant(s,"Ember") == "");
    assert(s.instances[0].material == red && s.instances[1].material == plain);
    assert(save_scene(s,"build/plates.glb") == "");
    assert(select_variant(s,"") == "" && s.instances[0].material == plain);
}
```

* `name_material` assigns a display name to a material ID. Read it with
  `material_name`. Imported display names may repeat.
* `add_variant` declares a unique, nonempty UTF-8 name. Use
  `variant_name(s,i)` for each index in `s.variant_names.len`. Names
  are case-sensitive. An unknown name leaves the current selection intact.
* `bind_variant` takes the **instance index**, variant name and material
  ID. Each imported primitive has its own instance. A variant can override
  many instances, once per instance. Declare all bindings before previewing.
* `select_variant` changes the materials used for rendering and picking.
  Switching looks restores the default on any unmapped primitive. An
  empty name resets the whole scene. The CLI's `--variant` applies after
  loading the input and applying texture overrides.

## Export and verify

Export retains the original material on each primitive, even during
a preview. All overrides travel as optional `KHR_materials_variants`
metadata. A reader that ignores that extension displays the defaults.
Goose Shot also reads files that mark it required. Name tables, mappings
and their materials must stay fixed throughout a transform animation.

Placements with identical ordered primitives share a glTF mesh. Each
primitive must match in geometry, default material, authored tangent stream
and ordered overrides. Different mappings can still
share position, normal, UV and index buffers. An authored tangent applies
to every look. Without one, the default and overrides must use the same
normal or directional UV set to share a generated tangent. When they
require different charts, Goose Shot uses the active triangle’s UV
gradients and omits the generated stream. The glTF validator can report
`MESH_PRIMITIVE_GENERATED_TANGENT_SPACE` because other readers may derive
a different frame. Supply an explicit tangent or use a common chart when
you need the same basis in those readers.

There is one stricter case. If the default material has an anisotropy
texture and no exported normal map, glTF requires a tangent stream on
the primitive. A variant on another chart would leave the default
without that stream. Export then fails before replacing the file,
even while previewing another look. Supply an authored `TANGENT` or
use a common UV set for the directional and normal maps.

The [CLI regression](../tests/variant_export.py) adds a direction map
to Jade and a second UV set for Ember’s normal map. These views use
the same explicit frame on both materials. Each pair shows Jade and
Ember at frame zero with 48 samples per pixel.

| Input glTF | Exported GLB |
| --- | --- |
| ![Jade and Ember before export](gallery/brush-reference.png) | ![Jade and Ember after export](gallery/brush-export.png) |

Run the regular suite first. The additional glTF Transform check reads
the test assets twice, enabling extension support on the second read.

```sh
./goose-shot test
npm install --prefix build/variants-reader --ignore-scripts --no-save --no-package-lock @gltf-transform/core@4.2.1 @gltf-transform/extensions@4.2.1
node tests/engine/variants.cjs
```
