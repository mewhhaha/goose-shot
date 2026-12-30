# Roads, bridges and streams

Build a route in world XZ, carve the [terrain](terrain.md), then extract
the visible tiles. A control's Y sets the road crown or waterline. Each
outgoing segment may change width, crossfall, bank slope, shoulder margin
and depth. Mark an outgoing road segment as a bridge to keep the stream
below intact while reserving the road's clearance.

```goose
import shot from "../src";

fn main() {
    var f = terrain::Field {};
    let grid = terrain::Grid { 65,65,v(-8,0.9,-8),float2 { 0.25,0.25 },1.0/16.25 };
    assert(terrain::build(f,grid) == "");
    var stream = corridor::Route {};
    let bed = [
        corridor::Knot { v(-0.9,0.3,-8),1.2,0.7,1.0,0.45 },
        corridor::Knot { v(0.6,0.15,-4),1.4,0.6,1.2,0.5 },
        corridor::Knot { v(0,0,0),1.6,0.5,1.1,0.6 },
        corridor::Knot { v(-0.5,-0.1,4),2.0,0.4,1.4,0.65 },
        corridor::Knot { v(0.7,-0.3,8),2.2,0.45,1.5,0.7 },
    ];
    let reach,err = corridor::build(stream,bed,corridor::Kind.Stream,12,0.5);
    assert(err == "");
    var road = corridor::Route {};
    let controls = [
        corridor::Knot { v(-8,0.8,-1.5),1.1,0.05,0.8 },
        corridor::Knot { v(-2.7,0.9,0),1.4,0.05,0.7,0,true },
        corridor::Knot { v(2.7,0.9,0),1.4,0.05,0.7 },
        corridor::Knot { v(6,0.95,1.1),1.3,0.06,0.6 },
        corridor::Knot { v(8,0.8,1.5),1.2,0.05,0.65 },
    ];
    let span,issue = corridor::build(road,controls,corridor::Kind.Road,12,0.65);
    assert(issue == "");
    var wet: corridor::Sample[>..] = [];
    var trail: corridor::Sample[>..] = [];
    assert(corridor::carve(f,wet,stream) == "");
    assert(corridor::carve(f,trail,road) == "");
    var density: f32[>..] = [];
    var colors: float3[>..] = [];
    for t,i in trail {
        density.push(1-max(t.exclusion,wet[i].exclusion));
        colors.push(lerp(v(0.14,0.21,0.055),v(0.57,0.38,0.17),t.blend));
    }
    var s = Scene {};
    let albedo,problem = texture_linear(s,65,65,colors);
    assert(problem == "");
    let soil = add_material(s,Material { texture: albedo, albedo: float3_1, uv_offset: float2 { 0.5,0.5 } });
    for x in [0,32] {
        var tile = Mesh {};
        assert(terrain::tile(tile,f,x,0,33,65) == "");
        instance(s,add_mesh(s,tile),Transform {},soil);
    }
    var water = Mesh {};
    var deck = Mesh {};
    assert(corridor::ribbon(water,stream,2) == "");
    assert(corridor::ribbon(deck,road,1,1,2) == "");
    instance(s,add_mesh(s,water),Transform {},Material { albedo: v(0.03,0.25,0.45), roughness: 0.18 });
    instance(s,add_mesh(s,deck),Transform {},Material { albedo: v(0.31,0.15,0.05) });

    var proxy = Mesh {};
    assert(terrain::tile(proxy,f,0,0,65,65) == "");
    var tuft = Mesh {};
    var clump = grass::Clump {};
    assert(grass::grow(tuft,clump,grass::Patch { count: 16 },3) == "");
    let green = add_material(s,Material { albedo: v(0.24,0.38,0.045) });
    let plant = scatter::Prototype { add_mesh(s,tuft),green };
    let p = scatter::Plan { count: 550,spacing: 0.35,max_slope: 35 };
    let report,failure = scatter::place(s,proxy,Transform {},[plant],p,density);
    assert(failure == "" && report.placed > 0);
    s.suns.push(Sun { v(0.7,-1,0.2),3,v(3.9,3.8,3.5) });
    s.environment = v(0.4,0.46,0.52);
    assert(save_scene(s,"build/corridor.glb") == "");
}
```

## Shape and sampling

- `corridor::build` returns the zero-based offending segment and a message.
  Success returns −1 and an empty message. Invalid controls, coincident
  neighbors, uphill streams and local ribbon folds leave the previous
  route intact. Split self-crossing paths into separate operations.
- The horizontal curve is a sampled Catmull–Rom spline. Profiles interpolate
  linearly between controls. Increase the subdivision count for tight bends.
  Each station has a world XZ unit tangent and a horizontal arc distance.
- `corridor::query` returns a sample and success flag at any world XZ point.
  The nearest centreline chord sets the profile. `edge` is the radial
  distance from that chord minus half the full width. `along` increases
  from the first control. End caps are round.
- The road falls by `bank` units per lateral unit on both sides. A stream
  has a parabolic bed reaching `depth` below the waterline in the middle.
  Its banks rise outward at the specified grade. The shoulder blends back
  to untouched terrain over `margin` world units using smoothstep.
- `corridor::ribbon` appends a surface at the control elevations. Its U
  spans the width. V grows downstream by one per `repeat_length` world
  units. The optional control segment range is half-open. Adjacent ranges
  share exact edge positions, normals and UVs. Keep both pieces in the
  same world frame. A bridge deck is a surface, so add supports, thickness
  and collision separately.

## Rebuilding

Restore the source heights, apply each route in order, then regenerate
tiles and placement masks. A bridge sets the road's blend to zero and
keeps exclusion active. Set the bridge span long enough to clear both
banks. To keep [scatter](scatter.md) out of a channel, add at least a
cell diagonal of clearance for vertex interpolation plus the planting
radius. The example reserves 0.5 and 0.65 units for instance origins.

`carve` writes one sample per terrain vertex. World-coordinate queries
agree on shared tile edges. For normals, mesh from the edited parent
field or keep a one-sample halo. The [test](../tests/corridor.goose)
checks two independently carved grids against a single field, moves a
control and verifies the regenerated plant locations.
