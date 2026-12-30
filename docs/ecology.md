# Forest and meadow placement

A patch combines [biome masks](biome.md), deterministic placement and
relationships between layers. The example uses saplings along a damp
ridge, ferns under the canopy, flowers in the open meadow and mushrooms
near fallen wood. A capsule reserves a trail.

```goose
import shot from "../src";

fn part(s: Scene&, parts: ecology::Binding[>..]&, id: i64, m: const Mesh&, color: float3) {
    let mat = add_material(s,Material { albedo: color, roughness: 0.8 });
    parts.push(ecology::Binding { id,add_mesh(s,m),mat });
}

fn main() {
    var f = terrain::Field {};
    let g = terrain::Grid { 65,41,v(-8,0,-5),float2 { 0.25,0.25 } };
    assert(terrain::build(f,g,terrain::Relief { amplitude: 0.18, wavelength: 3 }) == "");
    var moisture: f32[>..] = [];
    for i in f.heights.len { moisture.push(if i%65 < 33 { 1 } else { 0 }); }
    var a = biome::Atlas {};
    let wood = biome::Layer { name: "Woods", moisture: biome::Band { 0.6,1,0 } };
    assert(biome::build(a,f,[wood,biome::Layer { "Meadow" }],moisture) == "");
    let pool = [
        ecology::Prototype { 10,ecology::Layer.Tree,3,0,0.32,1.8,0.9 },
        ecology::Prototype { 11,ecology::Layer.Tree,1,0,0.25,1.3,0.82 },
        ecology::Prototype { 12,ecology::Layer.Shrub,1,-1,0.34 },
        ecology::Prototype { 13,ecology::Layer.Fern,1,-1,0.13 },
        ecology::Prototype { 14,ecology::Layer.Flower,1,1,0.09 },
        ecology::Prototype { 15,ecology::Layer.Mushroom,1,-1,0.04 },
        ecology::Prototype { 16,ecology::Layer.Deadwood,1,0,0.43 },
        ecology::Prototype { 17,ecology::Layer.Rock,1,-1,0.28,0,0,-0.05,1 },
        ecology::Prototype { 18,ecology::Layer.Grass,1,-1,0.08 },
    ];
    let rules = [
        ecology::Rule { layer: ecology::Layer.Tree, attempts: 50, spacing: 1.9 },
        ecology::Rule { layer: ecology::Layer.Shrub, attempts: 16, min_scale: 0.24, max_scale: 0.38 },
        ecology::Rule { layer: ecology::Layer.Fern, attempts: 160, min_shade: 0.24 },
        ecology::Rule { layer: ecology::Layer.Flower, attempts: 140, cluster: 5, spread: 0.75, max_shade: 0.1 },
        ecology::Rule { layer: ecology::Layer.Mushroom, attempts: 300, near_wood: 1.1 },
        ecology::Rule { layer: ecology::Layer.Deadwood, attempts: 16, spacing: 1.8 },
        ecology::Rule { layer: ecology::Layer.Rock, attempts: 14, min_scale: 0.5, max_scale: 1.1 },
        ecology::Rule { layer: ecology::Layer.Grass, attempts: 500, shade_response: -1 },
    ];
    let trail = ecology::Zone { float2 { -1,-5 },float2 { 1,5 },0.8 };
    var patch = ecology::Patch {};
    assert(ecology::generate(patch,f,a,pool,rules,79,[trail]) == "");
    var s = Scene {};
    var ground = Mesh {};
    assert(terrain::tile(ground,f,0,0,65,41) == "");
    instance(s,add_mesh(s,ground),Transform {},Material { albedo: v(0.31,0.24,0.12) });
    var parts: ecology::Binding[>..] = [];
    for p,i in [species::oak(),species::pine()] {
        var bark = Mesh {};
        var foliage = Mesh {};
        var t = species::Tree {};
        assert(species::grow(bark,foliage,t,p,species::Stage.Sapling,species::Detail.Reduced) == "");
        part(s,parts,10+i,bark,v(0.21,0.12,0.05));
        part(s,parts,10+i,foliage,if i == 0 { v(0.15,0.41,0.07) } else { v(0.04,0.19,0.11) });
        if i == 0 {
            parts.push(ecology::Binding { 12,parts[0].mesh,parts[0].material });
            parts.push(ecology::Binding { 12,parts[1].mesh,parts[1].material });
        }
    }
    var log = Mesh {};
    sweep(log,[v(-0.4,0.09,0),v(0.4,0.09,0.1)],0.1,7,true);
    part(s,parts,16,log,v(0.26,0.13,0.05));
    var fungi = Mesh {};
    cylinder(fungi,0.018,0.12,6,true);
    var cap = Mesh {};
    uv_sphere(cap,0.075,8,4);
    for &pt in fungi.positions { pt.y += 0.06; }
    for &pt in cap.positions { pt.y += 0.15; }
    part(s,parts,15,fungi,v(0.75,0.58,0.39));
    part(s,parts,15,cap,v(0.65,0.13,0.04));
    var stone = Mesh {};
    var info = rock::Info {};
    assert(rock::build(stone,info,rock::Profile { size: v(0.69,0.48,0.56), levels: 2 }) == "");
    part(s,parts,17,stone,v(0.32,0.29,0.24));
    for id in [13,14,18] {
        var m = Mesh {};
        var c = grass::Clump {};
        var style = grass::Patch { count: 16, height: 0.26 };
        if id == 13 { style.width = 0.088; style.bend = 0.93; }
        if id == 14 { style.count = 4; style.height = 0.47; style.width = 0.012; }
        assert(grass::grow(m,c,style,3) == "");
        part(s,parts,id,m,v(0.21,0.38,0.065));
        if id == 14 {
            var petals = Mesh {};
            for b in c.blades { assert(grass::bloom(petals,b,0.085)); }
            part(s,parts,id,petals,v(0.98,0.64,0.07));
        }
    }
    let count,err = ecology::instantiate(s,patch,parts);
    assert(err == "" && count >= patch.placements.len);
    s.suns.push(Sun { v(0.5,-1,-0.3),3,v(3.9,3.8,3.5) });
    s.environment = v(0.4,0.46,0.52);
    assert(save_scene(s,"build/ecology.glb") == "");
}
```

## Rules and persistence

- Each layer has a fixed attempt budget across the parent field. A
  candidate picks a prototype by its weight times the local biome weight.
  The sum of effective weights divided by the original sum gives the
  probability of passing the biome mask. A biome of −1 allows any ground.
  The atlas planting exclusion applies independently to every layer.
- Cluster centres use jittered strata. `cluster` controls the number of
  candidates per centre, including the centre itself. `spread` limits
  the remaining candidates' radial offset. Spacing checks are horizontal.
  The larger of same-layer spacing and the sum of scaled clearance radii
  wins. `lift` moves the pivot vertically and `align` tilts toward the
  surface normal.
- Trees, rocks, deadwood, shrubs, ferns, grass, flowers and mushrooms
  resolve in that order. A canopy attenuates light by its shade strength
  times one minus squared normalized radius. Overlapping transmissions
  multiply. Limit shade directly or set the density response to −1 for
  sun or +1 for shade. A positive `near_wood` requires earlier deadwood.
- Capsules exclude a radius around a line segment plus each prototype's
  ground clearance. Equal endpoints define a round clearing. Use explicit
  zones for hard borders and the atlas exclusion for soft thinning.
- Persist placement IDs with the seed and generation settings. Each layer
  owns one million IDs in the order above. Adding a lower layer leaves the
  upper streams unchanged. Changing a layer's candidate count or clustering
  changes its sampling grid. Use IDs above 8,000,000 for new authored objects.
- Pass `ecology::Edit { id }` to remove a placement. Pass
  `ecology::Edit { id, prototype, transform }` to pin it. Pins take
  precedence over masks, zones and procedural placement. They also reserve
  space for subsequent candidates. Pass the edit list on every rebuild.
  Each pin needs a uniform positive scale and a position in the field.

## Tiles and diagnostics

Supply the same parent field, atlas, seed, rules and edits when requesting
a `biome::Tile`. Tiles include their low edges. Only the outermost tiles
own their high edges. Earlier layers calculate a halo for later layers.
Within a layer every eligible lower ID reserves its spacing, even when
another neighbor also wins against it. This bounds the effect of a local
edit and can yield fewer plants than a greedy packing. No retry loop
runs when density is impossible.

`ecology::counts(patch, layer)` reports attempts, placements, authored
objects and the reason each other trial was rejected. The
[test forest](../tests/ecology.goose) uses seed 79 and verifies these
placements match four independent tile requests including seam neighbors.

| Layer | Attempts | Placed |
|---|---:|---:|
| Tree | 1,100 | 400 |
| Rock | 200 | 187 |
| Deadwood | 280 | 145 |
| Shrub | 350 | 273 |
| Fern | 1,300 | 397 |
| Grass | 2,700 | 2,000 |
| Flower | 480 | 184 |
| Mushroom | 2,800 | 428 |
