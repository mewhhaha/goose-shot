# Give a biped its first skin weights

Start with a [measured biped](body.md) and a mesh in the same rest pose.
Call `weights::biped(binding,actor,ids,mesh)` once. It fills
`binding.weights` in vertex order, ready for [rig::attach](rigging.md#animate-weighted-surfaces-and-rigid-props).
Keep the mesh and weights fixed while the skeleton moves.

## Bend a continuous sleeve

Save this as `build/sleeve.goose` in the checkout. The right arm starts
horizontal. The elbow bends through the middle of one tube with a UV seam.
The helper uses the bind positions even if the actor has already moved.

```goose
import shot from "../src";

var shape = body::adult();
var actor = rig::Skeleton {};
var ids = body::Ids {};
var sleeve = Mesh {};
var binding = weights::Binding {};

fn draw(s: Scene&, f: Frame) {
    actor.joints[ids.elbow_r].delta.rotation = spin(v(0,0,1),1.25*progress(f));
    rig::evaluate(actor);
    let labels = body::labels(shape);
    for &joint,i in actor.joints {
        let local = rig::combine(joint.bind,joint.delta);
        add_node(s,joint.parent,Transform { local.translation,local.rotation },labels[i]);
    }
    let fabric = add_material(s,Material { albedo:float3_1,roughness:0.7 });
    let issue = rig::attach(s,actor,sleeve,binding.weights,fabric,"Sleeve");
    if issue != "" { abort(issue); }

    let pivot = actor.joints[ids.elbow_r].world.translation;
    let focus = pivot+v(-0.02,0.08,0);
    s.camera = Camera { eye:focus+v(0.7,0.33,2),aim:focus,ortho_height:0.42 };
    point_light(s,focus+v(-0.6,1,1),v(10,11,12));
    s.environment = v(0.16,0.18,0.24);
}

fn main() {
    shape.arm_spread = 1.57079633;
    let joints,err = body::build(actor,shape);
    if err != "" { abort(err); }
    ids = joints;
    let elbow = actor.joints[ids.elbow_r].world.translation;
    var rings: SweepPoint[>..] = [];
    for k in -16..17 {
        let radius: f32 = 0.044-0.00055*k;
        rings.push(SweepPoint { elbow+v(k*0.013,0,0),radius });
    }
    sweep(sleeve,rings,32,true);
    for p,i in sleeve.positions {
        let cuff = p.x > elbow.x+0.166;
        let tint = if cuff { float4 { 0.97,0.48,0.075,1 } } else { float4 { 0.036,0.32,0.44,1 } };
        assert(paint_vertex(sleeve,i,tint));
    }
    let issue = weights::biped(binding,actor,ids,sleeve);
    if issue != "" { abort(issue); }
    assert(binding.unmapped == 0);
    film(Film { title:"Sleeve",frames:25,fps:24,render:Render { width:432,height:288,spp:4 } },draw);
}
```

```sh
./goose-shot build/sleeve.goose --at f0,f12,f24 --lint
./goose-shot build/sleeve.goose --draft --at f0,f12,f24 --atlas build/bend.png --columns 3
./goose-shot build/sleeve.goose --export-animation build/bend.glb
./goose-shot build/sleeve.goose --input build/bend.glb --clip 0 --at f24 --still build/reloaded.png
```

Check that the gold cuff rises while the shoulder end stays still. Inspect the
inside of the elbow at full bend. Add rings there before subdividing the
whole mesh. A single edge across the crease cannot show a gradual turn.

## Adjust the result

- **Fit the rest mesh first.** Work in metres with +Y up, +Z forward and
  the right arm on +X. Match the joint offsets and arm spread to the mesh.
  An A- or T-pose separates sleeves from the waist. Each arm and leg only
  influences points on its own side of its pair’s centre plane.
- **Limit a garment.** For a sleeve, pass
  `weights::biped(binding,actor,ids,sleeve,limits,[ids.shoulder_r,ids.elbow_r])`.
  Here `limits` can be `weights::Settings { max_influences:2, warn_distance:0.08, inspect_joint:ids.elbow_r }`.
  An empty list selects the whole biped. Appended helper joints require
  manual weights.
- **Pin a point.** Define `let pin = weights::Correction { 0,rig::pair(ids.shoulder_r,ids.elbow_r,0.15) };`
  and pass `[pin]` after the joint list. This gives vertex 0 and every
  copy at its exact rest position 15% elbow influence. Supply one edit per
  position. Edits override joint selection and distance limits. For larger
  changes, edit the returned records or [transfer weights from another mesh](rigging.md#transfer-a-binding-to-a-new-mesh).
- **Set the transition width.** The final argument `blend` defaults to
  0.35 and accepts values greater than 0 through 0.5. At elbows and knees
  it sets the distance on each side of the joint as a fraction of the
  shorter link. Reduce it to localize bending. Keep two or more influences
  for a smooth hinge.

## Read the diagnostics

The helper projects each rest position onto line segments for the torso,
limbs and extremities. The nearest segment gets score 1. Other scores
fall smoothly to zero as their excess squared distance reaches the
squared blend radius. Only the strongest one to four influences survive,
with ties going to the lower joint index. The retained weights sum to one.

Inspect `binding.reports[i]` for vertex *i*. A projected vertex reports
the nearest distance in metres, the fraction `dropped` by the influence
limit and the requested joint’s final weight in `inspected`. The default
call flags distances above 0.2 m in `far` and `binding.warnings`.
If supplying your own `weights::Settings`, set `warn_distance` explicitly
to keep warnings enabled. `max_distance` is a hard cutoff. Both fields
in `weights::Settings {}` default to 1e40 m.

A `TooFar` or `NoSurface` vertex has no weights and increments
`binding.unmapped`. The latter means no permitted segment was on that
side of the body. Correct these vertices before attaching the surface.
Invalid settings, IDs, bind data, positions or edits return an error
without replacing the previous binding.

Only vertex positions enter the fit. The solver cannot infer seams
between nearby fingers, loose cloth folds or equipment. Paint these
areas explicitly, separate overlapping garments or attach a rigid prop
to a named joint. For a different skeleton use manual weights or surface
transfer.
