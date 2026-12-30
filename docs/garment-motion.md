# Dress a moving rig

[Wrist turn](../examples/cloth/swing.goose) clamps a tapered sleeve to a
brass cuff. Four lightly constrained points at the upper hem let the cloth
flutter as the elbow opens and the arm swings through an 85° turn. The
[study](../studies/swing.goose) defines the poses, attachments and collision
shapes shared by the film and the motion tests.

| At rest | Elbow flexion | Fast turn |
| --- | --- | --- |
| ![Arm extended](gallery/swing-rest.png) | ![Sleeve folding near the elbow](gallery/swing-bend.png) | ![Swing through the turn](gallery/swing-turn.png) |

```sh
./goose-shot examples/cloth/swing.goose --at f0,f18,f29 --size 350x380 --spp 32 --stills build/swing-poses
./goose-shot examples/cloth/swing.goose --at f18 --set sleeve=0 --still build/hulls.png
./goose-shot examples/cloth/swing.goose --export-vat build/turn.gsvat --vat-substeps 6
```

The [vertex texture bake](vat.md) uses the sleeve at instance zero.
Six substeps at 30 fps record every 180 Hz physics tick.

## Attach points and record poses

Bind a [triangle garment](garment.md) without static pins at the moving
vertices. Call `attach` with the evaluated rest rig. It computes a
joint-local offset for the particle under a render vertex. You can also
push an explicit `Attachment { vertex,joint,offset,weight }` into
`driver.attachments`. Each particle takes at most one attachment, including
any welded copies. Capture both sides of a sewn cuff.

```goose
import shot from "../src";

fn main() {
    var mesh = Mesh {};
    var pattern = garment::Pattern {};
    assert(garment::sleeve(mesh,pattern,garment::Sleeve { gap:0 }));
    var cloth = garment::State {};
    assert(garment::sew(cloth,mesh,pattern,garment::Settings {},false).status == garment::Status.Ok);
    var rig0 = rig::Skeleton {};
    let shoulder = rig::joint(rig0,-1,v(0,0.64,0));
    let wrist = rig::joint(rig0,shoulder,v(0,-0.5,0));
    var driver = garment::Driver { clearance:0.005 };
    for id in pattern.hem { assert(garment::attach(driver,cloth,id,rig0,wrist)); }
    assert(garment::attach(driver,cloth,pattern.top[4],rig0,shoulder,0.72));
    driver.colliders.push(garment::Collider { shoulder,float3_0,v(0,-0.5,0),0.045,0.31 });

    var motion = garment::Motion {};
    assert(garment::key(motion,rig0,0.0));
    rig0.joints[shoulder].delta.rotation = spin(v(0,0,1),0.54);
    assert(garment::key(motion,rig0,0.4));
    let result = garment::seek(cloth,driver,motion,0.25);
    assert(result.status == garment::Status.Ok && result.tracking < 1e-6);
    var posed = Mesh {};
    assert(garment::surface(posed,cloth));
}
```

Weight 1 locks the point to its target. A weight between 0 and 1 reduces
its inverse mass and pulls the point that fraction of the remaining
distance after each structural pass. The response depends on solver
frequency and iteration count. Omit a point to leave it completely free.
Contact clearance expands each collider by a separate distance in metres.
A hard pin inside a hull keeps its target and the report exposes the
violation. Move its offset or change the hull to resolve the conflict.

For a fast turn, leave spare cloth over the outside of the elbow. This
study gathers alternating rows by up to 8 mm and leaves both attachment
rings unchanged. Setting `driver.strain_threshold = 0.05` adds a reverse
edge pass after stitching. It shortens edges stretched more than 5% and
rejoins the seams. Compression stays free. Zero disables the extra work.
The threshold accepts values from 0 to 1. Other edges, attachments and
contacts can still stretch the cloth, so check the final `max_stretch`.

`key` stores a copy of every joint's parent-local delta at the supplied
time in seconds. Keys must be strictly increasing and use a consistent
bind hierarchy. Between keys, translations blend linearly and rotations
take the short arc. The first and last poses hold outside the key range.
Use `garment::pose(rig0,motion,time)` to draw the rig at the same time.

`seek` keeps two consecutive physics ticks for playback. The full time,
hierarchy, pose and attachment data determine cache validity. Editing
`motion.deltas[key_index*joint_count+joint_index]` invalidates the solve
even if the requested final joint pose stays the same. Rebinding or
resetting the garment also invalidates the driven pose. Seeking backwards
beyond the retained ticks replays from zero. Fractional times interpolate
positions without changing either tick. A fast rotating cuff can deviate
slightly from its curved path between ticks. Use exact physics times for
contact checks and close-ups.

## Drive a custom surface

`garment::pin(driver,cloth,id,support,rig::SurfacePin { face,weights },weight)`
captures a triangle-local offset on a posed mesh. Keep the triangle's
ordered indices intact and supply the moving surface in simulation space.
You can mix joint and triangle attachments in the same driver. Start the
manual path with `garment::drive(cloth,driver,rig0,support,true)` at time
zero. Then call `drive(cloth,driver,rig0,support)` once per fixed tick after
updating the skeleton and the surface. Omit the support when all points
use joints. The initial call sets positions and zeros velocity. Subsequent
calls preserve velocity. Failed attachment validation leaves the last
accepted positions and velocities available.

`seek` handles recorded joint motion only. For procedural support meshes,
rebuild the body and replay `drive` from the initial pose after a rewind,
key edit or attachment change. Rebind the garment after editing the rest
surface, fabric or solver settings. Keep one driver per garment.

## Moving collision and quality checks

Each `Collider` stores a joint index, two local endpoints, radius in metres
and a nonnegative friction coefficient. Equal endpoints define a sphere.
The solver compares the old and predicted cloth point in the corresponding
old and new joint frames. Long moves test the swept line segment against
the capsule, including both caps. If a point crosses the hull, the entry
surface keeps the point on its original side. Tangential motion is measured
relative to the moving surface and limited by friction times normal
correction. This includes rotation around the shaft. Translation is linear
within a tick. The local sweep approximates a curved rotational path, so
raise the tick rate for rapid turns.

`contacts` counts distinct touched particles in the last tick and
`crossings` counts those caught after passing through a hull. `tracking`
is maximum hard attachment drift, `lag` measures partial attachment drift
and `penetration` measures the deepest particle inside a clearance shell.
All distances use metres. Use the separate
`garment::intrusion(cloth,driver,rig0)` check for triangle interiors
against the actual body radii. It returns a depth and a success flag.
Coarse triangles can cut through a curved body even when every particle
is clear. Increase resolution or the clearance margin if this happens.

The 418-particle study ran 361 samples from 0 to 2 s, with 12 passes per
tick and 5 mm of clearance. The tests measured zero hard cuff drift,
0.90 mm peak upper strap lag, 68 touched particles at peak and less than
0.00004 mm particle penetration. The triangle check found zero intrusion
against the actual body. The free edge still moved up to 5.92 mm in one
tick after the final stop. The largest edge extension reached 17.7% at
0.55 s, just after the elbow bent. The same motion reached 49.9% with
straight panels and the extra strain pass disabled.

`tests/garment_motion.goose` also compares exact sequential, direct and
rewound positions, a replay after an earlier elbow edit, a moving surface
pin, an impossible attachment and a sphere moving two metres in one tick.
