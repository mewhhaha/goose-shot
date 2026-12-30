namespace liquid;
import .liquid;
import .sdf;

struct Surface {
    step: f32 = 0.48,       // fraction of the parcel spacing
    support: f32 = 1.52,    // kernel support in parcel spacings
    level: f32 = 0.64,
    relax: i64 = 2,
    samples: i64 = 2097152,
    bytes: i64 = 67108864,
}
struct MeshReport {
    status: Status = Status.Ok,
    samples: i64 = 0,
    vertices: i64 = 0,
    triangles: i64 = 0,
    bytes: i64 = 0,
}
struct Field { lo: float3, step: f32, nx: i64, ny: i64, nz: i64 }
struct Neighbor { p: float3 = float3_0, count: i64 = 0 }

fn distance_field(values: f32[:], grid: Field, s: const State&, style: Surface) {
    let c .= s.settings;
    let influence = style.support*c.spacing;
    let r = influence/grid.step;
    let inv = 1/(r*r);
    for &p in s.particles {
        let q = (p.position-grid.lo)/grid.step;
        let x0 = max(0,floor(q.x-r) as i64);
        let x1 = min(grid.nx,1+ceil(q.x+r) as i64);
        let y0 = max(0,floor(q.y-r) as i64);
        let y1 = min(grid.ny,1+ceil(q.y+r) as i64);
        let z0 = max(0,floor(q.z-r) as i64);
        let z1 = min(grid.nz,1+ceil(q.z+r) as i64);
        for z in z0..z1 {
            for y in y0..y1 {
                let base = (z*grid.ny+y)*grid.nx;
                let yz = (q.z-z)*(q.z-z)+(q.y-y)*(q.y-y);
                for x in x0..x1 {
                    let k = max(0.0,1.0-inv*(yz+(q.x-x)*(q.x-x)));
                    values[base+x] -= k*k*k;
                }
            }
        }
    }
    // Clip the reconstruction against the actual solids. A small inset
    // separates the surface from coplanar faces at a resting contact.
    for z in grid.nz {
        for y in grid.ny {
            let base = (z*grid.ny+y)*grid.nx;
            for x in grid.nx {
                let i = base+x;
                if values[i] == style.level { continue; }
                let p = grid.lo+v(x,y,z)*grid.step;
                let q = local(s.vessel,p);
                // A surface-net cell can span two faces of a sharp rim.
                // Leave a cell-scale margin there and taper to the usual
                // inset on the flat walls so droplets clear the corner.
                let rim = 0.75*style.step-0.25*abs(q.y-c.vessel.half.y)/c.spacing;
                var solid = max(0.025,rim)-margin(c.vessel,q,0)/c.spacing;
                if c.floor { solid = max(solid,0.025-(p.y-c.lo.y)/c.spacing); }
                values[i] = max(values[i],solid);
            }
        }
    }
}

fn relax(m: Mesh&, s: const State&, first: i64, begin: i64, iterations: i64) {
    let n = m.positions.len-first;
    var adjacent: Neighbor[>..] = [];
    let c .= s.settings;
    for pass in iterations+1 {
        adjacent.clear();
        adjacent.resize(n,Neighbor {});
        for f in m.faces[begin..] {
            let x = m.positions[f.x];
            let y = m.positions[f.y];
            let z = m.positions[f.z];
            let value = if pass == iterations { cross(y-x,z-x) } else { (x+y+z)/3 };
            for i in [f.x,f.y,f.z] {
                adjacent[i-first].p += value;
                adjacent[i-first].count++;
            }
        }
        for &a,i in adjacent {
            if a.count == 0 { continue; }
            let id = first+i;
            if pass == iterations { m.normals[id] = mesh_unit(a.p,m.normals[id]); }
            else {
                let p = lerp(m.positions[id],a.p/a.count,0.66);
                if margin(c.vessel,local(s.vessel,p),0) >= 0 && (!c.floor || p.y >= c.lo.y) {
                    m.positions[id] = p;
                }
            }
        }
    }
}

// Splat the active parcels into a bounded scalar lattice. Count crossings
// and mixed cells before appending any geometry so a budget error leaves
// the caller's mesh intact.
fn surface(m: Mesh&, s: const State&, style: Surface = Surface {}) -> MeshReport {
    if !s.ready || !(style.step >= 0.25 && style.step <= 0.75) ||
       !(style.support >= 1.1 && style.support <= 2.5) || !(style.level > 0 && style.level < 1) ||
       style.relax < 0 || style.relax > 6 || style.samples < 1 || style.samples > 8388608 ||
       style.bytes < 1 || style.bytes > 536870912 { return MeshReport { Status.BadSettings }; }
    if s.particles.len == 0 { return MeshReport {}; }
    var lower = s.particles[0].position;
    var upper = lower;
    for &p in s.particles {
        lower = min3(lower,p.position);
        upper = max3(upper,p.position);
    }
    let h = s.settings.spacing;
    let step = style.step*h;
    let padding = float3_1*(style.support*h+step);
    let extent = (upper-lower+padding*2)/step;
    if max(extent.x,max(extent.y,extent.z)) >= style.samples { return MeshReport { Status.GridLimit }; }
    let nx = 1+ceil(extent.x) as i64;
    let ny = 1+ceil(extent.y) as i64;
    let nz = 1+ceil(extent.z) as i64;
    if nx > style.samples/ny/nz { return MeshReport { Status.GridLimit }; }
    let field = Field { lower-padding,step,nx,ny,nz };
    let cells = nx*ny*nz;
    var result = MeshReport { samples:cells,bytes:4*cells+8*(nx-1)*(ny-1) };
    if result.bytes > style.bytes { result.status = Status.MemoryLimit; return result; }
    var values: f32[>..] = [];
    values.resize(cells,style.level);
    distance_field(values[..],field,s,style);
    var ids: i32[>..] = [];
    let first = m.positions.len;
    let start_faces = m.faces.len;
    let slice = nx*ny;
    for pass in 2 {
        for z in nz-1 {
            for y in ny-1 {
                for x in nx-1 {
                    let a = (z*ny+y)*nx+x;
                    let b = a+nx;
                    let c = a+slice;
                    let d = b+slice;
                    let neg = values[a] < 0;
                    if (values[a+1] < 0) == neg && (values[b] < 0) == neg && (values[b+1] < 0) == neg &&
                       (values[c] < 0) == neg && (values[c+1] < 0) == neg && (values[d] < 0) == neg &&
                       (values[d+1] < 0) == neg { continue; }
                    if pass == 0 {
                        result.vertices++;
                        for edge in [a+1,b,c] {
                            if (values[edge] < 0) != neg { result.triangles += 2; }
                        }
                    } else {
                        sdf::cell(m,ids[..],nx-1,ny-1,x,y,z,field.lo,float3_1*step,
                            [values[a],values[a+1],values[b],values[b+1],values[c],values[c+1],values[d],values[d+1]]);
                    }
                }
            }
        }
        if pass == 0 {
            var vertex_bytes = 32+bytes_of([Neighbor {}]).len;
            if m.colors.len > 0 { vertex_bytes += 16; }
            if m.uvs1.len > 0 { vertex_bytes += 8; }
            result.bytes += vertex_bytes*result.vertices+12*result.triangles;
            if result.bytes > style.bytes || result.vertices > 2147483647-first {
                result.status = Status.MemoryLimit;
                return result;
            }
            ids.resize(2*(nx-1)*(ny-1),0);
        }
    }
    relax(m,s,first,start_faces,style.relax);
    result
}
