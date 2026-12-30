# Scatter shared meshes on a surface

`scatter::place` appends instances to a scene. Register each prototype's
mesh and material once. A placement surface can be part of the scene or
an invisible proxy. Supply its local mesh and world transform separately.
The mask contains one density from 0 to 1 per surface position.

This example tips the bank by about 20 degrees, stretches it nonuniformly
and keeps a trail through the centre. Both sides use the same two rocks.

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var field = terrain::Field {};
    let grid = terrain::Grid { 17,17,v(-2,0,-2),float2 { 0.25,0.25 } };
    assert(terrain::build(field,grid) == "");
    var ground = Mesh {};
    assert(terrain::tile(ground,field,0,0,17,17) == "");
    let xf = Transform { rotation: spin(v(1,0,0),0.35), scale: v(2,0.6,1.25) };
    instance(s,add_mesh(s,ground),xf,Material { albedo: v(0.22,0.16,0.08) });
    var mask: f32[>..] = [];
    for pt in ground.positions {
        mask.push(if abs(pt.x) <= 0.5 { 0 } else { 1 });
    }

    var m = Mesh {};
    var info = rock::Info {};
    let basalt = add_material(s,Material { albedo: v(0.19,0.21,0.22), roughness: 0.76 });
    let sandstone = add_material(s,Material { albedo: v(0.57,0.43,0.27), roughness: 0.91 });
    let dark = rock::Profile { size: v(0.5,0.34,0.36), seed: 33, levels: 2 };
    let pale = rock::Profile { size: v(0.32,0.19,0.28), seed: 52, cuts: 3, wear: 0.84, levels: 2 };
    assert(rock::build(m,info,dark) == "");
    let a = scatter::Prototype { add_mesh(s,m),basalt,1 };
    assert(rock::build(m,info,pale) == "");
    let b = scatter::Prototype { add_mesh(s,m),sandstone,2 };

    let plan = scatter::Plan {
        seed: 890, count: 100, spacing: 0.39, min_slope: 15, max_slope: 25,
        min_scale: 0.45, max_scale: 1.12, tilt: 4, max_attempts: 5000,
    };
    let result,err = scatter::place(s,ground,xf,[a,b],plan,mask);
    assert(err == "" && result.placed == 100);
    assert(result.unique_meshes == 2 && result.unique_triangles == 256);
    for obj in s.instances[result.first_instance..] {
        assert(abs(obj.transform.translation.x) > 1);
    }
    s.suns.push(Sun { v(0.4,-1,-0.6),3,v(3.9,3.8,3.5) });
    s.environment = v(0.4,0.46,0.52);
    assert(save_scene(s,"build/scatter.glb") == "");
}
```

## Placement rules

The sampler transforms the surface before computing triangle area. Slope
limits are inclusive angles in degrees between the geometric normal and
world +Y. Mirrored transforms preserve the front side. A prototype's
local +Y aligns to that normal. `tilt` adds a random deviation around it
and spin rotates around local +Y. Spin is in degrees. Scale is uniform.

The density is linearly interpolated across each triangle. A zero band
needs triangles whose three corners are all zero. Add vertices around a
narrow trail. The band excludes instance origins. Widen it by the maximum
projected radius if silhouettes must also clear the trail. An omitted mask
uses density 1 throughout.

`count` is the desired total. Densities change the relative probability
of landing on different parts of the surface. The report's `weighted_area`
is the integral of the mask over eligible faces in world square units.
After filtering, each candidate has its own seeded random stream. Spacing
checks use a 3D grid and resolve candidates in attempt order. Only origins
in this batch compete. Existing scene objects remain untouched.

Check `placed` and `rejected_spacing` when the request is crowded.
`max_attempts` is a hard bound. A zero-area selection returns an empty
batch immediately. Invalid inputs return an error before appending
instances. `unique_meshes` and `unique_triangles` count geometry used by
the batch once per scene mesh. Reusing the same mesh and material IDs
keeps the geometry shared in GLB.
