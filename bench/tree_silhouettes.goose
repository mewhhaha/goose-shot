// Reproducible, orthographic inspection sheet and one cutout per species.
// All variants share the same 8 × 8 world-unit window and root anchor.
import shot from "../src";
import os;

let TILE = 224;
let SIDE = 2*TILE;
let COLS = 5;

fn project_tree(p: float3, side: bool) -> float3 {
    let x = if side { -p.z } else { p.x };
    let depth = if side { p.x } else { p.z };
    return v(SIDE*(0.5+x/8),SIDE*(0.93-p.y/8),depth);
}

fn edge_tree(a: float3, b: float3, x: f32, y: f32) -> f32 {
    (b.x-a.x)*(y-a.y)-(b.y-a.y)*(x-a.x)
}

fn draw_tree(depth: f32[>..]&, rgb: float3[>..]&, m: const Mesh&, side: bool, color: float3) {
    var points: float3[>..] = [];
    for pt in m.positions {
        let q = project_tree(pt,side);
        assert(q.x > 0 && q.y > 0 && q.x < SIDE && q.y < SIDE);
        points.push(q);
    }
    let light = normalize(v(-0.45,0.82,0.36));
    for f in m.faces {
        let a = points[f.x];
        let b = points[f.y];
        let c = points[f.z];
        let area = edge_tree(a,b,c.x,c.y);
        if abs(area) < 1e-6 { continue; }
        let lo = min3(a,min3(b,c));
        let hi = max3(a,max3(b,c));
        let n = normalize(m.normals[f.x]+m.normals[f.y]+m.normals[f.z]);
        let sun = abs(dot(n,light));
        let shade = color*(0.48+0.72*sun);
        for y in (floor(lo.y) as i64)..(ceil(hi.y) as i64) {
            for x in (floor(lo.x) as i64)..(ceil(hi.x) as i64) {
                let v0 = edge_tree(c,a,x+0.5,y+0.5)/area;
                let w = edge_tree(a,b,x+0.5,y+0.5)/area;
                let u = 1-v0-w;
                if min(u,min(v0,w)) < 0 { continue; }
                let d = a.z*u+b.z*v0+c.z*w;
                let i = y*SIDE+x;
                if d > depth[i] {
                    depth[i] = d;
                    rgb[i] = shade*(0.85+0.045*d);
                }
            }
        }
    }
}

fn capture(cards: Scene&, sheet: u8[>..]&, row: i64, col: i64, wood: const Mesh&,
           leaves: const Mesh&, tint: float3) {
    var depth: f32[>..] = [];
    var rgb: float3[>..] = [];
    depth.resize(SIDE*SIDE,-100);
    rgb.resize(SIDE*SIDE,float3_0);
    draw_tree(depth,rgb,wood,col == 1,v(117,83,56));
    draw_tree(depth,rgb,leaves,col == 1,tint);
    var cutout: u8[>..] = [];
    var covered = 0;
    for y in TILE {
        for x in TILE {
            let at = (col*TILE+x+(row*TILE+y)*COLS*TILE)*3;
            var sum = float3_0;
            var hits = 0;
            for dy in 2 {
                for dx in 2 {
                    let i = (2*y+dy)*SIDE+2*x+dx;
                    sum += rgb[i];
                    if depth[i] > -100 { hits += 1; }
                }
            }
            covered += hits;
            let col0 = sum/max(hits,1);
            let final = (sum+v(241,242,236)*(4-hits))*0.25;
            for channel,j in [final.x,final.y,final.z] { sheet[at+j] = floor(channel) as u8; }
            if col == 0 {
                for channel in [col0.x,col0.y,col0.z] {
                    cutout.push(floor(channel) as u8);
                }
                cutout.push(((hits*255+2)/4) as u8);
            }
        }
    }
    assert(covered > 0);
    print("species ",row,", view ",col,", covered samples ",covered);
    if col == 0 {
        var encoded: u8[>..] = [];
        png::encode(encoded,TILE,TILE,cutout,true,true);
        assert(write_file_atomic(str("build/tree-",row,".png"),encoded));
        var rgba: u8[>..] = [];
        let w,h,err = png::decode(encoded,rgba,true);
        assert(err == "" && w == TILE && h == TILE && rgba == cutout);
        let id,issue = texture_rgba(cards,TILE,TILE,rgba);
        assert(issue == "");
        let mat = Material { albedo: float3_1, roughness: 1, texture: id, alpha_mask: true };
        instance(cards,0,at(v(8*(row-1),0,0)),mat);
    }
}

fn main() {
    var sheet: u8[>..] = [];
    sheet.resize(COLS*TILE*3*TILE*3,0);
    var cards = Scene {};
    var quad = Mesh {};
    rectangle(quad,v(0,3.44,0),v(8,0,0),v(0,8,0));
    assert(add_mesh(cards,quad) == 0);
    let colors = [v(106,159,57),v(48,122,84),v(148,185,69)];
    for p,row in [species::oak(),species::pine(),species::willow()] {
        var wood = Mesh {};
        var leaves = Mesh {};
        var tree = species::Tree {};
        assert(species::grow(wood,leaves,tree,p) == "");
        capture(cards,sheet,row,0,wood,leaves,colors[row]);
        capture(cards,sheet,row,1,wood,leaves,colors[row]);
        assert(species::season(leaves,tree,true));
        capture(cards,sheet,row,3,wood,leaves,colors[row]);
        assert(species::grow(wood,leaves,tree,p,species::Stage.Mature,species::Detail.Reduced) == "");
        capture(cards,sheet,row,2,wood,leaves,colors[row]);
        assert(species::grow(wood,leaves,tree,p,species::Stage.Sapling) == "");
        capture(cards,sheet,row,4,wood,leaves,colors[row]);
    }
    assert(save_scene(cards,"build/tree-cards.glb") == "");
    assert(save_rgb("build/species-views.png",COLS*TILE,3*TILE,sheet) == "");
}
