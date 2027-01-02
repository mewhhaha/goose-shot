// Give a standing model a skeleton, skin weights and its first steps.
namespace stance;
import .stance;
import .body_walk;
import .stance_skin;
import .feline_moves;

enum Gait { Walk, Trot, Gallop }

// Replace every instance of a scene by a skinned copy in the same place.
// The first nodes are the joints, in skeleton order. Materials and
// textures stay. A refusal leaves the scene and the actor alone.
fn bind(s: Scene&, actor: rig::Skeleton&, fit: Fit&, like: Like = Like.Auto, turn: f32 = 0,
        detail: i64 = 150) -> const u8[:] {
    if detail < 64 || detail > 320 { return "expected a detail between 64 and 320 cells"; }
    if s.instances.len == 0 { return "the model has no surface"; }
    if s.nodes.len > 0 {
        let unplaced = evaluate_nodes(s);
        if unplaced != "" { return unplaced; }
    }
    var parts = Scene {};
    var text: u8[>..] = [];
    var names: int2[>..] = [];
    var sets: i32[>..] = [];
    let variants = looks::validate(s);
    if variants != "" { return variants; }
    asset::tangent_sets(s,sets);
    var frames = asset::FrameCache {};
    for item,i in s.instances {
        var mesh = Mesh {};
        let issue = extract_mesh(mesh,s,item);
        if issue != "" { return issue; }
        let q = spin(v(0,1,0),turn);
        if turn != 0 {
            for &p in mesh.positions { p = rotate(q,p); }
            for &n in mesh.normals { n = rotate(q,n); }
        }
        // The new skin owns one rest mesh per visible placement. Carry
        // only its own frame into model space, including the requested turn.
        if item.tangent != -1 {
            if item.tangent < 0 || item.tangent >= s.tangent_streams.len { return "invalid bind tangent"; }
            let frame = s.tangent_streams[item.tangent];
            let count = mesh.positions.len;
            if frame.mesh != item.mesh || !asset::check_range(frame.first,count,s.tangents.len) {
                return "invalid bind tangent stream";
            }
        }
        let current,frame_error = asset::current_frame(s,i,sets,frames);
        if frame_error != "" { return frame_error; }
        if current.len > 0 {
            if current.len > 536870912/16-parts.tangents.len { return "bind tangent storage exceeds 512 MiB"; }
            let linear = to3x3(asset::matrix(item.transform));
            let flip = determinant(linear) < 0;
            parts.tangent_streams.push(TangentStream { i,parts.tangents.len });
            for t,j in current {
                let d = rotate(q,mul(linear,xyz(t)));
                if !asset::finite(length_sq(d)) || abs(t.w) != 1 { return "invalid transformed bind tangent"; }
                parts.tangents.push(asset::orthogonal_tangent(d,mesh.normals[j],if flip { -t.w } else { t.w }));
            }
        }
        add_mesh(parts,mesh);
        let from = text.len;
        for &n,k in s.nodes { if n.instance_id == i { text.append(node_name(s,k)); } }
        if text.len == from { text.append(str("Skin",i)); }
        names.push(int2 { from as i32,text.len as i32 });
    }
    var solid = Solid {};
    let hollow = fill(solid,parts.positions,parts.faces,detail);
    if hollow != "" { return hollow; }
    var found = Fit {};
    let refused = stance::fit(found,solid,like);
    if refused != "" { return refused; }

    var next = rig::Skeleton {};
    var labels: const u8[:][>..] = [];
    var animal_ids = quad::Ids {};
    var allow: i32[>..] = [];
    if found.kind == Kind.Animal {
        let ids,err = quad::build(next,found.animal);
        if err != "" { return err; }
        for text in quad::labels(found.animal) { labels.push(text); }
        for i in labels.len {
            if found.has_tail || i < ids.tail[0] || i > ids.tail[3] { allow.push(i as i32); }
        }
    } else {
        let ids,err = body::build(next,found.person);
        if err != "" { return err; }
        labels = body::labels(found.person);
        found.person_ids = ids;
    }

    // Weigh every part before touching the scene.
    var weights: rig::Weights[>..] = [];
    var own: u8[>..] = [];
    var radius: f32[2] = [0;2];
    if found.kind == Kind.Person { radius = arm_cells(own,solid,found); }
    for r,i in parts.meshes {
        var mesh = Mesh {};
        let issue = extract_mesh(mesh,parts,i as i32);
        if issue != "" { return issue; }
        if found.kind == Kind.Person {
            let err = person_weights(weights,next,found,solid,own,radius,mesh);
            if err != "" { return err; }
            continue;
        }
        var data = weights::Binding {};
        let limits = weights::Settings { warn_distance:0.4*found.animal.fore.height };
        let err = weights::quadruped(data,next,animal_ids,found.animal,mesh,limits,allow,[],0.35,16,true);
        if err != "" { return err; }
        if data.unmapped > 0 { return "parts of the model are out of reach of every joint"; }
        weights.append(data.weights);
    }

    // An animal gets muscles, a belly and ribs on top of its bones.
    if found.kind == Kind.Animal {
        let issue = feline::build(next,found.animal);
        if issue != "" { return issue; }
        let err = feline::share(weights[..],parts.positions[..],found.animal,next);
        if err != "" { return err; }
        for f in feline::flesh(found.animal,next) { labels.push(f.name); }
    }

    var looks: i32[>..] = [];
    for item in s.instances { looks.push(item.material); }
    s.nodes.clear();
    s.node_text.clear();
    s.rig_text.clear();
    s.cameras.clear();
    s.punctual.clear();
    s.positions.clear();
    s.normals.clear();
    s.uvs.clear();
    s.uvs1.clear();
    s.colors.clear();
    s.tangents.clear();
    s.tangent_streams.clear();
    s.faces.clear();
    s.meshes.clear();
    s.instances.clear();
    s.palettes.clear();
    s.inverse_binds.clear();
    s.attachments.clear();
    s.bind_vertices.clear();
    s.bind_faces.clear();
    for &j,i in next.joints {
        add_node(s,j.parent,Transform { j.bind.translation,j.bind.rotation },labels[i]);
    }
    for r,i in parts.meshes {
        var mesh = Mesh {};
        var issue = extract_mesh(mesh,parts,i as i32);
        if issue == "" {
            issue = rig::attach(s,next,mesh,weights[r.first_vertex..r.first_vertex+r.vertex_count],looks[i],text[names[i].x..names[i].y]);
        }
        if issue != "" { return issue; }
    }
    s.tangents.append(parts.tangents);
    for frame,i in parts.tangent_streams {
        s.instances[frame.mesh].tangent = i as i32;
        s.tangent_streams.push(frame);
    }
    actor.joints.clear();
    actor.joints.append(next.joints);
    found.tall = solid.height;
    fit = found;
    ""
}

// One gait, with steps this body can take.
struct Act {
    gait: Gait = Gait.Walk,
    person: body::Walk = body::Walk { 1,1,0.62,0.03,body::Sole { 0.07,0.15,0.05 } },
    steps: gait::Motion = gait::walk(quad::dog()),
    run: gait::Run = gait::gallop(quad::dog()),
    period: f32 = 1, stride: f32 = 1,
}

struct Moment {
    message: const u8[:] = "",
    travel: f32 = 0,
    miss: f32 = 0, // metres between a foot on the ground and its footprint
    strain: f32 = 0, // the same in the air, where a straight leg may fall short
    planted: bool[4] = [false;4], // ForeL ForeR HindL HindR, or FootL FootR
}

// Pose the actor at any second of a gait.
fn perform(actor: rig::Skeleton&, fit: const Fit&, act: const Act&, time: f32) -> Moment {
    if fit.kind == Kind.Person {
        let r = body::pose(actor,fit.person_ids,fit.person,time,act.person);
        var out = Moment { r.message,r.travel };
        for foot,i in r.feet {
            out.planted[i] = foot.flat;
            if foot.planted { out.miss = max(out.miss,foot.residual); }
            else { out.strain = max(out.strain,foot.residual); }
        }
        return out;
    }
    let r = if act.gait == Gait.Gallop { gait::run(actor,quad::Ids {},fit.animal,time,act.run) }
            else { gait::pose(actor,quad::Ids {},fit.animal,time,act.steps) };
    var out = Moment { r.message,r.travel };
    for foot,i in r.feet {
        out.planted[i] = foot.planted;
        if foot.planted { out.miss = max(out.miss,foot.residual); }
        else { out.strain = max(out.strain,foot.residual); }
    }
    out
}

// Shorten the stride until every foot reaches every step.
fn plan(actor: const rig::Skeleton&, fit: const Fit&, gait: Gait) -> Act, const u8[:] {
    var act = Act { gait };
    if fit.kind == Kind.None { return act,"bind a model first"; }
    let person = fit.kind == Kind.Person;
    if person {
        if gait != Gait.Walk { return act,"a person can only walk for now"; }
        let sole = body::Sole { fit.person.pelvis.y-fit.person.thigh-fit.person.shin-fit.floor_at.y,fit.toe,fit.heel };
        act.person = body::walk(fit.person,sole);
    }
    else if gait == Gait.Walk { act.steps = gait::walk(fit.animal); }
    else if gait == Gait.Trot { act.steps = gait::trot(fit.animal); }
    else { act.run = gait::gallop(fit.animal); }
    var work = rig::Skeleton {};
    work.joints.append(actor.joints);
    let run = gait == Gait.Gallop;
    for trial in 24 {
        act.period = if person { act.person.period } else if run { act.run.period } else { act.steps.period };
        act.stride = if person { act.person.stride } else if run { act.run.stride } else { act.steps.stride };
        // A runner bends its legs before it takes shorter steps. Keep the
        // depth where the feet in the air fall least short.
        var least: f32 = 1e30;
        var depth: f32 = 0;
        for sink in 13 {
            act.run.crouch = 0.01*sink*fit.animal.fore.height;
            var miss: f32 = 0;
            var strain: f32 = 0;
            for k in 48 {
                let r = perform(work,fit,act,act.period*k/48.0);
                if r.message != "" { return act,r.message; }
                miss = max(miss,r.miss);
                strain = max(strain,r.strain);
            }
            if miss < 0.002*fit.tall && strain < least { least = strain; depth = act.run.crouch; }
            if !run || least < 0.002*fit.tall { break; }
        }
        act.run.crouch = depth;
        if least < 0.04*fit.tall { return act,""; }
        act.person.stride *= 0.95;
        act.steps.stride *= 0.95;
        act.run.stride *= 0.95;
    }
    return act,"the legs are too bent or too short for this gait";
}

// A second within the first cycle where the joints turn most evenly.
// Clips that start here loop without a corner at the seam.
fn quiet(actor: const rig::Skeleton&, fit: const Fit&, act: const Act&, step: f32) -> f32 {
    var work = rig::Skeleton {};
    work.joints.append(actor.joints);
    var best: f32 = 0;
    var least: f32 = 1e30;
    var pose: floatq[3][>..] = [];
    pose.resize(actor.joints.len,[floatq_identity;3]);
    for k in 60 {
        let from: f32 = act.period*k/60.0;
        for i in 3 {
            perform(work,fit,act,from+act.period+(i-1)*step);
            for &j,n in work.joints { pose[n][i] = j.delta.rotation; }
        }
        var corner: f32 = 0;
        for &q in pose {
            let a = mul(conjugate(q[0]),q[1]);
            let b = mul(conjugate(q[1]),q[2]);
            corner = max(corner,1-abs(dot(a,b)));
        }
        if corner < least { least = corner; best = from; }
    }
    best
}
