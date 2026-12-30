// The same indexed garment goes to the CPU rasterizer and the game.
// Cut two armholes into the torso and stitch the sleeves directly into
// their boundary loops. There are no interior shoulder caps or knee balls.
namespace postmark;
import .postmark;
import shot from "../src";

fn rest(actor: const rig::Skeleton&, id: i32) -> float3 {
    let pose = actor.joints[id].inverse_bind;
    rotate(conjugate(pose.rotation),-pose.translation)
}

fn pin(id: i32) -> rig::Weights { rig::Weights { links:[rig::Influence { id,1 }] } }

fn stitch(m: Mesh&, a: i64, b: i64, c: i64, d: i64) {
    mesh_face(m,a,b,c);
    mesh_face(m,c,b,d);
}

fn join_rings(m: Mesh&, base: i64, next: i64, count: i64) {
    for j in count {
        let k = (j+1)%count;
        stitch(m,base+j,base+k,next+j,next+k);
    }
}

fn sew(m: Mesh&, weights: rig::Weights[>..]&, p: float3, w: rig::Weights,
       color: float3 = float3_1) -> i64 {
    let id = m.positions.len;
    m.positions.push(p);
    m.normals.push(v(0,1,0));
    m.colors.push(float4 { color.x,color.y,color.z,1 });
    weights.push(w);
    id
}

fn fan(m: Mesh&, center: i64, start: i64, count: i64, reverse: bool) {
    for j in count {
        let k = (j+1)%count;
        if reverse { mesh_face(m,center,start+k,start+j); }
        else { mesh_face(m,center,start+j,start+k); }
    }
}

fn close_ring(m: Mesh&, weights: rig::Weights[>..]&, start: i64, count: i64,
              p: float3, w: rig::Weights, reverse: bool, color: float3 = float3_1) {
    let center = sew(m,weights,p,w,color);
    fan(m,center,start,count,reverse);
}

// For painted or solid-colour surfaces there is no texture cut. Every
// longitude wraps back onto the first column and all meet at one pole.
fn round_base(m: Mesh&, around: i64, rows: i64) {
    let ring = mesh_circle(around);
    for i in 1..rows {
        let a = PI*i/rows;
        let h = trig::cos(a) as f32;
        let radius = trig::sin(a) as f32;
        let base = m.positions.len;
        for q in ring[..around] {
            let p = v(radius*q.x,h,radius*q.y);
            m.positions.push(p);
            m.normals.push(p);
        }
        if i > 1 { join_rings(m,base-around,base,around); }
    }
    let top = m.positions.len;
    for h in [1,-1] {
        m.positions.push(v(0,h,0));
        m.normals.push(v(0,h,0));
    }
    fan(m,top,0,around,true);
    fan(m,top+1,top-around,around,false);
}

// One guide at the hinge follows half its rotation. The innermost
// ring moves with the guide and successive rings share its neighbours.
fn fold_weights(upper: i32, guide: i32, offset: f32, radius: f32) -> rig::Weights {
    let bone = if offset < 0 { upper } else { upper+1 };
    rig::pair(guide,bone,ramp(abs(offset),0,2.23*radius))
}

fn trousers(s: Scene&, actor: const rig::Skeleton&, b: Build, mat: i32, side: i64) {
    let hip = (5+3*side) as i32;
    let knee = (STRIDE_BONES+HELPERS*side) as i32;
    let pivot = rest(actor,hip);
    // Each point specifies a station down the leg and its two radii.
    let upper = b.thigh;
    let lower = b.shin;
    let path = spline([
        v(-0.049,0.045,0.046),v(-0.012,0.073,0.072),v(0.055*upper,0.077,0.08),
        v(0.32*upper,0.076,0.079),v(0.7*upper,0.068,0.068),
        v(upper,0.064,0.066),v(upper+0.21*lower,0.066,0.069),
        v(upper+0.38*lower,0.067,0.071),v(upper+0.67*lower,0.06,0.063),
        v(upper+0.84*lower,0.052,0.052),v(upper+0.94*lower,0.043,0.043)
    ],4,false);
    var m = Mesh {};
    var weights: rig::Weights[>..] = [];
    let sides = 28;
    let circle = mesh_circle(sides);
    for row,i in path {
        let w = fold_weights(hip,knee,row.x-upper,0.068);
        let base = m.positions.len;
        for q in circle[..sides] {
            let seat = -0.009*smooth(row.x,upper,upper+0.06)*(1-smooth(row.x,upper+0.09,upper+0.16));
            sew(m,weights,pivot+v(row.y*q.x,-row.x,row.z*q.y+seat),w);
        }
        if i > 0 { join_rings(m,base-sides,base,sides); }
    }
    let last = m.positions.len-sides;
    close_ring(m,weights,0,sides,pivot+v(0,0.055,0),pin(hip),true);
    close_ring(m,weights,last,sides,pivot+v(0,-upper-lower*0.965,0),pin(hip+1),false);
    recompute_normals(m);
    let name = if side == 0 { "TrouserL" } else { "TrouserR" };
    let err = rig::attach(s,actor,m,weights,mat,name);
    if err != "" { fail(err); }
}

const HOOPS: i64 = 48;
const ARM_SIDES: i64 = 24;
struct Row { height: f32, radius: f32, depth: f32, ink: float3 }

// Stitches around a four-row, eight-column opening, starting at its
// high point. Both cuffs wind in the direction of their own arm.
fn armhole(k: i64, side: i64) -> i64,i64 {
    let row = if k < 4 { 0 } else if k < 8 { k-4 } else if k <= 16 { 4 }
              else if k < 20 { 20-k } else { 0 };
    let col = if k <= 4 { k } else if k < 8 { 4 } else if k <= 16 { 12-k }
              else if k < 20 { -4 } else { k-24 };
    return row,((1-side)*24+col+HOOPS)%HOOPS;
}

fn cut(row: i64, column: i64, face: bool) -> bool {
    let x = column%24;
    if face { return row >= 0 && row < 4 && (x < 4 || x >= 20); }
    row > 0 && row < 4 && (x < 4 || x > 20)
}

fn coat(s: Scene&, actor: const rig::Skeleton&, mat: i32) {
    let teal = v(0.018,0.239,0.262);
    let dark = v(0.013,0.055,0.094);
    let gold = v(0.98,0.523,0.084);
    let cuff = v(0.007,0.128,0.16);
    let rows = [
        Row {0.307,0.063,0.069,teal},Row {0.298,0.106,0.108,teal},
        Row {0.287,0.134,0.122,teal},Row {0.264,0.158,0.135,teal},
        Row {0.224,0.176,0.145,teal},Row {0.19,0.185,0.157,teal},
        Row {0.163,0.183,0.16,teal},Row {0.09,0.197,0.17,teal},
        Row {0.04,0.206,0.176,teal},Row {0.019,0.21,0.18,teal},
        Row {0.011,0.211,0.181,teal},Row {0.009,0.211,0.181,gold},
        Row {0.005,0.211,0.181,gold},Row {0.003,0.21,0.18,cuff},
        Row {-0.013,0.208,0.178,cuff},Row {-0.022,0.205,0.175,dark},
        Row {-0.026,0.201,0.171,dark},Row {-0.03,0.179,0.161,dark},
        Row {-0.032,0.065,0.057,dark}
    ];
    let pivot = rest(actor,CHEST);
    var m = Mesh {};
    var weights: rig::Weights[>..] = [];
    var grid: i64[>..] = [];
    let circle = mesh_circle(HOOPS);
    let top = 2;
    for row,i in rows {
        for j in HOOPS {
            if cut(i-top,j,false) { grid.push(-1); continue; }
            let q = circle[j];
            // Tuck the armhole into the side, leaving ease below the armpit.
            let inside = smooth(abs(q.x),0.79,1);
            let under = if i == top+4 { inside } else if i == top+5 { 0.26*inside } else { 0.0 };
            let p = pivot+v(q.x*(row.radius-0.045*under),row.height+0.011*under,q.y*row.depth);
            grid.push(sew(m,weights,p,pin(CHEST),row.ink));
        }
    }
    for i in rows.len-1 {
        for j in HOOPS {
            if cut(i-top,j,true) { continue; }
            let a = i*HOOPS+j;
            let b = i*HOOPS+(j+1)%HOOPS;
            stitch(m,grid[a],grid[b],grid[a+HOOPS],grid[b+HOOPS]);
        }
    }
    close_ring(m,weights,0,HOOPS,pivot+v(0,0.31,0),pin(CHEST),true,teal);
    close_ring(m,weights,grid[grid.len-HOOPS],HOOPS,pivot+v(0,-0.032,0),pin(CHEST),false,dark);
    let rings = [
        Row {0.0,0.075,0.075,teal},Row {0.033,0.074,0.076,teal},
        Row {0.064,0.073,0.075,teal},Row {0.087,0.072,0.074,teal},
        Row {0.115,0.07,0.072,teal},Row {0.138,0.068,0.069,teal},
        Row {0.16,0.066,0.066,teal},Row {0.177,0.064,0.064,teal},
        Row {0.195,0.063,0.063,teal},Row {0.213,0.062,0.062,teal},
        Row {0.23,0.062,0.063,teal},Row {0.25,0.063,0.065,teal},
        Row {0.278,0.065,0.065,teal},Row {0.3,0.063,0.064,teal},
        Row {0.32,0.061,0.061,teal},Row {0.325,0.062,0.062,teal},
        Row {0.327,0.064,0.064,cuff},Row {0.332,0.064,0.064,cuff},
        Row {0.333,0.064,0.064,gold},Row {0.34,0.064,0.064,gold},
        Row {0.341,0.064,0.064,cuff},Row {0.346,0.064,0.064,cuff},
        Row {0.347,0.064,0.064,gold},Row {0.35,0.064,0.064,gold},
        Row {0.351,0.064,0.064,cuff},Row {0.364,0.063,0.063,cuff},
        Row {0.369,0.061,0.061,cuff},Row {0.371,0.056,0.056,dark},
        Row {0.372,0.041,0.041,dark}
    ];
    let rim = mesh_circle(ARM_SIDES);
    var seam: i64[2] = [0;2];
    for i in 2 {
        seam[i] = m.positions.len;
        let arm = (11+3*i) as i32;
        let elbow = (STRIDE_BONES+i*HELPERS+1) as i32;
        let yoke = elbow+1;
        let muscle = elbow+2;
        let start = rest(actor,arm);
        let side: f32 = 2*i-1;
        for row,k in rings {
            let base = m.positions.len;
            for j in ARM_SIDES {
                let q = rim[j];
                let stretch = smooth(-q.x,-0.3,1.0);
                let along = row.height+0.052*stretch*(1-smooth(row.height,0.03,0.167));
                let weight = fold_weights(arm,elbow,along-0.195,0.067);
                let a = row.radius*side*q.x;
                var w = weight;
                var p = v(a,-along,row.depth*side*q.y);
                if k == 0 {
                    let ease0 = 0.013*smooth(abs(q.y),0.63,1);
                    p = v(a+side*ease0,-0.054*stretch+0.006*smooth(q.x,0.25,1),0.08*side*q.y);
                    w = rig::pair(yoke,CHEST,0.19);
                } else if k < 3 {
                    let mix: f32 = if k == 1 { 0.55 } else { 0.85 };
                    for &link in w.links { link.weight *= mix; }
                    w.links.push(rig::Influence { yoke,1-mix });
                } else if along <= 0.16 {
                    let belly = smooth(along,0.062,0.099)*(1-smooth(along,0.1,0.132));
                    let bulge = w.links[1].weight*belly*smooth(if i == 1 { q.x } else { -q.y },-0.25,0.9);
                    w.links[1].weight -= bulge;
                    w.links.push(rig::Influence { muscle,bulge });
                }
                sew(m,weights,start+rotate(actor.joints[arm].bind.rotation,p),w,row.ink);
            }
            if k > 0 { join_rings(m,base-ARM_SIDES,base,ARM_SIDES); }
            else {
                for j in ARM_SIDES {
                    let next = (j+1)%ARM_SIDES;
                    let a,b = armhole(j,i);
                    let c,d = armhole(next,i);
                    stitch(m,grid[(a+top)*HOOPS+b],grid[(c+top)*HOOPS+d],base+j,base+next);
                }
            }
        }
        close_ring(m,weights,m.positions.len-ARM_SIDES,ARM_SIDES,start+rotate(actor.joints[arm].bind.rotation,v(0,-0.381,0)),pin(arm+1),false,dark);
    }
    recompute_normals(m);
    for i in 2 {
        let side: f32 = 2*i-1;
        // The narrow rear seam rolls under the sleeve on a full backswing.
        // Tip its two end normals towards the torso by about two degrees.
        for j in 7..9 {
            let k = if i == 0 { j } else { ARM_SIDES-j };
            let id = seam[i]+k;
            m.normals[id] = normalize(m.normals[id]+v(-0.04*side,0,0));
        }
        // At the armpit the wide torso faces dwarf the narrow seam.
        // Set the tangent halfway between the sleeve and side panel.
        for j in 9..16 {
            let a,b = armhole(j,i);
            let id = grid[(a+top)*HOOPS+b];
            let turn = smooth(4-abs(12-j),0,3.8);
            let n = v(0.5*side,-0.86,(j-12)*0.25*side);
            m.normals[id] = normalize(lerp(m.normals[id],n,turn));
        }
    }
    let err = rig::attach(s,actor,m,weights,mat,"Tunic");
    if err != "" { fail(err); }
}
