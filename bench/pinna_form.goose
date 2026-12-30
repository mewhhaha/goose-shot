// Pinna, a sparring sleeve. The polygon and clay routes agree on the
// point order used by elbow_form, including the front point of each ring.
namespace pinna;
import shot from "../src";
import .elbow_form;

const ROWS: i64 = 11;
const SIDES: i64 = 12;
const COUNT: i64 = ROWS*SIDES;

fn checked(issue: const u8[:]) {
    if issue != "" { fail(issue); }
}

fn ray(a: f32) -> float3 { v(-trig::sin(a),0,trig::cos(a)) }

// Keep each authored quad. Discard temporary per-extrusion or per-guide
// UVs and order each face from its lower corner on the front seam.
fn reorder(out: cage::Model&, src: const cage::Model&, ids: const i64[:]) {
    assert(src.ready && src.points.len == COUNT && ids.len == COUNT && out.points.len == 0);
    var index: i64[COUNT] = [-1;COUNT];
    for id,i in ids {
        assert(id >= 0 && id < COUNT && index[id] == -1);
        index[id] = i;
        cage::point(out,src.points[id]);
    }
    var owners: i64[COUNT-SIDES] = [-1;COUNT-SIDES];
    for f,k in src.faces {
        assert(f.count == 4);
        var ordered = false;
        for i in 4 {
            let a = index[src.corners[f.first+i].vertex];
            let b = a-a%SIDES+(a+1)%SIDES;
            if index[src.corners[f.first+(i+1)%4].vertex] != a+SIDES ||
               index[src.corners[f.first+(i+2)%4].vertex] != b+SIDES ||
               index[src.corners[f.first+(i+3)%4].vertex] != b { continue; }
            assert(owners[a] == -1);
            owners[a] = k;
            ordered = true;
            break;
        }
        assert(ordered);
    }
    for k,a in owners {
        assert(k >= 0);
        let b = a-a%SIDES+(a+1)%SIDES;
        cage::quad(out,a,a+SIDES,b+SIDES,b,src.faces[k].material);
    }
    checked(cage::seal(out));
}

fn support(m: cage::Model&, ids: i64[:], row: i64) {
    let profile = elbow::profile();
    let start = (row-1)*SIDES;
    let end = (row+1)*SIDES;
    var selected = cage::Selection {};
    checked(cage::cut(m,selected,cage::Pair { ids[start],ids[end] },0.5));
    let y = profile[row].center.y;
    let t = ramp(y,profile[row-1].center.y,profile[row+1].center.y);
    checked(cage::slide(m,selected,t));
    assert(selected.edges.len == SIDES);
    for i in SIDES {
        for e in selected.edges {
            if cage::find(m,cage::Pair { ids[start+i],e.a }) < 0 { continue; }
            assert(cage::find(m,cage::Pair { e.a,ids[end+i] }) >= 0);
            let p = m.points[e.a];
            assert(abs(p.y-y) < 0.00001);
            m.points[e.a] = profile[row].center+normalize(v(p.x,0,p.z))*profile[row].radius;
            ids[row*SIDES+i] = e.a;
        }
    }
    checked(cage::seal(m));
}

fn polygon(dst: cage::Model&, half: cage::Model&) {
    let profile = elbow::profile();
    var shell = cage::Model {};
    var cap: cage::Corner[>..] = [];
    var ids: i64[COUNT] = [-1;COUNT];
    for i in 7 {
        let p = profile[0].center+ray(-2*3.14159265*i/SIDES)*profile[0].radius;
        let id = cage::point(shell,p);
        cap.push(cage::Corner { id });
        ids[(SIDES-i)%SIDES] = id;
    }
    cage::face(shell,cap);
    checked(cage::seal(shell));
    // Leave room for two loop cuts bracketing the joint.
    var prev = 0;
    for row in [1,2,3,5,7,8,9,10] {
        let dy = profile[row].center.y-profile[prev].center.y;
        var pull = cage::Extrusion {};
        checked(cage::extrude(shell,pull,[0],cage::Pull { distance:dy,direction:v(0,1,0) }));
        for i in 7 {
            let col = (SIDES-i)%SIDES;
            let id = pull.points[ids[prev*SIDES+col]];
            ids[row*SIDES+col] = id;
            let p = shell.points[id];
            let ratio = profile[row].radius/profile[prev].radius;
            shell.points[id] = v(p.x*ratio,p.y,p.z*ratio);
        }
        checked(cage::seal(shell));
        prev = row;
    }
    // Open the end cap and the planar wall before welding the mirror.
    half.points.append(shell.points);
    for f,k in shell.faces {
        if k == 0 { continue; }
        let corners = shell.corners[f.first..f.first+f.count];
        var on_plane = true;
        for c in corners { if abs(shell.points[c.vertex].x) > 0.00001 { on_plane = false; } }
        if !on_plane { cage::face(half,corners); }
    }
    checked(cage::seal(half));
    let muscle = cage::Brush { radius:0.37,move:v(0.038,0,0.051) };
    checked(cage::proportional(half,[ids[7*SIDES+10]],muscle));
    var work = cage::Model {};
    cage::copy(work,half);
    var copy = cage::Remap {};
    checked(cage::mirror(work,copy));
    for row in ROWS {
        if ids[row*SIDES] < 0 { continue; }
        for i in 1..6 { ids[row*SIDES+i] = copy.points[ids[row*SIDES+SIDES-i]]; }
    }
    support(work,ids,4);
    support(work,ids,6);
    reorder(dst,work,ids);
}

fn blank(p: float3) -> f32 {
    let y = clamp(p.y,-1.7,1.7);
    let taper = ease(ramp(y,-1.73,-0.46),Ease.Smooth);
    let radius = 0.296+0.096*taper;
    length(p-v(0,y,0))-radius
}

fn sculpt(session: clay::Session&, high: Mesh&) {
    let grid = clay::Grid { v(-0.74,-2.31,-0.74),v(0.74,2.31,0.74),0.032,0.09 };
    checked(clay::field(session,grid,blank));
    let plane = clay::Plane { v(1,0,0) };
    let muscle = clay::Brush { tool:clay::Tool.Add,radius:0.41,strength:0.085,mirror:plane };
    checked(clay::stroke(session,muscle,[v(0.219,0.57,0.319),v(0.146,1.14,0.367)]));
    let forearm = clay::Brush { tool:clay::Tool.Add,radius:0.32,strength:0.092,mirror:plane };
    checked(clay::stroke(session,forearm,[v(0.339,-0.54,0.1),v(0.283,-0.87,0.146)]));
    checked(clay::stroke(session,clay::Brush { clay::Tool.Add,0.31,0.17 },[v(0,0,0.391)]));
    let bend = clay::Brush { tool:clay::Tool.Carve,radius:0.208,strength:0.105,mirror:plane };
    checked(clay::stroke(session,bend,[v(0.22,0,-0.329),v(0.08,-0.04,-0.375)]));
    let polish = clay::Brush { clay::Tool.Smooth,0.48,0.92 };
    checked(clay::stroke(session,polish,[v(0,1.2,0.3),v(0,-1.05,0.3)]));
    let _,error = clay::remesh(high,session);
    checked(error);
}

fn trace(out: retopo::Guide&, world: const World&, tree: const Tree&, section: cage::Section, count: i64) {
    var path: retopo::Anchor[>..] = [];
    for i in 48 {
        let axis = ray(2*3.14159265*i/48);
        path.push(retopo::Anchor { section.center+axis*section.radius,axis });
    }
    checked(retopo::draw(out,world,tree,path,count,true));
}

fn guides(dst: cage::Model&, world: const World&, tree: const Tree&) -> retopo::Report {
    var cage0 = cage::Model {};
    var prev = retopo::Guide {};
    var rail: i64[>..] = [];
    var ids: i64[>..] = [];
    for section,row in elbow::profile() {
        var guide = retopo::Guide {};
        trace(guide,world,tree,section,SIDES);
        if row > 0 {
            var band = retopo::Band {};
            checked(retopo::strip(cage0,band,world,tree,prev,guide,1,retopo::Limits {},rail));
            if row == 1 { ids.append(band.points[..SIDES]); }
            rail.clear();
            rail.append(band.points[SIDES..]);
            ids.append(rail);
        }
        prev.samples.clear();
        prev.samples.append(guide.samples);
        prev.closed = true;
    }
    reorder(dst,cage0,ids);
    // Keep both cuffs and all three joint rings fixed during relaxation.
    var report = retopo::Report {};
    let cfg = retopo::Relax { iterations:2,strength:0.22 };
    var locked: i64[>..] = [];
    for i in 4*SIDES..7*SIDES { locked.push(i); }
    checked(retopo::relax(dst,report,world,tree,cfg,[],locked));
    report
}

// Apply the original bench's proportion edit to either saved project.
fn widen(m: cage::Model&) {
    var template = cage::Model {};
    let profile = elbow::profile();
    checked(cage::tube(template,profile,SIDES));
    if !multires::same(template,m) { fail("expected an ordered Pinna control cage"); }
    elbow::reshape(m);
}
