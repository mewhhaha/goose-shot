namespace garment;
import .garment_sweep;
import .garment_driver;
import .accel;

struct Filter { group: u32 = 1, mask: u32 = 0xffffffff }
struct ContactSettings {
    thickness: f32 = 0.003,       // minimum centre-surface gap, metres
    friction: f32 = 0.24,
    iterations: i64 = 6,
    max_contacts: i64 = 65536,
    max_candidates: i64 = 524288,
    enabled: bool = true,
}
struct Statistics {
    candidates: i64 = 0,
    vertex_faces: i64 = 0,
    edge_pairs: i64 = 0,
    crossings: i64 = 0,
    overflow: i64 = 0,
    exhausted: i64 = 0,
    truncated: bool = false,
    residual: f32 = 0,
}
struct Branch { box: Bounds, skip: i64, first: i64, count: i64 }
root struct Contacts {
    settings: ContactSettings = ContactSettings {},
    stats: Statistics = Statistics {},
    groups: Filter[>..] = [],
    roots: i32[>..] = [],
    starts: i64[>..] = [],
    neighbors: i32[>..] = [],
    swept: Bounds[>..] = [],
    nodes: Branch[>..] = [],
    parts: Primitive[>..] = [],
    pairs: Constraint[>..] = [],
    signature: u64 = 0,
}

fn contact_bytes(c: const Contacts&) -> i64 {
    bytes_of(c.groups[..]).len + bytes_of(c.roots[..]).len + bytes_of(c.starts[..]).len +
    bytes_of(c.neighbors[..]).len + bytes_of(c.swept[..]).len + bytes_of(c.nodes[..]).len +
    bytes_of(c.parts[..]).len + bytes_of(c.pairs[..]).len
}

fn valid_settings(p: ContactSettings) -> bool {
    mesh_positive(p.thickness) && is_finite(p.friction) && p.friction >= 0 &&
    p.iterations > 0 && p.iterations <= 128 && p.max_contacts > 0 && p.max_contacts <= 4194304 &&
    p.max_candidates > 0 && p.max_candidates <= 2147483647
}

fn contact_signature(s: const State&) -> u64 {
    hash_combine(s.signature,::hash(bytes_of(s.stitches[..])))
}

fn same_filter(a: Filter, b: Filter) -> bool { a.group == b.group && a.mask == b.mask }

// Assign groups by render vertex. Welded copies and all vertices in a
// connected panel share a filter. Seams retain their physical freedom but
// act as joined vertices when excluding the local one-ring neighborhood.
fn configure(c: Contacts&, s: const State&, settings: ContactSettings = ContactSettings {},
             filters: const Filter[:] = []) -> Report {
    let n = s.particles.len;
    if s.tick < 0 || !valid_settings(settings) || (filters.len > 0 && filters.len != s.indices.len) {
        return Report { Status.BadContact };
    }
    var groups: Filter[>..] = [];
    groups.resize(n,Filter {});
    if filters.len > 0 {
        for id,i in s.indices { groups[id] = filters[i]; }
        for id,i in s.indices {
            if !same_filter(groups[id],filters[i]) { return Report { Status.BadContact,i }; }
        }
        for &e,i in s.edges {
            if !same_filter(groups[e.a],groups[e.b]) { return Report { status:Status.BadContact,edge:i }; }
        }
    }
    c.settings = settings;
    c.stats = Statistics {};
    c.groups.clear();
    c.groups.append(groups);
    c.roots.clear();
    for i in n { c.roots.push(i as i32); }
    for &seam in s.stitches {
        let a = root_id(c.roots[..],seam.a);
        let b = root_id(c.roots[..],seam.b);
        c.roots[max(a,b)] = min(a,b);
    }
    for i in n { c.roots[i] = root_id(c.roots[..],i as i32); }
    c.starts.clear();
    c.starts.resize(n+1,0);
    for &e in s.edges {
        c.starts[c.roots[e.a]+1]++;
        c.starts[c.roots[e.b]+1]++;
    }
    var counts: i64[>..] = [];
    for i in n { c.starts[i+1] += c.starts[i]; counts.push(c.starts[i]); }
    c.neighbors.resize(s.edges.len*2,0);
    for &e in s.edges {
        let a = c.roots[e.a];
        let b = c.roots[e.b];
        c.neighbors[counts[a]] = b;
        c.neighbors[counts[b]] = a;
        counts[a]++;
        counts[b]++;
    }
    c.swept.resize(n,Bounds {});
    c.nodes.clear();
    c.parts.clear();
    c.pairs.clear();
    c.signature = contact_signature(s);
    Report {}
}

inline fn adjacent(c: const Contacts&, x: i32, y: i32) -> bool {
    let a = c.roots[x];
    let b = c.roots[y];
    if a == b { return true; }
    for i in c.starts[a]..c.starts[a+1] { if c.neighbors[i] == b { return true; } }
    false
}

inline fn overlap(a: const Bounds&, b: const Bounds&) -> bool {
    a.lo.x <= b.hi.x && a.hi.x >= b.lo.x && a.lo.y <= b.hi.y && a.hi.y >= b.lo.y &&
    a.lo.z <= b.hi.z && a.hi.z >= b.lo.z
}

// Reuse the renderer's deterministic BVH partitioner for swept boxes.
// The leaf range indexes primitives directly, with no mesh expansion.
recursive fn branch(nodes: Branch[>..]&, parts: Primitive[:], first: i64, depth: i64) {
    var box = parts[0].box;
    var centers = Bounds { parts[0].center,parts[0].center };
    for &p in parts[1..] {
        include_box(box,p.box);
        centers.lo = min3(centers.lo,p.center);
        centers.hi = max3(centers.hi,p.center);
    }
    let at = nodes.len;
    nodes.push(Branch { box,0,first,parts.len });
    if parts.len > 6 && depth < 48 {
        var cut = partition(parts,box,centers);
        if cut <= 0 || cut >= parts.len { cut = parts.len/2; }
        nodes[at].count = 0;
        branch(nodes,parts[..cut],first,depth+1);
        branch(nodes,parts[cut..],first+cut,depth+1);
    }
    nodes[at].skip = nodes.len;
}

fn consider_pair(c: Contacts&, s: const State&, ids: i32[4], vertex: bool) {
    let a = c.groups[ids[0]];
    let b = c.groups[ids[2]];
    if (a.mask & b.group) == 0 || (b.mask & a.group) == 0 { return; }
    if vertex {
        if adjacent(c,ids[0],ids[1]) || adjacent(c,ids[0],ids[2]) || adjacent(c,ids[0],ids[3]) { return; }
    } else {
        if adjacent(c,ids[0],ids[2]) || adjacent(c,ids[0],ids[3]) ||
           adjacent(c,ids[1],ids[2]) || adjacent(c,ids[1],ids[3]) { return; }
    }
    if c.stats.candidates == c.settings.max_candidates {
        c.stats.truncated = true;
        c.stats.overflow++;
        return;
    }
    c.stats.candidates++;
    var old: float3[4] = [float3_0;4];
    var target = old;
    for id,i in ids { old[i] = s.current[id]; target[i] = s.work[id]; }
    let hit = swept(old,target,vertex,c.settings.thickness);
    if hit.exhausted { c.stats.exhausted++; return; }
    if !hit.touching { return; }
    if vertex { c.stats.vertex_faces++; } else { c.stats.edge_pairs++; }
    if hit.crossed { c.stats.crossings++; }
    if c.pairs.len == c.settings.max_contacts { c.stats.overflow++; return; }
    c.pairs.push(Constraint { ids,hit.mix,hit.normal,hit.crossed });
}

fn scan(c: Contacts&, s: const State&, vertex: bool) {
    c.parts.clear();
    c.nodes.clear();
    if vertex {
        for f,i in s.faces {
            let b = combine(c.swept[f.x],combine(c.swept[f.y],c.swept[f.z]));
            c.parts.push(Primitive { b,(b.lo+b.hi)*0.5,i as i32 });
        }
    } else {
        for &e,i in s.edges {
            let b = combine(c.swept[e.a],c.swept[e.b]);
            c.parts.push(Primitive { b,(b.lo+b.hi)*0.5,i as i32 });
        }
    }
    branch(c.nodes,c.parts[..],0,0);
    let margin = float3_1*c.settings.thickness;
    let count = if vertex { s.particles.len } else { s.edges.len };
    for i in count {
        let bounds = if vertex { c.swept[i] } else { combine(c.swept[s.edges[i].a],c.swept[s.edges[i].b]) };
        let query = Bounds { bounds.lo-margin,bounds.hi+margin };
        var cursor: i64 = 0;
        while cursor < c.nodes.len {
            let node = c.nodes[cursor];
            if !overlap(query,node.box) { cursor = node.skip; continue; }
            cursor++;
            for j in node.first..node.first+node.count {
                let part = c.parts[j];
                if (!vertex && part.id <= i) || !overlap(query,part.box) { continue; }
                if vertex {
                    let f = s.faces[part.id];
                    consider_pair(c,s,[i as i32,f.x,f.y,f.z],true);
                } else {
                    let e = s.edges[i];
                    let other = s.edges[part.id];
                    consider_pair(c,s,[e.a,e.b,other.a,other.b],false);
                }
                if c.stats.truncated { return; }
            }
        }
    }
}

fn resolve(s: State&, c: Contacts&) -> Report {
    c.stats = Statistics {};
    c.pairs.clear();
    if !c.settings.enabled { return Report {}; }
    if s.tick < 0 || !valid_settings(c.settings) || c.swept.len != s.particles.len ||
       c.signature != contact_signature(s) { return Report { Status.BadContact }; }
    for p,i in s.work {
        if !mesh_finite(p) { return Report { Status.Unstable,i }; }
        c.swept[i] = Bounds { min3(s.current[i],p),max3(s.current[i],p) };
    }
    scan(c,s,true);
    if !c.stats.truncated { scan(c,s,false); }
    if c.stats.overflow > 0 || c.stats.exhausted > 0 { return Report { Status.ContactLimit }; }
    if c.pairs.len == 0 { return Report {}; }
    let thickness = c.settings.thickness;
    let time: f32 = (s.tick+1)*1.0/s.settings.hz;
    for pass in c.settings.iterations {
        for i in c.pairs.len {
            let j = if (pass+s.tick)%2 == 0 { i } else { c.pairs.len-1-i };
            separate(s,c.pairs[j],thickness,c.settings.friction);
        }
        // Keep finished hard seams together even if contact loads one
        // panel more heavily than its opposite boundary.
        for &link in s.stitches {
            if time >= link.close_time && link.strength == 1 {
                project(s.work[..],s.particles[..],link.a,link.b,0,1);
            }
        }
    }
    for &hit in c.pairs {
        let d = dot(hit.normal,constraint_gap(s.work[..],hit));
        c.stats.residual = max(c.stats.residual,thickness-d);
    }
    Report {}
}

// Free cloth with optional self-contact and layer contact. Custom drivers
// may instead call resolve() on their predicted positions before commit().
fn step(s: State&, c: Contacts&) -> Report {
    if !c.settings.enabled { c.stats = Statistics {}; c.pairs.clear(); return step(s); }
    if s.tick < 0 { return Report { Status.BadMesh }; }
    predict(s);
    for pass in s.settings.iterations { relax(s,pass); }
    let result = resolve(s,c);
    if result.status != Status.Ok { return result; }
    commit(s)
}

// Keep hard pins immovable and apply layer contacts after body and fabric
// prediction. The initial pose sets sidedness without sweeping from an old
// animation. Reject incomplete scans before committing either state.
fn drive(s: State&, d: Driver&, c: Contacts&, r: const rig::Skeleton&, support: const Mesh&,
         initial: bool = false) -> Report {
    c.stats = Statistics {};
    c.pairs.clear();
    if !c.settings.enabled { return drive(s,d,r,support,initial); }
    if c.signature != contact_signature(s) || c.swept.len != s.particles.len ||
       !valid_settings(c.settings) { return Report { Status.BadContact }; }
    let prepared = driven_prediction(s,d,r,support,initial);
    if prepared.status != Status.Ok { return prepared; }
    if !initial {
        let result = resolve(s,c);
        if result.status != Status.Ok { return result; }
    }
    accept(s,d,initial)
}

fn drive(s: State&, d: Driver&, c: Contacts&, r: const rig::Skeleton&, initial: bool = false) -> Report {
    var support = Mesh {};
    drive(s,d,c,r,support,initial)
}
