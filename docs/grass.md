# Grass, reeds and flowers

A `grass::Patch` describes a planting ellipse centred at the local origin.
Set its normal to the bank normal and instance the resulting clump with
translations on the bank. For variable terrain, rotate the entire local
frame at each sample. A large clump can bridge a dip, so keep its footprint
small relative to the terrain's curvature.

This example reserves a one-metre trail by testing each clump's translated
bounds. It builds each grass type once and shares the meshes and materials.

```goose
import shot from "../src";

fn main() {
    var s = Scene {};
    var m = Mesh {};
    rectangle(m,float3_0,v(7,-1.12,0),v(0,0,-4));
    instance(s,add_mesh(s,m),Transform {},Material { albedo: v(0.35,0.22,0.09) });
    let slope = v(0.16,1,0);
    let grassland = grass::Patch { normal: slope, height: 0.28, width: 0.021, seed: 82 };
    let reeds = grass::Patch {
        normal: slope, height: 1.15, width: 0.032, taper: 0.88, seed: 17,
        count: 25, lean: 0.08, bend: 0.14, stiffness: 0.8, cluster: 0.7,
        root_tint: v(0.06,0.08,0.01), tip_tint: v(0.48,0.47,0.11),
    };
    let flowers = grass::Patch {
        normal: slope, count: 6, height: 0.62, width: 0.013, taper: 0.25,
        lean: 0.08, bend: 0.12, radius: float2 { 0.24,0.21 }, seed: 54,
    };
    var c = grass::Clump {};
    var state: u32 = 661;
    for patch,kind in [grassland,reeds,flowers] {
        assert(grass::grow(m,c,patch,7) == "");
        let mat,err = grass::material(s,patch);
        assert(err == "");
        let leaf = add_material(s,mat);
        let id = add_mesh(s,m);
        var heads = Mesh {};
        var petals: i32 = -1;
        var yellow: i32 = -1;
        if kind == 2 {
            for b in c.blades { assert(grass::bloom(heads,b,0.078,7)); }
            petals = add_mesh(s,heads);
            yellow = add_material(s,Material { albedo: v(1,0.59,0.04) });
        }
        let count = if kind == 0 { 125 } else { 14 };
        for i in count {
            let x = -3.1+6.2*next_random(state);
            let z = -1.65+3.3*next_random(state);
            let margin: f32 = if kind == 2 { 0.1 } else { 0 };
            if x+c.lo.x-margin < 0.5 && x+c.hi.x+margin > -0.5 { continue; }
            let t = at(v(x,-0.16*x,z));
            instance(s,id,t,leaf);
            if kind == 2 { instance(s,petals,t,yellow); }
        }
    }
    s.suns.push(Sun { v(0.4,-1,-0.6),3,v(3.9,3.8,3.5) });
    s.environment = v(0.4,0.46,0.52);
    s.camera.eye = v(1,2.4,7);
    assert(save_scene(s,"build/grass.glb") == "");
}
```

## From roots to tips

`grass::grow` replaces its mesh and clump on success. Each of 1–4096 blades
starts within the ellipse. `cluster` blends from area-uniform sampling at 0
to roots concentrated near the centre at 1. Each blade rises by `height`
multiplied by a random factor in 1 ± `variation` (0–0.95). Lean sets the
initial horizontal slope and bend adds a quadratic offset. Width is the
full base width. A taper of 0 keeps that width, 1 ends in a single point.

`c.blades` records each root, tip, tip tangent, height, stiffness and vertex
range. `c.vertices` follows mesh vertex order. Use its height from 0 to 1
and stiffness in 0–1 to scale wind displacement by
`height² × (1 − stiffness)`. Both corners of every root stay fixed.
`c.lo` and `c.hi` bound the static blades. Include extra flower geometry and
the maximum wind excursion when computing runtime culling bounds.
`grass::bloom` appends a complete flower or returns false without changing
the mesh. If a small petal collapses at large coordinates, build the clump
near the origin and use the instance transform for placement.

UVs run from left to right with V equal to 1 at the root and 0 at the tip.
Each vertex includes a linear RGB tint. `grass::material` creates a matching
gradient texture and a half-texel inset for repeat sampling. Keep the
material's UV transform on import. The wind fields remain in the Goose
clump until explicitly exported.

## Distance transition

Use seven segments nearby and three at distance. The same seed preserves
every root, tip and blade index. `grass::triangles` predicts the exact cost.
A lower budget passed to `grow` returns an error before allocating the mesh.

[The projection test](../tests/grass.goose) measures 64 pointed blades from
four orthographic views at 96 pixels per world unit. Each silhouette is the
set of occupied pixels, counting both sides. The seven-segment mesh has
832 triangles and the three-segment mesh has 320.

| Horizontal camera axis | Near pixels | Far pixels | Intersection over union |
|---|---:|---:|---:|
| X | 963 | 956 | 83.5% |
| X + Z | 865 | 876 | 78.6% |
| Z | 859 | 881 | 81.4% |
| Z − X | 1000 | 1002 | 84.9% |

In this patch coverage varies by less than 3%. Check custom shapes at their
actual switch distance, especially strongly bent reeds. Both levels are
opaque ribbons. Enable two-sided shading in engines with backface culling.
No alpha cutout is needed. If replacing distant blades with atlas cards,
supply a separate opacity texture, enable alpha clipping and preserve mask
coverage in mipmaps. An opaque card fills gaps between blades.
