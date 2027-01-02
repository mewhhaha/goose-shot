// The compiled half of ./goose-shot bind. scripts/bind.py checks the
// options and passes them on as KEY=VALUE.
import shot from "../src";

fn option(name: const u8[:]) -> const u8[:] {
    for a in args() {
        if a.len > name.len && a[..name.len] == name && a[name.len] == '=' { return a[name.len+1..]; }
    }
    ""
}

fn number(name: const u8[:]) -> f32 {
    let x,ok = parse_flt(option(name));
    if !ok { fail("invalid number"); }
    x as f32
}

// Six moments of one clip, seen from the side the model faces left on.
fn proof(path: const u8[:], model: const u8[:], clip: const u8[:], seconds: f32, ground: f32) -> const u8[:] {
    const W: i64 = 320;
    const H: i64 = 260;
    var shots: float3[>..] = [];
    var cfg = Render { width:W,height:H,spp:16,bounces:2,jobs:4 };
    var span: f32 = 0;
    var tall: f32 = 0;
    for k in 6 {
        var s = Scene {};
        var names: u8[>..] = [];
        let issue = load_action(s,model,clip,seconds*k/6.0,names);
        if issue != "" { return issue; }
        var lo = rgb(1e30);
        var hi = rgb(-1e30);
        for p in s.positions { lo = min3(lo,p); hi = max3(hi,p); }
        if k == 0 { tall = hi.y-ground; span = max(1.15*(hi.z-lo.z),1.3*tall); }
        let aim = v(0.5*(lo.x+hi.x),ground+0.5*tall,0.5*(lo.z+hi.z));
        var floor = Mesh {};
        plane(floor,40*span,40*span);
        instance(s,add_mesh(s,floor),at(v(0,ground,0)),Material { albedo:v(0.42,0.46,0.50),roughness:0.9 });
        s.camera = Camera { eye:aim+v(6,0.8,1.6)*span,aim:aim,ortho_height:0.92*span };
        s.environment = v(0.55,0.58,0.62);
        area_light(s,aim+v(2,3,1)*span,aim,v(0,0,1),1.6*span,1.6*span,rgb(16*span*span));
        var frame: float3[>..] = [];
        render(s,cfg,frame);
        shots.append(frame);
    }
    var sheet: float3[>..] = [];
    for row in 2 { for y in H { for k in 3 {
        let from = ((3*row+k)*H+y)*W;
        sheet.append(shots[from..from+W]);
    } } }
    cfg.width = 3*W;
    cfg.height = 2*H;
    save_frame(path,cfg,Grade {},sheet)
}

fn chosen(word: const u8[:]) -> bool {
    let list = option("clips");
    var from = 0;
    for i in list.len+1 {
        if i < list.len && list[i] != ',' { continue; }
        if list[from..i] == word { return true; }
        from = i+1;
    }
    false
}

const FPS: f32 = 60.0; // base rate for people and horses

fn gait_for(shape: const quad::Shape&, like: stance::Like, g: i64) -> feline::Walk {
    if g == 4 { return feline::walk(shape); }
    if like == stance::Like.Dog {
        if g == 0 { return canine::walk(shape); }
        if g == 1 { return canine::trot(shape); }
        return canine::gallop(shape);
    }
    if like == stance::Like.Horse {
        if g == 0 { return equine::walk(shape); }
        if g == 1 { return equine::trot(shape); }
        return equine::gallop(shape);
    }
    if g == 0 { return feline::walk(shape); }
    if g == 1 { return feline::trot(shape); }
    feline::run(shape)
}

fn main() {
    var s = Scene {};
    let unread = load_scene(s,option("in"));
    if unread != "" { fail(unread); }
    let kind = option("like");
    let like = if kind == "dog" { stance::Like.Dog } else if kind == "cat" { stance::Like.Cat }
               else if kind == "horse" { stance::Like.Horse } else { stance::Like.Auto };
    var actor = rig::Skeleton {};
    var fit = stance::Fit {};
    let refused = stance::bind(s,actor,fit,like,number("turn")*0.0174532925,floor(number("detail")+0.5) as i64);
    if refused != "" { fail(refused); }
    let person = fit.kind == stance::Kind.Person;
    let cat = fit.kind == stance::Kind.Animal && fit.like == stance::Like.Cat;
    let dog = fit.kind == stance::Kind.Animal && fit.like == stance::Like.Dog;
    let in_place = option("place") == "1";
    var paws = [feline::PawRoll {};4];
    if dog || cat { paws = feline::paw_rolls(fit.animal,s.bind_vertices[..]); }

    print("{\"kind\":\"",(if person { "person" } else if fit.like == stance::Like.Cat { "cat" }
          else if fit.like == stance::Like.Horse { "horse" } else { "dog" }),"\",\"height\":",fit.tall,
          ",\"tail\":",(if fit.has_tail { "true" } else { "false" }),",\"joints\":{");
    for j,i in actor.joints {
        let p = j.world.translation;
        if i > 0 { print(","); }
        print("\"",node_name(s,i),"\":[",p.x,",",p.y,",",p.z,"]");
    }
    print("},\"clips\":[");

    let names = ["Walk","Trot",if cat { "Run" } else { "Gallop" },"Leap",option("name")];
    let words = ["walk","trot","run","leap","stride"];
    let gaits = [stance::Gait.Walk,stance::Gait.Trot,stance::Gait.Gallop,stance::Gait.Walk,stance::Gait.Walk];
    let feet = if person { ["FootL","FootR","",""] } else { ["ForeL","ForeR","HindL","HindR"] };
    var times: f32[>..] = [];
    var poses: Transform[>..] = [];
    var actions: ActionRange[>..] = [];
    let last_node = s.nodes.len;
    for word,g in words {
        let asked = chosen(word) || (g == 2 && chosen("gallop"));
        if g == 4 { if option("stride") == "" { continue; } }
        else if !(if option("clips") == "auto" { cat || g == 0 || (!person && g < 3) } else { asked }) { continue; }
        if g == 4 && person { fail("a traced stride is for an animal on four legs"); }
        if g == 3 && !cat { fail("only a cat can leap for now"); }
        let first = times.len;
        let begin: f32 = if first == 0 { 0 } else { times[first-1]+1.0/FPS };
        var steps = 0;
        var worst: f32 = 0;
        var down: bool[4][>..] = [];
        if actions.len > 0 { print(","); }
        if !person {
            // Bones, flesh and breath are worked out together, then sampled.
            var take = feline::Take {};
            var flight = feline::Flight {};
            var issue: const u8[:] = "";
            var stride: f32 = 0;
            if g == 3 {
                let shelf = number("shelf");
                flight = feline::spring(take,actor,fit.animal,feline::Leap {
                    shelf:if shelf > 0 { shelf } else { 2.6*fit.animal.fore.height },paws:paws });
                issue = flight.message;
            } else {
                var steps_of = gait_for(fit.animal,fit.like,g);
                if g == 4 { issue = feline::read_stride(steps_of,fit.animal,option("stride")); }
                steps_of.paws = paws;
                if issue == "" { issue = feline::stroll(take,actor,fit.animal,steps_of); }
            }
            if issue != "" { fail(issue); }
            let span = feline::seconds(take);
            // Keep the paw solver's original keys. Re-sampling the rotations
            // lets long toes sink between frames while the wrist tips forward.
            steps = take.frames-1;
            if fit.animal.hoof {
                let minimum = if g == 2 || g == 4 { 72 } else { 48 };
                steps = max(minimum,floor(span*FPS+0.5) as i64);
            }
            worst = take.miss;
            let travel = take.travel.z;
            for k in steps+1 {
                let at: f32 = span*k/steps;
                feline::play(actor,take,at);
                // The last frame of a loop is the first one, a clip further on.
                let n = min(floor(at*take.rate+0.5) as i64,take.frames-1);
                down.push(take.down[n]);
                times.push(begin+at);
                for i in last_node {
                    if i >= actor.joints.len { poses.push(s.nodes[i].local); continue; }
                    var p = rig::combine(actor.joints[i].bind,actor.joints[i].delta);
                    if i == 0 && in_place { p.translation.z -= travel*k/steps; }
                    poses.push(Transform { p.translation,p.rotation });
                }
            }
            actions.push(ActionRange { names[g],first,times.len-1,0,g != 3 });
            print("{\"name\":\"",names[g],"\",\"frames\":",steps+1,",\"seconds\":",span,",\"loop\":",(if g == 3 { "false" } else { "true" }));
            if g == 3 {
                let e = flight.edge;
                print(",\"shelf\":",e.y-fit.floor_at.y,",\"edge\":[",e.x,",",e.y,",",e.z,"],\"leaves\":",flight.off,
                      ",\"lands\":[",flight.fore,",",flight.hind,"],\"speed\":",length(flight.speed),",\"push\":",flight.peak);
            } else {
                print(",\"stride\":",0.5*travel,",\"speed\":",travel/span);
            }
        } else {
            let act,issue = stance::plan(actor,fit,gaits[g]);
            if issue != "" { fail(issue); }
            steps = max(24,floor(act.period*FPS+0.5) as i64);
            let start = stance::quiet(actor,fit,act,act.period/steps);
            let before = stance::perform(actor,fit,act,start).travel;
            for k in steps+1 {
                let r = stance::perform(actor,fit,act,start+act.period*k/steps);
                if r.message != "" { fail(r.message); }
                worst = max(worst,r.miss);
                down.push(r.planted);
                times.push(begin+act.period*k/steps);
                for i in last_node {
                    if i >= actor.joints.len { poses.push(s.nodes[i].local); continue; }
                    var p = rig::combine(actor.joints[i].bind,actor.joints[i].delta);
                    if i == 0 { p.translation.z -= if in_place { r.travel } else { before }; }
                    poses.push(Transform { p.translation,p.rotation });
                }
            }
            actions.push(ActionRange { names[g],first,times.len-1,0,true });
            print("{\"name\":\"",names[g],"\",\"frames\":",steps+1,",\"seconds\":",act.period,",\"loop\":true,\"stride\":",act.stride,
                  ",\"speed\":",act.stride/act.period);
        }
        print(",\"miss\":",worst,",\"planted\":{");
        // Frames where a foot stays put, as runs of A-B.
        var listed = 0;
        for name,f in feet {
            if name == "" { continue; }
            if listed > 0 { print(","); }
            listed++;
            print("\"",name,"\":[");
            var from = -1;
            var runs = 0;
            for k in steps+2 {
                let on = k <= steps && down[k][f];
                if on && from < 0 { from = k; }
                if on || from < 0 { continue; }
                if k-1 > from {
                    if runs > 0 { print(","); }
                    print("[",from,",",k-1,"]");
                    runs++;
                }
                from = -1;
            }
            print("]");
        }
        print("}}");
    }
    print("]}");
    let saved = if actions.len == 0 { "choose at least one clip" }
                else { save_actions(s,option("out"),times,poses,actions) };
    if saved != "" { fail(saved); }
    if option("proof") != "" {
        let name = actions[0].name;
        let issue = proof(option("proof"),option("out"),name,times[actions[0].last],fit.floor_at.y);
        if issue != "" { fail(issue); }
    }
}
