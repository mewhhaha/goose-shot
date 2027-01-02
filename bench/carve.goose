// Judge a carved model against one whose true shape is known.
//   build/carve_truth draw MODEL.glb SHEET.png [SHIFT SCALE [NORMALS.png DEPTH.png]]
//   build/carve_truth score MODEL.glb CARVED.glb [face [BASE.glb]]
// `draw` renders eight flat views on one sheet, four per row. SHIFT and
// SCALE move and resize each view by up to that fraction.
import shot from "../src";

fn number(text: const u8[:]) -> f32 {
    let x,ok = parse_flt(text);
    if !ok { fail("expected a number"); }
    x as f32
}

fn draw(a: u8[:][:]) {
    var s = Scene {};
    let error = load_scene(s,a[2]);
    if error != "" { fail(error); }
    let shift = if a.len > 4 { number(a[4]) } else { 0.0 };
    let grow = if a.len > 5 { number(a[5]) } else { 0.0 };
    var w = World {};
    bake(w,s);
    var tree = Tree {};
    build_tree(tree,w);
    var lo: f32 = 1e9;
    var hi: f32 = -1e9;
    var wide: f32 = 0;
    for &p in w.vertices {
        lo = min(lo,p.p.y);
        hi = max(hi,p.p.y);
        wide = max(wide,sqrt(p.p.x*p.p.x+p.p.z*p.p.z));
    }
    const N: i64 = 512;
    const AA: i64 = 3;
    let span = max(hi-lo,2*wide)*1.16;
    var bytes: u8[>..] = [];
    bytes.resize(4*N*2*N*3,0);
    var normals: u8[>..] = [];
    var depths: u8[>..] = [];
    if a.len == 8 {
        normals.resize(4*N*2*N*4,0);
        depths.resize(4*N*2*N*4,0);
    }
    var rng: u32 = 7;
    for k in 8 {
        let right,toward = carve::axes(45*k);
        let dx = if k == 0 { 0.0 } else { (2*next_random(rng)-1)*shift };
        let dy = if k == 0 { 0.0 } else { (2*next_random(rng)-1)*shift };
        let size = if k == 0 { 1.0 } else { 1+(2*next_random(rng)-1)*grow };
        for y in N {
            for x in N {
                var sum = float3_0;
                for i in AA*AA {
                    let px = (x+(i%AA+0.5)/AA)/N-0.5-dx;
                    let py = 0.5-(y+(i/AA+0.5)/AA)/N-dy;
                    let eye = right*(px*span/size)+v(0,(lo+hi)*0.5+py*span/size,0)+toward*10*span;
                    let hit = trace(tree,eye,-toward,1e9,-1,false);
                    if hit.id < 0 { sum += v(0,1,0); continue; }
                    let face .= w.facets[hit.id];
                    let q .= s.materials[face.material];
                    let uv = w.vertices[face.idx.x].uv*(1-hit.u-hit.v)+w.vertices[face.idx.y].uv*hit.u+w.vertices[face.idx.z].uv*hit.v;
                    let at = eye-toward*hit.t;
                    // Same ray as the centre colour sample, no transfer curve.
                    if a.len == 8 && i == AA*AA/2 {
                        let j = 4*(((k/4)*N+y)*4*N+(k%4)*N+x);
                        let n = unit(w.vertices[face.idx.x].n*(1-hit.u-hit.v)+w.vertices[face.idx.y].n*hit.u+w.vertices[face.idx.z].n*hit.v);
                        for value,channel in [dot(n,right),n.y,dot(n,toward)] {
                            normals[j+channel] = floor(128+127*value) as u8;
                            depths[j+channel] = floor(clamp(128+255*dot(at,toward)*size/span,0.0,255.0)) as u8;
                        }
                        normals[j+3] = 255;
                        depths[j+3] = 255;
                    }
                    var c = q.albedo;
                    if q.texture >= 0 { c = c*texture::sample(s,q.texture,uv,at); }
                    if w.colors.len > 0 {
                        let t = w.colors[face.idx.x]*(1-hit.u-hit.v)+w.colors[face.idx.y]*hit.u+w.colors[face.idx.z]*hit.v;
                        c = c*v(t.x,t.y,t.z);
                    }
                    sum += c;
                }
                let o = 3*(((k/4)*N+y)*4*N+(k%4)*N+x);
                let c = sum/(AA*AA);
                bytes[o] = carve::byte(c.x);
                bytes[o+1] = carve::byte(c.y);
                bytes[o+2] = carve::byte(c.z);
            }
        }
    }
    let issue = save_rgb(a[3],4*N,2*N,bytes);
    if issue != "" { fail(issue); }
    if a.len == 8 {
        assert(save_rgba(a[6],4*N,2*N,normals,false) == "");
        assert(save_rgba(a[7],4*N,2*N,depths,false) == "");
    }
    print("height ",hi-lo);
}

fn spot(x: i64, y: i64, z: i64) -> i64 { ((x+4096)<<26)|((y+4096)<<13)|(z+4096) }

struct Gap { drift: float3 = float3_0, mean: f64 = 0, p95: f32 = 0, worst: f32 = 0 }

// Distance from evenly spaced surface points to the closest triangle.
fn gaps(from: const World&, to: const World&, cell: f32, points: i64 = 4000, face: bool = false) -> Gap {
    var bins = dictionary<i64,i32> {};
    var next: i32[>..] = [];
    var ids: i32[>..] = [];
    for &t,i in to.facets {
        let a = to.vertices[t.idx.x].p;
        let b = to.vertices[t.idx.y].p;
        let c = to.vertices[t.idx.z].p;
        let lo = min3(a,min3(b,c))/cell;
        let hi = max3(a,max3(b,c))/cell;
        for x in (floor(lo.x) as i64)..(floor(hi.x) as i64)+1 {
            for y in (floor(lo.y) as i64)..(floor(hi.y) as i64)+1 {
                for z in (floor(lo.z) as i64)..(floor(hi.z) as i64)+1 {
                    let key = spot(x,y,z);
                    let slot = ids.len as i32;
                    let head .= get_or_insert(bins,key,-1);
                    next.push(head);
                    head = slot;
                    ids.push(i as i32);
                }
            }
        }
    }
    var all: f32[>..] = [];
    var sum: f64 = 0;
    var rng: u32 = 3;
    var area: f64 = 0;
    for &t in from.facets { area += length(cross(from.vertices[t.idx.y].p-from.vertices[t.idx.x].p,from.vertices[t.idx.z].p-from.vertices[t.idx.x].p)); }
    var carry: f64 = 0;
    var drift = float3_0;
    for &t in from.facets {
        let a = from.vertices[t.idx.x].p;
        let u = from.vertices[t.idx.y].p-a;
        let w = from.vertices[t.idx.z].p-a;
        carry += points*length(cross(u,w))/area;
        while carry >= 1 {
            carry -= 1;
            var s = next_random(rng);
            var r = next_random(rng);
            if s+r > 1 { s = 1-s; r = 1-r; }
            let p = a+u*s+w*r;
            // Fixed on the standing Footfall cat in truth space, in heights.
            // Include the muzzle, eyes and cheeks, exclude the neck and tail.
            if face && (p.y < 0.50 || p.z < 0.48 || abs(p.x) > 0.16) { continue; }
            var best: f32 = 1e9;
            var hit = p;
            for ring in 40 {
                if best < (ring-1)*cell { break; }
                for x in -ring..ring+1 {
                    for y in -ring..ring+1 {
                        for z in -ring..ring+1 {
                            if max(abs(x),max(abs(y),abs(z))) != ring { continue; }
                            let q = p/cell;
                            let key = spot((floor(q.x) as i64)+x,(floor(q.y) as i64)+y,(floor(q.z) as i64)+z);
                            let head = bins.get(key);
                            var id = if head { head } else { -1 };
                            while id >= 0 {
                                let f .= to.facets[ids[id]];
                                let a0 = to.vertices[f.idx.x].p;
                                let q0 = nearest(p,a0,to.vertices[f.idx.y].p,to.vertices[f.idx.z].p);
                                let l0 = length(p-q0);
                                if l0 < best { best = l0; hit = q0; }
                                id = next[id];
                            }
                        }
                    }
                }
            }
            all.push(best);
            drift += hit-p;
            sum += best;
        }
    }
    if all.len == 0 { fail("no samples in the selected region"); }
    stable_sort(all[..]) { x,y => x < y }
    Gap { drift/all.len,sum/all.len,all[all.len*95/100],all[all.len-1] }
}

fn nearest(p: float3, a: float3, b: float3, c: float3) -> float3 {
    let n = cross(b-a,c-a);
    let l = length_sq(n);
    if l > 0 {
        let q = p-n*(dot(p-a,n)/l);
        if dot(cross(b-a,q-a),n) >= 0 && dot(cross(c-b,q-b),n) >= 0 && dot(cross(a-c,q-c),n) >= 0 { return q; }
    }
    var best = a;
    for q in [edge(p,a,b),edge(p,b,c),edge(p,c,a)] { if length_sq(q-p) < length_sq(best-p) { best = q; } }
    best
}

fn edge(p: float3, a: float3, b: float3) -> float3 {
    let d = b-a;
    a+d*clamp(dot(p-a,d)/max(1e-20,dot(d,d)),0.0,1.0)
}

fn load(w: World&, path: const u8[:], height: f32) {
    var s = Scene {};
    let error = load_scene(s,path);
    if error != "" { fail(error); }
    bake(w,s);
    var lo = rgb(1e9);
    var hi = rgb(-1e9);
    for &p in w.vertices { lo = min3(lo,p.p); hi = max3(hi,p.p); }
    // Compare in units of the height. The sheet carries no other scale.
    let k = 1/(hi.y-lo.y);
    for &p in w.vertices { p.p = (p.p-v(0,lo.y,0))*k; }
}

fn score(a: u8[:][:]) {
    var truth = World {};
    var made = World {};
    load(truth,a[2],1);
    load(made,if a.len == 6 { a[5] } else { a[3] },1);
    var shift = float3_0;
    // Outlines leave the horizontal position free, so line the two up.
    for round in 24 {
        let d = gaps(made,truth,0.02,500).drift*1.9;
        shift += v(d.x,0,d.z);
        for &q in made.vertices { q.p += v(d.x,0,d.z); }
    }
    if a.len >= 5 {
        var candidate = World {};
        load(candidate,a[3],1);
        for &q in candidate.vertices { q.p += shift; }
        let face = gaps(truth,candidate,0.02,40000,true);
        print("{\"face_true_to_carved\":{\"mean\":",face.mean,",\"p95\":",face.p95,"}}");
        return;
    }
    let out = gaps(made,truth,0.02);
    let back = gaps(truth,made,0.02);
    print("{\"carved_to_true\":{\"mean\":",out.mean,",\"p95\":",out.p95,",\"worst\":",out.worst,
          "},\"true_to_carved\":{\"mean\":",back.mean,",\"p95\":",back.p95,",\"worst\":",back.worst,"}}");
}

fn main() {
    let a = args();
    if ((a.len >= 4 && a.len <= 6) || a.len == 8) && a[1] == "draw" { draw(a[..]); }
    else if (a.len == 4 || ((a.len == 5 || a.len == 6) && a[4] == "face")) && a[1] == "score" { score(a[..]); }
    else { fail("expected draw MODEL.glb SHEET.png or score MODEL.glb CARVED.glb"); }
}
