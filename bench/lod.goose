// Feed the stock Estuary export to this executable. Keeping the asset
// separate exercises the same local extraction and import path as a game.
import shot from "../src";
import os;

// Give each triangle its own barycentric chart for a diagnostic overlay.
fn chart(dst: Mesh&, m: const Mesh&) {
    for f in m.faces {
        let start = dst.positions.len;
        for id,k in [f.x,f.y,f.z] {
            dst.positions.push(m.positions[id]);
            dst.normals.push(m.normals[id]);
            dst.uvs.push(if k == 1 { float2 { 1,0 } } else if k == 2 { float2 { 0,1 } } else { float2_0 });
        }
        mesh_face(dst,start,start+1,start+2);
    }
}

fn compare(stage: Scene&) {
    let focus = v(0,1.26,0);
    stage.camera = Camera { eye: v(0,2.4,11),aim: focus,ortho_height: 3.2 };
    stage.environment = v(0.10,0.18,0.23);
    let cfg = Render { width: 1152,height: 288,spp: 48,bounces: 1,jobs: 2 };
    var uv: float3[>..] = [];
    var mask = cfg;
    mask.spp = 1;
    mask.width *= 3;
    mask.height *= 3;
    mask.pass = Pass.UV;
    render(stage,mask,uv);
    var floor = Mesh {};
    cyclorama(floor,50,12,-4.5,2.4,10);
    instance(stage,add_mesh(stage,floor),at(v(0,0.099,0)),Material { albedo: v(0.04,0.08,0.095),roughness: 0.9 });
    area_light(stage,v(-4,6,4),focus,v(0,1,0),4,6,v(210,186,159));
    area_light(stage,v(3,5,-3),focus,v(0,1,0),3,4,v(128,176,208));
    area_light(stage,v(5,2,6),focus,v(0,1,0),3,4,v(68,79,80));
    var image: float3[>..] = [];
    render(stage,cfg,image);
    for &pixel,i in image {
        if i%384 < 192 { continue; }
        let x = i%cfg.width;
        let y = i/cfg.width;
        var weight: f32 = 0;
        for dy in 3 {
            for dx in 3 {
                let p = uv[(y*3+dy)*mask.width+x*3+dx];
                if p == float3_0 { continue; }
                let edge = min(1-p.x-p.y,min(p.x,p.y));
                weight += 1-clamp(edge*7,0.0,1.0);
            }
        }
        pixel = lerp(pixel,v(0.01,0.046,0.047),weight*0.1);
    }
    assert(save_frame("build/lod.png",cfg,Grade {},image) == "");
}

fn main() {
    var s = Scene {};
    let file = "build/tests/lod-source.glb";
    assert(load_scene(s,file) == "");
    var m = Mesh {};
    assert(extract_mesh(m,s,0) == "");
    assert(m.faces.len == 54592);
    var chain = lod::Chain {};
    let targets = [lod::Target { ratio: 0.5 },lod::Target { ratio: 0.2 }];
    assert(lod::build(chain,m,targets) == "");
    var palette = Scene {};
    add_material(palette,s.materials[s.instances[0].material]);
    let source = lod::Source { "stone",file,0 };
    assert(lod::save("build/tests",source,chain,palette) == "");
    let counts = [54592,27296,10918];
    let argv = args();
    let show = argv.len > 1 && argv[1] == "render";
    if argv.len > 1 && argv[1] == "time" {
        var times = Timings {};
        for i in 11 {
            let start = clock_ns();
            assert(lod::build(chain,m,targets) == "");
            let ms = (clock_ns()-start)/1000000.0;
            times.times_ms.push(ms);
        }
        print("LOD build median of 11 warm runs ",median_ms(times)," ms");
    }
    var stage = Scene {};
    for item,i in chain.levels {
        print("Stone LOD",i," triangles ",item.range.face_count,", vertices ",item.range.vertex_count);
        assert(item.status == lod::Status.Reached && item.range.face_count == counts[i]);
        var mesh = Mesh {};
        assert(lod::extract(mesh,chain,i) == "");
        var loaded = Scene {};
        assert(load_scene(loaded,str("build/tests/stone-LOD",i,".glb")) == "");
        assert(loaded.positions == mesh.positions && loaded.faces == mesh.faces);
        for f,j in mesh.faces {
            let g = m.faces[chain.source_faces[item.range.first_face+j]];
            let a = cross(m.positions[g.y]-m.positions[g.x],m.positions[g.z]-m.positions[g.x]);
            let b = cross(mesh.positions[f.y]-mesh.positions[f.x],mesh.positions[f.z]-mesh.positions[f.x]);
            assert(dot(a,b) > 0);
        }
        if show {
            var copy = Mesh {};
            chart(copy,mesh);
            instance(stage,add_mesh(stage,copy),at(v((i-1)*384.0/90.0,0,0)),palette.materials[0]);
        }
    }
    if show { compare(stage); }
}
