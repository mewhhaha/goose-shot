// A clay puppet and a separate, editable quad cage. All three openings
// share vertices with the surrounding face along their outer rails.
namespace puppet;
import shot from "../src";

let radii = float3 { 1,1.08,0.87 };
let cells = 20;
let stride = cells+1;

struct Feature { x0: i64, y0: i64, x1: i64, y1: i64, rx: f32, ry: f32 }
let left_eye = Feature { 2,10,8,14,0.215,0.111 };
let right_eye = Feature { 12,10,18,14,0.215,0.111 };
let lips = Feature { 5,3,15,7,0.326,0.064 };

fn sculpt(high: Mesh&) {
    var s = clay::Session {};
    let start = clay::field(s,clay::Grid { voxel: 0.03125 }) { q => length(q/radii)-1 };
    assert(start == "");
    let plane = clay::Plane { v(1,0,0) };
    assert(clay::stroke(s,clay::Brush { clay::Tool.Add,0.24,0.37 },[v(0,-0.064,0.888)]) == "");
    let cheek = clay::Brush { tool: clay::Tool.Add,radius: 0.31,strength: 0.11,mirror: plane };
    assert(clay::stroke(s,cheek,[v(0.52,-0.135,0.73)]) == "");
    let socket = clay::Brush { tool: clay::Tool.Carve,radius: 0.265,strength: 0.16,mirror: plane };
    assert(clay::stroke(s,socket,[v(0.439,0.19,0.78)]) == "");
    let brow = clay::Brush { tool: clay::Tool.Add,radius: 0.125,strength: 0.084,mirror: plane };
    assert(clay::stroke(s,brow,[v(0.25,0.365,0.793),v(0.4,0.425,0.729),v(0.56,0.39,0.65)]) == "");
    let _,err = clay::remesh(high,s);
    assert(err == "");
}

fn index(x: i64, y: i64, z: i64) -> i64 { x+stride*(y+stride*z) }

fn coords(side: i64, i: i64, j: i64) -> i64 {
    if side == 0 { return index(i,j,cells); }
    if side == 1 { return index(cells-i,j,0); }
    if side == 2 { return index(cells,j,cells-i); }
    if side == 3 { return index(0,j,i); }
    if side == 4 { return index(i,cells,cells-j); }
    return index(i,0,j);
}

fn anchor(x: f32, y: f32,z: f32) -> retopo::Anchor {
    let n = normalize(v(x,y,z)*(2.0/cells)-float3_1);
    return retopo::Anchor { n*radii,normalize(n/radii) };
}

fn opening(i: i64,j: i64) -> bool {
    for f in [left_eye,right_eye,lips] {
        if i >= f.x0 && i < f.x1 && j >= f.y0 && j < f.y1 { return true; }
    }
    return false;
}

fn shell_cage(m: cage::Model&, ids: i64[:], pins: retopo::Pin[>..]&, seams: cage::Pair[>..]&,
              w: const World&, tree: const Tree&) {
    for side in 6 {
        for j in cells {
            for i in cells {
                if side == 0 && opening(i,j) { continue; }
                let keys = [coords(side,i,j),coords(side,i+1,j),coords(side,i+1,j+1),coords(side,i,j+1)];
                for key in keys {
                    if ids[key] >= 0 { continue; }
                    let q = anchor(key%stride,(key/stride)%stride,key/stride/stride);
                    let p,err = retopo::snap(w,tree,q);
                    assert(err == "");
                    ids[key] = cage::point(m,p.p);
                    pins.push(p);
                }
                let a = ids[keys[0]];
                let b = ids[keys[1]];
                let c = ids[keys[2]];
                let d = ids[keys[3]];
                cage::quad(m,a,b,c,d);
                if side < 4 && j == 0 { seams.push(cage::Pair { a,b }); }
                if side < 4 && j == cells-1 { seams.push(cage::Pair { c,d }); }
                if side < 2 && i == 0 { seams.push(cage::Pair { d,a }); }
                if side < 2 && i == cells-1 { seams.push(cage::Pair { b,c }); }
            }
        }
    }
    assert(cage::seal(m) == "");
}

fn feature(m: cage::Model&, band: retopo::Band&, w: const World&, tree: const Tree&,
           ids: const i64[:], pins: const retopo::Pin[:], f: Feature) {
    let cx = (f.x0+f.x1)/2;
    let cy = (f.y0+f.y1)/2;
    let count = 2*(f.x1-f.x0+f.y1-f.y0);
    var path: retopo::Anchor[>..] = [];
    for i in 96 {
        let t = (2*PI*i/96) as f32;
        path.push(anchor(cx+trig::cos(t)*f.rx*cells*0.5,cy+trig::sin(t)*f.ry*cells*0.5,cells));
    }
    var inner = retopo::Guide {};
    assert(retopo::draw(inner,w,tree,path,count,true) == "");
    var outer = retopo::Guide {};
    outer.closed = true;
    var rail: i64[>..] = [];
    var x = f.x1;
    var y = cy;
    for i in count {
        let id = ids[index(x,y,cells)];
        rail.push(id);
        outer.samples.push(pins[id]);
        if x == f.x1 && y < f.y1 { y++; }
        else if y == f.y1 && x > f.x0 { x--; }
        else if x == f.x0 && y > f.y0 { y--; }
        else { x++; }
    }
    let err = retopo::strip(m,band,w,tree,inner,outer,3,retopo::Limits {},[],rail);
    if err != "" { print(err); }
    assert(err == "");
}

fn build(m: cage::Model&, left: retopo::Band&, right: retopo::Band&, mouth: retopo::Band&,
         seams: cage::Pair[>..]&, w: const World&, tree: const Tree&) {
    var ids: i64[>..] = [];
    ids.resize(stride*stride*stride,-1);
    var pins: retopo::Pin[>..] = [];
    shell_cage(m,ids,pins,seams,w,tree);
    feature(m,left,w,tree,ids,pins,left_eye);
    feature(m,right,w,tree,ids,pins,right_eye);
    feature(m,mouth,w,tree,ids,pins,lips);
}

fn expression(moves: retopo::Move[>..]&, src: const cage::Model&, band: const retopo::Band&, scale: f32) {
    let count = band.count;
    for j in band.rows {
        let weight = 1-(j as f32)/band.rows;
        for i in count {
            let a = src.points[band.points[i]];
            let b = src.points[band.points[(count-i)%count]];
            let y = (a.y-b.y)*0.5*scale*weight;
            moves.push(retopo::Move { band.points[i+j*count],v(0,y,0) });
        }
    }
}

fn to_atlas(dst: Mesh&, out: unwrap::Layout&, map: cage::RenderMap&, src: const cage::Model&, seams: const cage::Pair[:]) {
    assert(cage::triangulate(dst,map,src) == "");
    var first: i32[>..] = [];
    first.resize(src.points.len,-1);
    for id,i in map.vertices { first[id] = i as i32; }
    var cuts: unwrap::Seam[>..] = [];
    for e in seams { cuts.push(unwrap::Seam { first[e.a],first[e.b] }); }
    let cfg = unwrap::Settings { width: 512,height: 512,density: 82,gutter: 8,angle: 180,distortion: 1.75 };
    let err = unwrap::pack(dst,out,cfg,cuts);
    if err != "" { print(err," at face ",out.failed_face); }
    assert(err == "");
}

// Propagate changes through both render splits and chart splits. Preserve
// the game mesh's fixed triangles even if a posed quad changes diagonal.
fn deltas(out: rig::Delta[>..]&, low: const Mesh&, base: const cage::Model&,
          map: const cage::RenderMap&, atlas: const unwrap::Layout&, moves: const retopo::Move[:]) {
    var pose = cage::Model {};
    assert(retopo::pose(pose,base,moves) == "");
    var posed = Mesh {};
    var render = cage::RenderMap {};
    assert(cage::triangulate(posed,render,pose) == "" && render.vertices == map.vertices);
    for id,i in atlas.source {
        let p = posed.positions[id]-low.positions[i];
        let n = posed.normals[id]-low.normals[i];
        if p != float3_0 || n != float3_0 { out.push(rig::Delta { i,p,n }); }
    }
}

fn game(path: const u8[:], ids: i64[>..]&, high: const Mesh&, base: const cage::Model&,
        seams: const cage::Pair[:], left: const retopo::Band&, right: const retopo::Band&,
        mouth: const retopo::Band&) {
    var low = Mesh {};
    var atlas = unwrap::Layout {};
    var map = cage::RenderMap {};
    to_atlas(low,atlas,map,base,seams);
    assert(atlas.charts.len == 6);
    for i in atlas.source { ids.push(map.vertices[i]); }
    var result = normal_bake::Result {};
    let cfg = normal_bake::Settings { width: 512,height: 512,outward: 0.045,inward: 0.045,padding: 4,uv_set: 1 };
    let err = normal_bake::project(result,high,low,cfg);
    assert(err == "" && result.stats.hits > 78000 && result.stats.missed == 0);
    print("Baked ",result.stats.hits," samples on six islands, ",high.faces.len," to ",low.faces.len," triangles");
    var s = Scene {};
    let id,issue = texture_linear(s,512,512,result.pixels);
    assert(issue == "");
    let mesh = add_mesh(s,low);
    instance(s,mesh,Transform {},Material { albedo: v(0.255,0.65,0.62),roughness: 0.38,clearcoat: 0.32,
                                           normal_texture: id,uv_sets: UVSets { normal: 1 } });
    var moves: retopo::Move[>..] = [];
    var blink: rig::Delta[>..] = [];
    var jaw: rig::Delta[>..] = [];
    expression(moves,base,left,-0.89);
    expression(moves,base,right,-0.89);
    deltas(blink,low,base,map,atlas,moves);
    moves.clear();
    expression(moves,base,mouth,0.84);
    deltas(jaw,low,base,map,atlas,moves);
    let shapes = [MorphTarget { "Blink",blink[..] },MorphTarget { "Open",jaw[..] }];
    let times: f32[5] = [0,0.42,0.6,0.79,1.26];
    let values: f32[10] = [0,0,0,0.26,1,1,0,1,0,0];
    let curve = CurveTrack { 0,"weights",times[..],values[..] };
    let msg,_ = save_morphs(s,path,mesh,shapes,[],[curve],"Greeting");
    assert(msg == "");
}
