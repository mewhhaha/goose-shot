namespace granular;
import .granular_setup;

fn stamp(cells: Cell[:], g: const terrain::Grid&, pads: const Pad[:], k: Key) -> Status {
    let c = trig::cos(k.yaw);
    let s = trig::sin(k.yaw);
    // Keep an inclusive edge on both sides after rounding grid centers
    // to f32 and rotating them into the pad frame.
    let tolerance = 0.00001*min(g.spacing.x,g.spacing.y);
    for foot in pads {
        let px = k.origin.x+c*foot.center.x+s*foot.center.y;
        let pz = k.origin.z-s*foot.center.x+c*foot.center.y;
        let rx = abs(c)*foot.half.x+abs(s)*foot.half.y;
        let rz = abs(s)*foot.half.x+abs(c)*foot.half.y;
        let x0,x1 = bounds(px,rx,g.origin.x,g.spacing.x,g.columns);
        let z0,z1 = bounds(pz,rz,g.origin.z,g.spacing.y,g.rows);
        let bottom = ((k.origin.y as f64)-g.origin.y)+foot.lift;
        for z in z0..z1 {
            let dz = terrain::coordinate(g.origin.z,g.spacing.y,z)-pz;
            for x in x0..x1 {
                let dx = terrain::coordinate(g.origin.x,g.spacing.x,x)-px;
                let u = max(0.0,abs(c*dx-s*dz)-foot.half.x+foot.radius);
                let v0 = max(0.0,abs(s*dx+c*dz)-foot.half.y+foot.radius);
                if u*u+v0*v0 > sq(foot.radius+tolerance) { continue; }
                if bottom < 0 { return Status.Blocked; }
                let cell .= cells[z*g.columns+x];
                cell.ceiling = min(cell.ceiling,bottom);
                cell.layer = -1;
            }
        }
    }
    Status.Ok
}

inline fn neighbors(i: i64, width: i64, count: i64) -> i64[4] {
    // At a closed edge the unavailable neighbor is the cell itself.
    let x = i%width;
    [if x > 0 { i-1 } else { i },if x+1 < width { i+1 } else { i },
     if i >= width { i-width } else { i },if i+width < count { i+width } else { i }]
}

// Build distance layers in the footprint, starting at exposed perimeter
// cells. Route pressure outwards in reverse breadth-first order. Splitting
// equally on ties avoids favoring a particular traversal direction.
fn extrude(cells: Cell[:], queue: i32[:], width: i64) -> bool {
    var count: i64 = 0;
    for &p,i in cells {
        if p.layer != -1 { continue; }
        for j in neighbors(i,width,cells.len) {
            if cells[j].layer == -2 {
                p.layer = 1;
                queue[count] = i as i32;
                count++;
                break;
            }
        }
    }
    if count == 0 { return false; }
    var next: i64 = 0;
    while next < count {
        let i = queue[next];
        next++;
        for j in neighbors(i,width,cells.len) {
            if cells[j].layer == -1 {
                cells[j].layer = cells[i].layer+1;
                queue[count] = j as i32;
                count++;
            }
        }
    }
    while count > 0 {
        count--;
        let i = queue[count];
        let p .= cells[i];
        if p.displaced == 0 { continue; }
        let adjacent = neighbors(i,width,cells.len);
        var exits: i64 = 0;
        for j in adjacent { if cells[j].layer < p.layer { exits++; } }
        if exits == 0 { return false; }
        let amount = p.displaced/exits;
        let loss = p.carried/exits;
        for j in adjacent {
            let q .= cells[j];
            if q.layer >= p.layer { continue; }
            if q.layer == -2 {
                q.depth += amount;
                q.loss += loss;
            } else {
                q.displaced += amount;
                q.carried += loss;
            }
        }
    }
    true
}

fn press(s: State&, k: Key) -> Status {
    s.pose = k;
    if s.pads.len == 0 { return Status.Ok; }
    for &cell in s.cells {
        cell.ceiling = 1e30;
        cell.layer = -2;
        cell.displaced = 0;
        cell.carried = 0;
    }
    let g .= s.settings.grid;
    let status = stamp(s.cells[..],g,s.pads[..],k);
    if status != Status.Ok { return status; }
    let limit = s.settings.material.compaction;
    var excess = false;
    for &cell in s.cells {
        let gap = cell.depth-cell.ceiling;
        if gap <= 0 { continue; }
        // Collapse available pore space first. Any further intrusion
        // removes a mixture at the new local density.
        let room = max(0.0,(cell.depth+cell.loss)*limit-cell.loss);
        let crush = min(gap,room);
        cell.depth -= crush;
        cell.loss += crush;
        if gap > room {
            cell.displaced = max(0.0,cell.depth-cell.ceiling);
            if cell.displaced > 0 {
                cell.carried = cell.loss*(cell.displaced/cell.depth);
                cell.loss -= cell.carried;
                cell.depth = cell.ceiling;
                excess = true;
            }
        }
    }
    if excess && !extrude(s.cells[..],s.queue[..],g.columns) { return Status.Blocked; }
    Status.Ok
}

// One pair update conserves loose mass and pore loss separately. The
// height moved cannot invert the unstable pair or enter the collider.
inline fn slide(cells: Cell[:], a: i64, b: i64, stable: f64, hard: f64, rate: f64, layer: f64) -> f64 {
    let dh = cells[a].depth-cells[b].depth;
    if abs(dh) <= stable+1e-12 { return 0; }
    let high .= cells[if dh > 0 { a } else { b }];
    let low .= cells[if dh > 0 { b } else { a }];
    let extra = hard*max(packing(high),packing(low));
    let excess = abs(dh)-stable*(1+extra);
    if excess <= 1e-12 { return 0; }
    let room = low.ceiling-low.depth;
    if room <= 1e-12 { return 0; }
    // A sliding surface layer sweeps speed × dt across a cell face.
    let transported = rate*sqrt(excess)*min(high.depth,layer);
    let amount = min(room,min(0.5*excess,transported));
    let loss = high.loss*(amount/high.depth);
    high.depth -= amount;
    high.loss -= loss;
    low.depth += amount;
    low.loss += loss;
    amount
}

// Four directions cover all eight neighbors. Odd and even edges in
// each direction form disjoint sets. Rotate the first sweep each tick.
fn relax(s: State&, dt: f64) -> f64 {
    let c .= s.settings;
    let g .= c.grid;
    let m .= c.material;
    let stable = yield_grade(m,c.gravity);
    let hard = if m.compaction > 0 { (m.hardening as f64)/m.compaction } else { 0.0 };
    let dx: f64 = g.spacing.x;
    let dz: f64 = g.spacing.y;
    let diagonal = sqrt(dx*dx+dz*dz);
    let rate = sqrt(2.0*c.gravity)*dt/(4*c.sweeps);
    let width = g.columns;
    var moved: f64 = 0;
    for pass in c.sweeps {
        for j in 4 {
            let axis = (s.steps+pass+j)%4;
            let skip_x = if axis == 1 { 0 } else { 1 };
            let skip_z = if axis == 0 { 0 } else if axis == 3 { -1 } else { 1 };
            let stride = skip_x+skip_z*width;
            let span = if axis == 0 { dx } else if axis == 1 { dz } else { diagonal };
            let limit = stable*span;
            for k in 2 {
                let parity = (s.steps+pass+k)%2;
                for z in max(0,-skip_z)..g.rows-max(0,skip_z) {
                    if skip_x == 0 && z%2 != parity { continue; }
                    var i = z*width+parity*skip_x;
                    let end = (z+1)*width-skip_x;
                    while i < end {
                        moved += slide(s.cells[..],i,i+stride,limit,hard,rate/span,m.layer);
                        i += 1+skip_x;
                    }
                }
            }
        }
    }
    moved
}
