// Synchronous D8 surface routing. Each cell emits at most one transfer.
// All tiles read the same old bed, including their one-cell border, before
// any transfer is consumed. The reduction order is independent of tiling.
namespace erosion;
import .terrain;

enum Boundary { Closed, Open }

struct Model {
    seed: u32 = 1,
    steps: i64 = 32,
    rain: f32 = 0.01,     // mean water depth added per hydraulic tick
    flow: f32 = 0.85,     // fraction routed one cell per tick
    capacity: f32 = 0.48, // sediment depth per water depth at unit grade
    pickup: f32 = 0.28,
    settling: f32 = 0.4,
    boundary: Boundary = Boundary.Open,
    thermal_steps: i64 = 0,
    talus: f32 = 0.7,     // maximum stable rise/run
    relaxation: f32 = 0.9,
}

struct Sample {
    direction: float2 = float2_0, // final downhill heading in world XZ
    rain: f64 = 0, // cumulative local rainfall
    runoff: f64 = 0, // cumulative outgoing depths
    water: f64 = 0,  // retained depth
    sediment: f64 = 0, // retained in suspension
    eroded: f64 = 0,
    deposited: f64 = 0,
}

// Totals are volumes. Rounding includes both bed updates and f32 storage.
struct Report {
    rain: f64 = 0,
    water_retained: f64 = 0,
    water_lost: f64 = 0,
    suspended: f64 = 0,
    sediment_lost: f64 = 0,
    eroded: f64 = 0,
    deposited: f64 = 0,
    rounding: f64 = 0,
    exchanged: i64 = 0, // transfers crossing a tile boundary
}

struct Transfer {
    target: i64 = -1, // -1 sink, -2 outlet
    water: f64 = 0,
    sediment: f64 = 0,
    change: f64 = 0, // bed exchange with suspension
}

struct Route {
    target: i64 = -1,
    grade: f64 = 0,
    drop: f64 = 0,
}

// Peak array payload per sample is 56 bytes of output, an 8 byte bed and
// 32 bytes of staged flux. The field and optional protection are caller-owned.
fn bytes(columns: i64, rows: i64) -> i64 {
    terrain::field_bytes(columns,rows)*24
}

fn valid(p: const Model&) -> bool {
    return p.steps >= 0 && p.steps <= 100000 && p.thermal_steps >= 0 && p.thermal_steps <= 100000
        && p.rain >= 0 && p.rain <= 100 && p.flow >= 0 && p.flow <= 1
        && p.capacity >= 0 && p.capacity <= 1 && p.pickup >= 0 && p.pickup <= 1
        && p.settling >= 0 && p.settling <= 1 && p.relaxation >= 0 && p.relaxation <= 1
        && p.talus >= 0 && is_finite(p.talus);
}

inline fn freedom(mask: const f32[:], i: i64) -> f64 {
    if mask.len == 0 { return 1; }
    return 1.0-mask[i];
}

struct Metric { along_x: f64, along_z: f64, diagonal: f64 }

fn metric(g: const terrain::Grid&) -> Metric {
    let dx: f64 = g.spacing.x;
    let dz: f64 = g.spacing.y;
    Metric { 1/dx,1/dz,1/sqrt(dx*dx+dz*dz) }
}

fn route(dist: const Metric&, bed: const f64[:], g: const terrain::Grid&, x: i64, z: i64, open: bool,
         thermal: bool, protection: const f32[:]) -> Route {
    let i = z*g.columns+x;
    var best = Route {};
    for b in max(z-1,0)..min(z+2,g.rows) {
        for a in max(x-1,0)..min(x+2,g.columns) {
            let j = b*g.columns+a;
            let drop = bed[i]-bed[j];
            if drop <= 0 || (thermal && freedom(protection,j) == 0) { continue; }
            let scale = if a == x { dist.along_z } else if b == z { dist.along_x } else { dist.diagonal };
            let grade = drop*scale;
            if grade > best.grade { best = Route { j,grade,drop }; }
        }
    }
    // A lower neighbor takes precedence over an outlet. Interior flats
    // retain water. An open edge with no lower neighbor drains off-map.
    if open && !thermal && best.target < 0 && (x == 0 || x+1 == g.columns || z == 0 || z+1 == g.rows) {
        best.target = -2;
    }
    return best;
}

fn heading(i: i64, target: i64, g: const terrain::Grid&) -> float2 {
    if target == -1 { return float2_0; }
    let x = i%g.columns;
    let z = i/g.columns;
    if target == -2 {
        let u: f32 = if x == 0 { -1 } else if x+1 == g.columns { 1 } else { 0 };
        let w: f32 = if z == 0 { -1 } else if z+1 == g.rows { 1 } else { 0 };
        return normalize(float2 { u,w });
    }
    let dx: f64 = (target%g.columns-x)*(g.spacing.x as f64);
    let dz: f64 = (target/g.columns-z)*(g.spacing.y as f64);
    let dist = sqrt(dx*dx+dz*dz);
    return float2 { (dx/dist) as f32,(dz/dist) as f32 };
}

fn hydraulic(sample: Sample&, p: const Model&, r: Route, free: f64, rain: f64) -> Transfer {
    sample.water += rain;
    let flow: f64 = if r.target == -1 { 0 } else { p.flow };
    let capacity = sample.water*flow*p.capacity*min(r.grade,1.0);
    var change: f64 = 0;
    if capacity > sample.sediment {
        // Never excavate through the next bed sample in a single step.
        change = -min((capacity-sample.sediment)*p.pickup,0.25*r.drop)*free;
        sample.eroded -= change;
    } else {
        change = (sample.sediment-capacity)*p.settling*free;
        sample.deposited += change;
    }
    sample.sediment -= change;
    let water = sample.water*flow;
    let load = sample.sediment*flow;
    sample.water -= water;
    sample.sediment -= load;
    sample.runoff += water;
    return Transfer { r.target,water,load,change };
}

// Move at most one ninth of the excess drop. Even when all eight
// neighbors feed a single sink, their contributions remain bounded.
fn relax(sample: Sample&, p: const Model&, r: Route, free: f64, mask: const f32[:]) -> Transfer {
    if r.target < 0 || r.grade <= p.talus { return Transfer {}; }
    let excess = r.drop*(1-p.talus/r.grade);
    let load = excess*p.relaxation*free*freedom(mask,r.target)/9;
    sample.eroded += load;
    return Transfer { r.target,0,load,-load };
}

fn solve(f: terrain::Field&, samples: Sample[>..]&, p: Model = Model {},
         protection: const f32[:] = [], tile_size: i64 = 0,
         max_bytes: i64 = 536870912) -> Report,const u8[:] {
    var report = Report {};
    if !terrain::valid(f) || !valid(p) || tile_size < 0 {
        return report,"invalid erosion field, model or tile size";
    }
    let g = f.grid;
    if bytes(g.columns,g.rows) > max_bytes { return report,"erosion exceeds byte budget"; }
    let n = f.heights.len;
    if protection.len != 0 && protection.len != n { return report,"expected one protection value per sample"; }
    for w in protection { if !(w >= 0 && w <= 1) { return report,"protection outside 0 to 1"; } }
    for h in f.heights { if !(abs(h) <= 1e20) { return report,"invalid erosion height"; } }
    var bed: f64[>..] = [];
    var flux: Transfer[>..] = [];
    bed.resize(n,0);
    flux.resize(n,Transfer {});
    for h,i in f.heights { bed[i] = h; }
    samples.clear();
    samples.resize(n,Sample {});
    let span = max(g.columns,g.rows);
    let side = if tile_size == 0 { span } else { min(span,tile_size) };
    let dist = metric(g);
    let open = p.boundary == Boundary.Open;
    for tick in p.steps+p.thermal_steps {
        let thermal = tick >= p.steps;
        let seed = mix_bits(p.seed+(tick as u32));
        // A tile reads only its interior and a one-cell halo from the
        // immutable bed. The flux array is the shared exchange buffer.
        for tz in (g.rows+side-1)/side {
            for tx in (g.columns+side-1)/side {
                let x0 = tx*side;
                let x1 = min(x0+side,g.columns);
                let z0 = tz*side;
                let z1 = min(z0+side,g.rows);
                for z in z0..z1 {
                    for x in x0..x1 {
                        let i = z*g.columns+x;
                        let r = route(dist,bed,g,x,z,open,thermal,protection);
                        let free = freedom(protection,i);
                        if thermal {
                            flux[i] = relax(samples[i],p,r,free,protection);
                        } else {
                            let rain = p.rain*(0.5+uniform(seed^(i as u32)));
                            samples[i].rain += rain;
                            flux[i] = hydraulic(samples[i],p,r,free,rain);
                        }
                        if side < span && (x == x0 || z == z0 || x+1 == x1 || z+1 == z1) {
                            let t .= flux[i];
                            if t.target >= 0 && (t.water > 0 || t.sediment > 0) {
                                let row = t.target/g.columns;
                                let col = t.target-row*g.columns;
                                if col < x0 || row < z0 || col >= x1 || row >= z1 { report.exchanged += 1; }
                            }
                        }
                    }
                }
            }
        }
        // Every tile has finished emitting. Apply deliveries in global
        // row order, including those whose target belongs to another tile.
        for t,i in flux {
            bed[i] += t.change;
            let j = t.target;
            if j == -2 {
                report.water_lost += t.water;
                report.sediment_lost += t.sediment;
            } else if j >= 0 && (t.water > 0 || t.sediment > 0) {
                if thermal {
                    bed[j] += t.sediment;
                    samples[j].deposited += t.sediment;
                } else {
                    samples[j].water += t.water;
                    samples[j].sediment += t.sediment;
                }
            }
        }
    }
    for h,i in bed {
        let y = h as f32;
        // A small transfer can round away on a high bed before conversion
        // to f32. Compare the stored change against this sample's net flux.
        let actual = (y as f64)-f.heights[i];
        report.rounding += actual-(samples[i].deposited-samples[i].eroded);
        f.heights[i] = y;
        bed[i] = y;
    }
    for &s,i in samples {
        let r = route(dist,bed,g,i%g.columns,i/g.columns,open,false,protection);
        s.direction = heading(i,r.target,g);
        report.rain += s.rain;
        report.water_retained += s.water;
        report.suspended += s.sediment;
        report.eroded += s.eroded;
        report.deposited += s.deposited;
    }
    let area = (g.spacing.x as f64)*g.spacing.y;
    report.rain *= area;
    report.water_retained *= area;
    report.water_lost *= area;
    report.suspended *= area;
    report.sediment_lost *= area;
    report.eroded *= area;
    report.deposited *= area;
    report.rounding *= area;
    return report,"";
}
