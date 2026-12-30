namespace clay;
import .clay_io;
import .weights;
import .solidify;
import dictionary;

fn closed(m: const Mesh&, ids: i32[>..]&, points: shell::Point[>..]&) -> bool {
    if m.faces.len == 0 || m.faces.len > 1<<29 || asset::check_mesh(m,asset::whole_mesh(m)) != "" {
        return false;
    }
    points.resize(m.positions.len,shell::Point {});
    if shell::topology(m,ids,points) != "" { return false; }
    for &p in points { if p.next >= 0 { return false; } }
    return true;
}

fn side(a: i32, b: i32) -> i64 { ((min(a,b) as i64)<<32) | max(a,b) }

// Signed distance to a coherently oriented solid. At edge and corner hits,
// angle-weighted pseudo-normals give the same sign from either incident face.
fn from_mesh(s: Session&, m: const Mesh&, g: Grid, max_bytes: i64 = 268435456) -> const u8[:] {
    let p,ok = plan(g);
    if !ok || p.bytes > max_bytes { return "invalid or over-budget clay volume"; }
    var ids: i32[>..] = [];
    var points: shell::Point[>..] = [];
    if !closed(m,ids,points) { return "clay needs a closed, consistently wound manifold mesh"; }
    var scale: f64 = 0;
    for q in m.positions {
        if q.x <= g.lo.x || q.x >= g.hi.x || q.y <= g.lo.y || q.y >= g.hi.y || q.z <= g.lo.z || q.z >= g.hi.z {
            return "mesh outside clay grid";
        }
        scale = max(scale,max(abs(q.x),max(abs(q.y),abs(q.z))) as f64);
    }
    var world = World {};
    for vtx in m.positions {
        let q = shell::wide(vtx)/scale;
        world.vertices.push(Vertex { v(q.x as f32,q.y as f32,q.z as f32),float3_0,float2_0 });
    }
    var volume: f64 = 0;
    let origin = shell::wide(m.positions[0]);
    var edges = dictionary<i64,double3> {};
    var normals: double3[>..] = [];
    for f,i in m.faces {
        world.facets.push(Facet { f,0,i as i32,float3_0 });
        let a = shell::wide(m.positions[f.x]);
        let b = shell::wide(m.positions[f.y]);
        let c = shell::wide(m.positions[f.z]);
        let n = cross(b-a,c-a);
        let unit = normalize(n);
        volume += dot(a-origin,n);
        normals.push(unit);
        let corners = [ids[f.x],ids[f.y],ids[f.z]];
        for j in 3 {
            let sum .= get_or_insert(edges,side(corners[j],corners[(j+1)%3]),double3_0);
            sum += unit;
        }
    }
    if volume == 0 { return "mesh has zero signed volume"; }
    var tree = Tree {};
    build_tree(tree,world);
    var values: f32[>..] = [];
    values.resize(p.samples,0);
    for z in p.nz {
        for y in p.ny {
            for x in p.nx {
                let q = shell::wide(point(p,x,y,z));
                let hit = weights::nearest(m,tree,world.facets[..],scale,q);
                if hit.face < 0 { return "unable to sample mesh"; }
                let f = m.faces[hit.face];
                let w = hit.bary;
                let proj = shell::wide(m.positions[f.x])*w.x + shell::wide(m.positions[f.y])*w.y
                           + shell::wide(m.positions[f.z])*w.z;
                let bary = [w.x,w.y,w.z];
                let corners = [ids[f.x],ids[f.y],ids[f.z]];
                var normal = normals[hit.face];
                for b,j in bary {
                    if b >= 1-1e-12 { normal = points[corners[j]].sum; break; }
                    if b <= 1e-12 {
                        let key = side(corners[(j+1)%3],corners[(j+2)%3]);
                        normal = get_or_insert(edges,key,double3_0);
                    }
                }
                let inside = (dot(q-proj,normal) < 0) != (volume < 0);
                let d = sqrt(hit.squared) as f32;
                if !is_finite(d) || ((inside || d == 0) && rim(p,x,y,z)) { return "invalid or clipped mesh"; }
                values[index(p,x,y,z)] = if inside { -d } else { d };
            }
        }
    }
    start(s,p,values,max_bytes);
    return "";
}

fn extract(m: Mesh&, p: const Plan&, values: const f32[:]) {
    let nx = p.nx-1;
    let ny = p.ny-1;
    var ids: i32[>..] = [];
    ids.resize(2*nx*ny,0);
    for z in p.nz-1 {
        for y in ny {
            for x in nx {
                let a = index(p,x,y,z);
                let b = a+p.nx;
                let c = a+p.nx*p.ny;
                let d = c+p.nx;
                let below = values[a] < 0;
                if (values[a+1] < 0) == below && (values[b] < 0) == below && (values[b+1] < 0) == below
                    && (values[c] < 0) == below && (values[c+1] < 0) == below && (values[d] < 0) == below
                    && (values[d+1] < 0) == below { continue; }
                sdf::cell(m,ids,nx,ny,x,y,z,p.grid.lo,p.step,
                    [values[a],values[a+1],values[b],values[b+1],values[c],values[c+1],values[d],values[d+1]]);
            }
        }
    }
}

// Extract a closed, shaded mesh without losing the live high resolution field.
// Voxel size 0 uses the exact session samples (no resampling).
fn remesh(dst: Mesh&, s: const Session&, voxel: f32 = 0) -> Plan,const u8[:] {
    if !valid(s) { return Plan {},"invalid clay session"; }
    var g = s.layout.grid;
    if voxel != 0 { g.voxel = voxel; }
    // Tiny modeled features can also be estimated from the brush footprints
    // when the artist has no explicit minimum feature width to supply.
    for &rec in s.strokes[..s.cursor] {
        let b = rec.brush;
        if rec.changes > 0 && !masked(b.tool) && b.tool != Tool.Smooth {
            if g.feature == 0 || g.feature > b.radius*2 { g.feature = b.radius*2; }
        }
    }
    let p,ok = plan(g);
    if !ok || p.bytes > s.limit { return p,"invalid or over-budget remesh"; }
    var next = Mesh {};
    if p.step == s.layout.step {
        extract(next,p,s.distance);
    } else {
        let cells = int3 { (p.nx-1) as i32,(p.ny-1) as i32,(p.nz-1) as i32 };
        let stats = sdf::surface(next,g.lo,g.hi,sdf::Grid { cells,0 }) { q => interpolate(s.layout,s.distance,q) };
        if stats.triangles == 0 { return p,"clay field has no surface at this detail"; }
    }
    var ids: i32[>..] = [];
    var points: shell::Point[>..] = [];
    if !closed(next,ids,points) { return p,"empty or ambiguous clay surface, try a smaller voxel size"; }
    asset::copy_part(dst,next,asset::whole_mesh(next));
    return p,"";
}
