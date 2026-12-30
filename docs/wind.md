# Shared vegetation wind

One travelling gust can drive multiple instances of a [tree](species.md)
and [grass clump](grass.md). Each mesh carries a single set of rest pivots.
The field samples the world position of the instance root at an absolute
time, so seeking has no dependence on previous frames.

The example exports two copies of a tree, with a clump between them.
The pulse travels along +X at two world units per second. It reaches the
first tree at one second, the grass at two and the other tree at three.

```goose
import shot from "../src";

fn main() {
    var wood = Mesh {};
    var leaves = Mesh {};
    var tree = species::Tree {};
    let p = species::oak(17);
    assert(species::grow(wood,leaves,tree,p,species::Stage.Mature,species::Detail.Reduced) == "");
    var blades = Mesh {};
    var clump = grass::Clump {};
    let patch = grass::Patch { height: 0.72, width: 0.04 };
    assert(grass::grow(blades,clump,patch,3) == "");

    var s = Scene {};
    let bark = add_mesh(s,wood);
    let crown = add_mesh(s,leaves);
    let tuft = add_mesh(s,blades);
    let brown = add_material(s,Material { albedo: v(0.27,0.12,0.05) });
    let green = add_material(s,Material { albedo: v(0.17,0.45,0.08) });
    for x in [2,6] {
        let t = at(v(x,0,0));
        instance(s,bark,t,brown);
        instance(s,crown,t,green);
    }
    let tint,err = grass::material(s,patch);
    assert(err == "");
    instance(s,tuft,at(v(4,0,1.3)),tint);

    var b = wind::Binding {};
    var weights = wind::Bundle {};
    assert(wind::bind_bark(b,tree,wood) && wind::register(weights,s,bark,b) == "");
    assert(wind::bind_leaves(b,tree,leaves) && wind::register(weights,s,crown,b) == "");
    assert(wind::bind_grass(b,clump,blades) && wind::register(weights,s,tuft,b) == "");
    let f = wind::Field { seed: 351, strength: 0.32, speed: 2, width: 1.5, loop_seconds: 8 };
    let response: f32[5] = [1,1,0.75,0.75,1.25];
    assert(wind::save(weights,s,f,"build/gust",response) == "");
}
```

## Motion and limits

`wind::sample` returns the world XZ gust vector. Its magnitude is an
angular scale in radians, peaking at `strength` (0–0.75). The moving
front starts at `origin` and travels in `direction`. `width` is the
half-width in world units. Turbulence from 0 to 1 changes the heading
using a seeded wave relative to the front. Set `loop_seconds` to zero
for a single gust. Otherwise the period must accommodate the full pulse
width at the selected speed.

`wind::motion(field, transform, seconds, response)` converts the gust to
a local rotation axis for a positive uniformly scaled instance. Responses
range from 0 to 2. Use the same response and transform for all parts of
a tree. `wind::deform` evaluates into a separate output mesh from the rest
mesh and binding. A zero angle copies the pose exactly, including UV1.

Trunk and limb centres move by nested rotations. A leaf flutters about
its socket, then rides the twig, branch and trunk. Thinner limbs bend
farther. The basal ring and cap are fixed. Blade flex increases with
squared height and decreases with stiffness. Matching tree sockets and
grass tips follow the same motion across distance levels. Each binding's
`reach` bounds local displacement per radian by summing individual arc
length bounds. The export multiplies by field strength and response.

## Godot 4

Copy the [adapter](../engine/godot/goose_wind.gd) and
[shader](../engine/godot/goose_wind.gdshader) into one folder. Keep
`gust.glb`, `gust.wind.json` and `gust.wind.bin` together. The GLB is
the static fallback. The adapter loads it at runtime, checks the source
order, builds one shared weighted mesh per binding and tangent layout
and assigns per-instance response and culling margins.

```gdscript
extends Node3D
var wind = preload("res://goose_wind.gd").new()
var seconds := 0.0

func _ready():
    var error := wind.load_bundle("res://gust")
    if not error.is_empty():
        push_error(error)
        set_process(false)
        return
    add_child(wind.model)

func _process(delta):
    seconds += delta
    wind.seek(seconds)
```

The version 1 JSON stores field parameters, mesh byte offsets and counts,
glTF node indices, response and local displacement bounds. Each mesh
block starts with its float32 XYZ positions, then 64 bytes per vertex.
The four little-endian float32 vectors map to these attributes.

| Attribute | XYZ | W |
|---|---|---|
| CUSTOM0 | Trunk pivot or blade root | Sway or flex |
| CUSTOM1 | Primary branch pivot | Branch response |
| CUSTOM2 | Twig pivot | Twig response |
| CUSTOM3 | Leaf socket | Flutter phase, zero disables |

The adapter rejects occupied custom channels and incompatible vertex
order. It preserves color and restores both authored UV sets from the
GLB when Godot swaps them on import. Two instances can use different
base and occlusion textures without changing the UV layout of their
shared mesh. The example material handles base color, alpha cutout,
glTF roughness and metallic maps,
normal detail and occlusion. For additional material features, carry
the shader's vertex stage into the target material. Keep model scale
positive and uniform throughout the node hierarchy. Include the JSON
and binary assets in game exports.

## Verification

Run `python3 tests/engine/wind.py` with the project's Godot and glTF
Validator dependencies. Add `--render` with a display to exercise the
actual game shader and write four frames to `build/engine`. On Godot
4.7.2 the engine's CPU probe over the loaded attributes matched 120 Goose
samples within 0.000001 local units. The three peaks
arrived at 1, 2 and 3 seconds. On Mesa llvmpipe the projected tree centre
moved from 158.3 to 179.6 pixels, repeated at nine seconds and returned
to rest after the pulse.
