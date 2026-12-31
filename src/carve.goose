// Carve one solid from outlines drawn around a subject. Each outline
// says where the subject can't be. Opposite views share an outline, so
// merge them, line the directions up with each other and intersect them
// with rounded corners.
namespace carve;
import .carve_image;
import .carve_turn;
import .sdf;
import .trig;
import .unwrap;
import .solidify;
import dictionary;

struct Settings {
    height: f32 = 1,       // metres from the ground line to the top
    detail: i64 = 160,     // cells along the longest side
    roundness: f32 = 0.6,  // 0 keeps the hard corners where outlines cross
    thin: f32 = 0.007,     // drop strokes with a smaller half width, as a share of the height
    align: bool = true,    // correct drawings that sit off centre or differ in size
    turn: bool = true,     // find the real angle of the views between front and side
}

const ROWS: i64 = 288; // outline cells along the height

// One pair of opposite views. The offset and scale line its outline up
// with the other directions.
struct Direction {
    yaw: f32,
    right: float3, toward: float3,
    shift: float2 = float2_0, scale: f32 = 1,
}

root struct Form {
    height: f32 = 1, cell: f32 = 0, roundness: f32 = 1,
    w: i64 = 0, h: i64 = 0,   // outline grid
    lo: float2 = float2_0,    // metres at its lower left corner
    directions: Direction[>..] = [],
    distance: f32[>..] = [],  // metres to each outline, negative inside
    girth: f32[>..] = [],     // half the local thickness of the outline
    widest: f32 = 0,
    slope: float2[>..] = [],  // direction away from the outline
    owner: i64[>..] = [],     // view -> direction
    flip: f32[>..] = [],      // -1 for a view from behind its direction
}

fn axes(yaw: f32) -> float3, float3 {
    let a: f64 = yaw*PI/180;
    let s = trig::sin(a) as f32;
    let c = trig::cos(a) as f32;
    return v(c,0,-s),v(s,0,c);
}

fn sample(a: const f32[:], w: i64, h: i64, x: f32, y: f32) -> f32 {
    let u = clamp(x,0.0,(w-1) as f32);
    let t = clamp(y,0.0,(h-1) as f32);
    let i = min(floor(u) as i64,w-2);
    let j = min(floor(t) as i64,h-2);
    let fx = u-i;
    let fy = t-j;
    let at = j*w+i;
    (a[at]*(1-fx)+a[at+1]*fx)*(1-fy)+(a[at+w]*(1-fx)+a[at+w+1]*fx)*fy
}

// Coverage of a view at a point in metres, zero outside the picture.
fn covered(d: const Drawings&, view: const View&, p: float2) -> f32 {
    let x = view.center+p.x*view.scale;
    let y = view.ground-p.y*view.scale;
    if x < 0 || y < 0 || x > view.width-1 || y > view.height-1 { return 0; }
    sample(d.cover[view.first..view.first+view.width*view.height],view.width,view.height,x,y)
}

fn cell_point(f: const Form&, x: i64, y: i64) -> float2 { f.lo+float2 { x,y }*f.cell }

// Signed distance with the edge placed inside its cell by coverage.
fn measure(f: const Form&, cover: const f32[:], out: f32[>..]&) {
    var marks: u8[>..] = [];
    var near: i32[>..] = [];
    marks.resize(cover.len,0);
    near.resize(cover.len,-1);
    out.clear();
    out.resize(cover.len,0);
    for inside in 2 {
        for &m,i in marks { m = if (cover[i] >= 0.5) == (inside == 1) { 1 } else { 0 }; }
        nearest(near[..],marks[..],f.w,f.h);
        for j,i in near {
            if marks[i] == 1 { continue; }
            let d = if j < 0 { f.w as f32 } else { reach(i,j,f.w)-0.5 };
            out[i] = (if inside == 1 { d } else { -d })*f.cell;
        }
    }
    for &d,i in out {
        if abs(d) < 0.75*f.cell { d = (0.5-cover[i])*f.cell; }
    }
}

// Two passes of a 3 x 3 tent remove the stair steps of the grid.
fn soften(a: f32[>..]&, w: i64, h: i64, passes: i64) {
    var old: f32[>..] = [];
    for pass in passes {
        for step in [1,w] {
            old.clear();
            old.append(a);
            for y in 1..h-1 {
                for x in 1..w-1 {
                    let i = y*w+x;
                    a[i] = 0.5*old[i]+0.25*(old[i-step]+old[i+step]);
                }
            }
        }
    }
}

// The largest disc that covers a cell and fits in the outline. This is
// how thick the leg, tail or body is at that spot.
fn thickness(f: const Form&, d: const f32[:], out: f32[>..]&, extend: bool) {
    out.clear();
    out.resize(d.len,0);
    let w = f.w;
    for y in 1..f.h-1 {
        for x in 1..w-1 {
            let i = y*w+x;
            if d[i] >= 0 { continue; }
            var rise: f32 = -1;
            for dy in -1..2 {
                for dx in -1..2 {
                    if dx == 0 && dy == 0 { continue; }
                    let run: f32 = if dx != 0 && dy != 0 { 1.41421356 } else { 1 };
                    rise = max(rise,(d[i]-d[i+dy*w+dx])/run);
                }
            }
            if rise > 0.85*f.cell { continue; }
            let r = -d[i]/f.cell+0.5;
            let n = ceil(r) as i64;
            for v0 in max(0,y-n)..min(f.h,y+n+1) {
                for u in max(0,x-n)..min(w,x+n+1) {
                    if (u-x)*(u-x)+(v0-y)*(v0-y) > r*r { continue; }
                    let j = v0*w+u;
                    out[j] = max(out[j],-d[i]);
                }
            }
        }
    }
    if !extend { return; }
    var marks: u8[>..] = [];
    var near: i32[>..] = [];
    for r in out { marks.push(if r > 0 { 1 } else { 0 }); }
    near.resize(d.len,-1);
    nearest(near[..],marks[..],w,f.h);
    for j,i in near { if j >= 0 && marks[i] == 0 { out[i] = out[j]; } }
    soften(out,w,f.h,6);
}

fn lookup(f: const Form&, pool: const f32[:], k: i64, p: float3) -> f32 {
    let q = local(f.directions[k],p);
    let n = f.w*f.h;
    sample(pool[k*n..(k+1)*n],f.w,f.h,(q.x-f.lo.x)/f.cell,(q.y-f.lo.y)/f.cell)
}

fn local(dir: Direction, p: float3) -> float2 {
    (float2 { dot(p,dir.right),p.y }-dir.shift)/dir.scale
}

struct Reading { d: f32 = 0, slope: float3 = float3_0 }

// Distance to one outline and the way out of it.
fn read(f: const Form&, k: i64, p: float3) -> Reading {
    let dir .= f.directions[k];
    let q = local(dir,p);
    let x = clamp((q.x-f.lo.x)/f.cell,0.0,(f.w-1) as f32);
    let y = clamp((q.y-f.lo.y)/f.cell,0.0,(f.h-1) as f32);
    let i = min(floor(x) as i64,f.w-2);
    let j = min(floor(y) as i64,f.h-2);
    let fx = x-i;
    let fy = y-j;
    let at = (k*f.h+j)*f.w+i;
    let d = (f.distance[at]*(1-fx)+f.distance[at+1]*fx)*(1-fy)+(f.distance[at+f.w]*(1-fx)+f.distance[at+f.w+1]*fx)*fy;
    let g = (f.slope[at]*(1-fx)+f.slope[at+1]*fx)*(1-fy)+(f.slope[at+f.w]*(1-fx)+f.slope[at+f.w+1]*fx)*fy;
    Reading { d,dir.right*g.x+v(0,g.y,0) }
}

fn gradients(f: Form&, d: const f32[:]) {
    var x: f32[>..] = [];
    var y: f32[>..] = [];
    x.resize(d.len,0);
    y.resize(d.len,0);
    for j in 1..f.h-1 {
        for i in 1..f.w-1 {
            let at = j*f.w+i;
            x[at] = (d[at+1]-d[at-1])/(2*f.cell);
            y[at] = (d[at+f.w]-d[at-f.w])/(2*f.cell);
        }
    }
    soften(x,f.w,f.h,4);
    soften(y,f.w,f.h,4);
    for gx,i in x { f.slope.push(float2 { gx,y[i] }); }
}

// How much of the local thickness to take off a corner between two
// outlines. A circle between two tangents at an angle A sits 1-cos(A/2)
// radii inside their corner. Outlines that face the same way, such as
// at the top of a head, need no rounding at all.
fn corner(a: float3, b: float3) -> f32 {
    let c = clamp(dot(a,b),-1.0,1.0);
    let turn = 1-sqrt((1+max(0.0,c))*0.5);
    // Beyond a right angle these are two sides of a thin part.
    turn*clamp(1+2*c,0.0,1.0)
}

// Intersect the outlines. Stop early when the point is already farther
// out than the caller cares about.
fn field(f: const Form&, p: float3, skip: i64 = -1, limit: f32 = 1e9) -> f32 {
    var near: Reading[16] = [Reading {};16];
    var d: f32 = -1e9;
    let n = f.directions.len;
    for k in n {
        if k == skip { continue; }
        near[k] = read(f,k,p);
        d = max(d,near[k].d);
        if d >= limit { return d; }
    }
    if f.roundness == 0 { return d; }
    let hard = d;
    let reach = 1.18*f.roundness*f.widest;
    var girth: f32[16] = [0.0;16];
    for &g in girth { g = -1; }
    for i in n {
        if i == skip { continue; }
        var j = (i+1)%n;
        if j == skip { j = (j+1)%n; }
        if i == j { return d; }
        let a .= near[i];
        let b .= near[j];
        if max(a.d,b.d) < hard-reach*0.25 || abs(a.d-b.d) >= reach { continue; }
        let turn = corner(a.slope,b.slope);
        if turn < 0.0001 { continue; }
        if girth[i] < 0 { girth[i] = lookup(f,f.girth[..],i,p); }
        if girth[j] < 0 { girth[j] = lookup(f,f.girth[..],j,p); }
        let width = 4*turn*f.roundness*min(girth[i],girth[j]);
        if width > 1e-6 { d = max(d,sdf::smooth_intersect(a.d,b.d,width)); }
    }
    d
}

struct Move { shift: float2 = float2_0, scale: f32 = 1 }

// Search shifts and size in shrinking steps. The cost compares one
// outline with a target picture.
fn settle<Cost>(var best: Move, step: f32, centred: bool = false) -> Move {
    var size = step;
    var low: f32 = Cost(best);
    for round in 7 {
        for pass in 12 {
            var better = false;
            for k in 6 {
                var next = best;
                let sign: f32 = if k%2 == 0 { 1 } else { -1 };
                if k < 2 { if centred { continue; } next.shift.x += sign*size; }
                else if k < 4 { next.shift.y += sign*size; }
                else {
                    next.scale = clamp(next.scale*(1+sign*size),0.85,1.15);
                }
                let cost: f32 = Cost(next);
                if cost < low*0.9999 { low = cost; best = next; better = true; }
            }
            if !better { break; }
        }
        size *= 0.5;
    }
    best
}

const STRIDE: i64 = 3;

// Opposite views show the same outline mirrored. Fit the second onto
// the first before averaging them.
fn pair(d: const Drawings&, f: const Form&, view: const View&, target: const f32[:], sign: f32) -> Move {
    settle(Move {},0.04) { m =>
        var sum: f32 = 0;
        for y in 0..f.h/STRIDE {
            for x in 0..f.w/STRIDE {
                let p = cell_point(f,x*STRIDE,y*STRIDE);
                let q = float2 { sign*p.x,p.y }*m.scale+m.shift*f.height;
                sum += abs(covered(d,view,q)-target[y*STRIDE*f.w+x*STRIDE]);
            }
        }
        sum
    }
}

fn moved(view: View, m: Move, height: f32) -> View {
    var out = view;
    out.scale = view.scale*m.scale;
    out.center = view.center+m.shift.x*height*view.scale;
    out.ground = view.ground-m.shift.y*height*view.scale;
    out
}

// Project what the other directions agree on and move this outline to
// match it.
fn register(f: const Form&, k: i64) -> Move {
    // The distances vary smoothly, so a coarse grid still places an
    // outline to a fraction of a cell.
    let ny = 56;
    let step = f.cell*f.h/ny;
    let nx = ceil(f.w*f.cell/step) as i64;
    var shadow: f32[>..] = [];
    shadow.resize(nx*ny,1e9);
    let dir = f.directions[k];
    let n = nx;
    for y in ny {
        for i in n {
            let u = f.lo.x+i*step;
            for j in n {
                let t = f.lo.x+j*step;
                var p = dir.right*u+dir.toward*t;
                p.y = f.lo.y+y*step;
                let low = shadow[y*nx+i];
                shadow[y*nx+i] = min(low,field(f,p,k,min(low,2*step)));
            }
        }
    }
    let pool = f.distance[k*f.w*f.h..(k+1)*f.w*f.h];
    let start = Move { dir.shift/f.height,dir.scale };
    settle(start,0.02) { m =>
        var sum: f32 = 0;
        for y in ny {
            for x in nx {
                let q = (float2 { f.lo.x+x*step,f.lo.y+y*step }-m.shift*f.height)/m.scale;
                let d = sample(pool,f.w,f.h,(q.x-f.lo.x)/f.cell,(q.y-f.lo.y)/f.cell);
                let a = clamp(0.5-d/step,0.0,1.0);
                let b = clamp(0.5-shadow[y*nx+x]/step,0.0,1.0);
                // The others can only show too much. A part of this view
                // outside their solid is the stronger evidence.
                sum += if a > b { a-b } else { 0.4*(b-a) };
            }
        }
        sum
    }
}

fn prepare(f: Form&, d: Drawings&, cfg: Settings) -> const u8[:] {
    if !(cfg.height >= 0.001 && cfg.height <= 1000) { return "invalid height in metres"; }
    if cfg.detail < 32 || cfg.detail > 512 { return "detail must be between 32 and 512"; }
    if !(cfg.roundness >= 0 && cfg.roundness <= 1) { return "roundness must be between 0 and 1"; }
    if !(cfg.thin >= 0 && cfg.thin <= 0.05) { return "thin must be between 0 and 0.05"; }
    if d.views.len < 2 { return "carving needs at least two views"; }
    f.height = cfg.height;
    f.roundness = cfg.roundness;
    f.cell = cfg.height/ROWS;
    f.directions.clear();
    f.distance.clear();
    f.girth.clear();
    f.slope.clear();
    f.owner.clear();
    f.flip.clear();
    var wide: f32 = 0;
    for &view in d.views {
        // Under a level camera every outline spans the same height.
        view.scale = (view.hi.y-view.lo.y)/cfg.height;
        view.center = (view.lo.x+view.hi.x-1)*0.5;
        view.ground = view.hi.y-0.5;
        wide = max(wide,(view.hi.x-view.lo.x)/view.scale);
    }
    if wide > 6*cfg.height { return "a view is more than six times wider than tall"; }
    if cfg.align && cfg.turn { turn(d,cfg.height,wide); }
    let margin = 0.08*cfg.height;
    f.lo = float2 { -0.62*wide-margin,-margin };
    f.w = ceil(-2*f.lo.x/f.cell) as i64+1;
    f.h = ceil((cfg.height+2*margin)/f.cell) as i64+1;
    // Sort directions by angle within half a turn.
    for &view in d.views {
        var yaw = view.yaw-360*floor(view.yaw/360);
        let back = yaw >= 179.5 && yaw < 359.5;
        if yaw >= 359.5 { yaw = 0; }
        if back { yaw -= 180; }
        yaw = max(0.0,yaw);
        f.flip.push(if back { -1.0 } else { 1.0 });
        f.owner.push(-1);
        var found = false;
        for dir in f.directions { if abs(dir.yaw-yaw) < 1 { found = true; } }
        if found { continue; }
        let right,toward = axes(yaw);
        f.directions.push(Direction { yaw,right,toward });
    }
    if f.directions.len < 2 { return "carving needs views from two different sides"; }
    stable_sort(f.directions[..]) { a,b => a.yaw < b.yaw }
    for &owner,i in f.owner {
        let yaw = d.views[i].yaw-180*floor(d.views[i].yaw/180);
        var best: f32 = 1e9;
        for dir,k in f.directions {
            let gap = abs(dir.yaw-yaw);
            let turn = min(gap,180-gap);
            if turn < best { best = turn; owner = k; }
        }
    }
    var cover: f32[>..] = [];
    var one: f32[>..] = [];
    var sum: f32[>..] = [];
    for k in f.directions.len {
        sum.clear();
        sum.resize(f.w*f.h,0);
        var count = 0;
        var target: f32[>..] = [];
        for &view,i in d.views {
            if f.owner[i] != k { continue; }
            if count > 0 && cfg.align { view = moved(view,pair(d,f,view,target[..],f.flip[i]),f.height); }
            cover.clear();
            for y in f.h {
                for x in f.w {
                    let p = cell_point(f,x,y);
                    // Average the pixels under a cell of a large drawing.
                    let n = clamp(ceil(view.scale*f.cell) as i64,1,6);
                    var c: f32 = 0;
                    for sy in n {
                        for sx in n {
                            let o = (float2 { sx+0.5,sy+0.5 }/n-float2 { 0.5,0.5 })*f.cell;
                            c += covered(d,view,float2 { f.flip[i]*(p.x+o.x),p.y+o.y });
                        }
                    }
                    cover.push(c/(n*n));
                }
            }
            if count == 0 { target.append(cover); }
            measure(f,cover[..],one);
            for &s,j in sum { s += one[j]; }
            count++;
        }
        for &s in sum { s /= count; }
        soften(sum,f.w,f.h,1);
        thickness(f,sum[..],one,false);
        // Whiskers and stray strokes are too thin to carve.
        for &c,j in cover { c = if one[j] > cfg.thin*f.height { clamp(0.5-sum[j]/f.cell,0.5,1.0) } else { 0 }; }
        measure(f,cover[..],sum);
        soften(sum,f.w,f.h,1);
        thickness(f,sum[..],one,true);
        gradients(f,sum[..]);
        f.distance.append(sum);
        f.girth.append(one);
    }
    f.widest = 0;
    for g in f.girth { f.widest = max(f.widest,g); }
    if cfg.align {
        for round in 3 {
            for k in 1..f.directions.len {
                let m = register(f,k);
                f.directions[k].shift = m.shift*f.height;
                f.directions[k].scale = m.scale;
            }
        }
    }
    ""
}

// Pixel of a view that shows a point of the solid.
fn pixel(d: const Drawings&, f: const Form&, view: i64, p: float3) -> float2 {
    let q = local(f.directions[f.owner[view]],p);
    let a = d.views[view];
    float2 { a.center+f.flip[view]*q.x*a.scale,a.ground-q.y*a.scale }
}

fn clear(m: Mesh&) {
    m.positions.clear();
    m.normals.clear();
    m.uvs.clear();
    m.faces.clear();
}

fn replace(m: Mesh&, source: const Mesh&) {
    clear(m);
    m.positions.append(source.positions);
    m.normals.append(source.normals);
    m.uvs.append(source.uvs);
    m.faces.append(source.faces);
}

// Keep pieces with at least one percent of the volume of the largest.
fn prune(m: Mesh&) -> i64 {
    var parent: i32[>..] = [];
    for i in m.positions.len { parent.push(i as i32); }
    for t in m.faces {
        unwrap::join(parent[..],t.x,t.y);
        unwrap::join(parent[..],t.y,t.z);
    }
    var volume: f64[>..] = [];
    volume.resize(m.positions.len,0);
    var top: f64 = 0;
    for t in m.faces {
        let id = unwrap::root_of(parent[..],t.x);
        volume[id] += dot(m.positions[t.x],cross(m.positions[t.y],m.positions[t.z]))/6;
        top = max(top,volume[id]);
    }
    top = 0;
    for x in volume { top = max(top,x); }
    var dropped = 0;
    var ids: i32[>..] = [];
    var out = Mesh {};
    for p,i in m.positions {
        let id = unwrap::root_of(parent[..],i as i32);
        let keep = volume[id] >= 0.01*top;
        if id == i && !keep { dropped++; }
        ids.push(if keep { out.positions.len as i32 } else { -1 });
        if !keep { continue; }
        out.positions.push(p);
        out.normals.push(m.normals[i]);
        out.uvs.push(float2_0);
    }
    for t in m.faces { if ids[t.x] >= 0 { out.faces.push(int3 { ids[t.x],ids[t.y],ids[t.z] }); } }
    replace(m,out);
    dropped
}

struct Side { slot: i32, angle: f64, forward: bool }

// Visit the two half edges on each side of the solid along every edge.
// Where parts of the solid only touch, four or more faces meet. Turn
// through the material behind each face to the one that closes it.
fn mates<Visit>(m: const Mesh&) {
    var heads = dictionary<i64,i32> {};
    var next: i32[>..] = [];
    for t,i in m.faces {
        for id,k in [t.x,t.y,t.z] {
            let other = if k == 0 { t.y } else if k == 1 { t.z } else { t.x };
            let head .= get_or_insert(heads,unwrap::edge(id,other),-1);
            next.push(head);
            head = (3*i+k) as i32;
        }
    }
    var fan: Side[>..] = [];
    for start in next.len {
        let t = m.faces[start/3];
        let ids = [t.x,t.y,t.z];
        let a = ids[start%3];
        let b = ids[(start+1)%3];
        let found = heads.get(unwrap::edge(a,b));
        let head = if found { found } else { -1 };
        if head != start { continue; }
        fan.clear();
        let lo = min(a,b);
        let p = shell::wide(m.positions[lo]);
        let axis = normalize(shell::wide(m.positions[max(a,b)])-p);
        var u = double3_0;
        var i = head;
        while i >= 0 {
            let g = m.faces[i/3];
            let q = [g.x,g.y,g.z];
            var d = shell::wide(m.positions[q[(i+2)%3]])-p;
            d -= axis*dot(d,axis);
            if fan.len == 0 { u = normalize(d); }
            var angle = trig::atan2(dot(cross(axis,u),d),dot(u,d));
            if angle < 0 { angle += 2*PI; }
            fan.push(Side { i,angle,q[i%3] == lo });
            i = next[i];
        }
        var count: i64 = 0;
        for x in fan {
            if !x.forward { continue; }
            var best: f64 = 1e9;
            var mate: i32 = -1;
            for y in fan {
                if y.forward { continue; }
                var gap = x.angle-y.angle;
                if gap <= 0 { gap += 2*PI; }
                if gap < best { best = gap; mate = y.slot; }
            }
            if mate >= 0 { Visit(x.slot,mate,count); }
            count++;
        }
    }
}

// The mesher shares one vertex per cell. Give each sheet its own.
fn detach(m: Mesh&) {
    var parent: i32[>..] = [];
    for i in 3*m.faces.len { parent.push(i as i32); }
    mates(m) { a,b,k =>
        // Join the corners at both ends of the shared edge.
        unwrap::join(parent[..],a,unwrap::next(b));
        unwrap::join(parent[..],unwrap::next(a),b);
    }
    var owner: i32[>..] = [];
    var made: i32[>..] = [];
    owner.resize(m.positions.len,-1);
    made.resize(parent.len,-1);
    for &t,i in m.faces {
        var ids = [t.x,t.y,t.z];
        for &id,k in ids {
            let root = unwrap::root_of(parent[..],(3*i+k) as i32);
            if made[root] < 0 {
                if owner[id] < 0 { made[root] = id; owner[id] = root; }
                else {
                    made[root] = m.positions.len as i32;
                    m.positions.push(m.positions[id]);
                    m.normals.push(m.normals[id]);
                    m.uvs.push(float2_0);
                }
            }
            id = made[root];
        }
        t = int3 { ids[0],ids[1],ids[2] };
    }
}

// Two sheets can still share both ends of an edge. Give each extra
// sheet a midpoint of its own. A face takes one cut per pass.
fn unpinch(m: Mesh&) -> bool {
    for pass in 16 {
        var pairs: int2[>..] = [];
        mates(m) { a,b,k => if k > 0 { pairs.push(int2 { a,b }); } }
        if pairs.len == 0 { return true; }
        var cut: u8[>..] = [];
        cut.resize(m.faces.len,0);
        for pair in pairs {
            let i = pair.x/3;
            let j = pair.y/3;
            if i == j || cut[i] == 1 || cut[j] == 1 { continue; }
            cut[i] = 1;
            cut[j] = 1;
            let f = m.faces[i];
            let g = m.faces[j];
            let p = [f.x,f.y,f.z];
            let q = [g.x,g.y,g.z];
            let a = p[pair.x%3];
            let b = p[(pair.x+1)%3];
            let c = p[(pair.x+2)%3];
            let d = q[(pair.y+2)%3];
            let mid = m.positions.len as i32;
            // Lean into the sheet so the two edges do not coincide.
            m.positions.push((m.positions[a]+m.positions[b])*0.48+(m.positions[c]+m.positions[d])*0.02);
            m.normals.push(mesh_unit(m.normals[a]+m.normals[b],m.normals[a]));
            m.uvs.push(float2_0);
            m.faces[i] = int3 { a,mid,c };
            m.faces[j] = int3 { b,mid,d };
            m.faces.push(int3 { mid,b,c });
            m.faces.push(int3 { mid,a,d });
        }
    }
    false
}

// Shrink then grow, so small bumps go and the volume stays.
fn polish(m: Mesh&, rounds: i64) {
    var sum: float3[>..] = [];
    var count: f32[>..] = [];
    for pass in 2*rounds {
        sum.clear();
        count.clear();
        sum.resize(m.positions.len,float3_0);
        count.resize(m.positions.len,0);
        for t in m.faces {
            sum[t.x] += m.positions[t.y]+m.positions[t.z];
            sum[t.y] += m.positions[t.z]+m.positions[t.x];
            sum[t.z] += m.positions[t.x]+m.positions[t.y];
            for id in [t.x,t.y,t.z] { count[id] += 2; }
        }
        let k: f32 = if pass%2 == 0 { 0.5 } else { -0.53 };
        for &p,i in m.positions { if count[i] > 0 { p += (sum[i]/count[i]-p)*k; } }
    }
}

const SPARE: f32 = 1.25; // cells the solid may reach past its balls

// Balls that fit inside all outlines, one per grid node. Each node also
// points at the ball with the closest surface.
root struct Block {
    lo: float3 = float3_0, cell: f32 = 1,
    nx: i64 = 0, ny: i64 = 0,       // X and Z share a size
    radius: f32[>..] = [],          // largest ball around each node
    keep: u8[>..] = [],
    power: f32[>..] = [], ball: i32[>..] = [],
}

fn node(b: const Block&, i: i64) -> float3 {
    b.lo+v(i%b.nx,i/b.nx%b.ny,i/(b.nx*b.ny))*b.cell
}

// Lower envelope along one axis of |x-j|^2+power[j].
fn sweep_axis(b: Block&, step: i64, n: i64, first: i64, old: f32[>..]&, ids: i32[>..]&, sites: i32[>..]&, starts: f32[>..]&) {
    old.clear();
    ids.clear();
    sites.clear();
    starts.clear();
    for x in n {
        let g = b.power[first+x*step];
        old.push(g);
        ids.push(b.ball[first+x*step]);
        if g > 1e8 { continue; }
        var from: f32 = -1e9;
        while sites.len > 0 {
            let q = sites[sites.len-1];
            from = ((g-old[q])/(x-q)+x+q)*0.5;
            if from > starts[starts.len-1] { break; }
            sites.pop();
            starts.pop();
            from = -1e9;
        }
        sites.push(x as i32);
        starts.push(from);
    }
    if sites.len == 0 { return; }
    var k = 0;
    for x in n {
        while k+1 < sites.len && starts[k+1] <= x { k++; }
        let q = sites[k];
        b.power[first+x*step] = (x-q)*(x-q)+old[q];
        b.ball[first+x*step] = ids[q];
    }
}

fn unite(b: Block&) {
    b.power.clear();
    b.ball.clear();
    for r,i in b.radius {
        let on = b.keep[i] == 1;
        b.power.push(if on { -(r/b.cell)*(r/b.cell) } else { 1e9 });
        b.ball.push(if on { i as i32 } else { -1 });
    }
    var old: f32[>..] = [];
    var ids: i32[>..] = [];
    var sites: i32[>..] = [];
    var starts: f32[>..] = [];
    let layer = b.nx*b.ny;
    for z in b.nx { for y in b.ny { sweep_axis(b,1,b.nx,z*layer+y*b.nx,old,ids,sites,starts); } }
    for z in b.nx { for x in b.nx { sweep_axis(b,b.nx,b.ny,z*layer+x,old,ids,sites,starts); } }
    for i in layer { sweep_axis(b,layer,b.nx,i,old,ids,sites,starts); }
}

fn outside(b: const Block&, p: float3) -> f32 {
    let q = (p-b.lo)/b.cell;
    let x = clamp(floor(q.x+0.5) as i64,0,b.nx-1);
    let y = clamp(floor(q.y+0.5) as i64,0,b.ny-1);
    let z = clamp(floor(q.z+0.5) as i64,0,b.nx-1);
    let id = b.ball[(z*b.ny+y)*b.nx+x];
    if id < 0 { return 1e9; }
    length(p-node(b,id))-b.radius[id]
}

// Outlines leave thin fins where every view has something else in front,
// under a belly or an arm. A ball there is much smaller than the outlines
// suggest. Drop those, then return the fattest ball on each line of sight
// that would otherwise lose part of its outline.
fn sieve(b: Block&, f: const Form&) {
    b.keep.clear();
    b.keep.resize(b.radius.len,0);
    let share = 0.6*f.roundness;
    for r,i in b.radius {
        if r <= 0 { continue; }
        let p = node(b,i);
        var girth: f32 = 1e9;
        for k in f.directions.len { girth = min(girth,lookup(f,f.girth[..],k,p)); }
        // A thin leg may pass between the nodes. Allow for that.
        if r+b.cell >= share*girth { b.keep[i] = 1; }
    }
    unite(b);
    var seen: u8[>..] = [];
    var fat: f32[>..] = [];
    var who: i32[>..] = [];
    let w = 2*b.nx;
    for dir,k in f.directions {
        seen.clear();
        fat.clear();
        who.clear();
        seen.resize(w*b.ny,0);
        fat.resize(w*b.ny,0);
        who.resize(w*b.ny,-1);
        for r,i in b.radius {
            if r <= 0 { continue; }
            let p = node(b,i);
            let x = clamp(floor(dot(p,dir.right)/b.cell+w/2+0.5) as i64,0,w-1);
            let at = i/b.nx%b.ny*w+x;
            if outside(b,p) <= SPARE*b.cell { seen[at] = 1; }
            if r > fat[at] { fat[at] = r; who[at] = i as i32; }
        }
        for i,at in who {
            if i < 0 || seen[at] == 1 { continue; }
            // A ball never reaches into a corner. Only a spot well inside
            // the outline means that a part is missing.
            let p = node(b,i);
            let depth = -lookup(f,f.distance[..],k,p);
            if depth > max(1.5*b.cell,0.3*lookup(f,f.girth[..],k,p)) { b.keep[i] = 1; }
        }
    }
    unite(b);
}

// Build the closed surface at full detail. Colour and UVs come later.
fn solid(m: Mesh&, f: const Form&, detail: i64) -> const u8[:] {
    let half = -f.lo.x;
    var b = Block {};
    b.cell = max(2*half,f.height)/detail;
    b.lo = v(-half,f.lo.y,-half)-rgb(0.37*b.cell);
    b.nx = ceil(2*half/b.cell) as i64+2;
    b.ny = ceil((f.height-2*f.lo.y)/b.cell) as i64+2;
    for i in b.nx*b.ny*b.nx { b.radius.push(max(0.0,-field(f,node(b,i),-1,0))); }
    sieve(b,f);
    let cells = int3 { (b.nx-1) as i32,(b.ny-1) as i32,(b.nx-1) as i32 };
    sdf::surface(m,b.lo,b.lo+v(b.nx-1,b.ny-1,b.nx-1)*b.cell,sdf::Grid { cells: cells,lipschitz: 1.6 }) { p =>
        let d = field(f,p);
        sdf::smooth_intersect(d,outside(b,p)-SPARE*b.cell,b.cell)
    };
    if m.faces.len == 0 { return "the outlines have no solid in common"; }
    detach(m);
    if !unpinch(m) { return "the solid touches itself in too many places"; }
    ""
}
