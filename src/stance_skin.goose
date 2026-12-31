// Skin weights for a person whose arms hang close to the body.
namespace stance;
import .stance;
import dictionary;

// Cells below the armpits that a hand reaches without crossing the body.
fn arm_cells(own: u8[>..]&, s: const Solid&, fit: const Fit&) -> f32[2] {
    own.clear();
    own.resize(s.full.len,0);
    var radius: f32[2] = [0;2];
    for pit,side in fit.pits {
        var allow: u8[>..] = [];
        var open: i32[>..] = [];
        var far: i32[>..] = [];
        for on,i in s.full {
            let use = on == 1 && s.label[i] < 0 && abs(dot(point(s,i)-pit.at,pit.up)) > 1.8*s.cell;
            allow.push(if use { 1 } else { 0 });
            if use && distance(point(s,i),pit.tip) < 1.5*s.cell { open.push(i as i32); }
        }
        flood(far,open,s,allow[..]);
        for i in open { own[i] = (side+1) as u8; }
        let run = max(length(pit.at-pit.tip),s.cell);
        radius[side] = sqrt(open.len*s.cell*s.cell*s.cell/(3.14159*run));
    }
    radius
}

// The arm that owns the cell nearest to a point on the surface, or 0.
fn arm_at(own: const u8[:], s: const Solid&, p: float3) -> i64 {
    let x = floor((p.x-s.lo.x)/s.cell) as i64;
    let y = floor((p.y-s.lo.y)/s.cell) as i64;
    let z = floor((p.z-s.lo.z)/s.cell) as i64;
    var best: f32 = 1e30;
    var found: i64 = 0;
    for dy in -1..2 { for dz in -1..2 { for dx in -1..2 {
        let i = cell_at(s,clamp(x+dx,0,s.nx-1),clamp(y+dy,0,s.ny-1),clamp(z+dz,0,s.nz-1));
        if s.full[i] == 0 { continue; }
        let d = distance(p,point(s,i));
        if d < best { best = d; found = own[i]; }
    } } }
    found
}

fn soft(x: f32) -> f32 { let t = clamp(x,0.0,1.0); t*t*(3-2*t) }

fn person_weights(out: rig::Weights[>..]&, actor: const rig::Skeleton&, fit: const Fit&, s: const Solid&,
                  own: const u8[:], radius: f32[2], mesh: const Mesh&) -> const u8[:] {
    let ids = fit.person_ids;
    var body = weights::Binding {};
    let issue = weights::biped(body,actor,ids,mesh,weights::Settings {},
        [ids.pelvis,ids.chest,ids.head,ids.hip_l,ids.knee_l,ids.foot_l,ids.hip_r,ids.knee_r,ids.foot_r]);
    if issue != "" { return issue; }
    if body.unmapped > 0 { return "parts of the model are out of reach of every joint"; }
    var arms = weights::Binding {};
    let problem = weights::biped(arms,actor,ids,mesh,weights::Settings {},
        [ids.shoulder_l,ids.elbow_l,ids.grip,ids.shoulder_r,ids.elbow_r,ids.paw]);
    if problem != "" { return problem; }

    let n = actor.joints.len;
    let count = mesh.positions.len;
    var field: f32[>..] = [];
    field.resize(count*n,0);
    let middle = fit.floor_at.x;
    for p,i in mesh.positions {
        let side: i64 = if p.x < middle { 0 } else { 1 };
        let pit = fit.pits[side];
        let r = max(radius[side],s.cell);
        // Across the shoulder the arm takes over from inside to outside.
        // Below the armpit it owns its cells and nothing else.
        let joint = actor.joints[if side == 0 { ids.shoulder_l } else { ids.shoulder_r }].world.translation;
        let across = soft((abs(p.x-middle)-abs(joint.x-middle)+0.9*r)/(1.5*r));
        let below = soft(dot(pit.at-p,pit.up)/(1.2*r));
        let mine = if arm_at(own,s,p) == side+1 { 1.0 } else { 0.0 };
        let share = if arms.weights[i].links.len == 0 { 0.0 } else { lerp(across,mine as f32,below) };
        for link in body.weights[i].links { field[i*n+link.joint] += link.weight*(1-share); }
        if share > 0 { for link in arms.weights[i].links { field[i*n+link.joint] += link.weight*share; } }
    }

    // Even out the borders along the surface. Copies of a vertex at a
    // texture seam stay together.
    var seen = dictionary<shell::Position,i64> {};
    var index: i64[>..] = [];
    for p,i in mesh.positions {
        let key = shell::Position { p };
        let old = seen.get(key);
        if old { index.push(old); } else { seen.insert(key,i); index.push(i); }
    }
    let reach = 0.03*fit.tall; // coarse parts keep their creases
    for pass in 6 {
        var sum: f32[>..] = [];
        var ties: f32[>..] = [];
        sum.resize(count*n,0);
        ties.resize(count,0);
        for f in mesh.faces {
            for e in [int2 { f.x,f.y },int2 { f.y,f.z },int2 { f.z,f.x }] {
                let a = index[e.x];
                let b = index[e.y];
                if a == b || distance(mesh.positions[a],mesh.positions[b]) > reach { continue; }
                ties[a] += 1;
                ties[b] += 1;
                for j in n {
                    sum[a*n+j] += field[b*n+j];
                    sum[b*n+j] += field[a*n+j];
                }
            }
        }
        for i in count {
            if index[i] != i || ties[i] < 6 { continue; }
            for j in n { field[i*n+j] = 0.45*field[i*n+j]+0.55*sum[i*n+j]/ties[i]; }
        }
    }
    for i in count {
        var w = rig::Weights {};
        let row = field[index[i]*n..index[i]*n+n];
        var total: f32 = 0;
        for k in 4 {
            var best = -1;
            for x,j in row {
                var used = x < 0.004;
                for link in w.links { if link.joint == j { used = true; } }
                if !used && (best < 0 || x > row[best]) { best = j; }
            }
            if best < 0 { break; }
            w.links.push(rig::Influence { best as i32,row[best] });
            total += row[best];
        }
        for &link in w.links { link.weight /= total; }
        out.push(w);
    }
    ""
}
