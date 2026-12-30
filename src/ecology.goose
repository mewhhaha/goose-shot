// Deterministic vegetation layers. Each attempt owns its stream. Same-layer
// conflicts consider all eligible lower IDs, limiting influence to one hop.
namespace ecology;
import .biome;
import .scatter;
import dictionary;

enum Layer { Tree, Rock, Deadwood, Shrub, Fern, Grass, Flower, Mushroom }

let ORDER = [Layer.Tree,Layer.Rock,Layer.Deadwood,Layer.Shrub,Layer.Fern,
             Layer.Grass,Layer.Flower,Layer.Mushroom];

struct Prototype {
    id: i64,                  // stable ID in the caller's asset library
    layer: Layer,
    weight: f32 = 1,
    biome: i64 = -1,         // -1 accepts all biomes
    clearance: f32 = 0,      // keep this ground radius free
    canopy: f32 = 0,         // horizontal shade radius
    shade: f32 = 1,
    lift: f32 = 0,           // vertical pivot offset, scaled with the asset
    align: f32 = 0,          // 0 upright, 1 aligned with the ground
}

struct Rule {
    layer: Layer,
    attempts: i64,           // fixed candidate budget across the parent field
    density: f32 = 1,
    spacing: f32 = 0,        // same-layer pivot separation
    cluster: i64 = 1,
    spread: f32 = 0,
    min_shade: f32 = 0,
    max_shade: f32 = 1,
    shade_response: f32 = 0, // -1 suppresses in shade, 1 requires shade
    near_wood: f32 = 0,      // if positive, require deadwood within this distance
    max_slope: f32 = 90,
    min_scale: f32 = 1,
    max_scale: f32 = 1,
}

struct Zone { a: float2, b: float2, radius: f32 } // world-space capsule

struct Edit {
    id: i64,                 // existing placement ID or a new hand-placed ID
    prototype: i64 = -1,     // -1 removes the procedural placement
    transform: Transform = Transform {},
}

struct Placement {
    id: i64,
    prototype: i64,
    layer: Layer,
    transform: Transform,
    shade: f32,
    authored: bool = false,
}

struct Counts {
    attempted: i64 = 0,
    placed: i64 = 0,        // procedural placements
    authored: i64 = 0,
    edited: i64 = 0,
    masked: i64 = 0,
    excluded: i64 = 0,
    steep: i64 = 0,
    crowded: i64 = 0,
    light: i64 = 0,
    unsupported: i64 = 0,
    sparse: i64 = 0,        // density trial
}

root struct Patch {
    placements: Placement[>..] = [],
    stats: Counts[>..] = [],
}

fn slot(layer: Layer) -> i64 {
    for k,i in ORDER { if k == layer { return i; } }
    return -1;
}

fn counts(p: const Patch&, layer: Layer) -> Counts {
    if p.stats.len != ORDER.len { return Counts {}; }
    return p.stats[slot(layer)];
}

struct Key { x: i64, z: i64 }

fn hash(k: Key) -> u64 { hash_combine(::hash(k.x),::hash(k.z)) }

struct Plant {
    point: float2, layer: Layer, radius: f32, canopy: f32, shade: f32, next: i64 = -1,
}

root struct Index {
    step: f64 = 1,
    heads: dictionary<Key,i64> = dictionary<Key,i64> {},
    plants: Plant[>..] = [],
}

struct Neighborhood { shade: f32 = 0, blocked: bool = false, support: bool = false }

fn key(pt: float2, step: f64) -> Key {
    Key { floor(pt.x/step) as i64,floor(pt.y/step) as i64 }
}

fn add(index: Index&, var p: Plant) {
    let head .= index.heads.get_or_insert(key(p.point,index.step),-1);
    p.next = head;
    head = index.plants.len;
    index.plants.push(p);
}

fn nearby(index: Index&, p: Plant, rule: const Rule&) -> Neighborhood {
    var result = Neighborhood { support: rule.near_wood == 0 };
    let cell = key(p.point,index.step);
    var sun: f64 = 1;
    for z in -1..2 {
        for x in -1..2 {
            let head = index.heads.get(Key { cell.x+x,cell.z+z });
            if !head { continue; }
            var i: i64 = head;
            while i >= 0 {
                let other = index.plants[i];
                let d = length_sq(p.point-other.point);
                var limit = p.radius+other.radius;
                if p.layer == other.layer { limit = max(limit,rule.spacing); }
                if d < limit*limit { return Neighborhood { blocked: true }; }
                if d < other.canopy*other.canopy {
                    sun *= 1-other.shade*(1-d/(other.canopy*other.canopy));
                }
                if other.layer == Layer.Deadwood && d <= rule.near_wood*rule.near_wood {
                    result.support = true;
                }
                i = other.next;
            }
        }
    }
    result.shade = (1-sun) as f32;
    return result;
}

fn location(t: Transform) -> float2 { float2 { t.translation.x,t.translation.z } }

fn plant(p: Prototype, t: Transform) -> Plant {
    Plant { location(t),p.layer,p.clearance*t.scale.x,p.canopy*t.scale.x,p.shade }
}

fn banned(zones: const Zone[:], p: Plant) -> bool {
    for zone in zones {
        let ab = zone.b-zone.a;
        let l2 = length_sq(ab);
        let t: f32 = if l2 > 0 { clamp(dot(p.point-zone.a,ab)/l2,0.0,1.0) } else { 0 };
        let reach = p.radius+zone.radius;
        if length_sq(p.point-(zone.a+ab*t)) <= reach*reach { return true; }
    }
    return false;
}

struct Region { lo: float2, hi: float2, outer_x: bool, outer_z: bool }

fn region(g: terrain::Grid, t: biome::Tile) -> Region {
    let end_x = t.column+t.columns-1;
    let end_z = t.row+t.rows-1;
    let a = float2 { terrain::coordinate(g.origin.x,g.spacing.x,t.column),
                     terrain::coordinate(g.origin.z,g.spacing.y,t.row) };
    let b = float2 { terrain::coordinate(g.origin.x,g.spacing.x,end_x),
                     terrain::coordinate(g.origin.z,g.spacing.y,end_z) };
    return Region { a,b,end_x+1 == g.columns,end_z+1 == g.rows };
}

fn owns(r: Region, q: float2) -> bool {
    return q.x >= r.lo.x && q.y >= r.lo.y && (q.x < r.hi.x || (r.outer_x && q.x == r.hi.x))
        && (q.y < r.hi.y || (r.outer_z && q.y == r.hi.y));
}

fn within(r: Region, q: float2, halo: f32) -> bool {
    return q.x >= r.lo.x-halo && q.x <= r.hi.x+halo && q.y >= r.lo.y-halo && q.y <= r.hi.y+halo;
}

fn lookup(protos: const Prototype[:], id: i64) -> i64 {
    for p,i in protos { if p.id == id { return i; } }
    return -1;
}

fn extent(x: float2) -> bool { abs(x.x) <= 1e8 && abs(x.y) <= 1e8 }

fn validate(f: const terrain::Field&, a: const biome::Atlas&, protos: const Prototype[:],
            rules: const Rule[:], zones: const Zone[:], edits: const Edit[:],
            tile: biome::Tile, budget: i64) -> f32,const u8[:] {
    if !terrain::valid(f) || a.grid != f.grid || !biome::valid(a,tile) || a.inputs.len != f.heights.len
        || a.entries.len > 16 || a.weights.len != a.inputs.len*a.entries.len {
        return 0,"expected matching terrain, biome and tile";
    }
    let g = f.grid;
    let domain = region(g,biome::Tile { 0,0,g.columns,g.rows });
    if !extent(domain.lo) || !extent(domain.hi) || rules.len > 8 || protos.len > 256 || budget < 0 {
        return 0,"invalid ecology domain or budget";
    }
    var scale: f32 = 1;
    var reach: f32 = 0.125;
    var attempts = 0;
    for rule,i in rules {
        if rule.attempts < 0 || rule.attempts > 1000000 || !biome::unit_range(rule.density)
            || !(rule.spacing >= 0 && rule.spacing <= 1e5) || rule.cluster < 1 || rule.cluster > 64
            || (rule.cluster > 1 && rule.spread == 0) || !(rule.spread >= 0 && rule.spread <= 1e5) || !(rule.near_wood >= 0 && rule.near_wood <= 1e5)
            || !(rule.min_shade >= 0 && rule.min_shade <= rule.max_shade && rule.max_shade <= 1)
            || !(abs(rule.shade_response) <= 1 && rule.max_slope >= 0 && rule.max_slope <= 90)
            || !(rule.min_scale > 0 && rule.min_scale <= rule.max_scale && rule.max_scale <= 100) {
            return 0,"invalid ecology rule";
        }
        for earlier in rules[..i] { if rule.layer == earlier.layer { return 0,"duplicate ecology layer"; } }
        var found = false;
        for p in protos { if p.layer == rule.layer && p.weight > 0 { found = true; break; } }
        if !found { return 0,"ecology layer has no weighted prototype"; }
        attempts += rule.attempts;
        scale = max(scale,rule.max_scale);
        reach = max(reach,max(rule.spacing,rule.near_wood));
    }
    if attempts > budget { return 0,"ecology exceeds attempt budget"; }
    for z in zones {
        if !extent(z.a) || !extent(z.b) || !(z.radius >= 0 && z.radius <= 1e6) {
            return 0,"invalid ecology exclusion";
        }
    }
    var ids = dictionary<i64,bool> {};
    for e in edits {
        if e.id <= 0 || !ids.insert(e.id,true) { return 0,"invalid or duplicate ecology edit ID"; }
        if e.prototype == -1 { continue; }
        let t = e.transform;
        if lookup(protos,e.prototype) < 0 || !mesh_finite(t.translation) || !owns(domain,location(t))
            || !(abs(length_sq(t.rotation)-1) < 0.0001 && t.scale.x > 0 && t.scale.x <= 100)
            || t.scale.x != t.scale.y || t.scale.x != t.scale.z { return 0,"invalid authored placement"; }
        scale = max(scale,t.scale.x);
    }
    for p,i in protos {
        if p.id < 0 || lookup(protos[..i],p.id) >= 0 || p.biome < -1 || p.biome >= a.entries.len
            || !(p.weight >= 0 && p.weight <= 1e6 && p.clearance >= 0 && p.clearance <= 1e4)
            || !(p.canopy >= 0 && p.canopy <= 1e4 && abs(p.lift) <= 1e5)
            || !biome::unit_range(p.shade) || !biome::unit_range(p.align) {
            return 0,"invalid or duplicate ecology prototype";
        }
        reach = max(reach,scale*max(p.clearance*2,p.canopy));
    }
    return reach,"";
}

enum Decision { Placed, Edited, Masked, Excluded, Steep, Crowded, Light, Unsupported, Sparse }

fn record(s: Counts&, why: Decision) {
    s.attempted += 1;
    match why {
        Placed => { s.placed += 1; },
        Edited => { s.edited += 1; },
        Masked => { s.masked += 1; },
        Excluded => { s.excluded += 1; },
        Steep => { s.steep += 1; },
        Crowded => { s.crowded += 1; },
        Light => { s.light += 1; },
        Unsupported => { s.unsupported += 1; },
        Sparse => { s.sparse += 1; },
    }
}

fn exclusion(a: const biome::Atlas&, pt: float2) -> f32 {
    let g = a.grid;
    let x,u = terrain::cell(pt.x,g.origin.x,g.spacing.x,g.columns);
    let z,v0 = terrain::cell(pt.y,g.origin.z,g.spacing.y,g.rows);
    if x < 0 || z < 0 { return 1; }
    let i = z*g.columns+x;
    let j = i+g.columns;
    let top = lerp(a.inputs[i].exclusion,a.inputs[i+1].exclusion,u);
    let bottom = lerp(a.inputs[j].exclusion,a.inputs[j+1].exclusion,u);
    return lerp(top,bottom,v0);
}

fn weight(a: const biome::Atlas&, p: Prototype, pt: float2) -> f32 {
    if p.biome < 0 { return p.weight; }
    let w,valid = biome::sample(a,pt,p.biome);
    return w*p.weight;
}

fn select(a: const biome::Atlas&, pool: const Prototype[:], pt: float2, rng0: rng&) -> i64 {
    var total: f64 = 0;
    var masked: f64 = 0;
    for p in pool {
        total += p.weight;
        masked += weight(a,p,pt);
    }
    if masked <= 0 || rand_f32(rng0)*total >= masked { return -1; }
    var pick = rand_f32(rng0)*masked;
    for p,i in pool {
        pick -= weight(a,p,pt);
        if pick < 0 { return i; }
    }
    return -1;
}

// Eligible lower IDs reserve their spacing even when another neighbor
// wins against them. This avoids chains of changes across distant tiles.
fn attempt(out: Patch&, accepted: Plant[>..]&, previous: Index&, current: Index&,
           f: const terrain::Field&, a: const biome::Atlas&, pool: const Prototype[:],
           zones: const Zone[:], rule: Rule, id: i64, point: float2, r: rng&,
           emit: bool, keep: bool) -> Decision {
    let i = select(a,pool,point,r);
    if i < 0 { return Decision.Masked; }
    let proto = pool[i];
    let no_growth = exclusion(a,point);
    if rand_f32(r) < no_growth { return Decision.Excluded; }
    let ground,ok = terrain::sample(f,point);
    if !ok || ground.slope*57.29578 > rule.max_slope { return Decision.Steep; }
    let up = mesh_unit(lerp(v(0,1,0),ground.normal,proto.align),v(0,1,0));
    let pose = scatter::Plan { min_scale: rule.min_scale, max_scale: rule.max_scale };
    var t = scatter::pose(v(point.x,ground.height,point.y),up,pose,r);
    t.translation.y += proto.lift*t.scale.x;
    let p = plant(proto,t);
    if banned(zones,p) { return Decision.Excluded; }
    let env = nearby(previous,p,rule);
    if env.blocked { return Decision.Crowded; }
    if !env.support { return Decision.Unsupported; }
    if env.shade < rule.min_shade || env.shade > rule.max_shade { return Decision.Light; }
    let factor = if rule.shade_response > 0 { 1-rule.shade_response*(1-env.shade) }
                 else { 1+rule.shade_response*env.shade };
    if rand_f32(r) >= rule.density*factor { return Decision.Sparse; }
    if current.step > 0 {
        let blocked = nearby(current,p,rule).blocked;
        add(current,p);
        if blocked { return Decision.Crowded; }
    }
    if keep { accepted.push(p); }
    if emit { out.placements.push(Placement { id,proto.id,proto.layer,t,env.shade }); }
    return Decision.Placed;
}

// Stratified cluster centres. The last row has its own area proportional
// to its number of cells, so no cells are silently dropped at a boundary.
fn layer(out: Patch&, previous: Index&, edited: dictionary<i64,bool>&,
         f: const terrain::Field&, a: const biome::Atlas&, pool: const Prototype[:],
         rule: Rule, zones: const Zone[:], seed: u64, world: Region, target: Region,
         halo: f32) {
    if rule.attempts == 0 { return; }
    let layer_id = slot(rule.layer);
    let stream = hash_combine(::hash(seed),::hash(layer_id));
    let groups = (rule.attempts+rule.cluster-1)/rule.cluster;
    let cols = max(1,floor(sqrt(groups as f64)) as i64);
    let rows = (groups+cols-1)/cols;
    let extent = world.hi-world.lo;
    let margin = halo+(previous.step as f32);
    let search = margin+rule.spread;
    var spatial = rule.spacing;
    for p in pool { spatial = max(spatial,2*p.clearance*rule.max_scale); }
    var current = Index { step: if spatial > 0 { max(0.125,spatial) } else { 0 } };
    var accepted: Plant[>..] = [];
    for row in rows {
        let start = row*cols;
        let width = min(cols,groups-start);
        let z0: f32 = world.lo.y+extent.y*start/groups;
        let dz: f32 = extent.y*width/groups;
        if z0+dz < target.lo.y-search || z0 > target.hi.y+search { continue; }
        for col in width {
            let group = start+col;
            let x0: f32 = world.lo.x+extent.x*col/width;
            let dx: f32 = extent.x/width;
            if x0+dx < target.lo.x-search || x0 > target.hi.x+search { continue; }
            var rnd = rng { hash_combine(stream,::hash(group)) };
            let center = float2 { clamp(x0+dx*rand_f32(rnd),world.lo.x,world.hi.x),
                                  clamp(z0+dz*rand_f32(rnd),world.lo.y,world.hi.y) };
            let lo = center-world.lo;
            let hi = world.hi-center;
            let reach = min(rule.spread,min(min(lo.x,lo.y),min(hi.x,hi.y)));
            for j in rule.cluster {
                let seq = group*rule.cluster+j;
                if seq >= rule.attempts { break; }
                let id = 1000000*layer_id+seq+1;
                var r = rng { hash_combine(stream,::hash(id+10000000)) };
                var pt = center;
                if j != 0 {
                    let phi = 6.2831853*rand_f32(r);
                    pt += float2 { trig::cos(phi),trig::sin(phi) }*(sqrt(rand_f32(r))*reach);
                }
                if !within(target,pt,margin) { continue; }
                let own = owns(target,pt);
                var reason = Decision.Edited;
                if !edited.contains(id) {
                    reason = attempt(out,accepted,previous,current,f,a,pool,zones,rule,id,pt,r,
                                     own,halo > 0 && within(target,pt,halo));
                }
                if own { record(out.stats[layer_id],reason); }
            }
        }
    }
    for p in accepted { add(previous,p); }
}

// A tile owns its low edges and the outer boundary of the parent field.
// Earlier layers build a halo for later ones. Each additional layer needs
// one neighbor radius for its own competition and one for its environment.
fn generate(out: Patch&, f: const terrain::Field&, a: const biome::Atlas&,
            prototypes: const Prototype[:], rules: const Rule[:], seed: u64 = 1,
            zones: const Zone[:] = [], edits: const Edit[:] = [],
            tile: biome::Tile = biome::Tile { 0,0,0,0 },
            max_attempts: i64 = 1000000) -> const u8[:] {
    let g = f.grid;
    let entire = biome::Tile { 0,0,g.columns,g.rows };
    let request = if (tile == biome::Tile { 0,0,0,0 }) { entire } else { tile };
    let reach,err = validate(f,a,prototypes,rules,zones,edits,request,max_attempts);
    if err != "" { return err; }
    let world = region(g,entire);
    let target = region(g,request);
    out.placements.clear();
    out.stats.clear();
    out.stats.resize(ORDER.len,Counts {});
    var previous = Index { step: reach };
    var edited = dictionary<i64,bool> {};
    for e in edits {
        edited.insert(e.id,true);
        if e.prototype == -1 { continue; }
        let proto = prototypes[lookup(prototypes,e.prototype)];
        add(previous,plant(proto,e.transform));
        if owns(target,location(e.transform)) {
            out.placements.push(Placement { e.id,e.prototype,proto.layer,e.transform,0,true });
            out.stats[slot(proto.layer)].authored += 1;
        }
    }
    var remaining = rules.len;
    for k in ORDER {
        for rule in rules {
            if k != rule.layer { continue; }
            remaining -= 1;
            var pool: Prototype[>..] = [];
            for p in prototypes { if p.layer == k { pool.push(p); } }
            layer(out,previous,edited,f,a,pool,rule,zones,seed,world,target,2*reach*remaining);
        }
    }
    return "";
}

// Several parts can share a prototype ID, for example bark and foliage.
// Check every reference before appending any instance.
struct Binding { prototype: i64, mesh: i32, material: i32 }

fn instantiate(s: Scene&, patch: const Patch&, bindings: const Binding[:]) -> i64,const u8[:] {
    // Link each prototype's parts in input order once, so each placement
    // visits only its own bark, foliage or other component meshes.
    var heads = dictionary<i64,i64> {};
    var next: i64[>..] = [];
    next.resize(bindings.len,-1);
    for reverse in bindings.len {
        let i = bindings.len-1-reverse;
        let b = bindings[i];
        if b.mesh < 0 || b.mesh >= s.meshes.len || b.material < 0 || b.material >= s.materials.len {
            return 0,"invalid ecology binding";
        }
        let head .= heads.get_or_insert(b.prototype,-1);
        next[i] = head;
        head = i;
    }
    for p in patch.placements {
        if !heads.contains(p.prototype) { return 0,"unbound ecology prototype"; }
    }
    let first = s.instances.len;
    for p in patch.placements {
        let head = heads.get(p.prototype);
        if !head { continue; }
        var i: i64 = head;
        while i >= 0 {
            let b = bindings[i];
            instance(s,b.mesh,p.transform,b.material);
            i = next[i];
        }
    }
    return s.instances.len-first,"";
}
