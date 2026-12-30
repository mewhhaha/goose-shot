// Assemble the point-light index one horizontal band at a time.
// The angular grid narrows the candidate list. Only exact triangle
// tests or conservative occlusion bounds can decide visibility.
import .accel;
import .jobs;

struct Blocker {
    face: i32,
    plane: float3,
    u: float3,
    v: float3,
}

// A face with just a handful of possible occluders can test them
// directly. Larger or incomplete lists fall back to the angular grid.
struct Occluders { indices: i32[..4] = [] }

root struct ShadowGrid {
    local: Occluders[>..] = [],
    origin: float3 = float3_0,
    size: i64 = 0,
    sx: f32 = 0.0, sz: f32 = 0.0,
    tx: f32 = 0.0, tz: f32 = 0.0,
    // If the whole scene is on one side of the light, tightly fit the
    // shadow grid to the angular extent of the possible occluders.
    planar: bool = false,
    bins: GridCell[>..] = [],
    list: i32[>..] = [],
    blockers: Blocker[>..] = [],
    wide: i32[>..] = [],
    unoccluded: bool[>..] = [],
}

let MAX_CANDIDATES = 16000000;
let MAX_SPANS = 2000000;

struct Coverage { begin: i32, end: i32, index: i32, near: f32 }
struct Support { a: float3, b: float3, c: float3, idx: int3 }

struct GridCell {
    first: i32,
    end: i32,
    far: f32,
}

struct PlanarFace {
    a: float2, b: float2, c: float2,
    top: i32, bottom: i32, near: f32, far: f32,
    first: i32,
}

// Project in the vertical light direction and sort by screen row. For
// each triangle, first addresses the results for all bands it overlaps.
inline fn light_face(grid: const ShadowGrid&, x: const float3&, y: const float3&,
                     z: const float3&, first: i32) -> PlanarFace {
    let n: f32 = grid.size;
    let near = min(abs(x.y),min(abs(y.y),abs(z.y)));
    let far = max(abs(x.y),max(abs(y.y),abs(z.y)));
    var a = grid.sx*(x.x/x.y)+grid.tx;
    var b = grid.sx*(y.x/y.y)+grid.tx;
    var c = grid.sx*(z.x/z.y)+grid.tx;
    var u = grid.sz*(x.z/x.y)+grid.tz;
    var v = grid.sz*(y.z/y.y)+grid.tz;
    var w = grid.sz*(z.z/z.y)+grid.tz;
    if u > v { swap(a,b); swap(u,v); }
    if v > w { swap(b,c); swap(v,w); }
    if u > v { swap(a,b); swap(u,v); }
    let top = small_index(floor(clamp(u-0.001,0.0,n-1.0)));
    let bot = small_index(floor(clamp(w+0.001,0.0,n-1.0)));
    PlanarFace { float2 {a,u},float2 {b,v},float2 {c,w},top as i32,bot as i32,near,far,first }
}

// A cell touched by a light-space triangle must be considered, even if
// only its corner is covered. A cell completely inside supplies a safe
// upper bound on the distance to the first blocker for every ray in it.
inline fn add_rows(cells: Coverage[>..]&, bins: GridCell[:], n: i64, index: i32,
                   face: const PlanarFace&, top: i64, bot: i64) {
    let a = face.a;
    let b = face.b;
    let c = face.c;
    let near = face.near;
    let far = face.far;
    let ac = (c.x-a.x) / max(c.y-a.y,1.0e-20);
    let ab = (b.x-a.x) / max(b.y-a.y,1.0e-20);
    let bc = (c.x-b.x) / max(c.y-b.y,1.0e-20);
    // Bound the integral values before small_index. The endpoint
    // of a half-open interval may itself be n.
    let limit: f32 = n;
    for row in top..bot+1 {
        let y: f32 = row;
        let y0 = max(y, a.y);
        let y1 = min(y+1.0, c.y);
        let x0 = a.x + (y0-a.y)*ac;
        let x1 = a.x + (y1-a.y)*ac;
        let x2 = if y0 <= b.y { a.x + (y0-a.y)*ab } else { b.x + (y0-b.y)*bc };
        let x3 = if y1 < b.y { a.x + (y1-a.y)*ab } else { b.x + (y1-b.y)*bc };
        let left0 = min(x0,x2);
        let left1 = min(x1,x3);
        let right0 = max(x0,x2);
        let right1 = max(x1,x3);
        var l = min(left0,left1);
        var r = max(right0,right1);
        if y0 <= b.y && y1 >= b.y { l = min(l,b.x); r = max(r,b.x); }
        if y0 > y1 || c.y-a.y < 0.00001 {
            l = min(a.x,min(b.x,c.x));
            r = max(a.x,max(b.x,c.x));
        }
        let start = row*n + small_index(floor(clamp(l-0.001,0.0,limit-1.0)));
        let stop = row*n + small_index(floor(clamp(r+0.001,0.0,limit-1.0)))+1;
        cells.push(Coverage {start as i32, stop as i32, index, near});
        if y0 <= y && y1 >= y+1.0 {
            let xl = max(left0,left1);
            let xr = min(right0,right1);
            let inner = row*n + small_index(clamp(ceil(xl+0.001),0.0,limit));
            let last = row*n + small_index(clamp(floor(xr-0.001),0.0,limit));
            if inner < last {
                for &q in bins[inner..last] { q.far = min(q.far,far); }
            }
        }
    }
}

// Prefix sums followed by a backwards scatter leave [first,end) as
// the range of candidate indices in each cell. Bound dense overlaps
// before allocating a large list. A failed build falls back to the BVH.
inline fn count_cells(cells: const Coverage[:], bins: GridCell[:],
                      region: GridCell[:], total: i32[:]) -> i32 {
    var raw = 0;
    for &span in cells {
        raw += span.end-span.begin;
        if raw > MAX_CANDIDATES { return -1; }
        for &q in bins[span.begin..span.end] {
            q.end += (q.far*1.00001 >= span.near) as i32;
        }
    }
    // Check the whole grid, including candidates behind other faces.
    if reserve_indices(total,raw as i32) + raw > MAX_CANDIDATES { return -1; }
    var size: i32 = 0;
    for &q in region {
        size += q.end;
        q.first = size;
        q.end = size;
        q.far *= 1.00001;
    }
    size
}

inline fn fill_cells(cells: const Coverage[:], bins: GridCell[:], list: i32[:]) {
    for &span in cells {
        for &q in bins[span.begin..span.end] {
            if q.far >= span.near {
                q.first -= 1;
                list[q.first] = span.index;
            }
        }
    }
}

// On a convex front surface many entire triangles see the light. The
// illumination plane has value 1 on a receiver, and 0 at the light.
// If every candidate's vertices lie on its far side, that candidate
// cannot cast a shadow anywhere on this triangle. A marker per blocker
// avoids testing a pair twice when their footprints share several cells.
fn certify(cells: const Coverage[:], bins: const GridCell[:], list: const i32[:],
           task: i64, stride: i64, var budget: i64, blockers: const Blocker[:],
           faces: const PlanarFace[:], vertices: const Support[:], stamp: i32[:], certs: i32[:]) {
    let from = task*stride;
    let to = from+stride;
    var cursor = 0;
    while cursor < cells.len {
        let index = cells[cursor].index;
        let f .= blockers[index];
        // A face can touch several bands handled by the same worker.
        // Its stamp must distinguish those visits.
        let face .= faces[index];
        let ticket = (face.first+task-face.top/stride) as i32;
        // Mark the current face up front so the hot loop has one
        // comparison for both self hits and repeated candidates.
        stamp[index] = ticket;
        let t .= vertices[index];
        let ix = t.idx;
        let x = f.plane.x;
        let y = f.plane.y;
        let z = f.plane.z;
        // The ticket owns four slots. Fill them in encounter order and
        // publish the length only if every span passes the proof.
        let base = 5*ticket;
        var used = 0;
        var valid = true;
        // add_rows emits exactly one span for each touched row.
        // On an incomplete proof, jump straight to the next face.
        let begin = cursor;
        cursor += min(to,face.bottom+1) - max(from,face.top as i64);
        for &span in cells[begin..cursor] {
            let start = bins[span.begin].first;
            let stop = bins[span.end-1].end;
            if stop-start > 512 || stop-start > budget { valid = false; break; }
            budget -= stop-start;
            for k in list[start..stop] {
                if stamp[k] != ticket {
                    stamp[k] = ticket;
                    let b .= vertices[k];
                    let bx .= b.idx;
                    // Shared corners are on the receiver plane by construction.
                    let near = (x*b.a.x + y*b.a.y + z*b.a.z < 1.0 && bx.x != ix.x && bx.x != ix.y && bx.x != ix.z) ||
                               (x*b.b.x + y*b.b.y + z*b.b.z < 1.0 && bx.y != ix.x && bx.y != ix.y && bx.y != ix.z) ||
                               (x*b.c.x + y*b.c.y + z*b.c.z < 1.0 && bx.z != ix.x && bx.z != ix.y && bx.z != ix.z);
                    if !near { continue; }
                    let p = blockers[k].plane;
                    if p.x*t.a.x+p.y*t.a.y+p.z*t.a.z <= 1.0 &&
                       p.x*t.b.x+p.y*t.b.y+p.z*t.b.z <= 1.0 &&
                       p.x*t.c.x+p.y*t.c.y+p.z*t.c.z <= 1.0 { continue; }
                    if used == 4 { valid = false; break; }
                    used += 1;
                    certs[base+used] = k;
                }
            }
            if !valid { break; }
        }
        certs[base] = if valid { (1+used) as i32 } else { 0 };
    }
}

// Zero marks an incomplete band. Positive counts include one for the
// length word, followed by up to four blocker indices. A complete empty
// union is a proof that the face cannot be shadowed.
fn merge_certificates(grid: ShadowGrid&, count: i64, faces: const PlanarFace[:],
                      certs: const i32[:]) {
    let blockers = grid.blockers[..];
    grid.local.resize(count, Occluders {});
    let allowed = grid.unoccluded[..];
    let entries = grid.local[..];
    for &b,i in blockers {
        // Tickets are consecutive by face. The next face starts just
        // past the last band of this one, even for a partial final band.
        let start = 5*faces[i].first;
        let size = certs[start];
        if size == 0 { continue; }
        let end = if i+1 < faces.len { 5*faces[i+1].first } else { certs.len };
        let candidates .= entries[b.face].indices;
        // A stamp guarantees uniqueness within the first band.
        if size > 1 { candidates.append(certs[start+1..start+size]); }
        var valid = true;
        var base = start+5;
        while base < end {
            let n = certs[base];
            if n == 0 { valid = false; break; }
            for id in certs[base+1..base+n] {
                var have = false;
                for k in candidates { if id == k { have = true; break; } }
                if have { continue; }
                if candidates.len == 4 { valid = false; break; }
                candidates.push(id);
            }
            if !valid { break; }
            base += 5;
        }
        if !valid { candidates.clear(); }
        else if candidates.len == 0 { allowed[b.face] = true; }
    }
}

// Keep each shared allocation alive after the fork. Only whole pages
// between guards are exposed. A denied share falls back to one worker.
extern fn share_bins(a: GridCell[:], stride: i64) -> i32 = "wt_memory_share";
var bin_pages: GridCell[>..] = [];
var index_pages: i32[>..] = [];
var cert_pages: i32[>..] = [];
let default_bins = [GridCell {0,0,1.0e30}; 1024];
let unstamped: i32[2048] = [-1; 2048];
let blank_ids: i32[2048] = [0; 2048];
var bins_shared = false;
var index_shared = false;
var cert_shared = false;

fn grid_workers(count: i64, max_ids: i64, needed: i64, jobs: i64) -> i64 {
    if bin_pages.len < count+2*GUARD {
        grow_blank(bin_pages,count+2*GUARD,default_bins);
        bins_shared = false;
    }
    if index_pages.len < 2*GUARD+max_ids+2 {
        grow_blank(index_pages,2*GUARD+max_ids+2,blank_ids);
        index_shared = false;
    }
    if cert_pages.len < 2*GUARD+needed {
        grow_blank(cert_pages,2*GUARD+needed,blank_ids);
        cert_shared = false;
    }
    var lanes = jobs;
    if lanes > 1 {
        if !bins_shared { bins_shared = share_bins(bin_pages,12) != 0; }
        if !index_shared { index_shared = share_tickets(index_pages,4) != 0; }
        if !cert_shared { cert_shared = share_tickets(cert_pages,4) != 0; }
        if !bins_shared || !index_shared || !cert_shared { lanes = 1; }
    }
    lanes
}

// Each band reserves its slice once. The reservation order may vary.
// Rows and the order of the candidates within each row stay fixed.
fn reserve_indices(state: i32[:], size: i32) -> i32 {
    var prev: i64 = 0;
    while true {
        let cur = wt_word_cas(state,prev,prev+size);
        if cur == prev { return prev as i32; }
        prev = cur;
    }
}

fn planar_cells<More>(grid: ShadowGrid&, w: const World&, coords: const float3[:], jobs: i64) {
    let n = grid.size;
    // Keep band boundaries and budgets independent of the worker count.
    // Small meshes rarely repay the cost of another fork.
    let stride: i64 = if grid.blockers.len < 4096 { n } else { 64 };
    let groups = (n+stride-1)/stride;
    let blockers = grid.blockers[..];
    var parts: PlanarFace[>..] = [];
    var points: Support[>..] = [];
    var records: i32 = 0;
    var spans = 0;
    var capacity: f64 = 0;
    for &b in blockers {
        let f .= w.facets[b.face].idx;
        let x .= coords[f.x];
        let y .= coords[f.y];
        let z .= coords[f.z];
        let face = light_face(grid,x,y,z,records);
        let p = face.a;
        let q = face.b;
        let r = face.c;
        let top = face.top;
        let bot = face.bottom;
        let width = max(p.x,max(q.x,r.x))-min(p.x,min(q.x,r.x));
        let area = abs((q.x-p.x)*(r.y-p.y)-(r.x-p.x)*(q.y-p.y))*0.5;
        // A touched cell lies within one cell of the triangle. Expand
        // its area by that border and allow two extra full-width rows
        // where an endpoint lies just outside the bin.
        let height = r.y-p.y;
        capacity += area + 2.01*(width+height)+5.0;
        if top < floor(p.y) { capacity += width+2.0; }
        if bot > floor(r.y) { capacity += width+2.0; }
        spans += bot-top+1;
        if spans > MAX_SPANS { grid.size = 0; return; }
        parts.push(face);
        points.push(Support {x,y,z,f});
        records += (bot/stride-top/stride+1) as i32;
    }
    let count = n*n;
    let max_ids = ceil(min(capacity,MAX_CANDIDATES as f64)) as i64;
    let needed = 5*records;
    let lanes = grid_workers(count,max_ids,needed,min(jobs,groups));
    let bins = bin_pages[GUARD..GUARD+count];
    let ids = index_pages[GUARD+2..GUARD+2+max_ids];
    let head = index_pages[GUARD..GUARD+1];
    let total_cells = index_pages[GUARD+1..GUARD+2];
    let certs = cert_pages[GUARD..GUARD+needed];
    head[0] = 0;
    total_cells[0] = 0;
    let faces = parts[..];
    let vertices = points[..];
    let dynamic = lanes > 1 && reset_worklist();
    workers(lanes) { lane,total =>
        var last: i32[>..] = [];
        var cells: Coverage[>..] = [];
        grow_blank(last,blockers.len,unstamped);
        let stamp = last[..];
        // The parent can project the camera and prepare shading while
        // the other workers start building the index.
        if lane == 0 { More(); }
        // Start near the center, where projected faces tend to be
        // densest. Band budgets and candidate order stay unchanged.
        var turn = if dynamic { take_tile() } else { lane };
        while turn < groups {
            let task = (turn+(groups-1)/2)%groups;
            let from = stride*task;
            let to = min(n,from+stride);
            clear_blank(bins[from*n..to*n],default_bins);
            cells.clear();
            for &face,index in faces {
                if face.bottom < from || face.top >= to { continue; }
                add_rows(cells,bins,n,index as i32,face,max(face.top as i64,from),min(face.bottom as i64,to-1));
            }
            let region = bins[from*n..to*n];
            let size = count_cells(cells,bins,region,total_cells);
            if size < 0 {
                reserve_indices(head,(max_ids+1) as i32);
                break;
            }
            let start_id = reserve_indices(head,size);
            if start_id+size > max_ids { break; }
            let list = ids[start_id..start_id+size];
            fill_cells(cells,bins,list);
            certify(cells,bins,list,task,stride,12000000/groups,blockers,faces,vertices,stamp,certs);
            for &q in region {
                q.first += start_id;
                q.end += start_id;
            }
            turn = if dynamic { take_tile() } else { turn+total };
        }
    };
    if head[0] > max_ids { grid.size = 0; return; }
    grid.list.append(ids[..head[0]]);
    grid.bins.append(bins);
    merge_certificates(grid,w.facets.len,faces,certs);
}
