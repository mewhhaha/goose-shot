// Fit complete Footfall animals, whose joints are known, and run them.
import shot from "../src";
import footfall_model from "../studies";

fn say(message: const u8[:]) { if message != "" { abort(message); } }

fn worst(fitted: const rig::Skeleton&, truth: const rig::Skeleton&, tall: f32, count: i64, skip: const i64[:]) -> f32 {
    var most: f32 = 0;
    for i in count {
        var use = true;
        for k in skip { if k == i { use = false; } }
        let d = distance(fitted.joints[i].world.translation,truth.joints[i].world.translation)/tall;
        if use { most = max(most,d); }
    }
    most
}

// Skin weights must be whole, and planted feet must stay on their marks.
fn check_steps(s: Scene&, actor: rig::Skeleton&, fit: const stance::Fit&, gait: stance::Gait) {
    let act,err = stance::plan(actor,fit,gait);
    say(err);
    var home: float3[4] = [float3_0;4];
    var down: bool[4] = [false;4];
    let person = fit.kind == stance::Kind.Person;
    let feet = if person { [fit.person_ids.foot_l,fit.person_ids.foot_r,-1,-1] } else { [12 as i32,16,20,24] };
    for k in 60 {
        let r = stance::perform(actor,fit,act,act.period*k/30.0);
        say(r.message);
        assert(r.miss < 0.002*fit.tall);
        for id,i in feet {
            if id < 0 { continue; }
            let at = actor.joints[id].world.translation;
            if gait != stance::Gait.Gallop && r.planted[i] && down[i] { assert(distance(at,home[i]) < 0.002*fit.tall); }
            if r.planted[i] && !down[i] { home[i] = at; }
            down[i] = r.planted[i];
        }
    }
    // Seeking is independent of history, and a cycle closes.
    let start = stance::quiet(actor,fit,act,act.period/40);
    let a = stance::perform(actor,fit,act,start);
    var first = rig::Skeleton {};
    first.joints.append(actor.joints);
    let b = stance::perform(actor,fit,act,start+act.period);
    assert(abs(b.travel-a.travel-act.stride) < 1e-4*fit.tall);
    for &j,i in actor.joints {
        let d = j.world.translation-first.joints[i].world.translation-v(0,0,act.stride);
        assert(length(d) < 1e-3*fit.tall);
    }
}

fn check_weights(s: const Scene&) {
    assert(s.palettes.len == 1 && s.attachments.len == s.instances.len);
    for &b in s.bind_vertices {
        var sum: f32 = 0;
        for link in b.weights.links { sum += link.weight; }
        assert(abs(sum-1) < 1e-4);
    }
}

// A correctly placed bone can still drive a long toe through the floor.
// Check the skinned points at the exported keys and halfway between them.
fn check_roll(s: const Scene&, actor: rig::Skeleton&, fit: const stance::Fit&) {
    let shape = fit.animal;
    let h = shape.fore.height;
    let cat = fit.like == stance::Like.Cat;
    var steps = if cat { feline::run(shape) } else { canine::gallop(shape) };
    steps.paws = feline::paw_rolls(shape,s.bind_vertices[..]);
    var toes: rig::BindVertex[>..] = [];
    for b in s.bind_vertices {
        if b.position.y < shape.origin.y+0.12*h { toes.push(b); }
    }
    assert(toes.len > 0);
    var take = feline::Take {};
    say(feline::stroll(take,actor,shape,steps));
    var palette: float4x4[>..] = [];
    for phase in (if cat { 2 } else { 1 }) {
        var end = feline::seconds(take)*0.5; // one stride
        if phase == 1 {
            let flight = feline::spring(take,actor,shape,feline::Leap { shelf:2.6*h,paws:steps.paws });
            say(flight.message);
            end = flight.off+0.02;
        }
        let n = floor(end*take.rate*2+0.5) as i64;
        var low: f32 = 0;
        for k in n+1 {
            say(feline::play(actor,take,k/(2*take.rate)));
            palette.clear();
            for joint in actor.joints {
                let local = rig::combine(joint.world,joint.inverse_bind);
                palette.push(asset::matrix(Transform { local.translation,local.rotation }));
            }
            for b in toes {
                let m,ok = rig::blended(b.weights,palette[..]);
                assert(ok);
                let p = mul(to3x3(m),b.position)+xyz(m[3]);
                low = min(low,p.y-shape.origin.y);
            }
        }
        print("Paw clearance ",low/h," shoulder heights");
        assert(low > -0.003*h);
    }
}

fn check_animals() {
    for kind in 3 {
        let shape = footfall::breed(kind);
        var truth = rig::Skeleton {};
        let ids,err = quad::build(truth,shape);
        say(err);
        var coat = Mesh {};
        var binding = weights::Binding {};
        let still = footfall::Take { gait::Report {},gait::Reaction {} };
        var s = Scene {};
        // Use the exported surface, including coincident points on UV seams.
        var pixels: float3[>..] = [];
        let image = footfall::prepare(s,coat,binding,pixels,truth,shape,ids,kind);
        footfall::show(s,coat,binding,truth,shape,image);
        footfall::portrait(s,kind,ids,shape.fore.height,0,still);
        // Drop the old joints. Turn the animal, then let the
        // tool turn it back.
        say(evaluate_nodes(s));
        s.nodes.clear();
        s.node_text.clear();
        s.attachments.clear();
        s.palettes.clear();
        s.inverse_binds.clear();
        let away = spin(v(0,1,0),-1.57079633);
        for &item in s.instances {
            item.transform.rotation = mul(away,item.transform.rotation);
            item.transform.translation = rotate(away,item.transform.translation);
        }
        var actor = rig::Skeleton {};
        var fit = stance::Fit {};
        let sideways = stance::bind(s,actor,fit);
        if sideways != "the model faces sideways, add --turn 90 or --turn 270" { abort(sideways); }
        assert(sideways == "the model faces sideways, add --turn 90 or --turn 270");
        assert(s.nodes.len == 0 && actor.joints.len == 0);
        let like = if kind == 2 { stance::Like.Horse } else { stance::Like.Auto };
        say(stance::bind(s,actor,fit,like,1.57079633));
        assert(fit.kind == stance::Kind.Animal && fit.has_tail);
        assert(fit.like == (if kind == 0 { stance::Like.Dog } else if kind == 1 { stance::Like.Cat } else { stance::Like.Horse }));
        // The neck and the tail bend anywhere. Every other joint has one place.
        let off = worst(actor,truth,fit.tall,25,[3,5,6,7,8]);
        print("animal ",kind," worst joint ",100*off,"% of height");
        assert(off < 0.03);
        if kind == footfall::DOG {
            // A sloping forepaw puts the wrist lower and the ball
            // farther forward than an upright leg of the same height.
            assert(fit.animal.fore.ratio < 0);
            for i in 2 {
                let leg = ids.legs[i];
                for j in [leg.ankle,leg.foot] {
                    assert(distance(actor.joints[j].world.translation,truth.joints[j].world.translation) < 0.01*shape.fore.height);
                }
            }
        }
        check_weights(s);
        check_steps(s,actor,fit,stance::Gait.Walk);
        check_steps(s,actor,fit,stance::Gait.Trot);
        check_steps(s,actor,fit,stance::Gait.Gallop);
        if !shape.hoof { check_roll(s,actor,fit); }
    }
}

fn main() {
    check_animals();
    print("animal binding and gaits passed");
}
