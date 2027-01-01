# Give a quadruped its first skin weights

Build a [standing cat, dog or horse](quad.md). Fit a procedural or
imported mesh to the bent legs, spine, head and tail in that bind pose.
Keep both in metres with +Y up, +Z forward and the left legs on +X.

Call `weights::quadruped(data,actor,ids,shape,mesh)` once. The result
is a `weights::Binding` with one weight record and report per vertex.
Check `data.unmapped` before using `data.weights` with
[`rig::attach`](rigging.md#animate-weighted-surfaces-and-rigid-props).
Keep that binding and the rest mesh fixed while the skeleton moves.
You can repeat the fit after posing the actor. It reads the bind
transforms independently of the current pose.

## Fit a running animal

For a coat like [Footfall](footfall.md), use
`weights::quadruped(data,actor,ids,shape,mesh,true)`. Keep this same
binding for every pose, including when walking. The `long_stride`
profile spreads rotation farther along the leg, supports the inner
crease from the torso and softens the transition into the neck. Skin more than a quarter of
shoulder height behind the base of the neck stays with the chest, so a
lowered head can't lift the withers. It
runs 16 smoothing passes. With explicit settings, pass the switch
after the blend width and pass count, for example
`weights::quadruped(data,actor,ids,shape,mesh,limits,[],[],0.35,16,true)`.

The profile expects the stock proportions, a tucked belly, separation
under the shoulder and haunch, and a tail that leaves the back of the
rump or rises above it. The paw starts bending 3.3% of shoulder height
above the floor. The sole stays fixed. Check your actual mesh at
extension, at gathering and after a hit on either lead. Tail placement
and the distance between the legs matter as much as bone lengths.

### Adjust a running skin to the mesh

When the inside of a foreleg pulls on the ribcage, lower the influence
of the leg near the centreline. If a carpus looks like a rubber tube,
try a narrower `ankle_width`. Start with just the affected region,
then inspect the front view while the paws pass under the chest.

```goose
import shot from "../src";

fn main() {
    let shape = quad::horse();
    var actor = rig::Skeleton {};
    let ids,err = quad::build(actor,shape);
    assert(err == "");
    // Sample one rest vertex at the left carpus.
    var mesh = Mesh {};
    mesh.positions.push(actor.joints[ids.legs[0].ankle].world.translation);
    var data = weights::Binding {};
    let fit = weights::StrideFit { ankle_width:0.14,inner_width:0.12 };
    let problem = weights::quadruped(data,actor,ids,shape,mesh,true,fit);
    assert(problem == "" && data.unmapped == 0);
    for link in data.weights[0].links {
        print(quad::labels(shape)[link.joint]," ",link.weight);
    }
}
```

With explicit settings, append `fit` after `true`. A custom fit requires
`long_stride`. Omitting the profile or passing `weights::StrideFit {}`
preserves the original binding. A custom fit keeps each contact patch
on its own foot, even with a wider trunk band. Specify bands
as `double2 { start,end }` with a nonnegative start and a larger end.

| Field | Default | What it controls |
| --- | --- | --- |
| `bend_width`, `ankle_width` | 0.29, 0.245 | Half-widths around the elbow or stifle and carpus or hock, in shoulder heights. Both scale with `blend / 0.35`. The ankle band also respects the length of the last link. |
| `fore_ankle` | 0 | Override `ankle_width` at the front wrists only. Zero keeps the shared width. |
| `fore_ball` | 0 | For a paw modelled flat, blend over a bend this far behind the ball, in shoulder heights. This distance also sets the half-width, capped at half the last link. Zero uses `foot_band`. |
| `foot_band` | 0.033 to 0.215 | Height in shoulder heights at which the joint above the foot starts and finishes taking over from the foot. The contact patch stays rigid. |
| `trunk_band` | 0.016 to 0.40 | Distance from the mid-body plane along Z, in shoulder heights. The trunk carries the skin near this plane. |
| `crease_height`, `crease_gain` | 0, 1.825 | Height of the inner fold in units of each leg's height and how quickly the limb takes over away from the fold. Zero height uses 0.783 for hooves and 0.868 for paws. |
| `inner_width`, `inner_band` | 0, 0.38 to 0.64 | Extra support from the body at the inner thigh or shoulder. Width is the distance from the centreline in shoulder heights. Zero disables it. The band brings in this support with height, in units of each leg's height. |
| `taper_offset`, `taper_scale` | 0, 1 | Shift and scale the transition up the leg. An offset of 0.1 moves it up one tenth of the leg height. A smaller scale shortens the transition. |

The optional `inner_width`, `fore_ankle` and `fore_ball` can be zero.
Other widths, gain and scale must be positive. Use finite values.
The bend widths, gain, taper scale and crease
height must also have finite squares. Invalid input leaves the old
binding intact.

## Bend a boot with the front paw

Save this program as `build/boot.goose` in the checkout. The boot is a
single tube fitted to the dog's left foreleg. Only the four joints of
that leg can influence it. The gold toe should rise with the paw and
the upper cuff should follow the elbow.

```goose
import shot from "../src";

var shape = quad::dog();
var actor = rig::Skeleton {};
var ids = quad::Ids {};
var boot = Mesh {};
var data = weights::Binding {};

fn draw(s: Scene&, f: Frame) {
    let start = quad::neutral(shape,0);
    let goal = start+v(0,0.11,0.16)*ease(progress(f),Ease.Smooth);
    let hit = quad::plant(actor,ids,shape,0,goal);
    assert(hit.message == "" && !hit.limited);
    let names = quad::labels(shape);
    for &j,i in actor.joints {
        let local = rig::combine(j.bind,j.delta);
        add_node(s,j.parent,Transform { local.translation,local.rotation },names[i]);
    }
    let fabric = add_material(s,Material { albedo:float3_1,roughness:0.66 });
    let issue = rig::attach(s,actor,boot,data.weights,fabric,"Boot");
    if issue != "" { abort(issue); }

    let focus = start+v(0,0.215,0.037);
    s.camera = Camera { eye:focus+v(-1,0.17,0.38),aim:focus,ortho_height:0.64 };
    s.environment = v(0.14,0.20,0.29);
    point_light(s,focus+v(-0.52,0.67,0.46),v(4.5,4.0,3.8));
    point_light(s,focus+v(0.13,0.55,-0.36),v(2.4,2.7,3.0));
    var plinth = Mesh {};
    rounded_box(plinth,v(0.24,0.04,0.40),0.015,3);
    instance(s,add_mesh(s,plinth),at(start+v(0,-shape.fore.sole-0.02,0.06)),
             Material { albedo:v(0.74,0.69,0.58) });
}

fn main() {
    let joints,err = quad::build(actor,shape);
    if err != "" { abort(err); }
    ids = joints;
    let leg = ids.legs[0];
    let shoulder = actor.joints[leg.root].world.translation;
    let elbow = actor.joints[leg.bend].world.translation;
    let wrist = actor.joints[leg.ankle].world.translation;
    let foot = quad::neutral(shape,0);
    let path = spline([lerp(elbow,shoulder,0.5),elbow,lerp(elbow,wrist,0.5),wrist,
                       foot+v(0,0.041,0),foot+v(0,0,0.023),foot+v(0,-0.008,0.067),
                       foot+v(0,-0.008,0.097)],6,false);
    var rings: SweepPoint[>..] = [];
    for p,k in path {
        let u = ramp(k,36,43);
        let width = (0.033+0.009*ramp(6-k,0,5))*sqrt(1-u*u);
        rings.push(SweepPoint { p,width });
    }
    let sides = 24;
    sweep(boot,rings,sides,true);
    for uv,i in boot.uvs {
        let accent = i >= rings.len*(sides+1) || uv.y < 0.11 || uv.y > 0.81;
        let tint = if accent { float4 { 1,0.46,0.04,1 } } else { float4 { 0.035,0.35,0.38,1 } };
        assert(paint_vertex(boot,i,tint));
    }
    let links = [leg.root,leg.bend,leg.ankle,leg.foot];
    let limits = weights::Settings { warn_distance:0.09,inspect_joint:leg.foot };
    let issue = weights::quadruped(data,actor,ids,shape,boot,limits,links);
    if issue != "" { abort(issue); }
    assert(data.unmapped == 0);
    film(Film { title:"Boot",frames:25,fps:24,render:Render { width:320,height:400,spp:8 } },draw);
}
```

```sh
./goose-shot build/boot.goose --at f0,f12,f24 --lint
./goose-shot build/boot.goose --at f0,f12,f24 --atlas build/boots.png --columns 3
./goose-shot build/boot.goose --export-animation build/boot.glb
./goose-shot build/boot.goose --input build/boot.glb --clip 0 --at f24 --still build/boot-reload.png
```

## Control the fit

- **Select joints.** An empty list after `limits` selects all 25 standard
  joints. Give an explicit list for a boot, saddle or bridle. A leg
  can influence only its own side of the animal and its own end of the
  body, relative to `shape.origin`. The tail can extend in any direction.
- **Edit a point.** Define
  `let pin = weights::Correction { 0,rig::pair(leg.root,leg.bend,0.2) };`.
  Pass `[pin]` after `links` to give the first vertex 80% shoulder and
  20% elbow influence. The edit applies to all vertices at that exact
  rest position, including copies at UV or material splits. Supply
  one correction per position. Edits override the selection and distance
  limits and can use appended helper joints.
- **Adjust bending.** Follow the edits with `blend` and `passes`.
  For example, `weights::quadruped(data,actor,ids,shape,boot,limits,links,[],0.28,6)`
  narrows the bend regions and uses six smoothing passes. The width
  scales with link length and accepts values above zero through 0.5.
  Its default is 0.35. Increase mesh density around tight bends.
- **Smooth the surface.** The default 12 passes average the automatic
  weights of nearby vertices along triangle edges. Short edges count
  more. A split position shares one set of neighbours. The solver
  protects the soles and reapplies edits after smoothing. Choose from
  0 through 64 passes. Zero uses positions alone, as does a mesh
  without faces. Smoothing skips zero-area triangles and counts them
  in `data.degenerate_faces`. Inspect rapid turns and hard landings
  when tuning it.

## Read the reports

Each `data.reports[i]` records the closest permitted segment distance
in metres, the fraction of weight outside the influence budget in
`dropped` and the final share of `limits.inspect_joint` in `inspected`.
The basic five-argument call warns past 40% of shoulder height.
With an explicit `weights::Settings`, specify `warn_distance` to flag
distant samples in `data.warnings` and `max_distance` to reject them.
Both default to 1e40 m in `weights::Settings {}`.

`TooFar` means the nearest permitted segment is past the cutoff.
`NoSurface` means no selected joint covers this quadrant. Both leave
a vertex unmapped. Fix the alignment, adjust the selection or paint
a correction. A validation error returns a message and leaves the
previous binding intact.

The default profile tapers the torso into the upper legs, uses the average link
direction at each bend and keeps a flat sole rigid up to 1.1 times
`leg.sole` above the floor. The transition into the distal link ends
at twice that height. When more than four joints contribute, the fifth
largest share sets a cutoff so a small influence fades out at the
boundary. The strongest one to four retained shares are normalized.

This fit assumes a standing animal with the left and right limbs
separated, and the forefeet ahead of the hind feet. Check a tail that
touches the body, crossed legs, loose gear and exaggerated snouts.
Use corrections or a separate mesh for overlapping parts. For another
skeleton or an existing painted source mesh,
[transfer a binding](rigging.md#transfer-a-binding-to-a-new-mesh).
