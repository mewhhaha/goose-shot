// Steps traced from dogs and horses keep their paws down, close their
// loop and never lock or fold a leg shut.
import shot from "../src";

fn say(message: const u8[:]) { if message != "" { abort(message); } }

fn check(shape: const quad::Shape&, w: feline::Walk, name: const u8[:], range: float2) {
    let slow = range.x;
    let fast = range.y;
    var actor = rig::Skeleton {};
    let ids,err = quad::build(actor,shape);
    say(err);
    var t = feline::Take {};
    say(feline::stroll(t,actor,shape,w));
    let h = shape.fore.height;
    let speed = t.travel.z/feline::seconds(t);
    if speed < slow || speed > fast { print(name," goes ",speed," metres a second"); }
    assert(speed >= slow && speed <= fast);
    assert(t.looped && t.miss < 0.001*h);
    var mark: float3[4] = [float3_0;4];
    var before: bool[4] = [false;4];
    var held: i64[4] = [0;4];
    var least: f32 = 180;
    var most: f32 = 0;
    let carried = trig::atan2(shape.head.y,shape.head.z);
    for k in t.frames {
        say(feline::play(actor,t,k/t.rate));
        // The neck stays up as in the photos, however the shoulders heave.
        let neck = actor.joints[ids.head].world.translation-actor.joints[ids.neck].world.translation;
        assert(abs(trig::atan2(neck.y,neck.z)-carried) < 0.65);
        for i in 4 {
            let at = actor.joints[quad::Ids {}.legs[i].foot].world.translation;
            if t.down[k][i] && before[i] { assert(distance(at,mark[i]) < 0.002*h); }
            if t.down[k][i] && !before[i] { mark[i] = at; }
            before[i] = t.down[k][i];
            if t.force[k][i] > 0 { held[i] += 1; }
            assert(at.y > shape.origin.y);
            let open = feline::angles(actor,i).y;
            least = min(least,open);
            most = max(most,open);
        }
    }
    if least < 40 || most > 166 { print(name," opens its legs from ",least," to ",most); }
    assert(least > 40 && most < 166);
    // Each foot carries weight for as long as the measured one, flat at
    // first and then rolling over its toes.
    for n,i in held {
        let want = if i < 2 { w.duty.x } else { w.duty.y };
        let share = (n as f32)/t.frames;
        let fine = abs(share-want) < 0.03;
        if !fine { print(name," loads foot ",i," for ",share," of a stride, not ",want); }
        assert(fine);
    }
    for j in t.joints {
        let a = t.poses[j];
        let b = t.poses[(t.frames-1)*t.joints+j];
        let shift = if j == 0 { t.travel } else { float3_0 };
        assert(distance(a.translation+shift,b.translation) < 0.004*h && abs(dot(a.rotation,b.rotation)) > 0.9999);
    }
}

// The markers of the measured dogs reach the toe tip. Without taking the
// toes off, the lower foreleg lies too flat and the paw hangs from its end.
fn lands(shape: const quad::Shape&, w: feline::Walk, most: f32) {
    var actor = rig::Skeleton {};
    let ids,err = quad::build(actor,shape);
    say(err);
    var t = feline::Take {};
    say(feline::stroll(t,actor,shape,w));
    var seen = 0;
    for k in 1..t.frames {
        say(feline::play(actor,t,k/t.rate));
        for i in 2 {
            if !t.down[k][i] { continue; }
            let leg = ids.legs[i];
            let bone = actor.joints[leg.foot].world.translation-actor.joints[leg.ankle].world.translation;
            let slope = trig::atan2(bone.z,-bone.y);
            // Check the wrist through full support, including the instant
            // when it sinks deepest and the whole pad carries weight.
            assert(slope < 1.02);
            if t.down[k-1][i] { continue; }
            assert(slope > 0.4 && slope < most);
            seen += 1;
        }
    }
    assert(seen >= 2);
}

fn main() {
    for height in [0.35,0.57] {
        let dog = quad::dog(height as f32);
        let pace = sqrt(dog.fore.height/0.57);
        check(dog,canine::walk(dog),"a walking dog",float2 { 0.5*pace,1.7*pace });
        check(dog,canine::trot(dog),"a trotting dog",float2 { 1.3*pace,3.2*pace });
        // Toes lie flat under the weight and hang along the leg in the air.
        let slack = canine::trot(dog);
        var held = canine::trot(dog);
        held.bones.curl = 0;
        for fore in [true,false] {
            assert(feline::bend_at(slack,fore,0.05).pitch < 0.1);
            assert(feline::bend_at(slack,fore,0.65).pitch > feline::bend_at(held,fore,0.65).pitch+0.5);
        }
        check(dog,canine::gallop(dog),"a galloping dog",float2 { 3.2*pace,8*pace });
        lands(dog,canine::walk(dog),0.85);
        lands(dog,canine::trot(dog),0.75);
        lands(dog,canine::gallop(dog),1.02);
    }
    let horse = quad::horse();
    check(horse,equine::walk(horse),"a walking horse",float2 { 1.0,2.2 });
    check(horse,equine::trot(horse),"a trotting horse",float2 { 2.8,5.5 });
    check(horse,equine::gallop(horse),"a galloping horse",float2 { 7,14 });

    // The sample photos of a trot, read from their file.
    let film = "docs/gallery/horse-trot/stride.json";
    var w = feline::walk(horse);
    say(feline::read_stride(w,horse,film));
    check(horse,w,"the filmed trot",float2 { 2.8,7.5 });
    // A trot pairs the legs across the body.
    assert(abs(w.phases[0]-w.phases[3]) < 0.1 && abs(w.phases[1]-w.phases[2]) < 0.1);
    assert(feline::read_stride(w,horse,"docs/gallery/horse-trot/marks.json") != "");
    assert(feline::read_stride(w,horse,"tests/missing.json") != "");
    print("dog and horse gaits passed");
}
