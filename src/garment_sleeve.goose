namespace garment;
import .garment;

struct Sleeve {
    top: float3 = float3 { 0,0.64,0 },
    end: float3 = float3 { 0,0.14,0 },
    roll: float3 = float3 { 1,0,0 },
    upper: f32 = 0.107,
    cuff: f32 = 0.074,
    gap: f32 = 0.006,
    rows: i64 = 14,
    columns: i64 = 9,
}
root struct Pattern {
    inside: i32[>..] = [],
    inside_pair: i32[>..] = [],
    outside: i32[>..] = [],
    outside_pair: i32[>..] = [],
    top: i32[>..] = [],
    hem: i32[>..] = [],
}

// Append two open, tapered panels. Each has a separate UV island and a
// small tapered gap for sewing. The top vertices line up before closure.
fn sleeve(mesh: Mesh&, pattern: Pattern&, spec: Sleeve = Sleeve {}) -> bool {
    let edge = spec.end-spec.top;
    if !mesh_positive(length_sq(edge)) || !mesh_positive(length_sq(spec.roll)) ||
       !mesh_positive(spec.upper) || !mesh_positive(spec.cuff) ||
       !(spec.gap >= 0 && is_finite(spec.gap)) || spec.rows < 1 || spec.rows > 2048 ||
       spec.columns < 2 || spec.columns > 2048 || spec.rows*spec.columns > 1048576 ||
       mesh.positions.len+2*(spec.rows+1)*(spec.columns+1) > 2147483647 { return false; }
    let axis = normalize(edge);
    let x = rig::perpendicular(axis,spec.roll);
    let y = cross(axis,x);
    let ring = mesh_circle(2*spec.columns);
    let stride = spec.columns+1;
    pattern.inside.clear();
    pattern.inside_pair.clear();
    pattern.outside.clear();
    pattern.outside_pair.clear();
    pattern.top.clear();
    pattern.hem.clear();
    for panel in 2 {
        let begin = mesh.positions.len;
        let sign: f32 = if panel == 0 { 1.0 } else { -1.0 };
        var points: float3[>..] = [];
        for i in spec.rows+1 {
            let t: f32 = i*1.0/spec.rows;
            let center = lerp(spec.top,spec.end,t)+y*(sign*spec.gap*t*0.5);
            let r = lerp(spec.upper,spec.cuff,t);
            let first = (begin+i*stride) as i32;
            let last = (begin+i*stride+spec.columns) as i32;
            if panel == 0 { pattern.inside.push(first); pattern.outside.push(last); }
            else { pattern.inside_pair.push(last); pattern.outside_pair.push(first); }
            for j in stride {
                let d = ring[panel*spec.columns+j];
                points.push(center+(x*d.x+y*d.y)*r);
                let id = (begin+i*stride+j) as i32;
                if i == 0 { pattern.top.push(id); }
                if i == spec.rows { pattern.hem.push(id); }
            }
        }
        loft(mesh,points[..],stride,LoftOptions { closed_u:false });
        if mesh.positions.len != begin+points.len { return false; }
        for &uv in mesh.uvs[begin..] { uv = float2 { 0.025+panel*0.5+uv.x*0.45,0.02+uv.y*0.96 }; }
    }
    true
}

fn sew(out: State&, mesh: const Mesh&, pattern: const Pattern&, settings: Settings = Settings {},
       pin_top: bool = true, strength: f32 = 1.0, close_time: f32 = 0.08) -> Report {
    let seams = [Seam { pattern.inside[..],pattern.inside_pair[..],strength,close_time },
                 Seam { pattern.outside[..],pattern.outside_pair[..],strength,close_time }];
    if pin_top { return bind(out,mesh,settings,seams,[],pattern.top[..]); }
    bind(out,mesh,settings,seams)
}
