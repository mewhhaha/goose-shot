namespace granular;
import .granular_contact;
import .image;

fn original(s: const State&, i: i64) -> f64 {
    if s.depths.len == 0 { s.settings.depth } else { s.depths[i] }
}

fn reset(s: State&, p: const Plan&, c: const Settings&) -> Status {
    s.ready = false;
    let size = layout(p,c);
    if size.status != Status.Ok { return size.status; }
    s.layout = size;
    s.settings = c;
    s.depths.clear();
    s.depths.append(p.depths[..]);
    s.pours.clear();
    s.pours.append(p.pours[..]);
    s.pads.clear();
    s.pads.append(p.pads[..]);
    s.keys.clear();
    s.keys.append(p.keys[..]);
    s.tick = 0;
    s.steps = 0;
    s.flow = 0;
    s.penetration = 0;
    s.queue.resize(size.cells,0);
    s.cells.clear();
    s.cells.resize(size.cells,Cell {});
    for &cell,i in s.cells { cell.depth = original(s,i); }
    s.weights.clear();
    for q in s.pours {
        let w = distribute(s.cells[..],c.grid,q,0);
        if !(w > 0) { return Status.BadPour; }
        s.weights.push(1.0/(w*area(c.grid)));
    }
    let status = press(s,pose(s.keys[..],0));
    s.ready = status == Status.Ok;
    status
}

fn segment(s: State&, b: Key, start: f64, end: f64, remaining: i64) -> Status {
    let c .= s.settings;
    let g .= c.grid;
    let a = s.pose;
    let travel = distance(a.origin,b.origin)+s.layout.reach*abs(b.yaw-a.yaw);
    let limit = 0.5*min(g.spacing.x,g.spacing.y);
    let needed = max(1.0,ceil(travel/limit));
    if !(needed <= remaining) || s.steps+needed > c.limits.steps { return Status.StepLimit; }
    let count = needed as i64;
    let dt = (end-start)/(count*c.hz);
    var previous = start;
    for i in count {
        let next = if i+1 == count { end } else { start+(end-start)*(i+1)/count };
        for q,j in s.pours {
            let change = fraction(q,next,c.hz)-fraction(q,previous,c.hz);
            if change > 0 { distribute(s.cells[..],g,q,q.volume*change*s.weights[j]); }
        }
        previous = next;
        let u: f32 = (i+1)*1.0/count;
        let k = if i+1 == count { b } else {
            Key { lerp(a.time,b.time,u),lerp(a.origin,b.origin,u),lerp(a.yaw,b.yaw,u) }
        };
        let status = press(s,k);
        if status != Status.Ok { return status; }
        s.flow += relax(s,dt)*area(g);
        for &cell in s.cells {
            if !(cell.depth >= 0 && cell.depth < 1e20 && cell.loss >= 0 && cell.loss < 1e20) {
                return Status.Unstable;
            }
            s.penetration = max(s.penetration,cell.depth-cell.ceiling);
        }
        s.steps++;
    }
    Status.Ok
}

// Split at authored turns before applying the half-cell motion limit.
// The endpoints alone can miss a press and lift within a single tick.
fn step(s: State&) -> Status {
    let hz = s.settings.hz;
    let t0: f32 = s.tick*1.0/hz;
    let t1: f32 = (s.tick+1)*1.0/hz;
    var begin: f64 = s.tick;
    var i = first_after(s.keys[..],t0);
    let stop = s.steps+s.settings.limits.substeps;
    s.flow = 0;
    while i < s.keys.len && s.keys[i].time < t1 {
        let key = s.keys[i];
        let end = sim::tick_at(key.time,hz);
        let status = segment(s,key,begin,end,stop-s.steps);
        if status != Status.Ok { return status; }
        begin = end;
        i++;
    }
    let target = pose(s.keys[..],t1);
    let status = segment(s,target,begin,s.tick+1,stop-s.steps);
    if status == Status.Ok { s.tick++; }
    status
}

fn report(s: const State&) -> Report {
    let c .= s.settings;
    var r = Report { tick:s.tick,steps:s.steps,penetration:s.penetration,flow:s.flow };
    let cell_area = area(c.grid);
    for &cell,i in s.cells {
        let old = original(s,i);
        r.initial += old;
        r.packed += cell.loss;
        r.mass += cell.depth+cell.loss;
        let change = cell.depth-old;
        r.rise = max(r.rise,change);
        r.depth = max(r.depth,-change);
        if change > 0 { r.raised += change; } else { r.deficit -= change; }
    }
    for q in s.pours { r.poured += q.volume*fraction(q,s.tick,c.hz); }
    r.deficit *= cell_area;
    r.raised *= cell_area;
    r.packed *= cell_area;
    r.initial *= cell_area*c.material.density;
    r.mass *= cell_area*c.material.density;
    r.poured *= c.material.density;
    r.error = abs(r.initial+r.poured-r.mass);
    r
}

fn solve(s: State&, p: const Plan&, c: const Settings&, time: f32) -> Report {
    if !is_finite(time) || time < 0 || c.hz < 1 { return Report { Status.BadSettings }; }
    let ticks = sim::tick_at(time,c.hz);
    if ticks > c.limits.steps || ticks > 1048576 { return Report { Status.StepLimit }; }
    let goal = floor(ticks) as i64;
    if !s.ready || s.tick > goal || s.settings != c || s.depths != p.depths ||
       s.keys != p.keys || s.pads != p.pads || s.pours != p.pours {
        let status = reset(s,p,c);
        if status != Status.Ok { return Report { status }; }
    }
    while s.tick < goal {
        let status = step(s);
        if status != Status.Ok {
            s.ready = false;
            return Report { status,s.tick,s.steps };
        }
    }
    report(s)
}

fn field(f: terrain::Field&, s: const State&, max_bytes: i64 = 536870912) -> Status {
    if !s.ready { return Status.BadSettings; }
    let g .= s.settings.grid;
    if terrain::field_bytes(g.columns,g.rows) > max_bytes { return Status.MemoryLimit; }
    f.grid = g;
    f.heights.resize(s.cells.len,0);
    for &cell,i in s.cells { f.heights[i] = (g.origin.y+cell.depth) as f32; }
    Status.Ok
}

fn surface(m: Mesh&, s: const State&, max_bytes: i64 = 536870912) -> Status {
    if !s.ready { return Status.BadSettings; }
    let g .= s.settings.grid;
    let need = terrain::field_bytes(g.columns,g.rows);
    let mesh = terrain::tile_bytes(g.columns,g.rows);
    var extra: i64 = 0;
    if m.uvs1.len > 0 { extra += 8*s.cells.len; }
    if m.colors.len > 0 { extra += 16*s.cells.len; }
    if need+mesh+extra > max_bytes { return Status.MemoryLimit; }
    var heights = terrain::Field {};
    let status = field(heights,s,max_bytes);
    if status != Status.Ok { return status; }
    let error = terrain::tile(m,heights,0,0,g.columns,g.rows,max_bytes-need-extra);
    if error.len != 0 { return Status.BadSettings; }
    Status.Ok
}

// One linear RGB texel per column. R is world Y, G is the fraction
// of bulk volume lost to compression, B is signed height change.
fn save(path: const u8[:], s: const State&, max_bytes: i64 = 536870912) -> const u8[:] {
    if !s.ready { return "solve the granular bed before exporting"; }
    let g .= s.settings.grid;
    if 24*s.cells.len+24*g.rows+1024 > max_bytes { return "granular image exceeds byte budget"; }
    var pixels: float3[>..] = [];
    for &cell,i in s.cells {
        pixels.push(v((g.origin.y+cell.depth) as f32,packing(cell) as f32,(cell.depth-original(s,i)) as f32));
    }
    save_linear(path,g.columns,g.rows,pixels[..])
}
