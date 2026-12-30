# Impact spray and surface foam

[Skipper](../examples/game/splash.goose) sends a bright orange disk
skimming across a pool. A single timed hit launches droplets. When
they reach the moving surface they leave short-lived foam spots.

[Breakwater](breakwater.md) uses transform tracks to play the droplets alongside a deforming lifebuoy in Godot.

| Contact | Airborne | Foam |
| --- | --- | --- |
| ![Disk touching the water](gallery/skipper-hit.png) | ![A crown of flying droplets](gallery/skipper-rise.png) | ![Droplets fall back into the expanding ring](gallery/skipper-foam.png) |

```sh
./goose-shot examples/game/splash.goose --at f4,f7,f17 --size 404x302 --spp 28 --stills build/skipper
./goose-shot examples/game/splash.goose --set overlay=1 --size 192x144 --spp 8 --atlas build/skipper.png --columns 6 --padding 2 --extrude 2
```

The [ready-to-play PNG](gallery/skipper.png) and [frame metadata](gallery/skipper.json)
cover 36 frames at 24 fps. Each 192×144 cell has its origin at the
impact, pixel (96,72). Empty lead-in and tail frames keep the timing
of the full shot. Load the pair with the [Godot sprite loader](sprites.md).
The overlay uses a fixed orthographic camera and an alpha cutoff of
0.086 on the foam. As the mask fades, less area passes the cutoff.
The normal film instead uses the continuous mask to vary the water's
color and roughness.

## Add an impact

Use the [pool solver](water.md) to set the wet region, wave speed and
timed drops. Keep a second cache for the effect. The following example
turns the foam weights into a material layer and instances a shared
mesh at each airborne droplet.

```goose
import shot from "../src";

fn main() {
    var waves = water::State {};
    var spray = water::Whitewater {};
    let pool = water::Pool { drops:[water::Drop { 0.125,float2_0,0.3,-1.7 }] };
    let settings = water::Splash { seed:23,threshold:0.35,burst:128,budget:512 };
    var sheet = Mesh {};
    let report = water::splash_surface(sheet,spray,waves,pool,settings,0.3);
    assert(report.status == water::SplashStatus.Ok && report.clipped == 0);
    var s = Scene {};
    instance(s,add_mesh(s,sheet),Transform {},Material {
        albedo:v(0.005,0.11,0.16),roughness:0.18,ior:1.333 });
    let suds = add_material(s,Material { albedo:v(0.76,0.94,1),roughness:0.75 });
    let mask = wear::Mask { vertex:true,channel:ScalarChannel.Alpha };
    assert(wear::bind(s,0,suds,mask) == "");
    var ball = Mesh {};
    sphere(ball,1,1);
    let bead = add_mesh(s,ball);
    let blue = add_material(s,Material { albedo:v(0.28,0.78,0.92),clearcoat:0.66 });
    for d in spray.droplets {
        instance(s,bead,Transform { translation:d.position,scale:rgb(d.radius) },blue);
    }
}
```

`water::splash_surface` appends the ordinary animated pool mesh and
stores a linear foam mask in vertex alpha. It preserves vertex RGB.
For simulation alone call `water::splash(spray,waves,pool,settings,time)`.
Read `spray.mask[row*pool.columns+column]` in [0,1] or call
`water::coat(mesh,spray,first)` to write the mask onto a pool mesh
starting at vertex `first`. Each weight belongs to the corresponding
moving grid vertex, so the foam follows the surface vertically. Dry
vertices stay zero. Use `--set effect=0` in Skipper to compare with
the original sheet. With `enabled:false` both queries use the ordinary
wave path and leave existing vertex colors alone.

## Tune the effect

| Splash setting | Meaning |
| --- | --- |
| `seed` | Controls ring texture and each droplet's launch. Particle IDs are the drop's index times 4,096 plus the candidate index. |
| `threshold` | Absolute vertical speed in scene units per second. Drops at or below it make no whitewater. |
| `burst`, `budget` | Candidate count per hit and maximum simultaneous airborne particles. A zero budget still permits impact rings. |
| `radius`, `launch` | Nominal droplet radius and speed multiplier. The launch uses a seeded range of sizes, horizontal directions and upward speeds. |
| `lifetime` | Maximum airborne seconds. A droplet also stops if it lands, enters a dry cell or leaves the grid. |
| `foam_lifetime`, `decay` | Maximum seconds from the original impact and exponential fade rate in inverse seconds. A smooth final quarter brings the mask to zero, including any late landing spots. |

A hit starts on the same step boundary as its wave. Its center must
be wet, inside the pool and clear of barriers. Use at least 1.5 times
the larger grid spacing for the radius, preferably four spacings or
more. Same-tick hits use the order of the drop array. `clipped` counts
candidates omitted because the live budget was full. A slot opens again
after landing or expiry. `impacts`, `emitted` and `landed` are cumulative
at the requested sample. `peak` is the current maximum mask weight.

Gravity drives the particles along ballistic arcs. The solver checks
wet clearance each tick and refines a detected crossing against the
interpolated wave down to adjacent f32 timestamps. A landing appears
on the same sample that its droplet disappears. Thin obstacles or a fast crest can pass between
samples. Increase the pool rate for these cases. Droplets and the
expanding textured ring are visual effects. They do not remove mass,
excite more waves, advect foam horizontally or model breaking crests.
The default pool can therefore use its existing fast path.

## Limits and replay

The effect accepts up to 4,096 candidates per hit, 65,536 airborne
particles, 1,048,576 grid vertices, 4,096 Hz and 262,144 elapsed
simulation ticks. Exceeding those limits reports `SplashStatus.Limit`.
Invalid pools or settings and nonfinite trajectories have distinct
statuses. Storage includes two adjacent flight samples at most per
live slot, at most 64 impact rings, one possible landing spot per
emitted particle and one f32 mask per grid vertex.

A direct seek rebuilds the same fixed ticks as sequential playback.
Rewinding, editing an impact or changing a control resets both caches
as needed. In the 120 Hz regression all 155 droplets landed, the
last airborne sample occurred on tick 92 and the mask reached exactly
zero. The tests compare direct and ordered samples during flight,
during the foam tail and after expiry, including both wave buffers.

```sh
scripts/build tests/splash.goose build/splash-test
build/splash-test --allow-files . --
```
