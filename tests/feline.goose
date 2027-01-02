// A cat that walks, trots, runs and leaps, held against measurements and
// against gravity.
import shot from "../src";
import binary;

fn say(message: const u8[:]) { if message != "" { abort(message); } }

fn cat(actor: rig::Skeleton&) -> quad::Shape {
    let shape = quad::cat();
    let ids,err = quad::build(actor,shape);
    say(err);
    say(feline::build(actor,shape));
    assert(actor.joints.len == 25+feline::FLESH);
    shape
}

fn paw(actor: const rig::Skeleton&, i: i64) -> float3 { actor.joints[quad::Ids {}.legs[i].foot].world.translation }

// Mid-trunk, the point that flies in an arc.
fn middle(actor: const rig::Skeleton&) -> float3 {
    let ids = quad::Ids {};
    (actor.joints[ids.pelvis].world.translation+actor.joints[ids.chest].world.translation)*0.5
}

// Paws on the ground stay on their prints, the legs carry the whole
// weight, and the last frame is the first one further on.
fn check_loop(actor: rig::Skeleton&, shape: const quad::Shape&, t: const feline::Take&) {
    assert(t.looped && t.frames > 48 && t.miss < 0.001*shape.fore.height);
    var mark: float3[4] = [float3_0;4];
    var before: bool[4] = [false;4];
    var weight: f32 = 0;
    for k in t.frames {
        say(feline::play(actor,t,k/t.rate));
        for i in 4 {
            let at = paw(actor,i);
            if t.down[k][i] && before[i] { assert(distance(at,mark[i]) < 0.002*shape.fore.height); }
            if t.down[k][i] && !before[i] { mark[i] = at; }
            before[i] = t.down[k][i];
            assert(at.y > shape.origin.y && t.force[k][i] >= 0);
            if k > 0 { weight += t.force[k][i]/(t.frames-1); }
        }
    }
    assert(weight > 0.85 && weight < 1.15);
    for j in t.joints {
        let a = t.poses[j];
        let b = t.poses[(t.frames-1)*t.joints+j];
        let shift = if j == 0 { t.travel } else { float3_0 };
        assert(distance(a.translation+shift,b.translation) < 0.004*shape.fore.height);
        assert(abs(dot(a.rotation,b.rotation)) > 0.9999);
    }
    // Any second of a loop can be asked for, in any order.
    say(feline::play(actor,t,0.3));
    let here = middle(actor);
    say(feline::play(actor,t,0.3+3*feline::seconds(t)));
    assert(distance(middle(actor),here+t.travel*3) < 0.002*shape.fore.height);
}

// Each bone of the posed leg against the traced cat's, in degrees. A paw
// on the ground may move them a little to stay on its print.
fn check_bones(w: const feline::Walk&, actor: rig::Skeleton&, shape: const quad::Shape&, most: f32) {
    var steps = w;
    var heights: f32[feline::BEATS][2] = [[0;feline::BEATS];2];
    var marks: feline::Mark[4] = [feline::Mark {};4];
    say(feline::fit_steps(actor,shape,steps,heights,marks));
    for i in 4 {
        var off: f32 = 0;
        for k in 40 {
            let phase: f32 = k/40.0;
            var s = feline::Stance {};
            feline::step_at(s,actor,shape,steps,steps.phases[i]+phase,heights,marks);
            let want = feline::bend_at(steps,i < 2,phase).bones;
            let limb = quad::Ids {}.legs[i];
            let at = [actor.joints[limb.root].world.translation,actor.joints[limb.bend].world.translation,
                      actor.joints[limb.ankle].world.translation,actor.joints[limb.foot].world.translation];
            let lean = v(trig::atan2(at[1].z-at[0].z,at[0].y-at[1].y),trig::atan2(at[2].z-at[1].z,at[1].y-at[2].y),
                         trig::atan2(at[3].z-at[2].z,at[2].y-at[3].y));
            off += (abs(lean.x-want.x)+abs(lean.y-want.y)+abs(lean.z-want.z))*57.29578/120;
        }
        if off > most { print("leg ",i," is ",off," degrees from the traced cat"); }
        assert(off < most);
    }
}

// Elbows and stifles fold no further than a real cat's and never lock.
fn check_folds(actor: rig::Skeleton&, t: const feline::Take&, most: f32) {
    var old: f32[4] = [0;4];
    for k in t.frames {
        say(feline::play(actor,t,k/t.rate));
        for i in 4 {
            let open = feline::angles(actor,i).y;
            if open <= 34 || open >= 172 { print("leg ",i," frame ",k," opens to ",open); }
            assert(open > 34 && open < 172);
            if k > 0 {
                let speed = abs(open-old[i])*t.rate;
                if speed >= most { print("leg ",i," frame ",k," turns ",speed," degrees a second"); }
                assert(speed < most);
            }
            old[i] = open;
        }
    }
}

fn check_walk() {
    var actor = rig::Skeleton {};
    let shape = cat(actor);
    var w = feline::walk(shape);
    check_bones(w,actor,shape,11);
    var t = feline::Take {};
    say(feline::stroll(t,actor,shape,w));
    check_loop(actor,shape,t);
    check_folds(actor,t,3200);
    say(feline::stroll(t,actor,shape,feline::trot(shape)));
    check_loop(actor,shape,t);
    check_folds(actor,t,3200);
    w.period = 0;
    assert(feline::stroll(t,actor,shape,w) == "invalid walk");
}

fn check_run() {
    var actor = rig::Skeleton {};
    let shape = cat(actor);
    let w = feline::run(shape);
    check_bones(w,actor,shape,13);
    // A running cat pushes with both hind legs together.
    assert(abs(w.phases[2]-w.phases[3]) < 0.1);
    var t = feline::Take {};
    say(feline::stroll(t,actor,shape,w));
    check_loop(actor,shape,t);
    check_folds(actor,t,3200);
    // The back folds and opens.
    var least: f32 = 10;
    var most: f32 = -10;
    for k in t.frames {
        let q = t.poses[k*t.joints+quad::Ids {}.spine].rotation;
        let fold = 2*trig::atan2(q.x,q.w);
        least = min(least,fold);
        most = max(most,fold);
    }
    assert(most-least > 0.5);
}

fn check_leap(rise: f32) {
    var actor = rig::Skeleton {};
    let shape = cat(actor);
    let h = shape.fore.height;
    var t = feline::Take {};
    let f = feline::spring(t,actor,shape,feline::Leap { shelf:rise*h });
    say(f.message);
    assert(!t.looped && t.miss < 0.001*h && f.start < f.off && f.off < f.fore && f.fore < f.hind && f.hind < f.done);
    assert(abs(f.edge.y-shape.origin.y-rise*h) < 1e-5);
    // On a high jump the leading elbow opens through the reach.
    // Over half the extension must happen before the last two film frames.
    if rise >= 2 {
        say(feline::play(actor,t,f.fore-4.0/60));
        let folded = feline::angles(actor,0).y;
        say(feline::play(actor,t,f.fore-2.0/60));
        let reaching = feline::angles(actor,0).y;
        say(feline::play(actor,t,f.fore));
        let landed = feline::angles(actor,0).y;
        assert(landed > folded && reaching > 0.5*(folded+landed));
    } else {
        // On a low hop the body is dropping. Keep some bend in the
        // elbow while reaching down so it needn't snap back on impact.
        for k in 5 {
            say(feline::play(actor,t,f.fore-k/60.0));
            assert(feline::angles(actor,0).y < 155);
        }
    }
    // The ground pushes, it never pulls. Nothing pushes in the air.
    var peak: f32 = 0;
    for force,k in t.force {
        let now: f32 = k/t.rate;
        var sum: f32 = 0;
        for x in force { assert(x >= 0); sum += x; }
        if now > f.off+0.005 && now < f.fore-0.005 { assert(sum == 0); }
        peak = max(peak,sum);
    }
    assert(peak == f.peak && peak > 1.5 && peak < 7.5);
    // In the air the trunk falls at 9.81 metres a second squared.
    let dt = 0.25*(f.fore-f.off);
    let centre = 0.5*(f.off+f.fore);
    var at: float3[3] = [float3_0;3];
    for &p,i in at { say(feline::play(actor,t,centre+(i-1)*dt)); p = middle(actor); }
    let pull = (at[0]+at[2]-at[1]*2)/(dt*dt);
    assert(abs(pull.y+9.81) < 0.3 && abs(pull.z) < 0.3);
    // The hips leave the ground at over 3 metres a second, and the stifles
    // open as fast as that takes.
    check_folds(actor,t,4200);
    for k in t.frames {
        say(feline::play(actor,t,k/t.rate));
        for i in 4 {
            let p = paw(actor,i);
            let sole = if i < 2 { shape.fore.sole } else { shape.hind.sole };
            // Paws over the shelf are on it, not in it.
            if p.z > f.edge.z+0.1*h && k/t.rate > f.off { assert(p.y > f.edge.y+0.6*sole); }
        }
    }
    for i in 4 { assert(t.down[t.frames-1][i]); }
    // Blood and breath answer the work.
    let calm = t.vitals[0];
    let after = t.vitals[t.frames-1];
    assert(after.heart > calm.heart+5 && after.breaths > calm.breaths && after.beat > calm.beat+3);
}

fn check_flesh() {
    var actor = rig::Skeleton {};
    let shape = cat(actor);
    let list = feline::flesh(shape,actor);
    // Points all over the body. Flesh takes its share of the skin and the
    // sum stays whole.
    var points: float3[>..] = [];
    var skin: rig::Weights[>..] = [];
    for f in list {
        for x in [-0.9,0,0.5] {
            points.push(f.at+f.size*(x as f32));
            var w = rig::Weights {};
            w.links.push(rig::Influence { f.parent,0.7 });
            w.links.push(rig::Influence { 0,0.3 });
            skin.push(w);
        }
    }
    say(feline::share(skin[..],points[..],shape,actor));
    var soft = 0;
    for w in skin {
        var sum: f32 = 0;
        for link in w.links { sum += link.weight; if link.joint >= 25 { soft += 1; } }
        assert(abs(sum-1) < 1e-5);
    }
    assert(soft >= feline::FLESH);
    assert(feline::share(skin[..],points[..],shape,actor) != "");

    // A thigh under load bulges. A body that stops leaves its belly behind.
    var s = feline::Soft {};
    let stance = feline::Stance {};
    let load: f32[4] = [0.0,0.0,1.5,0.0];
    for k in 120 { feline::settle(s,actor,shape,list,load,1.0/240); }
    assert(s.effort[2] > 0.8 && s.effort[3] < 0.01);
    let firm = length(actor.joints[25+4].delta.translation);
    assert(firm > 0.03*shape.fore.height && length(actor.joints[25+5].delta.translation) < 0.2*firm);
    // Lungs fill and empty once a breath.
    var air = feline::Vitals {};
    assert(feline::lungs(air) == 0);
    air.breath = 3.42;
    assert(feline::lungs(air) > 0.999);
    for k in 240 { feline::live(air,1,1.0/240); }
    assert(air.effort > 0.4 && air.heart > 190);
}

fn check_refusals() {
    var actor = rig::Skeleton {};
    let shape = quad::cat();
    let ids,err = quad::build(actor,shape);
    say(err);
    var t = feline::Take {};
    assert(feline::play(actor,t,0) != "");
    // Steps need no muscles, and the shape has to belong to the actor.
    say(feline::stroll(t,actor,shape,feline::walk(shape)));
    let other = quad::dog();
    assert(feline::stroll(t,actor,other,feline::walk(shape)) != "");
    var w = feline::walk(shape);
    assert(feline::read_stride(w,shape,"tests/missing.json") != "");
    assert(feline::spring(t,actor,shape,feline::Leap { 0.6 }).message != "");
    say(feline::build(actor,shape));
    assert(feline::build(actor,shape) != "");
    let h = shape.fore.height;
    for shelf in [0.2*h,9*h,-1,binary::f32_of_bits(0x7fc00000)] { assert(feline::spring(t,actor,shape,feline::Leap { shelf }).message != ""); }
    assert(feline::spring(t,actor,shape,feline::Leap { shelf:2*h,gap:20*h }).message != "");
    assert(feline::spring(t,actor,shape,feline::Leap { shelf:2*h,look:0 }).message != "");
}

fn main() {
    check_walk();
    check_run();
    for rise in [0.8,0.85,1.2,2.6,3.5,4.1,4.2] { check_leap(rise as f32); }
    check_flesh();
    check_refusals();
    print("feline moves passed");
}
