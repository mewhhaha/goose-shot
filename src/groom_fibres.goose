namespace groom;
import .groom_drive;

fn safe_path(d: const Driver&, path: const float3[:], radius: f32) -> bool {
    for p,i in path {
        if !mesh_finite(p) { return false; }
        if i > 0 && (length_sq(p-path[i-1]) <= 1e-16 || gap(d,path[i-1],p) < radius) { return false; }
    }
    true
}

fn oriented(d: const Driver&, g: Guide, i: i64) -> Guide {
    let q = d.roots[i].rotation;
    Guide { g.first,g.count,g.seed,rotate(q,g.axis),rotate(q,g.side) }
}

// Each child is constrained by its own line segments, using the full
// base radius even at its tip. Shrink the deviation toward the guide as
// needed. This also handles shortened strands cutting across a bend.
fn fibres(m: Mesh&, s: const State&, d: Driver&, style: Style = Style {}) -> bool {
    d.tightened = 0;
    if !d.posed || !s.driven || d.revision != s.revision || d.sample_time != s.sample_time ||
       d.tick != s.tick || d.roots.len != s.guides.len ||
       !valid_style(m,s,style) || d.dynamics != s.settings || d.cached_dynamics != d.dynamics ||
       d.volume != d.cached_volume { return false; }
    var path: float3[>..] = [];
    // Preflight all centre lines before modifying an existing mesh.
    for &g in s.guides {
        path.clear();
        for &k in s.knots[g.first..g.first+g.count] { path.push(k.point); }
        if !safe_path(d,path[..],style.radius) { return false; }
    }
    let ring = mesh_circle(style.sides);
    var frames: Section[>..] = [];
    for guide,i in s.guides {
        let g = oriented(d,guide,i);
        sections(frames,g,s.knots[g.first..g.first+g.count]);
        for id in style.children {
            var r = rng { hash_combine(::hash(g.seed),::hash(id)) };
            let pigment = rand_f32(r);
            child(path,frames,style,id,r);
            if id > 0 && !safe_path(d,path[..],style.radius) {
                d.tightened++;
                for pass in 6 {
                    for &p,k in path {
                        let base = frames[k].center;
                        p = if pass == 5 { base } else { lerp(base,p,0.5) };
                    }
                    if pass == 5 || safe_path(d,path[..],style.radius) { break; }
                }
            }
            tube(m,path[..],frames[..],g,style,pigment,ring[..]);
        }
    }
    true
}

fn bytes(s: const State&, d: const Driver&, m: const Motion&) -> i64 {
    bytes_of(s.guides[..]).len + bytes_of(s.knots[..]).len +
    bytes_of(m.roots[..]).len + bytes_of(m.colliders[..]).len +
    bytes_of(m.times[..]).len + bytes_of(m.frames[..]).len +
    bytes_of(d.previous[..]).len + bytes_of(d.frames[..]).len + bytes_of(d.roots[..]).len +
    bytes_of(d.bodies[..]).len + bytes_of(d.points[..]).len + bytes_of(d.base[..]).len +
    bytes_of(d.links[..]).len + bytes_of(d.changes[..]).len
}
