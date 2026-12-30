# glTF cameras and punctual lights

![Beacon with its camera and warm spotlight on one rotating parent at zero, half a second and one second](cutscene.png)

[Beacon](../bench/cutscene.goose) mounts the camera and a warm spotlight on
one animated pivot. A stationary point light and a directional fill light
reveal the rotation in the shadows. Each panel above was rendered after
reloading the GLB and sampling the pivot at 0, 0.5 or 1 second.

```sh
scripts/build bench/cutscene.goose build/beacon
build/beacon --allow-files . --allow-fork --
./goose-shot orbit --input build/beacon.glb --clip 0 --at f12 \
  --input-camera 0 --input-lights --size 640x544 --still build/key.png
```

[Breakwater](breakwater.md) brings a Blender dolly and lighting into a Goose film, adds a deforming lifebuoy and plays the combined shot in Godot.

## Choose what drives a shot

The film keeps its own framing, lights, environment and exposure by default.
glTF camera and light nodes remain in the imported hierarchy and survive a
glTF export even if the film uses different ones for rendering.

| Option | Effect |
| --- | --- |
| `--input-camera N` | Select zero-based glTF camera definition N. A shared definition uses the first active node in breadth-first order. |
| `--input-lights` | Replace direct light sources with the active scene's `KHR_lights_punctual` nodes. Keep the film environment. |
| `--export-camera` | Add the film's active camera as a root, including its projection and active viewport aspect. |
| `--export-lights` | Add supported film lights as roots. Reject rectangular emitters and directional lights with a nonzero angular radius. |

Choose the camera and lights independently. Selecting a missing camera or
an input with no punctual light nodes produces a diagnostic. Input nodes
export automatically, so combining the input and export switches for the same
channel is rejected. Camera overrides like `--fit` affect the render while
the stored input node preserves the original framing.

Both `--export` and `--export-animation` support the export switches.
Use `--clip N` and `--export-animation` together to sample imported parent
motion. The transform writer requires stable hierarchy, camera intrinsics
and light parameters across the clip. This path handles files with visible
mesh geometry. OBJ has no corresponding camera or light nodes.

## Author a node hierarchy

```goose
import shot from "../src";

fn main() {
    var scene = Scene {};
    var prop = Mesh {};
    box(prop,float3_1);
    instance(scene,add_mesh(scene,prop),Transform {},Material {});

    let arm = add_node(scene,-1,Transform {},"Arm");
    let eye = add_node(scene,arm,at(v(0,0,5)),"Camera");
    let lamp = add_node(scene,arm,at(v(0.3,0.1,4)),"Key");
    let lens = cutscene::Lens { yfov: 0.68,aspect: 16.0/9,near: 0.05,far: 30 };
    let spot = cutscene::Lamp { cutscene::Kind.Spot,v(1,0.8,0.6),12000,10,0.12,0.44 };
    assert(cutscene::camera(scene,eye,lens) == "");
    assert(cutscene::light(scene,lamp,spot) == "");

    var keys: Transform[>..] = [];
    append_pose(keys,scene);
    scene.nodes[arm].local.rotation = spin(v(0,1,0),0.7);
    append_pose(keys,scene);
    scene.nodes[arm].local = Transform {};
    let file = "build/arm-shot.glb";
    assert(save_animation(scene,file,[0,1],keys,"Swing") == "");

    var pose = Scene {};
    assert(load_scene_at(pose,file,0,0.5) == "");
    assert(cutscene::activate(pose,find_node(pose,"Camera"),true) == "");
    let frame = view(pose.camera,640,360);
    let center = project(frame,float3_0);
    assert(abs(center.x-319.5) < 0.001 && abs(center.y-179.5) < 0.001);
}
```

`cutscene::activate` takes a **node index**. Use
`cutscene::camera_node(scene,0)` to resolve a camera definition or
`find_node` for a named node. Check for −1 when resolving names. Passing
−1 keeps the film camera. The last argument enables imported lights.
After editing local transforms, call `evaluate_nodes` for geometry and
activate the chosen optical nodes again. To add an existing film setup to
the hierarchy, call `cutscene::capture(scene,true,true,16.0/9)` once
before saving. This leaves an unsupported area light or solar disk as an
explicit error and preserves the original node list.

## Units, projection and attenuation

- Cameras look along local −Z with local +Y up. Spots and directional lights
  shine along local −Z. Parent transforms place the origins. Rotations
  determine the axes. Node scale does not resize a light cone or change
  a camera's field of view.
- Perspective `Lens.yfov` is vertical radians. Active `Camera.fov` is
  vertical degrees. A positive `aspect` gives the gate width divided by
  its height. A different output ratio shows the full gate with overscan
  on the extra axis. Zero follows the viewport. `far = 0` leaves perspective
  depth unbounded.
- For orthographic cameras set `xmag` and `ymag` to positive half-extents,
  with a finite far plane. A zero glTF near plane round-trips exactly.
  Rendering uses a small positive near plane up to 10⁻⁸ units to support
  reciprocal depth. Capturing an unbounded orthographic film uses a far
  distance of 1,000 units or twice the near distance, whichever is greater.
- One glTF unit is one metre. `Lamp.intensity` is candela for point and spot
  lights and lux on a perpendicular surface for directional lights. The
  renderer multiplies linear RGB by intensity divided by 683. Film capture
  applies the inverse conversion, using the peak channel as strength and
  normalizing the color. This fixed luminous efficacy matches Blender's
  standard glTF conversion. It is an RGB approximation.
- Points and spots use inverse-square falloff. A positive range R multiplies
  it by `max(0, 1 - (distance/R)^4)`. Spot `inner` and `outer` are half-angles
  in radians with 0 ≤ inner < outer ≤ π/2. Light is full inside the inner
  cone, zero beyond the outer cone and smoothly interpolated between
  the two angle cosines. Directional light has no distance attenuation.

## Independent verification

[The CLI checks](../tests/cutscene_export.py) exercise both projections,
clip rejection, mixed material and light extensions, invalid bindings and
unsupported required extensions. For the Blender 4.3.2 and Khronos check,
install the pinned validator under `build/engine` and run

```sh
npm install --prefix build/engine gltf-validator@2.0.0-dev.3.10
python3 tests/engine/cutscene.py
```

[The Blender harness](../tests/engine/cutscene_blender.py) compares the
default camera and punctual-light exports with their round trips, including
world transforms, lens settings, energy and projections of three targets.
It also checks an animated parent before and after Goose resampling. At
three times, normalized framing, axial depth, light position and light
direction each agreed within 0.00002 of the Goose samples.
