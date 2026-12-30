namespace inspect_arm;
import .gesture;
import shot from "../src";

fn signed_volume(a: float3, b: float3, c: float3, d: float3) -> f64 {
    dot(b-a,cross(c-a,d-a))/6.0
}

// Close the two open ends by summing triangular prisms between the
// support and padding. Use the same diagonal on every shared side.
fn volume(base: const Mesh&, out: const Mesh&) -> f64 {
    var total: f64 = 0;
    for f in base.faces {
        var ids = [f.x,f.y,f.z];
        var sign: f64 = 1;
        if ids[0] > ids[1] { swap(ids[0],ids[1]); sign = -sign; }
        if ids[1] > ids[2] { swap(ids[1],ids[2]); sign = -sign; }
        if ids[0] > ids[1] { swap(ids[0],ids[1]); sign = -sign; }
        let a = base.positions[ids[0]];
        let b = base.positions[ids[1]];
        let c = base.positions[ids[2]];
        let d = out.positions[ids[0]];
        let e = out.positions[ids[1]];
        let f0 = out.positions[ids[2]];
        total += sign*(signed_volume(a,b,c,d)+signed_volume(b,c,d,e)+signed_volume(c,d,e,f0));
    }
    total
}

inline fn near(lo: float3, hi: float3, a: float3, b: float3, gap: f32) -> bool {
    hi.x+gap >= a.x && hi.y+gap >= a.y && hi.z+gap >= a.z &&
    lo.x-gap <= b.x && lo.y-gap <= b.y && lo.z-gap <= b.z
}

struct Gap { distance: f32 = 1e6, inner: i32 = -1, outer: i32 = -1 }

// Check all six segment-to-triangle distances for potentially closest
// triangles. This includes edge crossings even when all corners are clear.
fn distance_between(inner: const Mesh&, outer: const Mesh&) -> Gap {
    var result = Gap {};
    var tree = Tree {};
    layer::build(tree,inner.positions[..],inner.faces[..]);
    for f,id in outer.faces {
        let a = outer.positions[f.x];
        let b = outer.positions[f.y];
        let c = outer.positions[f.z];
        let lo = min3(a,min3(b,c));
        let hi = max3(a,max3(b,c));
        var cursor: i64 = 0;
        while cursor < tree.nodes.len {
            let node .= tree.nodes[cursor];
            cursor++;
            if !near(lo,hi,node.lo,node.hi,result.distance) { cursor = node.skip; continue; }
            if node.skip != cursor { continue; }
            let first = node.range >> 3;
            let end = leaf_end(node.range,tree.nodes[..],cursor,tree.triangles.len);
            for &tri in tree.triangles[first..end] {
                let t = inner.faces[tri.id];
                let x = inner.positions[t.x];
                let y = inner.positions[t.y];
                let z = inner.positions[t.z];
                if !near(lo,hi,min3(x,min3(y,z)),max3(x,max3(y,z)),result.distance) { continue; }
                let outer0 = [a,b,c];
                let inner0 = [x,y,z];
                var gap = result.distance;
                for i in 3 {
                    let j = (i+1)%3;
                    let edge1 = bone::Capsule { outer0[i],outer0[j],0 };
                    let edge2 = bone::Capsule { inner0[i],inner0[j],0 };
                    gap = min(gap,garment::face_distance(edge1,x,y,z));
                    gap = min(gap,garment::face_distance(edge2,a,b,c));
                }
                if gap < result.distance {
                    result = Gap { gap,tri.id,id as i32 };
                    if gap < 1e-8 { return result; }
                }
            }
        }
    }
    result
}

fn crossing(inner: const Mesh&, outer: const Mesh&) -> bool {
    var tree = Tree {};
    layer::build(tree,inner.positions[..],inner.faces[..]);
    for f in outer.faces {
        let ids = [f.x,f.y,f.z];
        for i in 3 {
            let a = outer.positions[ids[i]];
            let edge = outer.positions[ids[(i+1)%3]]-a;
            let len = length(edge);
            if trace(tree,a,edge/len,len,-1,true).id >= 0 { return true; }
        }
    }
    false
}

fn mesh_bytes(m: const Mesh&) -> i64 {
    bytes_of(m.positions[..]).len + bytes_of(m.normals[..]).len + bytes_of(m.uvs[..]).len +
    bytes_of(m.uvs1[..]).len + bytes_of(m.colors[..]).len + bytes_of(m.faces[..]).len
}

fn muscle_bytes(b: const muscle::Binding&, p: const muscle::Sample&) -> i64 {
    bytes_of(b.marks[..]).len + bytes_of(b.wraps[..]).len +
    bytes_of(p.controls[..]).len + bytes_of(p.sections[..]).len
}

fn memory() -> i64[5] {
    let a = bytes_of(gesture::skeleton.joints[..]).len + bytes_of(gesture::model.bones[..]).len +
            bytes_of(gesture::model.landmarks[..]).len;
    let b = muscle_bytes(gesture::front,gesture::flexor)+muscle_bytes(gesture::back,gesture::extensor)+
            mesh_bytes(gesture::support);
    let c = fat::bytes(gesture::layer0)+mesh_bytes(gesture::padded);
    let d = skin::bytes(gesture::binding)+mesh_bytes(gesture::visible)+
            bytes_of(gesture::crease[..]).len+bytes_of(gesture::twist[..]).len;
    let e = garment::bytes(gesture::cloth)+garment::driver_bytes(gesture::driver)+mesh_bytes(gesture::jacket);
    [a,b,c,d,e]
}

fn fingerprint() -> u64 {
    let a = hash_combine(::hash(bytes_of(gesture::skeleton.joints[..])),::hash(bytes_of(gesture::flexor.sections[..])));
    let b = hash_combine(::hash(bytes_of(gesture::extensor.sections[..])),::hash(bytes_of(gesture::padded.positions[..])));
    let c = hash_combine(::hash(bytes_of(gesture::visible.positions[..])),::hash(bytes_of(gesture::visible.normals[..])));
    let d = hash_combine(::hash(bytes_of(gesture::jacket.positions[..])),::hash(bytes_of(gesture::jacket.normals[..])));
    hash_combine(hash_combine(a,b),hash_combine(c,d))
}

struct Audit {
    count: i64 = 0,
    previous: float3 = float3_0,
    joint: f32 = 0,
    travel: f32 = 0,
    stopped: f32 = 0,
    tendon: f32 = 0,
    volume: f32 = 0,
    start: f64 = 0,
    low: f64 = 1e6,
    high: f64 = 0,
    fat_gap: f32 = 1e6,
    fat_motion: f32 = 0,
    skin_gap: f32 = 1e6,
    skin_slide: f32 = 0,
    cloth_gap: f32 = 1e6,
    cuff: f32 = 0,
    seams: f32 = 0,
    lag: f32 = 0,
    strain: f32 = 0,
    rebound: f32 = 0,
}

fn path(a: Audit&, binding: const muscle::Binding&, pose: const muscle::Sample&) {
    let first,ok1 = bone::point(gesture::model,gesture::skeleton,binding.marks[0]);
    let last,ok2 = bone::point(gesture::model,gesture::skeleton,binding.marks[binding.marks.len-1]);
    assert(ok1 && ok2);
    a.tendon = max(a.tendon,max(distance(first,pose.sections[0].center),
                                distance(last,pose.sections[pose.sections.len-1].center)));
    a.volume = max(a.volume,abs(pose.volume/binding.rest_volume-1));
}

fn observe(a: Audit&, verify: bool = true) {
    assert(a.count == gesture::tick);
    let elbow = gesture::skeleton.joints[gesture::ids.elbow].world.translation;
    let wrist = gesture::skeleton.joints[gesture::ids.palm].world.translation;
    let humerus = bone::frame(gesture::skeleton,gesture::model.bones[1]);
    let ulna = bone::frame(gesture::skeleton,gesture::model.bones[2]);
    let radius = bone::frame(gesture::skeleton,gesture::model.bones[3]);
    a.joint = max(a.joint,max(distance(humerus.distal,elbow),distance(wrist,(ulna.distal+radius.distal)*0.5)));
    if a.count > 0 { a.travel = max(a.travel,distance(a.previous,wrist)); }
    if a.count > gesture::STOP { a.stopped = max(a.stopped,distance(a.previous,wrist)); }
    a.previous = wrist;
    path(a,gesture::front,gesture::flexor);
    path(a,gesture::back,gesture::extensor);
    let amount = volume(gesture::support,gesture::padded);
    if a.count == 0 { a.start = amount; }
    a.low = min(a.low,amount);
    a.high = max(a.high,amount);
    a.fat_gap = min(a.fat_gap,gesture::layer0.report.min_clearance);
    a.fat_motion = max(a.fat_motion,gesture::layer0.report.max_offset);
    a.skin_gap = min(a.skin_gap,gesture::skin_report.min_clearance);
    a.skin_slide = max(a.skin_slide,gesture::skin_report.max_slide);
    let report = gesture::cloth_report;
    a.cuff = max(a.cuff,report.tracking);
    a.seams = max(a.seams,report.max_gap);
    a.lag = max(a.lag,report.lag);
    a.strain = max(a.strain,report.max_stretch);
    if a.count > gesture::STOP {
        for &p in gesture::cloth.particles { a.rebound = max(a.rebound,length(p.velocity)); }
    }
    if verify {
        assert(!crossing(gesture::padded,gesture::visible) && !crossing(gesture::visible,gesture::padded));
        let gap = distance_between(gesture::visible,gesture::jacket);
        a.cloth_gap = min(a.cloth_gap,gap.distance);
    }
    a.count++;
}

fn describe(a: const Audit&) {
    print("ticks ",a.count," minimum gap in m, fat ",a.fat_gap," skin ",a.skin_gap," cloth ",a.cloth_gap);
    print("joint ",a.joint," travel ",a.travel," stopped ",a.stopped," tendon ",a.tendon," muscle volume error ",a.volume);
    print("padding ml rest ",a.start*1e6," min ",a.low*1e6," max ",a.high*1e6," lag ",a.fat_motion," skin slide ",a.skin_slide);
    print("cuff ",a.cuff," seam ",a.seams," straps ",a.lag," stretch ",a.strain," after-stop speed ",a.rebound);
    let names = ["rig","muscle","padding","skin","sleeve"];
    var sum: f64 = 0;
    var bytes: i64 = 0;
    for n,i in memory() {
        let ms = gesture::elapsed[i]/(a.count-1);
        print(names[i]," ",ms," ms/tick ",n," bytes");
        sum += ms;
        bytes += n;
    }
    print("bind ",gesture::elapsed[5]," ms total ",sum," ms/tick ",bytes," bytes");
    print("vertices ",gesture::support.positions.len," ",gesture::visible.positions.len," ",gesture::jacket.positions.len);
}
