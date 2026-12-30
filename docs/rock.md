# Outcrops and river stones

Use `rock::build(mesh, info, profile, max_triangles)` to replace a mesh and its
metadata. It returns an empty string on success. A profile describes one
formation in world units. Keep the bedding normal and layer spacing across
fragments, vary the seed and scale, and translate each piece onto the slope.

This example builds a cliff, a projecting shelf, a fan of scree and a rounded
stone. The slope falls 16 cm per metre along X.

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var m = Mesh {};
    rectangle(m,float3_0,v(8,-1.28,0),v(0,0,-5));
    instance(s,add_mesh(s,m),Transform {},Material { albedo: v(0.26,0.22,0.16) });
    let sandstone = Material { albedo: v(0.51,0.32,0.18), roughness: 0.88 };
    let slope = v(0.16,1,0);
    var info = rock::Info {};
    var p = rock::Profile {
        seed: 35, size: v(3.1,2.4,2.3), bedding: v(0.18,1,0.05),
        layer_spacing: 0.38, layer_depth: 0.14, boxiness: 0.96,
        wear: 0.09, cuts: 13, levels: 5, detail_size: 0.19, masks: true,
    };
    assert(rock::build(m,info,p,8192) == "");
    let cliff,ok = rock::seat(m,v(-1,0.16,0),slope,0.24);
    assert(ok);
    instance(s,add_mesh(s,m),cliff,sandstone);

    // Independent shelf overlapping the cliff, with an open underside.
    p.size = v(3.6,0.58,2.3);
    p.seed = 13;
    p.levels = 4;
    assert(rock::build(m,info,p) == "");
    instance(s,add_mesh(s,m),at(v(-0.49,1.35,0)),sandstone);
    p.levels = 2;
    p.masks = false;
    var state: u32 = 125;
    for i in 23 {
        p.seed += 1;
        p.size = v(0.72,0.35,0.55)*(0.31+next_random(state));
        let x = 0.3+2.7*next_random(state);
        let z = -0.5+2.3*next_random(state);
        assert(rock::build(m,info,p) == "");
        let t,placed = rock::seat(m,v(x,-0.16*x,z),slope,0.22);
        assert(placed);
        instance(s,add_mesh(s,m),t,sandstone);
    }
    let rounded = rock::Profile {
        size: v(1.3,0.68,0.89), boxiness: 0, wear: 1, cuts: 0,
        layer_depth: 0, chips: 0.025, detail_size: 0.28, levels: 4,
    };
    assert(rock::build(m,info,rounded) == "");
    let stone,placed = rock::seat(m,v(2,-0.32,-1),slope,0.15);
    assert(placed);
    instance(s,add_mesh(s,m),stone,Material { albedo: v(0.22,0.27,0.30), roughness: 0.35 });
    s.suns.push(Sun { v(-0.4,-1,-0.6),2,v(3.8,3.4,2.9) });
    s.environment = v(0.4,0.46,0.52);
    s.camera.eye = v(5,3.5,9);
    assert(save_scene(s,"build/rock.glb") == "");
}
```

## Shape and placement

- `size` is the full uncut envelope. Dimensions must lie in 0.0001–100000,
  with at most a 1000-fold difference. The base at local zero and +Y axis
  stay fixed. `info.lo` and `info.hi` are the actual local bounds.
- `boxiness` blends the initial ellipsoid toward a box. Up to 48 random
  planes cut it. `wear` softens the intersection bands and blends face
  normals toward smooth normals. Both controls range from 0 to 1.
- `chips` and `layer_depth` indent the radius by up to 0.25 each. Bedding
  uses the nonzero local plane normal. Set `layer_spacing` and `detail_size`
  to positive distances at least one millionth of the largest dimension.
  Fine details below the triangle spacing can alias.
- `rock::triangles(levels)` gives exactly 8 × 4^levels faces at levels 0–7.
  Dropping a level retains every coarser sample position. Reuse the
  high-detail translation and proxy across levels to avoid a visible jump.
- `rock::seat` projects the actual mesh onto a plane normal and returns a
  translation and success flag. A burial of 0 touches the surface, 1 sinks
  the entire piece. Its translation preserves the bedding direction.
  A piece has one radius per direction. Build unsupported shelves and
  cavities from separate meshes. `rock::collider(info, translation)`
  produces a conservative static box per piece for axis-aligned placements.

Each face has three independent corners with box-projected UVs in world
units. Weld by position for topology operations. Set `masks` to populate
`info.masks` in vertex order with upward exposure, bedding fissures and fine
weathering. These are authoring values in 0–1. Bake them before GLB export
if a target shader needs them. Standard mesh normals and UVs travel in GLB.
