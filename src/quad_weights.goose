// Model-space projections for measured animals with four articulated legs.
namespace weights;
import .body_weights;
import .quad;

fn animal_envelopes(out: Envelope[>..]&, p: const double3[:], ids: quad::Ids,
                    shape: const quad::Shape&, blend: f64) {
    let h: f64 = shape.fore.height;
    let centre = rig::pin_vector(shape.origin);
    let hips = p[ids.pelvis];
    let chest = p[ids.chest];
    let a = (hips+p[ids.spine])*0.5;
    let b = (chest+p[ids.spine])*0.5;
    let neck = p[ids.neck];
    let head = p[ids.head];
    let torso = blend*min(h*0.48,(shape.length as f64)*0.45);
    out.push(Envelope { ids.pelvis,hips,a,torso,0,0,p[ids.legs[2].root],p[ids.legs[3].root] });
    out.push(Envelope { ids.spine,a,b,torso });
    out.push(Envelope { ids.chest,b,neck,torso,0,0,p[ids.legs[0].root],p[ids.legs[1].root] });

    // Finish the neck behind the head pivot. A second head segment follows
    // the muzzle so forward points, including a low jaw, move with the face.
    let reach = length(head-neck);
    let split = head-(head-neck)*min(0.55,h*0.15/reach);
    let width = blend*min(h*0.30,reach*0.60);
    let nose = head+double3 { 0,if shape.hoof { -0.22 } else { -0.08 },0.32 }*h;
    out.push(Envelope { ids.neck,neck,split,width });
    out.push(Envelope { ids.head,split,head,width,0,0,head,nose });

    // Extrapolate the last two tangents for the brush beyond the tail tip.
    for id,i in ids.tail {
        let start = p[id];
        var end: double3 = double3_0;
        if i < 3 { end = p[ids.tail[i+1]]; }
        else {
            let last = start-p[ids.tail[2]];
            let prev = p[ids.tail[2]]-p[ids.tail[1]];
            let dir = normalize(normalize(last)*1.6-normalize(prev)*0.6);
            end = start+dir*min(length(last)*0.65,h*0.22);
        }
        let radius = blend*min(h*0.38,length(end-start));
        out.push(Envelope { id,start,end,radius });
    }

    for limb,i in ids.legs {
        let side: i32 = if i%2 == 0 { 1 } else { -1 };
        let front: i32 = if i < 2 { 1 } else { -1 };
        let leg = if i < 2 { shape.fore } else { shape.hind };
        let bend = blend*min(leg.upper,leg.lower);
        let ankle = blend*min(leg.lower,leg.distal);
        let sole: f64 = leg.sole;
        let foot = p[limb.foot];
        let length = if shape.hoof { 0.075 } else { 0.16 };
        let toe = foot+double3 { 0,-0.5*sole,length*leg.height };
        for j,k in [limb.root,limb.bend,limb.ankle,limb.foot] {
            let end = if k == 3 { toe } else { p[j+1] };
            let radius = [bend,bend,ankle,ankle*0.65][k];
            var bone = Envelope { j,p[j],end,radius,side,centre.x };
            bone.front = front;
            bone.mid_z = centre.z;
            out.push(bone);
        }
    }
}

// Keep all automatic influences through smoothing and reduce to four
// only at the end. Each point can belong to at most one limb quadrant.
struct Field { value: f64[25] = [0;25] }

fn ease_band(x: f64, start: f64, end: f64) -> f64 {
    let t = clamp((x-start)/(end-start),0.0,1.0);
    t*t*(3-2*t)
}

fn bend_band(x: double3, a: double3, b: double3, c: double3, width: f64) -> f64 {
    // Bisect the two links instead of classifying a point by its nearest
    // bone. This puts a single smooth transition across the entire joint.
    let upper = normalize(a-b);
    let sum = upper+normalize(b-c);
    let tangent = if length_sq(sum) > 0 { normalize(sum) } else { upper };
    ease_band(dot(x-b,tangent),-width,width)
}

fn quadrant(p: double3) -> i64 {
    if p.x == 0 || p.z == 0 { return -1; }
    (if p.z > 0 { 0 } else { 2 })+(if p.x > 0 { 0 } else { 1 })
}

// Tune a long-stride skin in rest space. Lengths are fractions of
// shoulder height, except the vertical taper and crease heights which
// follow each limb's own height. Zero crease height selects the preset.
struct StrideFit {
    bend_width: f64 = 0.29, ankle_width: f64 = 0.245,
    foot_band: double2 = double2 { 0.033,0.215 },
    trunk_band: double2 = double2 { 0.016,0.40 },
    crease_height: f64 = 0, crease_gain: f64 = 1.825,
    inner_width: f64 = 0, inner_band: double2 = double2 { 0.38,0.64 },
    taper_offset: f64 = 0, taper_scale: f64 = 1,
    // Zero treats the forelegs like the hind legs. For a front foot that is
    // modelled lying flat, set the half width of its wrist bend, and of a
    // second bend just behind the ball instead of one that follows height.
    fore_ankle: f64 = 0, fore_ball: f64 = 0,
}

fn valid_fit(f: const StrideFit&) -> bool {
    for width in [f.bend_width,f.ankle_width,f.crease_gain,f.taper_scale] {
        if !(width > 0 && width*width > 0 && is_finite(width*width)) { return false; }
    }
    if !(f.fore_ankle >= 0 && is_finite(f.fore_ankle*f.fore_ankle)) { return false; }
    if !(f.fore_ball >= 0 && is_finite(f.fore_ball*f.fore_ball)) { return false; }
    for band in [f.foot_band,f.trunk_band,f.inner_band] {
        if !(band.x >= 0 && band.y > band.x && is_finite(band.y)) { return false; }
    }
    f.crease_height >= 0 && is_finite(f.crease_height*f.crease_height) &&
    f.inner_width >= 0 && is_finite(f.inner_width) && is_finite(f.taper_offset)
}

// A constant middle gradient with a gentle start and end. A cubic
// smoothstep concentrates too much stretch at the middle of a long leg.
fn long_taper(t: f64) -> f64 {
    let c = 0.32;
    let u = clamp((t-0.035)/(1.26-0.035),0.0,1.0);
    if u < c { return 1-u*u/(2*c*(1-c)); }
    if u > 1-c { return (1-u)*(1-u)/(2*c*(1-c)); }
    (1-u-0.5*c)/(1-c)
}

fn taper(dst: Field&, p: double3, j: const double3[:], shape: const quad::Shape&,
         blend: f64, mask: const bool[:], nearby: const Blend&, long_stride: bool,
         fit: const StrideFit&) {
    let ids = quad::Ids {};
    let x = p-rig::pin_vector(shape.origin);
    let extent = abs(x.z)/shape.length;
    let trunk = ease_band(extent,0.048,0.43);
    let direction = j[ids.head]-j[ids.neck];
    let u = dot(p-j[ids.neck],direction)/length_sq(direction);
    var neck = ease_band(u,-0.57,0.32);
    var head = ease_band(u,0.28,0.8);
    // Let the muzzle droop without pulling the lip back towards the neck.
    let forward = (p.z-j[ids.head].z)/shape.fore.height;
    let height: f64 = shape.fore.height;
    let chin = if long_stride { ease_band(x.y/height,0.77,0.94) } else { 1.0 };
    let throat = if !long_stride { 0.0 } else if shape.hoof { 0.18 } else { 0.085 };
    neck = max(neck,chin*ease_band(forward,-0.15-throat,-0.04+throat));
    head = max(head,chin*ease_band(forward,-0.11-throat,0.06+throat));
    if long_stride {
        // Lowering the head turns the neck about its base. Skin behind that
        // point would rise like the far end of a seesaw, so the withers
        // stay with the chest.
        neck *= ease_band((p.z-j[ids.neck].z)/height,-0.26,0.10);
    } else { neck *= ease_band(x.z/shape.length,0.03,0.41); }
    dst.value[if x.z > 0 { ids.chest } else { ids.pelvis }] = trunk*(1-neck);
    dst.value[ids.spine] = (1-trunk)*(1-neck);
    dst.value[ids.neck] = neck*(1-head);
    dst.value[ids.head] = neck*head;

    let index = quadrant(x);
    if index >= 0 {
        let leg = if index < 2 { shape.fore } else { shape.hind };
        let limb = ids.legs[index];
        let a = j[limb.root];
        let b = j[limb.bend];
        let c = j[limb.ankle];
        let d = j[limb.foot];
        let h: f64 = leg.height;
        var hi: f64 = 0;
        var mid: f64 = 0;
        var low: f64 = 0;
        var influence: f64 = 0;
        if long_stride {
            // A limb can pass almost horizontally under the chest.
            // Spread rotation along its length. Fade to torso support
            // at the inner crease without leaking into the opposite leg.
            let width = blend/0.35;
            hi = bend_band(p,a,b,c,width*fit.bend_width*height);
            let ankle = if index < 2 && fit.fore_ankle > 0 { fit.fore_ankle } else { fit.ankle_width };
            mid = bend_band(p,b,c,d,width*min(ankle*height,1.08*leg.distal));
            let custom = fit != (StrideFit {});
            low = if index < 2 && fit.fore_ball > 0 {
                let ball = min(fit.fore_ball*height,0.5*leg.distal);
                let at = lerp(d,c,ball/leg.distal);
                bend_band(p,c,at,at+double3 { 0,0,1 },ball)
            } else if custom { ease_band(x.y/height,fit.foot_band.x,fit.foot_band.y) }
                  else { ease_band(x.y,0.033*height,0.215*height) };
            let fold = if fit.crease_height > 0 { fit.crease_height }
                       else if shape.hoof { 0.783 } else { 0.868 };
            let gap = max(0.0,fold-x.y/h);
            let side = x.x/height;
            var inside = fit.crease_gain*sqrt(side*side+gap*gap);
            if fit.inner_width > 0 {
                let fade = ease_band(x.y/h,fit.inner_band.x,fit.inner_band.y);
                inside *= 1-fade*(1-ease_band(abs(side),0.0,fit.inner_width));
            }
            let support = if custom { long_taper((x.y/h-fit.taper_offset)/fit.taper_scale) }
                          else { long_taper(x.y/h) };
            influence = min(inside,support)*ease_band(abs(x.z)/height,fit.trunk_band.x,fit.trunk_band.y);
            // A low muzzle can sit over an elbow in the standing bind.
            // Keep the face and its rigid details together during a stride.
            influence *= 1-neck*head;
            // A custom crease or trunk band must not pull a planted
            // sole off its foot. Preserve the old mid-body falloff on
            // low vertices when no profile was supplied.
            if custom && x.y < height*0.033 {
                let release = ease_band(x.y/height,0,min(0.033,fit.foot_band.y));
                influence = 1-release*(1-influence);
            }
        } else {
            hi = bend_band(p,a,b,c,blend*min(0.48*h,1.4*min(leg.upper,leg.lower)));
            mid = bend_band(p,b,c,d,blend*min(0.32*h,1.3*min(leg.lower,leg.distal)));
            let sole = if leg.sole > 0 { leg.sole } else { 0.04*h };
            low = ease_band(x.y,1.1*leg.sole,leg.sole+sole);
            // Keep the ribcage still at the midline. Raise the transition
            // towards the shoulder or hip as the surface curves outwards.
            let outer = ease_band(abs(x.x)/leg.width,0.05,1.25);
            let along = ease_band(extent,0.03,0.30);
            let start = max(0.365,1.1*(leg.sole/h));
            let end = max(start+0.1,0.644+outer*along*0.407);
            influence = 1-ease_band(x.y/h,start,end);
            // Keep some ribcage support at the foreleg as a loaded shoulder
            // folds back over the elbow. Do not soften the planted sole.
            if index < 2 { influence *= 1-0.38*low*ease_band(x.y/h,0.28,0.625); }
        }
        for k in 5 { dst.value[k] *= 1-influence; }
        dst.value[limb.root] = hi*mid*low*influence;
        dst.value[limb.bend] = (1-hi)*mid*low*influence;
        dst.value[limb.ankle] = (1-mid)*low*influence;
        dst.value[limb.foot] = (1-low)*influence;
    }

    // The tail can point in any direction, including down beside the
    // hooves. Use its four model-space segments for that chain.
    var total: f64 = 0;
    var tail: f64 = 0;
    for s in nearby.shares {
        total += s.weight;
        if s.joint >= 5 && s.joint <= 8 { tail += s.weight; }
    }
    var gate: f64 = 1;
    if long_stride {
        // Separate low tails from nearby haunches. A high tail can
        // curve forward above the rump.
        let back = (j[ids.pelvis].z-p.z)/height;
        gate = if shape.hoof { ease_band(back,0.185,0.335) } else { ease_band(back,0.16,0.37) };
        gate = max(gate,ease_band(x.y/height,1.14,1.28));
    }
    for &w in dst.value { w *= total-tail*gate; }
    for s in nearby.shares {
        if s.joint >= 5 && s.joint <= 8 { dst.value[s.joint] = s.weight*gate; }
    }
    var kept: f64 = 0;
    for &w,i in dst.value {
        if !mask[i] { w = 0; }
        kept += w;
    }
    // A garment may allow only one distant link. Fall back to the nearest
    // permitted segments when none of the local joints is selected.
    if kept == 0 {
        for s in nearby.shares { dst.value[s.joint] = s.weight; }
        kept = total;
    }
    for &w in dst.value { w /= kept; }
}

struct StencilEdge { a: i64, b: i64, weight: f64 }

// Weld only the smoothing graph, never the input mesh. Attribute splits at
// an exact rest position share one stencil even with different neighbours.
fn relax(fields: Field[>..]&, reports: const Report[:], rest: const Mesh&,
         shape: const quad::Shape&, passes: i64, degenerate: i64&) -> const u8[:] {
    if rest.faces.len == 0 || passes == 0 { return ""; }
    var seen = dictionary<shell::Position,i64> {};
    var index: i64[>..] = [];
    var rates: f64[>..] = [];
    var slots: i64[>..] = [];
    let origin = rig::pin_vector(shape.origin);
    let scale: f64 = shape.fore.height;
    for p,i in rest.positions {
        let key = shell::Position { p };
        let existing = seen.get(key);
        if existing { index.push(existing); }
        else { seen.insert(key,i); index.push(i); }
        let x = rig::pin_vector(p)-origin;
        let leg = if x.z > 0 { shape.fore } else { shape.hind };
        let floor = max(0.11,1.1*(leg.sole/scale));
        rates.push(0.76*ease_band(x.y/scale,floor,floor+0.15));
        slots.push(quadrant(x));
    }
    var edges: StencilEdge[>..] = [];
    var sums: f64[>..] = [];
    sums.resize(fields.len,0);
    for f in rest.faces {
        for id in [f.x,f.y,f.z] {
            if id < 0 || id >= fields.len { return "invalid quadruped rest face index"; }
        }
        let point = rig::pin_vector(rest.positions[f.x]);
        let ab = rig::pin_vector(rest.positions[f.y])-point;
        let ac = rig::pin_vector(rest.positions[f.z])-point;
        if length_sq(cross(ab,ac)) == 0 { degenerate++; continue; }
        let ids = [index[f.x],index[f.y],index[f.z]];
        for a,k in ids {
            let b = ids[(k+1)%3];
            if a == b || reports[a].status != Status.Projected || reports[b].status != Status.Projected { continue; }
            let delta = rig::pin_vector(rest.positions[a])-rig::pin_vector(rest.positions[b]);
            let span = max(length(delta)/scale,0.007);
            let weight = 1/(span*sqrt(span));
            edges.push(StencilEdge { a,b,weight });
            sums[a] += weight;
            sums[b] += weight;
        }
    }

    var next: Field[>..] = [];
    for step in passes {
        next.clear();
        next.resize(fields.len,Field {});
        for e in edges {
            for j in 25 {
                next[e.a].value[j] += fields[e.b].value[j]*e.weight;
                next[e.b].value[j] += fields[e.a].value[j]*e.weight;
            }
        }
        for &field,i in fields {
            if sums[i] == 0 || rates[i] == 0 { continue; }
            var sum: f64 = 0;
            for &w,j in field.value {
                if j >= 9 && (j-9)/4 != slots[i] { continue; }
                w += (next[i].value[j]/sums[i]-w)*rates[i];
                sum += w;
            }
            for &w in field.value { w /= sum; }
        }
    }
    for id,i in index { if i != id { fields[i] = fields[id]; } }
    ""
}

// Ease the smallest surviving weight to zero when its rank changes, so
// crossing a four-influence boundary does not create a crease on a seam.
fn compact_field(mix: Blend&, field: const Field&, limit: i64) -> f64 {
    var top: f64[5] = [0;5];
    var total: f64 = 0;
    for w in field.value {
        total += w;
        var candidate = w;
        for &rank in top { if rank < candidate { swap(rank,candidate); } }
    }
    let cut = if top[0] > top[4] { top[4] } else { 0 };
    // Drop negligible tails before converting the remaining shares to f32.
    for w,id in field.value {
        if w-cut > 1e-38 { mix.shares.push(Share { id as i32,w-cut }); }
    }
    var retained: f64 = 0;
    for i in limit { retained += top[i]; }
    if top[limit] == 0 { 0 } else { max(0.0,1-retained/total) }
}

// Scale the default warning distance with the animal, from kitten to horse.
fn quadruped(dst: Binding&, actor: const rig::Skeleton&, ids: quad::Ids, shape: quad::Shape,
             rest: const Mesh&, long_stride: bool = false,
             fit: StrideFit = StrideFit {}) -> const u8[:] {
    let limits = Settings { warn_distance:0.4*shape.fore.height };
    quadruped(dst,actor,ids,shape,rest,limits,[],[],0.35,if long_stride { 16 } else { 12 },long_stride,fit)
}

// Fit rest vertices once. IDs and bind transforms come from quad::build.
// A mask restricts the automatic fit. Edits can use appended helper joints.
fn quadruped(dst: Binding&, actor: const rig::Skeleton&, ids: quad::Ids, shape: quad::Shape,
             rest: const Mesh&, settings: Settings,
             allow_joints: const i32[:] = [], corrections: const Correction[:] = [],
             blend: f32 = 0.35, passes: i64 = 12, long_stride: bool = false,
             fit: StrideFit = StrideFit {}) -> const u8[:] {
    let count = actor.joints.len;
    if count < 25 || count > 65536 || rest.positions.len == 0 { return "expected a quadruped and rest vertices"; }
    if passes < 0 || passes > 64 { return "quadruped smoothing passes must lie between 0 and 64"; }
    if !valid_fit(fit) || (!long_stride && fit != (StrideFit {})) {
        return "expected a valid leg profile with long_stride enabled";
    }
    if !valid_settings(settings,count) || !(blend > 0 && blend <= 0.5) {
        return "invalid quadruped weighting limits, inspection joint or blend width";
    }
    // Rebuild the measured bind independently of any animation or cached
    // world transforms. Check rotation as well as length on the bent legs.
    var bind = rig::Skeleton {};
    let expected,issue = quad::build(bind,shape);
    if issue != "" { return issue; }
    if expected != ids || !quad::matches(actor,shape) { return "quadruped IDs or hierarchy do not match bind"; }
    var points: double3[25] = [double3_0;25];
    for &j,i in bind.joints {
        let q = actor.joints[i].bind.rotation;
        if q != j.bind.rotation && q != -j.bind.rotation { return "quadruped bind rotations do not match measurements"; }
        points[i] = rig::pin_vector(j.world.translation);
    }
    var bones: Envelope[>..] = [];
    animal_envelopes(bones,points,ids,shape,blend);
    var fixes = dictionary<shell::Position,i64> {};
    let error = prepare_envelopes(bones,fixes,count,rest,allow_joints,corrections);
    if error != "" { return error; }
    var mask: bool[25] = [false;25];
    for bone in bones { mask[bone.joint] = true; }
    var profiles: Field[>..] = [];
    var reports: Report[>..] = [];
    for p in rest.positions {
        var record = Report {};
        var nearby = Blend {};
        let x = rig::pin_vector(p);
        project_envelopes(nearby,record,bones[..],x,settings);
        var field = Field {};
        if record.status == Status.Projected { taper(field,x,points,shape,blend,mask,nearby,long_stride,fit); }
        profiles.push(field);
        reports.push(record);
    }
    var degenerate: i64 = 0;
    let problem = relax(profiles,reports,rest,shape,passes,degenerate);
    if problem != "" { return problem; }
    clear_binding(dst);
    dst.degenerate_faces = degenerate;
    for p,i in rest.positions {
        var record = reports[i];
        var mix = Blend {};
        let fix = fixes.get(shell::Position { p });
        if fix {
            record = Report { status:Status.Corrected };
            accumulate(mix,corrections[fix].value,1.0);
            add_sample(dst,record,mix,settings);
        } else {
            let discarded = compact_field(mix,profiles[i],settings.max_influences);
            add_sample(dst,record,mix,settings);
            dst.reports[i].dropped = discarded;
        }
    }
    ""
}
