# Catch a weight with a driven elbow

[Watch Catch](gallery/catch.mp4) · [Try an impact on Postmark](https://mewhhaha.github.io/goose-shot/postmark.html)

![Side view of the biceps, triceps and weighted forearm at contact](gallery/catch.png)

[Catch](../examples/rig/catch.goose) is a four-second arm curl. Watch
the brass marker on the scale. It follows the requested angle. The
forearm follows the [motor](body.md), so a heavy load or a sudden hit
can separate them. At frame 60 the weight receives a downward impulse.
The biceps tightens, the arm dips, and the triceps brakes the recovery.

```sh
./goose-shot rig/catch --params --json
./goose-shot rig/catch --draft --at f0,f45,f60,f71,f85,f120 --atlas build/curl.png --columns 3
./goose-shot rig/catch --at f59,f60,f85 --set close=1 --size 480x270 --spp 16 --atlas build/effort.png --columns 3
./goose-shot rig/catch --at f60 --set paths=1 --still build/routes.png
./goose-shot rig/catch --qa --qa-name Plate1 --qa-margin 4 --qa-strict
```

| Control | Default | What to try |
| --- | ---: | --- |
| `strength` | 3.2 N m | Use 1 for an actuator too weak to lift the default weight |
| `load` | 0.75 kg | Use 0.25 to reduce the mass and the radius of both plates |
| `impact` | −0.48 N m s | Use 0 to remove the strike or 0.48 to kick upward |
| `hit_time` | 2 s | At 2.2 seconds the same impulse lands on frame 66 |
| `close` | 0 | Set to 1 to frame only the upper arm |
| `paths` | 0 | Set to 1 to inspect the muscle routes and attachment points |

Compare the same instant with and without the hit. In the default pose
the angle is 1.397 rad at two seconds. The hit changes angular velocity
by −5.441 rad/s. The biceps uses 100% of available torque, up from 42%.
Its measured peak radius rises from 23.25 to 26.48 mm. The angle itself
is continuous. At the same instant a positive impulse activates the
triceps to brake the upward motion.

## Inspect the numbers

The `Weight` node carries a JSON `extras` record in each exported pose.
The named meshes include `Biceps`, `Triceps`, `BicepsTendons` and
`TricepsTendons`. To inspect the two-second sample in a terminal, run

```sh
./goose-shot rig/catch --at f60 --export build/catch.gltf
python3 - <<'PY'
import json
from pathlib import Path
doc = json.loads(Path("build/catch.gltf").read_bytes())
weight = next(n for n in doc["nodes"] if n.get("name") == "Weight")
print(json.dumps(weight["extras"], indent=2))
PY
```

For a trace without rendering, save the following as `build/trace.goose`
in the checkout and run `scripts/build build/trace.goose build/trace`
followed by `build/trace`.

```goose
import shot from "../src";
import lifting from "../studies";

fn main() {
    var s = rig::Skeleton {};
    var model = bone::Model {};
    var front = muscle::Sample {};
    var back = muscle::Sample {};
    let setting = lifting::Controls { strength:3.2,load:0.75,impact:-0.48,hit_time:2 };
    print("frame,angle_rad,velocity_rad_s,torque_Nm,biceps,triceps");
    for i in [0,45,59,60,61,71,85,90,120] {
        let take = lifting::pose(s,model,front,back,i/30.0,setting);
        let m = take.motor;
        print(i,",",m.angle,",",m.velocity,",",m.torque,",",front.effort,",",back.effort);
    }
}
```

## From joint torque to muscle shape

The [study](../studies/lifting.goose) treats the weight as a point mass
0.306 m from the elbow. This includes a 0.26 m forearm and 0.046 m
from wrist to grip. The unloaded inertia is 0.018 kg m². Including the
default load gives 0.088227 kg m². The fixed upper arm tilts 0.46 rad
below horizontal, so the motor offset is π/2 − 0.46. The stops permit
0.12 to 1.57 rad of elbow flexion.

`lifting::motion` supplies the target angles and one timed impulse.
`lifting::pose` passes the resulting angle to `arm::pose` and routes
[muscles and tendons](muscle.md) over the posed bones. Positive actuator
torque selects the biceps. Negative torque selects the triceps. Each
uses the motor's activation fraction, with the opposing muscle relaxed.
Both belly profiles preserve volume. The tendon ends follow their
bone landmarks and their swept collars extend to the bone shafts.

This is a fixed shoulder with one powered hinge. The mass has no
separate collision simulation. The unloaded limb contributes inertia
and the held weight supplies gravitational torque. The muscle surfaces
visualize effort without feeding tissue forces back into the motor.
Activation is instantaneous and the model omits co-contraction. Export
a single pose to inspect its mesh. For animated deformations see the
[game pipeline](game_pipeline.md).

[The regression](../tests/lifting.py) decodes exported GLBs, measures
the lever arm and gravity torque, and checks the response of both muscle
meshes to opposite impulses, a change in load and a change in strength.
