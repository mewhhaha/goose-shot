// One shared engraved surface, two team colors, an unchanged brass rim.
// Inspect --variant Ember and --variant Tide, or export the whole set.
import shot from "../../src";

fn facet(m: Mesh&, a: float3, b: float3, c: float3) {
    let n = unit(cross(b-a,c-a));
    let offset = m.positions.len;
    for p in [a,b,c] {
        mesh_vertex(m,p,if n.y > 0 { n } else { -n },float2_0);
    }
    if n.y > 0 { mesh_face(m,offset,offset+1,offset+2); }
    else { mesh_face(m,offset,offset+2,offset+1); }
}

fn compass(m: Mesh&) {
    ring(m,0.93,1.04,0.18,0.035,96);
    ring(m,0.766,0.785,0.123,0.006,96);
    ring(m,0.29,0.34,0.148,0.012,64);
    var stud = Mesh {};
    uv_sphere(stud,0.033,12,6);
    for j in 24 {
        let t: f32 = (j+0.5)*TAU/24;
        let dir = v(trig::cos(t),0,trig::sin(t));
        assert(append_transformed(m,stud,at(dir*0.86+v(0,0.054,0))) == "");
    }
    for j in 8 {
        let t: f32 = j*TAU/8;
        let d = v(trig::cos(t),0,trig::sin(t));
        let p = d*0.31+v(0,0.067,0);
        let side = v(-d.z,0,d.x)*0.103;
        let ridge = p+v(0,0.064,0);
        let tip = d*(if j%2 == 0 { 0.717 } else { 0.6 })+v(0,0.06,0);
        let foot = d*0.156+v(0,0.06,0);
        for sign in [-1,1] {
            facet(m,p+side*sign,ridge,tip);
            facet(m,p+side*sign,ridge,foot);
        }
    }
    torus(m,0.173,0.022,48,8);
    uv_sphere(m,0.19,40,16);
}

fn enamel(s: Scene&, grain: i32, name: const u8[:], c: float3) -> i32 {
    let id = add_material(s,Material { albedo:c,metallic:0.13,roughness:0.42,clearcoat:0.21,texture:grain });
    assert(name_material(s,id,name) == "");
    id
}

fn draw(s: Scene&, frame: Frame) {
    var face = Mesh {};
    cylinder(face,0.974,0.107,96,true);
    // Share the same shaded sunburst between all three enamels.
    var texels: u8[>..] = [];
    let side = 128;
    for j in side {
        for i in side {
            let x: f32 = (i+0.5)/side-0.5;
            let y: f32 = (j+0.5)/side-0.5;
            let grain = 224+18*trig::cos(24*trig::atan2(y,x))+8*trig::cos(379*length(float2 { x,y }));
            let k = floor(grain) as u8;
            texels.append([k,k,k]);
        }
    }
    let tex,problem = texture_rgb(s,side,side,texels,true);
    assert(problem == "");
    let base = enamel(s,tex,"Jade",v(0.022,0.43,0.308));
    let red = enamel(s,tex,"Vermilion",v(0.79,0.044,0.028));
    let blue = enamel(s,tex,"Ultramarine",v(0.035,0.132,0.72));
    let brass = add_material(s,Material { albedo:v(0.97,0.61,0.245),roughness:0.31,metallic:0.72 });
    assert(name_material(s,brass,"Brass") == "");
    var relief = Mesh {};
    compass(relief);
    let pose = Transform { rotation:spin(v(1,0,0),PI*0.5) };
    instance(s,add_mesh(s,face),pose,base);
    instance(s,add_mesh(s,relief),pose,brass);
    assert(add_variant(s,"Ember") == "" && bind_variant(s,0,"Ember",red) == "");
    assert(add_variant(s,"Tide") == "" && bind_variant(s,0,"Tide",blue) == "");
    s.camera = Camera { eye:v(1.13,0.54,4.4),aim:float3_0,ortho_height:2.45 };
    s.environment = v(0.019,0.027,0.052);
    let up = v(0,1,0);
    area_light(s,v(-2,3,3),float3_0,up,3,3,v(198,180,156));
    area_light(s,v(3,-1,2),float3_0,up,2,2,v(90,112,162));
    directional(s,v(-1,-1,0.15),1,rgb(2.8));
}
fn main() {
    film(Film { title:"Compass shield",frames:1,fps:24,render:Render { width:320,height:320,spp:16 } },draw);
}
