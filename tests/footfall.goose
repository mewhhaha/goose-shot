// Check the actual four-weight surface, including the planted vertices.
// A rig can hit all four targets and still fold its belly or drag a toe.
import shot from "../src";
import footfall_model from "../studies";

struct Limits {
    stretch: f32 = 1, facing: f32 = 1, floor: f32 = 0, slip: f32 = 0,
    gap: f32 = 1,
}

fn edge(limits: Limits&, a: float3, b: float3, x: float3, y: float3) {
    limits.stretch = max(limits.stretch,length_sq(y-x)/length_sq(b-a));
}

// Turn each front paw over. The first digit projects on the inside only.
// Behind the joint the carpal pad rises clear of the width of the wrist.
fn wrist_profile(m: const Mesh&, actor: const rig::Skeleton&, ids: quad::Ids, h: f32) {
    for k in 2 {
        let leg = ids.legs[k];
        let joint = actor.joints[leg.ankle].world.translation;
        let foot = actor.joints[leg.foot].world.translation;
        let line = (foot-joint)/h;
        let rear = unit(v(0,-line.z,line.y));
        var inside: f32 = 0;
        var outside: f32 = 0;
        var carpal: f32 = 0;
        var width: f32 = 0;
        for pos in m.positions {
            let p = (pos-joint)/h;
            let x = if k == 0 { -p.x } else { p.x };
            if abs(x) > 0.090 { continue; }
            let t = dot(p,line)/length_sq(line);
            let back = dot(p,rear);
            if abs(t) < 0.08 && abs(back) < 0.10 {
                carpal = max(carpal,back);
                width = max(width,abs(x));
            }
            if abs(t-0.48) < 0.09 && abs(back) < 0.035 {
                inside = max(inside,x);
                outside = max(outside,-x);
            }
        }
        assert(inside > outside+0.009);
        assert(carpal > width+0.006);
    }
}

// A pinned joint can hide a paw balancing on its toes. Measure the
// planted triangles of the posed coat in units of shoulder height.
fn loaded_paw(points: const float3[:], faces: const int3[:], ground: float3, h: f32, cat: bool, fore: bool) {
    var palm: f32 = 0;
    var zones: f32[4] = [0;4];
    var supported = [false;5];
    var wrist: f32 = 1;
    let split = if cat { 0.043 } else { 0.026 };
    for f in faces {
        let a = (points[f.x]-ground)/h;
        if abs(a.x) > 0.10 || a.z < -0.21 || a.z > 0.21 { continue; }
        if a.z < -0.12 { wrist = min(wrist,a.y); }
        let b = (points[f.y]-ground)/h;
        let c = (points[f.z]-ground)/h;
        if max(a.y,max(b.y,c.y)) > 1e-5 { continue; }
        let area = 0.5*abs(cross(b-a,c-a).y);
        let p = (a+b+c)/3;
        // Probe a row all the way across the ball, including between
        // the toe markings. Pads by themselves can leave a gap here.
        for &covered,i in supported {
            let q = v((i-2)*0.014,0,0.065);
            let u = cross(b-a,q-a).y;
            let v0 = cross(c-b,q-b).y;
            let w = cross(a-c,q-c).y;
            if area > 0 && (min(u,min(v0,w)) >= 0 || max(u,max(v0,w)) <= 0) { covered = true; }
        }
        // Split the front of the solid print into four areas. The
        // outer marks on a cat sit behind the middle pair.
        let outer = abs(p.x) >= split;
        let edge = if !cat { 0.055 } else if outer { 0.042 } else { 0.061 };
        if p.z < edge { palm += area; }
        else {
            let i = (if p.x < 0 { 0 } else { 2 })+(if outer { 1 } else { 0 });
            zones[i] += area;
        }
    }
    if !cat && fore { assert(wrist < 0.005); }
    for hit in supported { assert(hit); }
    assert(palm > 0.003);
    for area in zones { assert(area > 0.0003); }
}

fn check_pose(limits: Limits&, m: const Mesh&, w: const weights::Binding&,
              actor: const rig::Skeleton&, shape: quad::Shape, ids: quad::Ids,
              take: const footfall::Take&, gathering: bool = false, loaded: i64 = -1) {
    if take.hit.message != "" { abort(take.hit.message); }
    let h = shape.fore.height;
    var palette: float4x4[25] = default<float4x4[25]>();
    for j,i in actor.joints {
        let local = rig::combine(j.world,j.inverse_bind);
        palette[i] = asset::matrix(Transform { local.translation,local.rotation });
    }
    var points: float3[>..] = [];
    var rotations: float3x3[>..] = [];
    var touching: i64[4] = [0;4];
    var clearance: f32[4] = [1;4];
    for p,i in m.positions {
        let weights = w.weights[i];
        let mix,ok = rig::blended(weights,palette);
        assert(ok);
        let turn = to3x3(mix);
        let q = mul(turn,p)+xyz(mix[3]);
        assert(mesh_finite(q));
        limits.floor = min(limits.floor,q.y/h);
        points.push(q);
        rotations.push(turn);
        // Match the contact band used by the GLB reader, including
        // vertices rounded slightly above the floor.
        if p.y < 1e-6*h {
            let foot = (if p.z > 0 { 0 } else { 2 })+(if p.x > 0 { 0 } else { 1 });
            let id = ids.legs[foot].foot;
            assert(weights.links.len == 1 && weights.links[0].joint == id);
            touching[foot]++;
            let goal = take.hit.feet[foot];
            if goal.planted {
                let bind = quad::neutral(shape,foot);
                // Remove only the rotation about the reported contact.
                // A pitched sole must still touch the floor at its edge.
                let offset = v(p.x-bind.x,0,p.z-bind.z-goal.toe);
                let actual = q-(if goal.toe > 0 { rotate(goal.rotation,offset) } else { offset });
                clearance[foot] = min(clearance[foot],abs(q.y)/h);
                // A gallop ends 40 m from the origin. Leave out the spacing
                // of f32 there, which is wider than this limit on a dog.
                let rounding = length(goal.ground)*(1.0/8388608);
                limits.slip = max(limits.slip,(distance(actual,goal.ground)-rounding)/h);
            }
        }
    }
    for count,i in touching {
        assert(count >= 5);
        if take.hit.feet[i].planted { assert(clearance[i] < 1e-5); }
    }
    if loaded >= 0 {
        let foot = take.hit.feet[loaded];
        assert(foot.planted);
        loaded_paw(points,m.faces,foot.ground,h,quad::feline(shape),loaded < 2);
    }
    if gathering {
        // A side profile hides a toe passing through the other paw or
        // the hock. Sample distances between the actual skinned vertices
        // in the first gather. This is a regression for the stock coats.
        var front: float3[>..] = [];
        var side: bool[>..] = [];
        var back: float3[>..] = [];
        for p,i in m.positions {
            if p.z > 0 && p.y < 0.145*h { front.push(points[i]/h); side.push(p.x < 0); }
            if p.z < 0 && p.y < 0.62*h { back.push(points[i]/h); }
        }
        for p,i in front {
            for q in back { limits.gap = min(limits.gap,length_sq(p-q)); }
            for q,j in front[..i] {
                if side[i] != side[j] { limits.gap = min(limits.gap,length_sq(p-q)); }
            }
        }
    }
    for f in m.faces {
        let a = m.positions[f.x];
        let b = m.positions[f.y];
        let c = m.positions[f.z];
        let x = points[f.x];
        let y = points[f.y];
        let z = points[f.z];
        edge(limits,a,b,x,y);
        edge(limits,b,c,y,z);
        edge(limits,c,a,z,x);
        let before = mul(rotations[f.x],cross(b-a,c-a));
        let after = cross(y-x,z-x);
        let facing = dot(unit(before),unit(after));
        assert(is_finite(facing));
        limits.facing = min(limits.facing,facing);
    }
}

fn animal(kind: i64) {
    let shape = footfall::breed(kind);
    var actor = rig::Skeleton {};
    let ids,error = quad::build(actor,shape);
    assert(error == "");
    var mesh = Mesh {};
    var w = weights::Binding {};
    footfall::sculpt(mesh,w,actor,shape,ids,kind);
    if !shape.hoof { wrist_profile(mesh,actor,ids,shape.fore.height); }
    var hull = soft::State {};
    // Exactly one connected, consistently wound surface with no handles.
    assert(soft::topology(hull,mesh) && hull.particles.len == mesh.positions.len);
    assert(mesh.faces.len == 2*mesh.positions.len-4 && mesh.colors.len == mesh.positions.len);
    assert(w.unmapped == 0 && w.degenerate_faces == 0 && w.weights.len == mesh.positions.len);
    // Cross-check the study's cached lever lengths against this coat.
    if shape.hoof {
        let take = footfall::perform(actor,ids,shape,kind,3,0,gait::Effort {});
        for foot,i in take.report.feet {
            var patch: float3[>..] = [];
            for p,k in mesh.positions {
                let links = w.weights[k].links;
                if links.len == 1 && links[0].joint == ids.legs[i].foot { patch.push(p); }
            }
            let edge = gait::toe_edge(shape,i,patch);
            assert(edge > 0 && abs(edge-foot.toe) <= 3e-6*shape.fore.height);
        }
    }
    var limits = Limits {};
    for frame in footfall::LAST+1 {
        let t: f32 = frame/60.0;
        let take = footfall::perform(actor,ids,shape,kind,0,t,gait::Effort {});
        check_pose(limits,mesh,w,actor,shape,ids,take);
    }
    print("Footfall ",kind," ",mesh.positions.len," vertices, ",mesh.faces.len," triangles, ",
           sqrt(limits.stretch),"x stretch, facing ",limits.facing,
           ", sole ",limits.floor," to ",limits.slip," shoulder heights");
    assert(limits.facing > 0 && limits.stretch < 2*2);
    assert(limits.floor > -0.00001 && limits.slip < 0.00001);
    var fast = Limits {};
    if !shape.hoof {
        let run = gait::gallop(shape);
        for i in 4 {
            let t = run.period*(run.phases[i]+0.34*run.duty[i]);
            let take = footfall::perform(actor,ids,shape,kind,3,t,gait::Effort {});
            check_pose(fast,mesh,w,actor,shape,ids,take,false,i);
        }
    }
    for frame in footfall::LAST+1 {
        let t: f32 = frame/60.0;
        let take = footfall::perform(actor,ids,shape,kind,3,t,gait::Effort {});
        let cycle = take.report.cycle;
        check_pose(fast,mesh,w,actor,shape,ids,take,cycle >= 0.72 && cycle <= 1.16);
        // A tight fold under a shoulder or wrist can turn inside out and
        // recover between two consecutive keys. Check the first stride
        // on the slow-motion clock too.
        if !shape.hoof && cycle < 1 {
            let mid: f32 = (frame+0.5)/footfall::HZ;
            let between = footfall::perform(actor,ids,shape,kind,3,mid,gait::Effort {});
            check_pose(fast,mesh,w,actor,shape,ids,between);
        }
    }
    print("Gallop ",kind," stretch ",sqrt(fast.stretch)," facing ",fast.facing,
          " gap ",sqrt(fast.gap)," slip ",fast.slip);
    assert(fast.floor > -0.00001 && fast.slip < 0.00001);
    assert(fast.facing > 0 && fast.stretch < 2*2 && fast.gap > 0.005*0.005);
    for mode in [1,2,3] {
        for force in [-1,1] {
            var hit = Limits {};
            let effort = gait::Effort { strength:0.35,brace:0.2,impact:force };
            for frame in [91,94,97,100,105,109,114] {
                let t: f32 = frame/60.0;
                let take = footfall::perform(actor,ids,shape,kind,mode,t,effort,mode == 3);
                check_pose(hit,mesh,w,actor,shape,ids,take);
            }
            assert(hit.floor > -0.00001 && hit.slip < 0.00001);
            assert(hit.facing > 0 && hit.stretch < 2*2);
        }
    }
}

fn main() {
    for kind in 3 { animal(kind); }
}
