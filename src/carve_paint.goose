// Paint a carved solid from its drawings. Each patch of the surface is
// laid out as the drawing that faces it sees it, so texels follow pixels.
namespace carve;
import .carve_relief;
import .asset_tangents;
import .lod;
import .textures;
import .bake_texture;
import dictionary;

struct Paint {
    triangles: i64 = 16000,
    texture: i64 = 1024,
    detail: i64 = 160,
}

struct Report {
    vertices: i64 = 0, triangles: i64 = 0,
    patches: i64 = 0, dropped: i64 = 0,
    density: f32 = 0,          // texels per metre
    mapped: i64 = 0, moved: i64 = 0, // normal texels and displaced welded vertices
    unseen: f32 = 0,           // share of painted texels no view can see
    disagreement: f32[16] = [0.0;16], // per view: outline mismatch / outline area
}

const SIDES: i64 = 10; // eight around, then up and down
const DEPTH: i64 = 512;
const RIM: i64 = 5;

struct Frame { right: float3, down: float3, toward: float3 }

fn frame(side: i64) -> Frame {
    if side == 8 { return Frame { v(1,0,0),v(0,0,1),v(0,1,0) }; }
    if side == 9 { return Frame { v(1,0,0),v(0,0,-1),v(0,-1,0) }; }
    let right,toward = axes(side*45);
    Frame { right,v(0,-1,0),toward }
}

fn flat(a: Frame, p: float3) -> double2 { double2 { dot(p,a.right),dot(p,a.down) } }

fn cross2(a: double2, b: double2, p: double2) -> f64 { (b.x-a.x)*(p.y-a.y)-(b.y-a.y)*(p.x-a.x) }

// Both triangles on an edge compute it from the same end, so a pixel
// centre on that edge belongs to exactly one of them.
fn turn2(a: double2, b: double2, p: double2) -> f64 {
    if a.x > b.x || (a.x == b.x && a.y > b.y) { return -cross2(b,a,p); }
    cross2(a,b,p)
}

fn owns(e: f64, a: double2, b: double2) -> bool {
    e > 0 || (e == 0 && (a.y > b.y || (a.y == b.y && a.x < b.x)))
}

// Visit covered pixel centres with the weights of b and c.
fn fill<Visit>(a: double2, var b: double2, var c: double2, w: i64, h: i64) {
    var area = turn2(a,b,c);
    if area == 0 { return; }
    let mirrored = area < 0;
    if mirrored { swap(b,c); area = -area; }
    let x0 = max(0,ceil(min(a.x,min(b.x,c.x))-0.5) as i64);
    let x1 = min(w-1,floor(max(a.x,max(b.x,c.x))-0.5) as i64);
    let y0 = max(0,ceil(min(a.y,min(b.y,c.y))-0.5) as i64);
    let y1 = min(h-1,floor(max(a.y,max(b.y,c.y))-0.5) as i64);
    for y in y0..y1+1 {
        for x in x0..x1+1 {
            let p = double2 { x+0.5,y+0.5 };
            let ea = turn2(b,c,p);
            let eb = turn2(c,a,p);
            let ec = turn2(a,b,p);
            if owns(ea,b,c) && owns(eb,c,a) && owns(ec,a,b) { 
                let s = (eb/area) as f32;
                let t = (ec/area) as f32;
                if mirrored { Visit(x,y,t,s); } else { Visit(x,y,s,t); }
            }
        }
    }
}

// Nearest surface towards each view, on a grid that spans the solid.
root struct Sight {
    near: f32[>..] = [],
    front: f32[>..] = [], // nearest surface within RIM cells
    lo: float2 = float2_0, step: f32 = 1,
}

fn look(s: Sight&, d: const Drawings&, m: const Mesh&, height: f32) {
    var wide: f32 = 0;
    for p in m.positions { wide = max(wide,sqrt(p.x*p.x+p.z*p.z)); }
    let span = max(2*wide,height)*1.04;
    s.step = span/DEPTH;
    s.lo = float2 { -span*0.5,height*0.5-span*0.5 };
    s.near.clear();
    s.near.resize(d.views.len*DEPTH*DEPTH,-1e9);
    for view,k in d.views {
        let right,toward = axes(view.yaw);
        for t in m.faces {
            let a = m.positions[t.x];
            let b = m.positions[t.y];
            let c = m.positions[t.z];
            let u = grid(s,right,a);
            let v0 = grid(s,right,b);
            let w = grid(s,right,c);
            let za = dot(a,toward);
            let zb = dot(b,toward);
            let zc = dot(c,toward);
            fill(u,v0,w,DEPTH,DEPTH) { x,y,s1,s2 =>
                let i = (k*DEPTH+y)*DEPTH+x;
                s.near[i] = max(s.near[i],za*(1-s1-s2)+zb*s1+zc*s2);
            }
        }
    }
}

// Keep the largest value within RIM cells, along rows then columns.
fn widen(s: Sight&) {
    s.front.clear();
    s.front.append(s.near);
    var line: f32[>..] = [];
    for k in s.near.len/(DEPTH*DEPTH) {
        for axis in 2 {
            let step = if axis == 0 { 1 } else { DEPTH };
            let skip = if axis == 0 { DEPTH } else { 1 };
            for row in DEPTH {
                let first = k*DEPTH*DEPTH+row*skip;
                line.clear();
                for i in DEPTH { line.push(s.front[first+i*step]); }
                for i in DEPTH {
                    var top = line[i];
                    for j in max(0,i-RIM)..min(DEPTH,i+RIM+1) { top = max(top,line[j]); }
                    s.front[first+i*step] = top;
                }
            }
        }
    }
}

fn grid(s: const Sight&, right: float3, p: float3) -> double2 {
    double2 { (dot(p,right)-s.lo.x)/s.step,(p.y-s.lo.y)/s.step }
}

struct Tint { color: float3, weight: f32, pair: Pair = Pair {}, normal: float3 = float3_0 }

fn tint(s: const Sight&, d: const Drawings&, f: const Form&, p: float3, n: float3) -> Tint {
    var sum = float3_0;
    var total: f32 = 0;
    var best: f32 = 0;
    var pair = Pair {};
    var normal = float3_0;
    for &view,k in d.views {
        let right,toward = axes(view.yaw);
        let facing = dot(n,toward);
        if facing <= 0.08 { continue; }
        // Allow for the slope of the surface across two depth cells.
        let slope = sqrt(max(0.0,1-facing*facing))/facing;
        let slack = s.step*(1.5+2*min(6.0,slope));
        let g = grid(s,right,p);
        let x = clamp(floor(g.x) as i64,0,DEPTH-1);
        let y = clamp(floor(g.y) as i64,0,DEPTH-1);
        let cell = (k*DEPTH+y)*DEPTH+x;
        let depth = dot(p,toward);
        if s.near[cell] > depth+slack { continue; }
        // Right behind the edge of a nearer part, a drawing that is off by
        // a pixel shows that part. Ask another view if there is one.
        let rim = s.front[cell] > depth+slack+s.step*RIM*(1.5+1.5*min(6.0,slope));
        // The view that faces a spot decides its colour. Its neighbours
        // only blend in where two of them face it about equally.
        // The front drawing carries the face, so let it reach round to the
        // cheeks. A second drawing there would add another pair of eyes.
        let front = view.yaw-360*floor(view.yaw/360+0.5);
        let q = facing*facing*(if abs(front) < 1 { 1.7 } else { 1.0 });
        let q4 = q*q*q*q;
        let weight = q4*q4*(if rim { 0.0001 } else { 1.0 });
        let at = pixel(d,f,k,p);
        sum += weight*paint_at(d,view,at);
        if d.normals.len > 0 && !rim {
            let sample = read_direction(d,k,at,n,right,toward);
            observe(pair,sample);
            // Keep painted features and their shading in the same camera.
            normal += weight*sample.n;
        }
        total += weight;
        best = max(best,facing);
    }
    if length_sq(normal) > 0 { normal = unit(normal); }
    if total > 0 { Tint { sum/total,best,pair,normal } } else { Tint { float3_0,0 } }
}

fn paint_at(d: const Drawings&, view: const View&, p: float2) -> float3 {
    sample3(d.color,view,p)
}

// Continue the closest painted spot over the places no drawing shows.
// Stripes then run on over a back, where an average would smear them.
fn spread(colors: float3[:], known: u8[:], m: const Mesh&) {
    var far: f32[>..] = [];
    for k in known { far.push(if k == 1 { 0.0 } else { 1e9 }); }
    for round in 400 {
        var moved = false;
        for t in m.faces {
            let ids = [t.x,t.y,t.z];
            for a,k in ids {
                let b = ids[(k+1)%3];
                let step = length(m.positions[a]-m.positions[b]);
                if far[a]+step < far[b] { far[b] = far[a]+step; colors[b] = colors[a]; moved = true; }
                if far[b]+step < far[a] { far[a] = far[b]+step; colors[a] = colors[b]; moved = true; }
            }
        }
        if !moved { break; }
    }
    // Soften the seam where two sides meet. A piece no drawing shows at
    // all takes the average colour.
    var mean = float3_0;
    var n: f32 = 0;
    for c,i in colors { if known[i] == 1 { mean += c; n += 1; } }
    for &c,i in colors { if far[i] >= 1e9 { c = mean/max(1.0,n); } }
    var sum: float3[>..] = [];
    var count: f32[>..] = [];
    for round in 2 {
        sum.clear();
        count.clear();
        sum.append(colors);
        count.resize(colors.len,1);
        for t in m.faces {
            let ids = [t.x,t.y,t.z];
            for a,k in ids {
                let b = ids[(k+1)%3];
                sum[a] += 0.25*colors[b];
                sum[b] += 0.25*colors[a];
                count[a] += 0.25;
                count[b] += 0.25;
            }
        }
        for &c,i in colors { if known[i] == 0 { c = sum[i]/count[i]; } }
    }
}

struct Patch { first: i64, count: i64, side: i64, lo: int2, size: int2, at: int2 = int2_0 }

root struct Atlas {
    sides: i32[>..] = [],    // per face
    twin: i32[>..] = [],     // three per face, across edges xy, yz and zx
    order: i32[>..] = [],    // faces grouped by patch
    patches: Patch[>..] = [],
}

fn assign(a: Atlas&, m: const Mesh&) {
    var edges = dictionary<i64,i32> {};
    a.twin.resize(3*m.faces.len,-1);
    for t,i in m.faces {
        let ids = [t.x,t.y,t.z];
        for id,k in ids {
            let other = ids[(k+1)%3];
            let slot = (3*i+k) as i32;
            let mate = get_or_insert(edges,unwrap::edge(id,other),slot);
            if mate == slot { continue; }
            a.twin[slot] = mate/3;
            a.twin[mate] = i as i32;
        }
    }
    var normals: float3[>..] = [];
    for t in m.faces {
        let p = m.positions[t.x];
        let n = unit(cross(m.positions[t.y]-p,m.positions[t.z]-p));
        normals.push(n);
        var best: f32 = -2;
        var side: i64 = 0;
        for k in SIDES {
            // Prefer the sides. Nothing was drawn from above or below.
            let d = dot(n,frame(k).toward)-(if k >= 8 { 0.12 } else { 0.0 });
            if d > best { best = d; side = k; }
        }
        a.sides.push(side as i32);
    }
    // Let lone triangles join the patch around them.
    for round in 24 {
        var changed = false;
        for &side,i in a.sides {
            for k in 3 {
                let one = a.twin[3*i+k];
                let two = a.twin[3*i+(k+1)%3];
                if one < 0 || two < 0 { continue; }
                let next = a.sides[one];
                if next == side || a.sides[two] != next { continue; }
                if dot(normals[i],frame(next).toward) < 0.4 { continue; }
                side = next;
                changed = true;
                break;
            }
        }
        if !changed { break; }
    }
}

// Grow each patch over neighbours that face the same way. A triangle
// whose texels are taken starts another patch, so none ever overlap.
fn group(a: Atlas&, m: const Mesh&, density: f64) {
    a.order.clear();
    a.patches.clear();
    var lo = double2 { 1e30,1e30 };
    var hi = double2 { -1e30,-1e30 };
    for p in m.positions {
        for q in [p.x,p.y,p.z,-p.x,-p.y,-p.z] {
            lo.x = min(lo.x,q*1.5);
            hi.x = max(hi.x,q*1.5);
        }
    }
    let base = floor(lo.x*density) as i64-1;
    let n = (ceil(hi.x*density) as i64)-base+2;
    var stamps: i32[>..] = [];
    stamps.resize(n*n,-1);
    var done: u8[>..] = [];
    done.resize(m.faces.len,0);
    let offset = double2 { base,base };
    for seed in m.faces.len {
        if done[seed] == 1 { continue; }
        let side: i64 = a.sides[seed];
        let axes0 = frame(side);
        let id = a.patches.len as i32;
        let first = a.order.len;
        a.order.push(seed as i32);
        done[seed] = 1;
        var at = first;
        var box = [1e30,1e30,-1e30,-1e30];
        while at < a.order.len {
            let i = a.order[at];
            at++;
            let t = m.faces[i];
            let pa = flat(axes0,m.positions[t.x])*density-offset;
            let pb = flat(axes0,m.positions[t.y])*density-offset;
            let pc = flat(axes0,m.positions[t.z])*density-offset;
            fill(pa,pb,pc,n,n) { x,y,u,w => stamps[y*n+x] = id; }
            for q in [pa,pb,pc] {
                box[0] = min(box[0],q.x);
                box[1] = min(box[1],q.y);
                box[2] = max(box[2],q.x);
                box[3] = max(box[3],q.y);
            }
            for k in 3 {
                let j = a.twin[3*i+k];
                if j < 0 || done[j] == 1 || a.sides[j] != side { continue; }
                let g = m.faces[j];
                let qa = flat(axes0,m.positions[g.x])*density-offset;
                let qb = flat(axes0,m.positions[g.y])*density-offset;
                let qc = flat(axes0,m.positions[g.z])*density-offset;
                // Image Y points down, so a face towards us turns negative.
                if turn2(qa,qb,qc) >= 0 { continue; }
                var free = true;
                fill(qa,qb,qc,n,n) { x,y,u,w => if stamps[y*n+x] == id { free = false; } }
                if !free { continue; }
                // Claim its texels at once. Another neighbour may want them.
                fill(qa,qb,qc,n,n) { x,y,u,w => stamps[y*n+x] = id; }
                done[j] = 1;
                a.order.push(j);
            }
        }
        let x0 = floor(box[0]) as i64;
        let y0 = floor(box[1]) as i64;
        let size = int2 { ceil(box[2]-x0) as i32,ceil(box[3]-y0) as i32 };
        a.patches.push(Patch { first,a.order.len-first,side,int2 { (x0+base) as i32,(y0+base) as i32 },size });
    }
}

const GUTTER: i64 = 4;

fn shelve(a: Atlas&, size: i64) -> bool {
    var order: i32[>..] = [];
    for i in a.patches.len { order.push(i as i32); }
    stable_sort(order[..]) { i,j => a.patches[i].size.y > a.patches[j].size.y }
    var x: i64 = 0;
    var y: i64 = 0;
    var row: i64 = 0;
    for id in order {
        let p = a.patches[id];
        let w: i64 = p.size.x+GUTTER;
        let h: i64 = p.size.y+GUTTER;
        if w > size { return false; }
        if x+w > size { x = 0; y += row; row = 0; }
        if y+h > size { return false; }
        a.patches[id].at = int2 { (x+GUTTER/2) as i32,(y+GUTTER/2) as i32 };
        x += w;
        row = max(row,h);
    }
    true
}

fn byte(x: f32) -> u8 {
    let c = clamp(x,0.0,1.0);
    let y: f32 = if c <= 0.0031308 { c*12.92 } else { 1.055*(trig::pow(c,1/2.4) as f32)-0.055 };
    floor(255*y+0.5) as u8
}

fn compare(r: Report&, s: const Sight&, d: const Drawings&, f: const Form&) {
    for &view,k in d.views {
        let right,toward = axes(view.yaw);
        var wrong: f64 = 0;
        var area: f64 = 0;
        for y in DEPTH {
            for x in DEPTH {
                let u = s.lo.x+(x+0.5)*s.step;
                let h = s.lo.y+(y+0.5)*s.step;
                let drawn = covered_at(d,view,pixel(d,f,k,right*u+v(0,h,0)));
                let there: f32 = if s.near[(k*DEPTH+y)*DEPTH+x] > -1e8 { 1 } else { 0 };
                wrong += abs(drawn-there);
                area += drawn;
            }
        }
        r.disagreement[k] = (wrong/max(1.0,area)) as f32;
    }
}

fn covered_at(d: const Drawings&, view: const View&, p: float2) -> f32 {
    if p.x < 0 || p.y < 0 || p.x > view.width-1 || p.y > view.height-1 { return 0; }
    if sample(d.cover[view.first..view.first+view.width*view.height],view.width,view.height,p.x,p.y) >= 0.5 { 1 } else { 0 }
}

// The map was painted in world coordinates before the solid moved.
// Express those directions in the final glTF tangent frames. A missed
// texel keeps the smooth surface normal, including in the gutters.
fn tangent_map(directions: float3[:], mask: u8[:], m: const Mesh&, size: i64,
               tangents: float4[>..]&, up: bool) -> i64 {
    var sums: asset::TangentSum[>..] = [];
    asset::tangent_sums(m,asset::whole_mesh(m),sums,false);
    var uv: double2[>..] = [];
    for sum,i in sums {
        var t = asset::tangent_frame(m.normals[i],sum);
        // All patches face their camera and none are mirrored. Author
        // the up-facing sign used by Blender after it flips V. Keep it
        // constant even on slivers with nearly tangent vertex normals.
        if up { t.w = 1; }
        tangents.push(t);
        uv.push(double2 { m.uvs[i].x,m.uvs[i].y }*size);
    }
    var mapped: i64 = 0;
    for &c in mask { c = 0; }
    for f in m.faces {
        let a = tangents[f.x];
        let b = tangents[f.y];
        let c = tangents[f.z];
        fill(uv[f.x],uv[f.y],uv[f.z],size,size) { x,y,u,w =>
            let i = y*size+x;
            let q = directions[i];
            let n = unit(m.normals[f.x]*(1-u-w)+m.normals[f.y]*u+m.normals[f.z]*w);
            var local = v(0,0,1);
            let facing = dot(q,n);
            if facing > 0.32 {
                let mapped_normal = unit(lerp(n,q,clamp((facing-0.32)/0.48,0.0,1.0)));
                let raw = xyz(a)*(1-u-w)+xyz(b)*u+xyz(c)*w;
                let t = unit(raw-dot(raw,n)*n);
                local = v(dot(mapped_normal,t),dot(mapped_normal,cross(n,t))*a.w,dot(mapped_normal,n));
                mapped++;
            }
            directions[i] = (local+float3_1)*0.5;
            mask[i] = 1;
        }
    }
    for c,i in mask { if c == 0 { directions[i] = v(0.5,0.5,1); } }
    atlas::dilate(directions,mask,size,GUTTER/2+1);
    mapped
}

// Pack the surface into patches and return their shared texel density.
fn lay_patches(a: Atlas&, m: const Mesh&, size: i64) -> f64 {
    assign(a,m);
    var area: f64 = 0;
    for t in m.faces {
        let p = m.positions[t.x];
        area += 0.5*length(cross(m.positions[t.y]-p,m.positions[t.z]-p));
    }
    var density: f64 = sqrt(0.85*size*size/area);
    for attempt in 60 {
        group(a,m,density);
        if shelve(a,size) { return density; }
        var area2: f64 = 0;
        for &q in a.patches { area2 += (q.size.x+GUTTER)*(q.size.y+GUTTER); }
        density *= min(0.96,sqrt(0.86*size*size/area2));
    }
    0
}

// UV seams share a position, normal and skin weights. Keep the original
// vertex index so a rig can copy the same influences across each seam.
fn paint_patches<PaintPoint>(out: Mesh&, source: i32[>..]&, m: const Mesh&, a: const Atlas&, size: i64, density: f64) {
    var ids: i32[>..] = [];
    var stamp: i32[>..] = [];
    ids.resize(m.positions.len,-1);
    stamp.resize(m.positions.len,-1);
    for &patch,k in a.patches {
        let view = frame(patch.side);
        let move = double2 { patch.at.x-patch.lo.x,patch.at.y-patch.lo.y };
        for i in a.order[patch.first..patch.first+patch.count] {
            let t = m.faces[i];
            var made: i32[3] = [0;3];
            for id,j in [t.x,t.y,t.z] {
                if stamp[id] != k {
                    stamp[id] = k as i32;
                    ids[id] = out.positions.len as i32;
                    let q = flat(view,m.positions[id])*density+move;
                    source.push(id);
                    mesh_vertex(out,m.positions[id],m.normals[id],float2 { (q.x/size) as f32,1-((q.y/size) as f32) });
                }
                made[j] = ids[id];
            }
            out.faces.push(int3 { made[0],made[1],made[2] });
            let qa = flat(view,m.positions[t.x])*density+move;
            let qb = flat(view,m.positions[t.y])*density+move;
            let qc = flat(view,m.positions[t.z])*density+move;
            fill(qa,qb,qc,size,size) { x,y,u,w =>
                let o = 1-u-w;
                let p = m.positions[t.x]*o+m.positions[t.y]*u+m.positions[t.z]*w;
                let n = unit(m.normals[t.x]*o+m.normals[t.y]*u+m.normals[t.z]*w);
                PaintPoint(y*size+x,t,p,n,o,u,w);
            }
        }
    }
}

// Add a textured mesh to the scene. Return its mesh index and material.
// A loose mesh uses the renderer's default UV frame. Placing it here
// also installs the matching tangent stream for portable normal maps.
fn build(s: Scene&, d: Drawings&, r: Report&, cfg: Settings = Settings {}, paint: Paint = Paint {}) -> i32, Material, const u8[:] {
    var tangents: float4[>..] = [];
    finish_model(s,d,r,cfg,paint,tangents,false)
}

fn place(s: Scene&, d: Drawings&, r: Report&, cfg: Settings = Settings {}, paint: Paint = Paint {},
         transform: Transform = Transform {}) -> const u8[:] {
    var tangents: float4[>..] = [];
    let mesh,material,error = finish_model(s,d,r,cfg,paint,tangents,true);
    if error != "" { return error; }
    instance(s,mesh,transform,material);
    if material.normal_texture >= 0 {
        s.instances[s.instances.len-1].tangent = s.tangent_streams.len as i32;
        s.tangent_streams.push(TangentStream { mesh,s.tangents.len });
        s.tangents.append(tangents);
    }
    ""
}

fn finish_model(s: Scene&, d: Drawings&, r: Report&, cfg: Settings, paint: Paint,
                tangents: float4[>..]&, up: bool) -> i32, Material, const u8[:] {
    if paint.triangles < 200 || paint.triangles > 500000 { return -1,Material {},"choose 200 to 500,000 triangles"; }
    if paint.texture < 128 || paint.texture > 4096 { return -1,Material {},"texture must be between 128 and 4096"; }
    var f = Form {};
    let problem = prepare(f,d,cfg);
    if problem != "" { return -1,Material {},problem; }
    var m = Mesh {};
    // A sliver can still stop the simplifier. A slightly different grid
    // moves it.
    var error: const u8[:] = "";
    for attempt in 6 {
        clear(m);
        error = solid(m,f,cfg.detail+7*attempt);
        if error != "" { continue; }
        r.dropped = prune(m);
        polish(m,10);
        if m.faces.len <= paint.triangles { break; }
        var chain = lod::Chain {};
        error = lod::build(chain,m,[lod::Target { triangles: paint.triangles }],lod::Settings { hard_angle: 180,preserve_uv_winding: false });
        if error != "" { continue; }
        var small = Mesh {};
        error = lod::extract(small,chain,1);
        if error != "" { continue; }
        replace(m,small);
        break;
    }
    if error != "" { return -1,Material {},error; }
    recompute_normals(m);

    var a = Atlas {};
    let size = paint.texture;
    let density = lay_patches(a,m,size);
    if density == 0 { return -1,Material {},"patches do not fit, use a larger texture or fewer triangles"; }

    var sight = Sight {};
    look(sight,d,m,cfg.height);
    widen(sight);
    let detail = d.normals.len > 0;
    var targets: Target[>..] = [];
    var source: i32[>..] = [];
    var directions: float3[>..] = [];
    if detail { directions.resize(size*size,float3_0); }
    var colors: float3[>..] = [];
    var known: u8[>..] = [];
    for p,i in m.positions {
        let q = tint(sight,d,f,p,m.normals[i]);
        colors.push(q.color);
        if detail { targets.push(match_surface(d,f,p,m.normals[i],q.pair,cfg.height)); }
        known.push(if q.weight > 0.35 { 1 } else { 0 });
    }
    spread(colors[..],known[..],m);

    var pixels: float3[>..] = [];
    var mask: u8[>..] = [];
    pixels.resize(size*size,float3_0);
    mask.resize(size*size,0);
    var out = Mesh {};
    var hidden: i64 = 0;
    var total: i64 = 0;
    paint_patches(out,source,m,a,size,density) { at,t,p,n,o,u,w =>
        let q = tint(sight,d,f,p,n);
        let base = colors[t.x]*o+colors[t.y]*u+colors[t.z]*w;
        let trust = clamp((q.weight-0.15)/0.2,0.0,1.0);
        pixels[at] = base*(1-trust)+q.color*trust;
        if detail { directions[at] = q.normal; }
        mask[at] = 1;
        total++;
        if q.weight == 0 { hidden++; }
    };
    atlas::dilate(pixels[..],mask[..],size,GUTTER/2+1);
    var bytes: u8[>..] = [];
    for q in pixels { bytes.append([byte(q.x),byte(q.y),byte(q.z)]); }
    let texture,issue = texture_rgb(s,size,size,bytes);
    if issue != "" { return -1,Material {},issue; }
    var material = Material { albedo: float3_1,roughness: 0.8,texture: texture };
    r.mapped = 0;
    r.moved = 0;
    if detail {
        r.moved = displace(m,targets,cfg.height);
        if r.moved > 0 {
            for id,i in source {
                out.positions[i] = m.positions[id];
                out.normals[i] = m.normals[id];
            }
            look(sight,d,m,cfg.height);
        }
        r.mapped = tangent_map(directions[..],mask[..],out,size,tangents,up);
        if r.mapped > 0 {
            let id,err = texture_linear(s,size,size,directions);
            if err != "" { return -1,Material {},err; }
            material.normal_texture = id;
        }
    }
    compare(r,sight,d,f);
    r.vertices = out.positions.len;
    r.triangles = out.faces.len;
    r.patches = a.patches.len;
    r.density = density as f32;
    r.unseen = (hidden as f32)/max(1,total);
    return add_mesh(s,out),material,"";
}
