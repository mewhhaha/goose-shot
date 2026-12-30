// A small diorama made of independent props. Duplicate the same generator
// under one parent and vary it without changing either of its neighbors.
import shot from "../../src";
import headland from "../../library";

fn draw(s: Scene&, f: Frame) {
    let seed = f.param("seed") as u32;
    let root = add_node(s,-1,Transform {},"Headland");
    var shoal = Mesh {};
    lathe_profile(shoal,[float2 { 0,-0.21 },float2 { 1.31,-0.21 },
        float2 { 1.43,-0.14 },float2 { 1.47,-0.05 },float2 { 1.435,0 },
        float2 { 0,0 }],32,20,true);
    let sand = headland::finish(s,"Sand",Material { albedo:v(0.58,0.44,0.285),roughness:0.91 });
    headland::part(s,root,"Shoal",add_mesh(s,shoal),sand);
    let left = at(v(-0.56,0,-0.32));
    let right = at(v(0.51,0,-0.28));
    assert(headland::cairn(s,"Beacon",left,headland::Cairn { seed:seed },root) >= 0);
    assert(headland::lantern(s,"Lamp",right,headland::Lantern { seed:seed+28 },root) >= 0);
    for size,i in [0.79,0.48,0.37] {
        let sites = [v(-0.19,0,0.67),v(0.65,0,0.52),v(-1,0,0.34)];
        let pose = Transform { translation:sites[i],scale:float3_1*(size as f32) };
        let plant = headland::Rosette { seed:seed+17*(i as u32),leaves:26-i*4 };
        assert(headland::rosette(s,str("Plant",i+1),pose,plant,root) >= 0);
    }
    headland::turntable(s,f,0.39,3.54,2.38);
}

fn main() {
    film(Film { title:"Headland",frames:48,fps:24,render:Render { width:560,height:560,spp:8 },
        params:[Param { "seed",31,0,65535 }] },draw);
}
