// Check the actual four-weight surface, including the planted vertices.
// A rig can hit all four targets and still fold its belly or drag a toe.
import shot from "../src";
import footfall_model from "../studies";

struct Limits {
    stretch: f32 = 1, facing: f32 = 1, floor: f32 = 0, slip: f32 = 0,
}

fn edge(limits: Limits&, a: float3, b: float3, x: float3, y: float3) {
    limits.stretch = max(limits.stretch,length_sq(y-x)/length_sq(b-a));
}

fn check_pose(limits: Limits&, m: const Mesh&, w: const weights::Binding&,
              actor: const rig::Skeleton&, shape: quad::Shape, ids: quad::Ids,
              take: const footfall::Take&) {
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
        if p.y == 0 {
            let foot = (if p.z > 0 { 0 } else { 2 })+(if p.x < 0 { 0 } else { 1 });
            let id = ids.legs[foot].foot;
            assert(weights.links.len == 1 && weights.links[0].joint == id);
            touching[foot]++;
            let goal = take.hit.feet[foot];
            if goal.planted {
                let bind = quad::neutral(shape,foot);
                let actual = q-v(p.x-bind.x,0,p.z-bind.z);
                limits.slip = max(limits.slip,distance(actual,goal.ground)/h);
            }
        }
    }
    for count in touching { assert(count >= 5); }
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
    var hull = soft::State {};
    // Exactly one connected, consistently wound surface with no handles.
    assert(soft::topology(hull,mesh) && hull.particles.len == mesh.positions.len);
    assert(mesh.faces.len == 2*mesh.positions.len-4 && mesh.colors.len == mesh.positions.len);
    assert(w.unmapped == 0 && w.degenerate_faces == 0 && w.weights.len == mesh.positions.len);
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
    for mode in [1,2] {
        for force in [-1,1] {
            var hit = Limits {};
            let effort = gait::Effort { strength:0.35,brace:0.2,impact:force };
            for frame in [91,94,97,100,105,109,114] {
                let t: f32 = frame/60.0;
                let take = footfall::perform(actor,ids,shape,kind,mode,t,effort);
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
