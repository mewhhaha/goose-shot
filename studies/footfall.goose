// Footfall. Build one connected skin in units of shoulder height. The
// artist works in these coordinates even when the actor is a quarter metre
// tall. The bind mesh and every joint in the scene use metres.
namespace footfall;
import .footfall_motion;
import dictionary;
import shot from "../src";

struct Pattern {
    point: float3[25], ids: quad::Ids,
    brush: SweepPoint[17] = [SweepPoint { float3_0,0 };17],
}

fn pattern(actor: const rig::Skeleton&, shape: quad::Shape, ids: quad::Ids, curl: float3) -> Pattern {
    var p = Pattern { [float3_0;25],ids };
    for &joint,i in actor.joints {
        p.point[i] = (joint.world.translation-shape.origin)/shape.fore.height;
    }
    let tail = ids.tail;
    let tip = p.point[tail[3]];
    let path = spline([p.point[tail[0]],p.point[tail[1]],p.point[tail[2]],tip,tip+curl],4,false);
    for pos,i in path { p.brush[i].center = pos; }
    p
}

// Measure distance along the curved bind tail in fractions of a link.
// Adjacent sections share the same dividing plane, including inside the
// curl where a nearest-segment lookup would jump between two links.
fn brush_station(p: float3, a: const Pattern&) -> f32 {
    var before = dot(p-a.brush[0].center,unit(a.brush[1].center-a.brush[0].center));
    if before < 0 { return 0; }
    for i in 1..17 {
        let n = unit(a.brush[min(i+1,16)].center-a.brush[i-1].center);
        let after = dot(p-a.brush[i].center,n);
        if after < 0 { return (i-1+before/(before-after))*0.25; }
        before = after;
    }
    4
}

// Make the skin follow a swinging limb more closely without changing
// the weight ratios within the limb or the torso. Rigid pads stay rigid.
fn follow_limb(w: rig::Weights&, ids: quad::Ids, bias: f32) {
    var limb: f32 = 0;
    for influence in w.links {
        if influence.joint >= ids.legs[0].root { limb += influence.weight; }
    }
    for &influence in w.links {
        let target: f32 = if influence.joint >= ids.legs[0].root { 1 } else { 0 };
        influence.weight *= 1+bias*(target-limb);
    }
}

// Along a curled tail or the flowing hair behind the hocks, blend
// between neighbouring links along the curve. This distributes large
// turns and prevents a nearby leg from tugging on the tip.
fn follow_brush(binding: weights::Binding&, m: const Mesh&, shape: quad::Shape, a: const Pattern&) {
    let ids = a.ids.tail;
    let settings = weights::Settings {};
    for &w,i in binding.weights {
        var mass: f32 = 0;
        for joint in w.links {
            if joint.joint >= ids[0] && joint.joint <= ids[3] { mass += joint.weight; }
        }
        if mass < 0.3 { continue; }
        let p = (m.positions[i]-shape.origin)/shape.fore.height;
        let t = brush_station(p,a);
        let u = fade(t,0.353,1.083)*fade(mass,0.3,0.75);
        if u == 0 { continue; }
        var curve = rig::Weights {};
        var prev: f32 = 1;
        for id,k in ids {
            let b: f32 = 1+k;
            let share = if k == 3 { 0.0 } else { fade(t,b-0.842,b+0.842) };
            curve.links.push(rig::Influence { id,prev-share });
            prev = share;
        }
        var mix = weights::Blend {};
        weights::accumulate(mix,w,1-u);
        weights::accumulate(mix,curve,u);
        w = weights::finish(mix,binding.reports[i],settings);
    }
}

fn sq(t: f32) -> f32 { t*t }

fn oval(p: float3, r: float3) -> f32 { (length(p/r)-1)*min(r.x,min(r.y,r.z)) }

// Distance to a rounded cone. Project onto its sloping side to meet
// each spherical cap tangentially and avoid a crease at the endpoint.
fn link(p: float3, a: float3, b: float3, r: f32, end: f32) -> f32 {
    let edge = b-a;
    let size = length(edge);
    if size <= abs(r-end) { return min(length(p-a)-r,length(p-b)-end); }
    let u = dot(p-a,edge)/size;
    let h = sqrt(max(0.0,length_sq(p-a)-u*u));
    let c = (r-end)/size;
    let s = sqrt(1-c*c);
    let t = u*s-c*h;
    if t <= 0 { return length(p-a)-r; }
    if t >= size*s { return length(p-b)-end; }
    h*s+u*c-r
}

fn add(a: f32, b: f32, k: f32) -> f32 { sdf::smooth_union(a,b,k) }

fn brush(p: float3, a: const Pattern&) -> f32 {
    var d: f32 = 1;
    for i in 16 {
        let hi = a.brush[i+1];
        let lo = a.brush[i];
        d = min(d,link(p,lo.center,hi.center,lo.radius,hi.radius));
    }
    d
}

// Relax the irregular edge lengths emitted at tangential cuts. Pin the
// flat footprint in every pass so the ground plane stays at exactly y=0.
fn smooth(m: Mesh&) {
    var sums: float3[>..] = [];
    for pass in 3 {
        neighbours(m,sums);
        for &p,i in m.positions {
            let pin = p.y < 0.003;
            p = lerp(p,sums[i],0.51);
            if pin { p.y = 0; }
        }
    }
}

// The mean centre of the faces around each vertex.
fn neighbours(m: const Mesh&, sums: float3[>..]&) {
    var counts: i32[>..] = [];
    counts.resize(m.positions.len,0);
    sums.clear();
    sums.resize(m.positions.len,float3_0);
    for f in m.faces {
        let p = (m.positions[f.x]+m.positions[f.y]+m.positions[f.z])/3;
        for i in [f.x,f.y,f.z] { sums[i] += p; counts[i]++; }
    }
    for &p,i in sums { p /= counts[i]; }
}

// Split every edge whose two ends satisfy Keep. A triangle at the edge
// of the region gets one split or none, so the surface stays closed.
fn split<Keep>(m: Mesh&) {
    var mids = dictionary<i64,i32> {};
    let count = m.faces.len;
    for i in count {
        let f = m.faces[i];
        let ids = [f.x,f.y,f.z];
        var inside: bool[3] = [false;3];
        for id,k in ids { inside[k] = Keep(m.positions[id]); }
        if inside[0] && inside[1] && inside[2] {
            let a = mesh_midpoint(m,mids,f.x,f.y);
            let b = mesh_midpoint(m,mids,f.y,f.z);
            let c = mesh_midpoint(m,mids,f.z,f.x);
            m.faces[i] = int3 { a,b,c };
            mesh_face(m,f.x,a,c);
            mesh_face(m,f.y,b,a);
            mesh_face(m,f.z,c,b);
        } else {
            for j in 3 {
                let k = (j+1)%3;
                if !inside[j] || !inside[k] { continue; }
                let c = ids[(k+1)%3];
                let mid = mesh_midpoint(m,mids,ids[j],ids[k]);
                m.faces[i] = int3 { ids[j],mid,c };
                mesh_face(m,mid,ids[k],c);
            }
        }
    }
}

// The grooves between toes are narrower than one cell of the sculpting
// grid and would leave holes in it. Sculpt a closed mitten with this
// much extra blending first. Then split the feet once and the toes twice,
// and settle the new points on the surface with separate toes.
const mitten = 0.028;

fn carve_paws<Field>(m: Mesh&, a: const Pattern&, height: f32, fore_step: f32 = 1) {
    let toes = a.point[a.ids.legs[0].foot].z+0.04;
    var sums: float3[>..] = [];
    for pass in 2 {
        if pass == 0 { split(m) { p => p.y < height }; }
        else {
            split(m) { p =>
                let foot = a.point[a.ids.legs[if p.z > 0 { 0 } else { 2 }].foot];
                p.y > 0 && p.y < 0.75*height && p.z > foot.z+0.02
            };
        }
        // Spread the points before each step. They would otherwise pile
        // up and cross in the corner between a nail and its toe.
        for step in 3 {
            neighbours(m,sums);
            for &p,i in m.positions {
                if p.y >= height { continue; }
                let sole = p.y == 0;
                let grip = 1-fade(p.y,0.75*height,height);
                p = lerp(p,sums[i],0.45*grip);
                let e: f32 = 0.0015;
                let d = Field(p);
                let n = v(Field(p+v(e,0,0))-Field(p-v(e,0,0)),
                          Field(p+v(0,e,0))-Field(p-v(0,e,0)),
                          Field(p+v(0,0,e))-Field(p-v(0,0,e)))/(2*e);
                // Short steps keep the surface from crossing itself in
                // the narrow grooves between a greyhound's front nails.
                let step_size = if p.z > toes { fore_step } else { 1 };
                p -= n*(step_size*grip*clamp(d,-0.006,0.006)/max(length_sq(n),0.25));
                if sole || p.y < 0.0025 { p.y = 0; }
            }
        }
    }
}

fn finish(s: Scene&, name: const u8[:], c: float3, rough: f32 = 0.6, metal: f32 = 0) -> i32 {
    let id = add_material(s,Material { albedo:c,roughness:rough,metallic:metal });
    assert(name_material(s,id,name) == "");
    id
}

struct Palette {
    sphere: i32, fur: i32 = -1, rim: i32 = -1, eye: i32, iris: i32 = -1,
    glint: i32, rose: i32 = -1, lining: i32 = -1,
}

fn mount(s: Scene&, parent: i64, name: const u8[:], mesh: i32, mat: i32,
         offset: float3, q: floatq = floatq_identity, scale: float3 = float3_1) -> i64 {
    instance(s,mesh,Transform {},mat);
    add_node(s,parent,Transform { offset,q,scale },name,s.instances.len-1)
}

fn spot(s: Scene&, c: Palette, parent: i64, label: const u8[:], mat: i32, position: float3,
        size: float3, q: floatq = floatq_identity) {
    mount(s,parent,label,c.sphere,mat,position,q,size);
}

fn tint(mesh: Mesh&, c: float3) {
    let count = mesh.positions.len;
    if mesh.colors.len < count { mesh.colors.resize(count,float4_1); }
    mesh.colors[count-1] = float4 { c.x,c.y,c.z,1 };
}
