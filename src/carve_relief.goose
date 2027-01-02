// The second sheet shares the colour sheet's crops and camera registration.
// Keep the samples in camera space until after automatic yaw correction.
namespace carve;
import .carve;

fn slope_normal(rgba: const u8[:], i: i64, w: i64, span: f32) -> float3 {
    // Orthographic depth in units of one cell width. Differencing removes
    // the arbitrary depth origin. Don't differentiate across part boundaries.
    for j in [i-8,i+8,i-8*w,i+8*w] {
        if rgba[j+3] < 128 || abs((rgba[j] as i64)-rgba[i]) * span > 8 { return float3_0; }
    }
    unit(v(((rgba[i-8] as f32)-rgba[i+8])*span,((rgba[i+8*w] as f32)-rgba[i-8*w])*span,4))
}

// Require a matching alpha silhouette in every view. Reject the entire
// supplement on failure, including when reusing an existing Drawings.
fn supplement(d: Drawings&, rgba: const u8[:], w: i64, h: i64, columns: i64, depth: bool = false) -> bool {
    d.relief.clear();
    if columns < 1 || columns > d.views.len || w != d.sheet.x || h != d.sheet.y ||
       w <= 0 || h <= 0 || rgba.len != 4*w*h { return false; }
    var samples: float3[>..] = [];
    samples.resize(d.cover.len,float3_0);
    var opaque = 0;
    for i in w*h { if rgba[4*i+3] >= 128 { opaque++; } }
    var matched = 0;
    for &view in d.views {
        var inside = 0;
        var valid = 0;
        var overlap = 0;
        for j in view.width*view.height {
            let at = view.first+j;
            if d.cover[at] < 0.5 { continue; }
            inside++;
            let x = view.origin.x+j%view.width;
            let y = view.origin.y+j/view.width;
            if x < 0 || y < 0 || x >= w || y >= h { continue; }
            let i = 4*(y*w+x);
            if rgba[i+3] < 128 { continue; }
            overlap++;
            if depth {
                if rgba[i] != rgba[i+1] || rgba[i] != rgba[i+2] { return false; }
                if x < 2 || y < 2 || x+2 >= w || y+2 >= h { continue; }
                samples[at] = slope_normal(rgba,i,w,w/(255.0*columns));
            } else {
                let n = v(rgba[i],rgba[i+1],rgba[i+2])*(2.0/255)-float3_1;
                if n.z <= 0 || abs(length_sq(n)-1) > 0.08 { continue; }
                samples[at] = unit(n);
            }
            if samples[at] != float3_0 { valid++; }
        }
        if inside == 0 || overlap < 0.96*inside || valid < (if depth { 0.4 } else { 0.9 })*inside { return false; }
        matched += overlap;
    }
    if matched < 0.96*opaque { return false; }
    d.relief.append(samples);
    true
}

struct Detail {
    normal: float3 = float3_0, // best visible view, for shading
    camera: float3 = float3_0,
    weight: f32 = 0,
    second: float3 = float3_0,
    other: float3 = float3_0,
    next_weight: f32 = 0,
}

fn observe(q: Detail&, d: const Drawings&, view: const View&, at: float2,
           right: float3, toward: float3, n: float3, weight: f32) {
    let x = floor(at.x+0.5) as i64;
    let y = floor(at.y+0.5) as i64;
    if x < 0 || y < 0 || x >= view.width || y >= view.height { return; }
    let a = d.relief[view.first+y*view.width+x];
    if a.z < 0.2 { return; }
    let target = right*a.x+v(0,a.y,0)+toward*a.z;
    if dot(n,target) < 0.4 { return; }
    if weight > q.weight {
        q.second = q.normal;
        q.other = q.camera;
        q.next_weight = q.weight;
        q.normal = target;
        q.camera = toward;
        q.weight = weight;
    } else if weight > q.next_weight {
        q.second = target;
        q.other = toward;
        q.next_weight = weight;
    }
}

fn agreed(q: Detail) -> float3 {
    let angle = dot(q.camera,q.other);
    if angle > 0.3 && angle < 0.999 && dot(q.normal,q.second) > 0.88 {
        return unit(q.normal+q.second);
    }
    float3_0
}

// Fit scalar offsets along the welded mesh normals. A corrected edge
// should lie in the tangent plane of the average observed normal. A weak
// pull to zero anchors the otherwise unknown integration constant.
fn displace(m: Mesh&, observed: const float3[:], form: const Form&) -> i64 {
    var offsets: f32[>..] = [];
    var sums: float2[>..] = [];
    offsets.resize(m.positions.len,0);
    // Pin the outlines, tapering movement toward each silhouette.
    var limits: f32[>..] = [];
    for p,i in m.positions {
        if observed[i] == float3_0 { limits.push(0); continue; }
        var limit = 0.02*form.height;
        for k in form.directions.len {
            limit = min(limit,-lookup(form,form.distance[..],k,p));
        }
        limits.push(max(0.0,limit));
    }
    for pass in 16 {
        sums.clear();
        sums.resize(offsets.len,float2_0);
        for face in m.faces {
            let ids = [face.x,face.y,face.z];
            for i,k in ids {
                let j = ids[(k+1)%3];
                if observed[i] == float3_0 || observed[j] == float3_0 { continue; }
                let n = unit(observed[i]+observed[j]);
                let a = dot(n,m.normals[i]);
                let b = dot(n,m.normals[j]);
                if min(a,b) < 0.5 { continue; }
                let delta = dot(n,m.positions[j]-m.positions[i]);
                sums[i] += float2 { a*(delta+b*offsets[j]),a*a };
                sums[j] += float2 { b*(a*offsets[i]-delta),b*b };
            }
        }
        for &x,i in offsets {
            let q = sums[i];
            // Silhouettes bound the hull. Only cut into it, never inflate it.
            x = clamp(q.x/(q.y+0.5),-limits[i],0.0);
        }
    }
    // Reject moves around a flipped or collapsed triangle. Revisit its
    // neighbours until all remaining moves are safe.
    var changed = true;
    while changed {
        changed = false;
        for f in m.faces {
            if offsets[f.x] == 0 && offsets[f.y] == 0 && offsets[f.z] == 0 { continue; }
            let a = m.positions[f.x];
            let u = m.positions[f.y]-a;
            let w = m.positions[f.z]-a;
            let n = cross(u,w);
            let d = m.normals[f.x]*offsets[f.x];
            let moved = cross(u+m.normals[f.y]*offsets[f.y]-d,w+m.normals[f.z]*offsets[f.z]-d);
            if dot(n,moved) <= 0.25*length_sq(n) {
                for i in [f.x,f.y,f.z] { offsets[i] = 0; }
                changed = true;
            }
        }
    }
    var count = 0;
    for x,i in offsets {
        if x == 0 { continue; }
        m.positions[i] += m.normals[i]*x;
        count++;
    }
    if count > 0 { recompute_normals(m); }
    count
}
