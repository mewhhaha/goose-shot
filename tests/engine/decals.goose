import shot from "../../src";
import crest from "../../studies";
import os;

fn frame(s: Scene&, prefix: const u8[:], pose: i64) {
    var image: float3[>..] = [];
    let moved = pose == 1;
    let angle: f32 = if moved { 0.46 } else if pose == 2 { 3.14159265 } else { 0 };
    s.instances[0].transform = Transform { translation:if moved { v(0.13,-0.08,0.07) } else { float3_0 },
        rotation:spin(v(0,1,0),angle),scale:if pose == 3 { v(-0.88,1.08,0.79) } else { float3_1 } };
    s.camera = Camera { eye:v(0,0,4),aim:float3_0,ortho_height:2.4 };
    for pass,i in [Pass.Albedo,Pass.Roughness,Pass.Metallic,Pass.Normal,Pass.Emission] {
        let cfg = Render { width:256,height:256,spp:1,pass:pass };
        render(s,cfg,image);
        assert(write_file_atomic(str("build/decals/",prefix,"-",pose,"-",i+1,".rgb"),bytes_of(image[..])));
        if pose == 1 && pass == Pass.Albedo {
            expect(save_frame(str("build/decals/",prefix,"-1.png"),cfg,Grade {},image));
        }
    }
}

fn expect(err: const u8[:]) {
    if err != "" { print(err); }
    assert(err == "");
}

fn main() {
    var s = Scene {};
    crest::shield(s,Transform {});
    // A third mark gives the independent reader a nonzero normal
    // and emission signal separate from the logo and fingerprint.
    let x: f32 = -0.56;
    let y: f32 = -0.52;
    let mask,problem = texture_rgba(s,1,1,[0,0,0,204],false);
    expect(problem);
    let relief = decal::Projector { receiver:0,id:9,order:2,center:v(x,y,crest::height(x,y)),
        outward:unit(v(0.47*x,0.47*y,1)),size:float2 { 0.17,0.18 },edge:0.16,
        mask:mask,channel:ScalarChannel.Alpha,
        paint:decal::Paint { normal:v(-0.3,0.24,0.87),normal_mix:1,emission:v(0.75,0.1125,0.3875),emission_mix:0.87 } };
    expect(decal::place(s,relief));
    let parent = add_node(s,-1,Transform {},"Stand");
    add_node(s,parent,Transform {},"Crest",0);
    expect(decal::save(s,"build/decals/live"));
    for pose in 4 { frame(s,"goose",pose); }
    s.instances[0].transform = Transform {};
    let id = decal::find(s,0,23);
    let print0 = s.decals[id];
    s.decals[id].opacity = 0;
    frame(s,"lift",0);
    s.decals[id] = print0;
    s.decals[id].center = v(0.58,-0.52,crest::height(0.58,-0.52));
    frame(s,"shift",0);
    s.decals[id] = print0;
    expect(decal::bake(s,0,[11],2048,1024));
    expect(decal::save(s,"build/decals/partial"));
    expect(decal::bake(s,0,[],2048,1024));
    expect(save_scene(s,"build/decals/static.glb"));
    var read = Scene {};
    expect(load_scene(read,"build/decals/static.glb"));
    assert(read.decals.len == 0 && read.instances.len == 1);
    for pose in 4 { frame(read,"roundtrip",pose); }
}
