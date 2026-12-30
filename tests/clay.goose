import shot from "../src";
import clay_form from "../bench";
import os;
import dictionary;

fn check_closed(m: const Mesh&) {
    var counts = dictionary<i64,i32> {};
    for f in m.faces {
        let ids = [f.x,f.y,f.z];
        for i in 3 {
            let key = ((ids[i] as i64)<<32)|ids[(i+1)%3];
            let count .= get_or_insert(counts,key,0);
            count++;
            assert(count == 1);
        }
    }
    for f in m.faces {
        let ids = [f.x,f.y,f.z];
        for i in 3 {
            let key = ((ids[(i+1)%3] as i64)<<32)|ids[i];
            assert(get_or_insert(counts,key,0) == 1);
        }
    }
    // One connected, genus-zero cub.
    assert(2*m.positions.len-m.faces.len == 4);
}

fn portrait_test() {
    var s = clay::Session {};
    portrait::sculpt(s,0.03125);
    let p = s.layout;
    assert(!p.thin && p.samples == 97*97*97 && p.bytes == p.samples*12);
    assert(s.strokes[0].visited < p.samples/20 && s.strokes[0].changes > 1000);
    assert(s.strokes[4].dabs == 5 && s.strokes[s.cursor-1].changes > 0);
    assert(clay::sample(s,v(0.39,-0.17,0.69)) < -0.07);
    assert(clay::sample(s,v(0.311,0.174,0.72)) > 0.08);
    assert(clay::sample(s,v(0,-0.06,0.97)) < 0);
    var done = clay::Checkpoint {};
    clay::checkpoint(done,s);
    var mesh = Mesh {};
    let _,err = clay::remesh(mesh,s);
    assert(err == "" && mesh.positions.len > 12000);
    check_closed(mesh);
    var scene = Scene {};
    instance(scene,add_mesh(scene,mesh),Transform {},Material {});
    assert(save_scene(scene,"build/tests/clay.glb") == "");
    assert(clay::undo(s));
    var masked = 0;
    var softened = 0;
    for z in p.nz {
        for y in p.ny {
            for x in p.nx {
                let i = clay::index(p,x,y,z);
                let j = clay::index(p,p.nx-1-x,y,z);
                assert(abs(done.distance[i]-done.distance[j]) < 0.000001 && done.mask[i] == done.mask[j]);
                if done.mask[i] == 1 {
                    assert(s.distance[i] == done.distance[i]);
                    masked++;
                } else if done.mask[i] > 0 && s.distance[i] != done.distance[i] { softened++; }
            }
        }
    }
    assert(masked > 100 && softened > 10 && done.mask == s.mask);
    assert(clay::save(s,"build/tests/bear.clay") == "");
    var replay = clay::Session {};
    assert(clay::load(replay,"build/tests/bear.clay") == "");
    assert(replay.cursor == s.cursor && s.strokes == replay.strokes && replay.distance == s.distance && replay.mask == s.mask);
    assert(clay::redo(s) && !clay::redo(s) && clay::redo(replay));
    assert(s.distance == done.distance && s.distance == replay.distance && clay::restore(replay,done));
    var m = Mesh {};
    let _,issue = clay::remesh(m,replay);
    assert(issue == "" && m.positions == mesh.positions && m.normals == mesh.normals && m.faces == mesh.faces);
    let coarse,check = clay::remesh(m,s,0.0625);
    assert(check == "" && coarse.thin && m.faces.len < mesh.faces.len/2);
    check_closed(m);
    let _,bad = clay::remesh(m,s,0.001);
    assert(bad != "" && m.faces.len > 0);
    assert(clay::resample(replay,s,0.0625) == "" && replay.layout.thin);
    assert(replay.cursor == s.cursor && replay.points == s.points && !clay::restore(replay,done));
    while clay::undo(s) {}
    assert(s.distance == s.base && s.cursor == 0);
    for f in s.mask { assert(f == 0); }
    var empty = clay::Checkpoint {};
    clay::checkpoint(empty,s);
    assert(clay::restore(s,done));
    var edit = s.strokes[0].brush;
    edit.strength = 0.1;
    assert(clay::replace(s,0,edit,[v(0.39,-0.17,0.69)]) == "");
    assert(s.distance != done.distance && !clay::restore(s,done));
    assert(clay::restore(s,empty));
    while clay::redo(s) {}
    assert(s.cursor == done.cursor && s.distance != done.distance && s.mask == done.mask);
    let cursor = s.cursor;
    assert(clay::undo(s) && clay::undo(s));
    assert(clay::stroke(s,edit,[v(0.35,-0.1,0.74)]) == "" && !clay::redo(s));
    assert(s.strokes.len == cursor-1);
    print("Sculpted ",mesh.faces.len," triangles with ",masked," protected and ",softened," feathered samples");
}

fn sources() {
    var s = clay::Session {};
    let grid = clay::Grid { voxel: 0.125 };
    var m = Mesh {};
    box(m,float3_1);
    assert(clay::from_mesh(s,m,grid) == "");
    assert(clay::sample(s,float3_0) == -0.5 && clay::sample(s,v(1,0,0)) == 0.5);
    assert(abs(clay::sample(s,v(0.75,0.75,0.75))-sqrt(0.1875)) < 0.00001);
    for &f in m.faces { swap(f.y,f.z); }
    assert(clay::from_mesh(s,m,grid) == "" && clay::sample(s,float3_0) == -0.5);
    m.faces.pop();
    assert(clay::from_mesh(s,m,grid) != "" && clay::sample(s,float3_0) == -0.5);
    m.faces[0].x = -1;
    assert(clay::from_mesh(s,m,grid) != "");
    let err = clay::field(s,grid) { q =>
        sdf::union(sdf::sphere(q-v(0.48,0,0),0.42),sdf::sphere(q+v(0.48,0,0),0.42))
    };
    assert(err == "" && clay::sample(s,float3_0) > 0);
    assert(clay::stroke(s,clay::Brush { clay::Tool.Add,0.5,0.5 },[float3_0]) == "");
    assert(clay::sample(s,float3_0) < 0);
    let _,issue = clay::remesh(m,s);
    assert(issue == "");
    check_closed(m);
}

fn symmetry() {
    var s = clay::Session {};
    var same = clay::Session {};
    let x = clay::Plane { v(1,0,0) };
    let y = clay::Plane { v(0,1,0) };
    let z = clay::Plane { v(0,0,1) };
    // At a hard boundary even a one-ULP difference can unmask one side.
    for size in [0.05,0.10,0.12] {
        assert(clay::sphere(s,clay::Grid { voxel:size as f32 },float3_0,0.8) == "");
        let b = clay::Brush { clay::Tool.Mask,0.2,1,0,0.33,x,y,z };
        assert(clay::stroke(s,b,[v(0.5,0.5,0.5)]) == "");
        let p = s.layout;
        assert(s.strokes[0].changes > 0);
        for i in p.samples {
            assert(s.mask[i] == s.mask[p.samples-1-i]);
            assert(s.distance[i] == s.distance[p.samples-1-i]);
        }
        assert(clay::stroke(s,clay::Brush { clay::Tool.Pull,0.5 },[v(0,0,0.72),v(0,0,0.9)]) == "");
        assert(clay::resample(same,s,p.grid.voxel) == "");
        assert(s.base == same.base && s.distance == same.distance && s.mask == same.mask);
        assert(s.changes == same.changes && s.strokes == same.strokes);
    }
    // The first step rounds up but two later coordinates coincide.
    let _,ok = clay::plan(clay::Grid { v(8388608,-1.5,-1.5),v(8388611,1.5,1.5),0.75 });
    assert(!ok);
}

fn limits() {
    var s = clay::Session {};
    let grid = clay::Grid { voxel: 0.125 };
    assert(clay::sphere(s,grid,float3_0,0.8,100) != "");
    assert(clay::sphere(s,grid,float3_0,2) != "");
    assert(clay::sphere(s,grid,float3_0,0.8) == "");
    let m = clay::Plane { v(1,0,0),0.125 };
    let n = clay::Plane { v(0,1,0) };
    let z = clay::Plane { v(0,0,1) };
    let q = v(0.5,0.5,0.5);
    assert(clay::stroke(s,clay::Brush { clay::Tool.Mask,0.2,1,0,0.15,m,n,z },[q]) == "");
    assert(clay::interpolate(s.layout,s.mask,v(-0.25,-0.5,-0.5)) == 1);
    assert(clay::stroke(s,clay::Brush { clay::Tool.Unmask,0.2,1 },[q]) == "");
    assert(clay::interpolate(s.layout,s.mask,q) == 0);
    assert(clay::stroke(s,clay::Brush { clay::Tool.Add,0.2,0.4,1,0.1,m,m },[q]) != "");
    assert(clay::stroke(s,clay::Brush { clay::Tool.Pull },[q]) != "");
    assert(clay::stroke(s,clay::Brush { clay::Tool.Pull },[q,q]) != "");
    assert(clay::stroke(s,clay::Brush { clay::Tool.Add,0.1,1 },[q,v(1e8,0,0)]) != "");
    assert(clay::stroke(s,clay::Brush { clay::Tool.Add,0.9,1 },[float3_0,v(1.5,0,0)]) != "");
    assert(s.distance == s.base && s.cursor == 2);
    assert(clay::replace(s,0,clay::Brush { clay::Tool.Add,0.2,1,0,0 },[q]) != "");
    assert(write_file_atomic("build/tests/broken.clay","GSCLAY01"));
    assert(clay::load(s,"build/tests/broken.clay") != "" && s.cursor == 2);
    var data: u8[>..] = [];
    assert(read_file("build/tests/bear.clay",data));
    data[48] = data[48]^1;
    assert(write_file_atomic("build/tests/broken.clay",data));
    assert(clay::load(s,"build/tests/broken.clay") != "" && s.cursor == 2);
    assert(clay::sphere(s,grid,float3_0,0.8,s.layout.bytes+3000) == "");
    assert(clay::stroke(s,clay::Brush { clay::Tool.Add,0.32,0.5 },[q,v(-0.5,0,0)]) != "");
    assert(s.distance == s.base && s.cursor == 0);
}

fn main() {
    portrait_test();
    sources();
    symmetry();
    limits();
}
