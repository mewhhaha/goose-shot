// Turn a standing model into cells and follow what reaches the floor.
// Works on any set of closed surfaces, including overlapping parts.
namespace stance;
import .mesh;

root struct Solid {
    lo: float3 = float3_0, cell: f32 = 1, height: f32 = 1,
    nx: i64 = 0, ny: i64 = 0, nz: i64 = 0,
    full: u8[>..] = [],   // layer, z, x
    label: i32[>..] = [], // leg of a cell below the belly, -1 elsewhere
}

fn cell_at(s: const Solid&, x: i64, y: i64, z: i64) -> i64 { (y*s.nz+z)*s.nx+x }
fn point(s: const Solid&, i: i64) -> float3 {
    s.lo+v(i%s.nx+0.5,i/(s.nx*s.nz)+0.5,i/s.nx%s.nz+0.5)*s.cell
}
fn layer(s: const Solid&, y: f32) -> i64 { clamp(floor((y-s.lo.y)/s.cell) as i64,0,s.ny-1) }
fn layer_y(s: const Solid&, y: i64) -> f32 { s.lo.y+(y+0.5)*s.cell }

// Count surface crossings up every column. Overlapping parts nest, so
// a cell is solid while more surfaces were entered than left.
fn fill(s: Solid&, positions: const float3[:], faces: const int3[:], detail: i64) -> const u8[:] {
    if positions.len == 0 || faces.len == 0 { return "the model has no surface"; }
    var lo = rgb(1e30);
    var hi = rgb(-1e30);
    for f in faces {
        for id in [f.x,f.y,f.z] {
            let p = positions[id];
            if !mesh_finite(p) { return "the model has invalid vertices"; }
            lo = min3(lo,p);
            hi = max3(hi,p);
        }
    }
    let size = hi-lo;
    if !(size.y > 0.001 && peak(size) < 10000) { return "expected a standing model in metres"; }
    if size.x > 4*size.y || size.z > 6*size.y { return "the model lies flat, stand it on its feet with +Y up"; }
    s.height = size.y;
    s.cell = max(size.y,0.5*peak(size))/detail;
    s.lo = lo-rgb(2*s.cell);
    s.nx = ceil(size.x/s.cell) as i64+4;
    s.ny = ceil(size.y/s.cell) as i64+4;
    s.nz = ceil(size.z/s.cell) as i64+4;
    var steps: i32[>..] = [];
    steps.resize(s.nx*(s.ny+1)*s.nz,0);
    // Shift the columns off the axes. Mirrored models put edges there.
    let nudge = double2 { 0.5012,0.5007 };
    for f in faces {
        var q: double3[3] = [double3_0;3];
        for id,k in [f.x,f.y,f.z] {
            let p = (positions[id]-s.lo)/s.cell;
            q[k] = double3 { p.x-nudge.x,p.y-0.5,p.z-nudge.y };
        }
        let ax = q[1].x-q[0].x;
        let az = q[1].z-q[0].z;
        let bx = q[2].x-q[0].x;
        let bz = q[2].z-q[0].z;
        let area = ax*bz-az*bx;
        if abs(area) < 1e-12 { continue; }
        let x0 = ceil(min(q[0].x,min(q[1].x,q[2].x))) as i64;
        let x1 = floor(max(q[0].x,max(q[1].x,q[2].x))) as i64;
        let z0 = ceil(min(q[0].z,min(q[1].z,q[2].z))) as i64;
        let z1 = floor(max(q[0].z,max(q[1].z,q[2].z))) as i64;
        for z in z0..z1+1 {
            for x in x0..x1+1 {
                let u = ((x-q[0].x)*bz-(z-q[0].z)*bx)/area;
                let w = (ax*(z-q[0].z)-az*(x-q[0].x))/area;
                if u < 0 || w < 0 || u+w > 1 { continue; }
                let y = q[0].y+u*(q[1].y-q[0].y)+w*(q[2].y-q[0].y);
                let k = clamp(ceil(y) as i64,0,s.ny);
                steps[cell_at(s,x,k,z)] += if area > 0 { 1 } else { -1 };
            }
        }
    }
    s.full.clear();
    s.full.resize(s.nx*s.ny*s.nz,0);
    var open = 0;
    var used = 0;
    let slab = s.nx*s.nz;
    for column in slab {
        var sum: i32 = 0;
        var hit = false;
        for y in s.ny+1 { sum += steps[y*slab+column]; if steps[y*slab+column] != 0 { hit = true; } }
        if hit { used++; }
        if sum != 0 { open++; continue; }
        for y in s.ny {
            sum += steps[y*slab+column];
            if sum != 0 { s.full[y*slab+column] = 1; }
        }
    }
    if used == 0 || open*20 > used { return "the model needs closed surfaces, close its holes first"; }
    ""
}

// One slice through a leg.
struct Slice { x: f32 = 0, z: f32 = 0, area: f32 = 0, x0: f32 = 0, x1: f32 = 0, z0: f32 = 0, z1: f32 = 0 }

const START: f32 = 0.05; // share of the height above the toes

root struct Legs {
    first: i64 = 0,         // layer of the first slice
    slices: Slice[>..] = [], // leg by leg, `tall` slices each
    sizes: i64[>..] = [],   // slices before the leg joins the body
    tall: i64 = 0,
    paws: Slice[>..] = [],  // contact patch
}

fn islands(ids: i32[>..]&, s: const Solid&, y: i64) -> i64 {
    let slab = s.nx*s.nz;
    ids.clear();
    ids.resize(slab,-1);
    var open: i32[>..] = [];
    var count: i64 = 0;
    for seed in slab {
        if s.full[y*slab+seed] == 0 || ids[seed] >= 0 { continue; }
        ids[seed] = count as i32;
        open.push(seed as i32);
        while open.len > 0 {
            let i: i64 = open[open.len-1];
            open.pop();
            let x = i%s.nx;
            let z = i/s.nx;
            for dz in -1..2 {
                for dx in -1..2 {
                    if x+dx < 0 || x+dx >= s.nx || z+dz < 0 || z+dz >= s.nz { continue; }
                    let j = i+dz*s.nx+dx;
                    if s.full[y*slab+j] == 1 && ids[j] < 0 { ids[j] = count as i32; open.push(j as i32); }
                }
            }
        }
        count++;
    }
    count
}

fn slice_of(s: const Solid&, ids: const i32[:], id: i64) -> Slice {
    var out = Slice { x0:1e30,x1:-1e30,z0:1e30,z1:-1e30 };
    var n: f32 = 0;
    for k,i in ids {
        if k != id { continue; }
        let p = point(s,i);
        out.x += p.x;
        out.z += p.z;
        out.x0 = min(out.x0,p.x-0.5*s.cell);
        out.x1 = max(out.x1,p.x+0.5*s.cell);
        out.z0 = min(out.z0,p.z-0.5*s.cell);
        out.z1 = max(out.z1,p.z+0.5*s.cell);
        n += 1;
    }
    out.x /= max(1.0,n);
    out.z /= max(1.0,n);
    out.area = n*s.cell*s.cell;
    out
}

// Follow every part that stands on the floor upward until it meets
// another one. Hands and tails that end in the air are not legs.
fn trace_legs(out: Legs&, s: Solid&) {
    let slab = s.nx*s.nz;
    let start = layer(s,s.lo.y+2*s.cell+START*s.height);
    let sole = layer(s,s.lo.y+2*s.cell+0.012*s.height);
    out.first = start;
    out.tall = s.ny-start;
    s.label.clear();
    s.label.resize(s.full.len,-1);
    var ids: i32[>..] = [];
    var lower: i32[>..] = [];
    let count = islands(ids,s,start);
    var before: i32[>..] = []; // leg of each cell one layer down, -2 for the body
    before.resize(slab,-1);
    for id in count {
        let slice = slice_of(s,ids,id);
        if slice.area < 2e-4*s.height*s.height*0.25 { continue; }
        // Walk down through whatever it rests on.
        var under: u8[>..] = [];
        under.resize(slab,0);
        for k,i in ids { if k == id { under[i] = 1; } }
        var grounded = true;
        for y in sole..start {
            let down = start-1-(y-sole);
            let n = islands(lower,s,down);
            var hit: bool[>..] = [];
            hit.resize(n,false);
            for k,i in lower { if k >= 0 && under[i] == 1 { hit[k] = true; } }
            grounded = false;
            for k,i in lower {
                under[i] = 0;
                if k >= 0 && hit[k] { under[i] = 1; grounded = true; }
            }
            if !grounded { break; }
        }
        if !grounded { continue; }
        let leg = out.paws.len as i32;
        var paw: i32[>..] = [];
        for u in under { paw.push(if u == 1 { 0 } else { -1 }); }
        out.paws.push(slice_of(s,paw,0));
        out.sizes.push(0);
        for k,i in ids { if k == id { before[i] = leg; } }
        // Everything under the first slice belongs to the leg as well.
        for y in start {
            let n = islands(lower,s,y);
            for k,i in lower {
                if k < 0 { continue; }
                let p = point(s,i);
                let best = out.paws[leg];
                if p.x >= best.x0-0.02*s.height && p.x <= best.x1+0.02*s.height &&
                   p.z >= best.z0-0.02*s.height && p.z <= best.z1+0.02*s.height { s.label[y*slab+i] = leg; }
            }
        }
    }
    let legs = out.paws.len;
    out.slices.resize(legs*out.tall,Slice {});
    var live: bool[>..] = [];
    live.resize(legs,true);
    for y in start..s.ny {
        let n = islands(ids,s,y);
        var owner: i32[>..] = [];
        owner.resize(n,-1);
        var hanging: i64[>..] = [];
        hanging.resize(n,0);
        for k,i in ids {
            if k < 0 || before[i] == -1 { continue; }
            if before[i] == -3 { hanging[k] += 1; continue; }
            if owner[k] == -1 { owner[k] = before[i]; }
            else if owner[k] != before[i] {
                // Two legs, or a leg and the body, have met.
                for leg in [owner[k],before[i]] { if leg >= 0 { live[leg] = false; } }
                owner[k] = -2;
            }
        }
        for k in n {
            let leg = owner[k];
            if leg < 0 { continue; }
            if !live[leg] { owner[k] = -2; continue; }
            // A leg can split around a gap. Keep its larger part.
            let slice = slice_of(s,ids,k);
            let at = leg*out.tall+y-start;
            // A belly or a hand comes down beside it before they join.
            if out.sizes[leg] > 0 && hanging[k]*s.cell*s.cell > 0.4*out.slices[leg*out.tall+out.sizes[leg]-1].area {
                live[leg] = false;
                owner[k] = -2;
                continue;
            }
            if out.sizes[leg] == y-start+1 && out.slices[at].area >= slice.area { continue; }
            out.slices[at] = slice;
            out.sizes[leg] = y-start+1;
        }
        for k,i in ids {
            before[i] = if k < 0 { -1 } else if owner[k] == -1 { -3 } else { owner[k] };
            if k >= 0 && owner[k] >= 0 { s.label[y*slab+i] = owner[k]; }
        }
        var any = false;
        for &l,leg in live { if out.sizes[leg] < y-start+1 { l = false; } any = any || l; }
        if !any { break; }
    }
}

fn leg_slice(legs: const Legs&, s: const Solid&, leg: i64, y: f32) -> Slice {
    let k = clamp(layer(s,y)-legs.first,0,legs.sizes[leg]-1);
    legs.slices[leg*legs.tall+k]
}

// Steps through the body from a set of cells, avoiding the legs.
// `open` keeps the cells to visit and returns them in order of distance.
fn flood(far: i32[>..]&, open: i32[>..]&, s: const Solid&, allow: const u8[:]) {
    far.clear();
    far.resize(s.full.len,-1);
    for i in open { far[i] = 0; }
    var at = 0;
    while at < open.len {
        let i: i64 = open[at];
        at++;
        for dy in -1..2 { for dz in -1..2 { for dx in -1..2 {
            // The border of the grid is always empty.
            let j = i+(dy*s.nz+dz)*s.nx+dx;
            if j < 0 || j >= s.full.len || allow[j] == 0 || far[j] >= 0 { continue; }
            far[j] = far[i]+1;
            open.push(j as i32);
        } } }
    }
}

// Middle of the limb between a far cell and the start of the flood.
fn centreline(out: float3[>..]&, s: const Solid&, far: const i32[:], order: const i32[:], tip: i64, width: f32) {
    out.clear();
    var chain: i32[>..] = [];
    var i = tip;
    while far[i] > 0 {
        chain.push(i as i32);
        var next = i;
        for dy in -1..2 { for dz in -1..2 { for dx in -1..2 {
            let j = i+(dy*s.nz+dz)*s.nx+dx;
            if j >= 0 && j < far.len && far[j] >= 0 && far[j] < far[next] { next = j; }
        } } }
        i = next;
    }
    out.resize(chain.len,float3_0);
    var count: f32[>..] = [];
    count.resize(chain.len,0);
    for cell in order {
        let k = chain.len-far[cell];
        if far[cell] < 1 || k < 0 { continue; }
        let p = point(s,cell);
        if distance(p,point(s,chain[k])) > width { continue; }
        out[k] += p;
        count[k] += 1;
    }
    for &p,k in out { p /= max(1.0,count[k]); }
}
