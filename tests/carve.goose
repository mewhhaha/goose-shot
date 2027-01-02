// Carve three known balls from ray-traced drawings and measure the result
// against their exact distance, colour and position.
import shot from "../src";
import dictionary;

struct Ball { p: float3, r: f32 }
const N: i64 = 144;

fn balls() -> Ball[3] {
    [Ball { v(0,0.35,0),0.35 },Ball { v(0,0.75,0.25),0.2 },Ball { v(0,0.5,-0.55),0.12 }]
}

fn exact(p: float3) -> f32 {
    var d: f32 = 1e9;
    for b in balls() { d = min(d,length(p-b.p)-b.r); }
    d
}

struct Slip { x: f32 = 0, y: f32 = 0, size: f32 = 1, mirror: bool = false }

// Red in front, blue behind, on a green page.
fn sheet(pixels: u8[>..]&, slips: const Slip[:], columns: i64) {
    let rows = (slips.len+columns-1)/columns;
    pixels.clear();
    pixels.resize(4*columns*rows*N*N,255);
    for slip,k in slips {
        let right,toward = carve::axes(45*k);
        for y in N { for x in N {
            var sum = float3_0;
            for i in 4 {
                let u = ((x+(i%2)*0.5+0.25)/N-0.5-slip.x)*1.5/slip.size*(if slip.mirror { -1.0 } else { 1.0 });
                let t = (0.5-(y+(i/2)*0.5+0.25)/N-slip.y)*1.5/slip.size+0.475;
                let eye = right*u+v(0,t,0);
                var best: f32 = -1e9;
                for b in balls() {
                    let o = eye-b.p;
                    let c = length_sq(o-toward*dot(o,toward));
                    if c < b.r*b.r { best = max(best,sqrt(b.r*b.r-c)-dot(o,toward)); }
                }
                let z = (eye+toward*best).z;
                sum += if best < -1e8 { v(0,255,0) } else if z > 0 { v(200,30,30) } else { v(30,30,200) };
            }
            let at = 4*(((k/columns)*N+y)*columns*N+(k%columns)*N+x);
            pixels[at] = floor(sum.x/4) as u8;
            pixels[at+1] = floor(sum.y/4) as u8;
            pixels[at+2] = floor(sum.z/4) as u8;
        } }
    }
}

fn turns() -> f32[8] { [0,45,90,135,180,225,270,315] }

fn gap(s: const Scene&, base: float3) -> f64 {
    var sum: f64 = 0;
    for p in s.positions { sum += abs(exact(p+base)); }
    sum/s.positions.len
}

struct Score { mean: f64, p95: f32, colors: f32, worst_view: f32, off: f32 }

fn judge(slips: const Slip[:], align: bool, yaws: const f32[:]) -> Score {
    var pixels: u8[>..] = [];
    sheet(pixels,slips,4);
    var d = carve::Drawings {};
    assert(carve::add(d,pixels[..],4*N,2*N,yaws,4) == "" && d.views.len == 8);
    var s = Scene {};
    var r = carve::Report {};
    let id,material,error = carve::build(s,d,r,carve::Settings { height: 0.95,detail: 72,roundness: 1,align: align },
                                         carve::Paint { triangles: 6000,texture: 256 });
    if error != "" { fail(error); }
    assert(id == 0 && s.meshes.len == 1 && r.triangles <= 6000 && r.triangles > 4000);
    let truth = turns();
    var off: f32 = 0;
    for view,k in d.views { off = max(off,abs(view.yaw-truth[k])); }
    let texture = material.texture;
    // Every edge joins two faces with opposite winding. Patches split
    // vertices, so match them by position.
    var ids = dictionary<shell::Position,i32> {};
    var edges = dictionary<i64,i32> {};
    var weld: i32[>..] = [];
    for p,i in s.positions { weld.push(get_or_insert(ids,shell::Position { p },i as i32)); }
    var volume: f64 = 0;
    for f in s.faces {
        let q = [weld[f.x],weld[f.y],weld[f.z]];
        for a,k in q {
            let b = q[(k+1)%3];
            let count .= get_or_insert(edges,(min(a,b) as i64)<<32|max(a,b),0);
            count += if a < b { 1 } else { -1 };
        }
        volume += dot(s.positions[f.x],cross(s.positions[f.y],s.positions[f.z]))/6;
    }
    edges.each() { a,n => assert(n == 0); }
    assert(volume > 0.02);
    // No texel belongs to two faces.
    var used: u8[>..] = [];
    used.resize(256*256,0);
    for f in s.faces {
        let a = s.uvs[f.x];
        let b = s.uvs[f.y];
        let c = s.uvs[f.z];
        carve::fill(double2 { a.x,a.y }*256+double2 { 1e-5,1e-5 },double2 { b.x,b.y }*256+double2 { 1e-5,1e-5 },
                    double2 { c.x,c.y }*256+double2 { 1e-5,1e-5 },256,256) { x,y,u,w =>
            assert(used[y*256+x] == 0);
            used[y*256+x] = 1;
        }
    }
    // Outlines fix the shape but not where it stands. Slide it over the
    // exact one before measuring.
    var base = v(0,0,-0.11);
    var step: f32 = 0.02;
    for round in 6 {
        for pass in 4 {
            for way in [v(step,0,0),v(-step,0,0),v(0,0,step),v(0,0,-step)] {
                if gap(s,base+way) < gap(s,base) { base += way; }
            }
        }
        step *= 0.5;
    }
    var all: f32[>..] = [];
    for p in s.positions { all.push(abs(exact(p+base))); }
    var right = 0;
    var tried = 0;
    stable_sort(all[..]) { a,b => a < b }
    var worst: f32 = 0;
    for k in 8 { worst = max(worst,r.disagreement[k]); }
    for p,i in s.positions {
        let z = p.z+base.z;
        if abs(z) < 0.03 || p.y < 0.05 { continue; }
        let c = texture::sample(s,texture,s.uvs[i],p);
        tried++;
        if (c.x > c.z) == (z > 0) { right++; }
    }
    Score { gap(s,base),all[all.len*95/100],(right as f32)/tried,worst,off }
}

fn expect(problem: const u8[:], want: const u8[:]) {
    if problem != want { print("expected '",want,"', got '",problem,"'"); fail("wrong message"); }
}

fn refuse(pixels: const u8[:], w: i64, h: i64, yaws: const f32[:], columns: i64, want: const u8[:]) {
    var d = carve::Drawings {};
    expect(carve::add(d,pixels,w,h,yaws,columns),want);
    assert(d.views.len == 0 && d.cover.len == 0 && d.color.len == 0);
}

// Failed input leaves the drawings and the scene as they were.
fn reject() {
    var plain: Slip[2] = [Slip {};2];
    var pixels: u8[>..] = [];
    sheet(pixels,plain[..],2);
    let two: f32[2] = [0,90];
    refuse(pixels[..100],2*N,N,two[..],2,"expected four RGBA bytes per pixel");
    refuse(pixels[..],2*N,N,two[..],3,"invalid sheet columns");
    let lost: f32[2] = [0,NAN];
    refuse(pixels[..],2*N,N,lost[..],2,"invalid view angle");
    var blank: u8[>..] = [];
    blank.append(pixels);
    for i in 2*N*N { for k in 3 { blank[4*i+k] = 90; } }
    refuse(blank[..],2*N,N,two[..],2,"a view is empty or too small");
    for i in 2*N*N { blank[4*i] = ((i*37)%256) as u8; }
    refuse(blank[..],2*N,N,two[..],2,"needs a flat backdrop, or a transparent one");
    // A bar through both cells joins the two drawings.
    blank.clear();
    blank.append(pixels);
    for y in N/3..2*N/3 { for x in N/3..2*N-N/3 { blank[4*(y*2*N+x)] = 200; blank[4*(y*2*N+x)+1] = 0; } }
    refuse(blank[..],2*N,N,two[..],2,"two views touch, leave space between them");

    var d = carve::Drawings {};
    var s = Scene {};
    var r = carve::Report {};
    let facing: f32[2] = [0,180];
    assert(carve::add(d,pixels[..],2*N,N,facing[..],2) == "");
    let a,b,flat = carve::build(s,d,r);
    expect(flat,"carving needs views from two different sides");
    let c,e,size = carve::build(s,d,r,carve::Settings { height: 0 });
    expect(size,"invalid height in metres");
    let g,h,count = carve::build(s,d,r,carve::Settings {},carve::Paint { triangles: 10 });
    expect(count,"choose 200 to 500,000 triangles");
    assert(s.meshes.len == 0 && s.textures.len == 0 && s.positions.len == 0);
}

// A transparent picture needs no key. Hidden colours never reach the model.
fn cutout() {
    var plain: Slip[2] = [Slip {};2];
    var pixels: u8[>..] = [];
    sheet(pixels,plain[..],2);
    var keyed = carve::Drawings {};
    let two: f32[2] = [0,90];
    assert(carve::add(keyed,pixels[..],2*N,N,two[..],2) == "");
    for i in 2*N*N { if pixels[4*i+1] > 150 { pixels[4*i+3] = 0; } }
    var clear = carve::Drawings {};
    assert(carve::add(clear,pixels[..],2*N,N,two[..],2) == "");
    for k in 2 {
        let a = keyed.views[k];
        let b = clear.views[k];
        assert(abs(a.area-b.area) < 0.03*a.area && abs(a.width-b.width) <= 2 && abs(a.height-b.height) <= 2);
    }
    for c in clear.color { assert(c.y < 0.2); }
    for c in keyed.color { assert(c.y < 0.2); }
}

// A sheet of flat, camera-facing normals can shade the model, but
// neighbouring cameras disagree on every world direction. The surface
// must stay put. Reject mismatched masks even if the image size is right.
fn flat_relief() {
    let angles = turns();
    var pixels: u8[>..] = [];
    var plain: Slip[8] = [Slip {};8];
    sheet(pixels,plain[..],4);
    var d = carve::Drawings {};
    assert(carve::add(d,pixels[..],4*N,2*N,angles[..],4) == "");
    for i in 8*N*N {
        let visible = pixels[4*i+1] < 145;
        pixels[4*i] = 128;
        pixels[4*i+1] = 128;
        pixels[4*i+2] = 255;
        if !visible { pixels[4*i+3] = 0; }
    }
    expect(carve::relief(d,pixels[..],4*N,2*N),"");
    var s = Scene {};
    var report = carve::Report {};
    let id,material,error = carve::build(s,d,report,carve::Settings { detail: 64 },
                                         carve::Paint { triangles: 2000,texture: 256 });
    expect(error,"");
    assert(id == 0 && report.moved == 0 && report.mapped > 0 && material.normal_texture >= 0);
    for y in N {
        for x in N { pixels[4*(y*4*N+x)+3] = 0; }
    }
    expect(carve::relief(d,pixels[..],4*N,2*N),"relief outline differs from a drawing");
    assert(d.normals.len == 0);
}

// A raised detail faces up in the world. The portable map and the
// renderer's UV frame use opposite green directions for that same slope.
fn raised_detail() {
    var m = Mesh {};
    for p in [v(0,0,0),v(1,0,0),v(0,1,0)] {
        mesh_vertex(m,p,v(0,0,1),float2 { p.x,p.y });
    }
    mesh_face(m,0,1,2);
    for up in [false,true] {
        var directions: float3[64] = [v(0,0.6,0.8);64];
        var mask: u8[64] = [0;64];
        var tangents: float4[>..] = [];
        assert(carve::tangent_map(directions[..],mask[..],m,8,tangents,up) > 0);
        let q = directions[6*8+1]*2-float3_1;
        let t = tangents[0];
        assert(t.w == (if up { 1 } else { -1 }));
        assert(length(v(q.x,q.y*t.w,q.z)-v(0,0.6,0.8)) < 0.0001);
    }
}

fn main() {
    reject();
    cutout();
    raised_detail();
    flat_relief();
    var plain: Slip[8] = [Slip {};8];
    let a = judge(plain[..],true,turns()[..]);
    print("exact drawings: ",a.mean," m mean, ",a.p95," m p95, ",a.colors," colours, ",a.worst_view," mismatch");
    assert(a.mean < 0.02 && a.p95 < 0.07 && a.colors > 0.95 && a.worst_view < 0.08 && a.off == 0);
    // Move and resize the drawings. The carver has to find that again.
    var loose = plain;
    let dx: f32[8] = [0,0.03,-0.03,0.02,0.02,-0.02,0.03,-0.03];
    for &q,k in loose { q.x = dx[k]; q.y = dx[(k+3)%8]*0.7; q.size = 1+dx[(k+5)%8]; }
    let b = judge(loose[..],true,turns()[..]);
    print("loose drawings: ",b.mean," m mean, ",b.p95," m p95, ",b.colors," colours, ",b.worst_view," mismatch");
    assert(b.mean < 0.02 && b.p95 < 0.07 && b.colors > 0.95 && b.worst_view < 0.08);
    // Name the wrong angle for every halfway view. The outlines tell.
    let guess: f32[8] = [0,25,90,152,180,243,270,300];
    let e = judge(plain[..],true,guess[..]);
    print("wrong angles: ",e.mean," m mean, ",e.worst_view," mismatch, ",e.off," degrees off");
    assert(e.mean < 0.025 && e.worst_view < 0.1 && e.off <= 8);
    // One drawing that faces the wrong way has to stand out.
    var wrong = plain;
    wrong[1].mirror = true;
    let c = judge(wrong[..],true,turns()[..]);
    print("mirrored drawing: ",c.worst_view," mismatch");
    assert(c.worst_view > 0.2);
}
