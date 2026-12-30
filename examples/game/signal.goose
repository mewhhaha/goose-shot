// Export with --animate-material 0.emission --animate-material 0.base-color.
// Material zero belongs only to the amber lens. The teal lens is steady.
import shot from "../../src";

fn mount(s: Scene&, mesh: i32, pose: Transform, finish: i32, name: const u8[:]) {
    instance(s,mesh,pose,finish);
    add_node(s,-1,pose,name,s.instances.len-1);
}

fn draw(s: Scene&, f: Frame) {
    let level: f32 = 1-abs(f.time*2-1);
    let lamp = add_material(s,Material {
        albedo:v(0.13,0.026,0.004)+v(0.68,0.19,0.025)*level,
        roughness:0.23,emission:v(4,0.84,0.08)*level,clearcoat:0.63,
    });
    let steady = add_material(s,Material { albedo:v(0.01,0.32,0.21),roughness:0.24,
                                         emission:v(0.016,0.85,0.55),clearcoat:0.63 });
    let enamel = add_material(s,Material { albedo:v(0.061,0.119,0.18),roughness:0.36,metallic:0.35 });
    let nickel = add_material(s,Material { albedo:v(0.79,0.71,0.56),roughness:0.33,metallic:0.81 });
    let rubber = add_material(s,Material { albedo:v(0.008,0.012,0.02),roughness:0.79 });
    let ceramic = add_material(s,Material { albedo:v(0.92,0.78,0.56),roughness:0.27 });
    assert(name_material(s,lamp,"Alarm amber") == "" && name_material(s,steady,"Ready teal") == "");

    var body = Mesh {};
    rounded_box(body,v(2.28,1.27,0.38),0.118,6);
    mount(s,add_mesh(s,body),at(float3_0),enamel,"Case");
    var collar = Mesh {};
    ring(collar,0.201,0.269,0.112,0.019,56);
    var lens = Mesh {};
    uv_sphere(lens,0.215,48,20);
    let rim = add_mesh(s,collar);
    let bulb = add_mesh(s,lens);
    let turn = spin(v(1,0,0),PI*0.5);
    for side,i in [-1,1] {
        let p = v(side*0.495,0.172,0.217);
        mount(s,rim,Transform { translation:p,rotation:turn },nickel,if i == 0 { "Alarm ring" } else { "Ready ring" });
        mount(s,bulb,Transform { translation:p,scale:v(1,1,0.69) },if i == 0 { lamp } else { steady },
              if i == 0 { "Alarm" } else { "Ready" });
    }
    var slot = Mesh {};
    rounded_box(slot,v(1.034,0.176,0.04),0.019,4);
    mount(s,add_mesh(s,slot),at(v(0,-0.312,0.19)),rubber,"Track");
    var toggle = Mesh {};
    rounded_box(toggle,v(0.255,0.235,0.133),0.036,4);
    mount(s,add_mesh(s,toggle),at(v((level-0.5)*0.768,-0.312,0.261)),ceramic,"Switch");
    var stud = Mesh {};
    cylinder(stud,0.046,0.04,18,true);
    let screw = add_mesh(s,stud);
    for x in [-1,1] {
        for y in [-1,1] { instance(s,screw,Transform { translation:v(x*0.939,y*0.44,0.19),rotation:turn },nickel); }
    }
    s.camera = Camera { eye:v(1.2,0.68,5.6),aim:float3_0,ortho_height:1.75 };
    s.environment = v(0.012,0.02,0.039);
    area_light(s,v(-2,3,3),float3_0,v(0,1,0),2.6,1.5,v(188,156,111));
    area_light(s,v(3,1,2),float3_0,v(0,1,0),1.2,3,v(66,98,154));
    directional(s,v(-0.2,-1,0.53),4,rgb(3));
}

fn main() {
    film(Film { title:"Signal panel",frames:25,fps:24,render:Render { width:352,height:220,spp:8 } },draw);
}
