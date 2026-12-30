// Tile two small images on a UV-less outcrop. Add an atlas only for export.
import shot from "../../src";

fn tile(s: Scene&, side: i64, data: const float3[:]) -> i32 {
    let id,e = texture_linear(s,side,side,data);
    assert(e == "");
    id
}

fn minerals(s: Scene&, debug: bool, world: bool) -> Material {
    let space = if world { triplanar::Space.World } else { triplanar::Space.Object };
    if debug {
        let x = tile(s,1,[v(0.94,0.07,0.02)]);
        let y = tile(s,1,[v(0.36,0.88,0.07)]);
        let z = tile(s,1,[v(0.035,0.3,1)]);
        return Material { albedo:float3_1,projection:triplanar::Mapping {
            space:space,sharpness:5,x_color:x,y_color:y,z_color:z } };
    }
    var slate: float3[>..] = [];
    var moss: float3[>..] = [];
    var orm: float3[>..] = [];
    var detail: float3[>..] = [];
    let side = 192;
    for j in side {
        let a: f32 = TAU*(j+0.5)/side;
        let r = 2.2+trig::cos(a);
        for i in side {
            // Periodic coordinates keep the stone grain continuous at
            // both image boundaries.
            let b: f32 = TAU*(i+0.5)/side;
            let p = v(r*trig::sin(b),trig::sin(a),r*trig::cos(b));
            let fine = texture::cloud(p*14,71);
            let broad = texture::cloud(p*1.6,331);
            let stripe = abs(trig::sin(a*2+9*broad+0.34*fine+1.3*trig::cos(b)));
            let quartz = 1-clamp(6*stripe,0.0,1.0);
            let dark = v(0.052,0.045,0.062);
            let wet = lerp(dark,v(0.199,0.202,0.197),clamp(2*broad-0.4,0.0,1.0))*(0.2+1.36*fine);
            let face = lerp(wet,v(0.597,0.493,0.301),quartz*0.36);
            let patch = clamp((broad+fine*0.5-0.68)*9,0.0,1.0);
            let green = lerp(v(0.027,0.069,0.017),v(0.126,0.304,0.049),clamp(1.7*fine-0.31,0.0,1.0));
            moss.push(lerp(face,green,patch));
            slate.push(face);
            orm.push(v(0.45+0.55*fine,0.58+0.31*broad,0.12*quartz));
            detail.push(v(0.5+0.49*(fine-0.5),0.5+0.05*stripe-0.15*quartz,1));
        }
    }
    let rock = tile(s,side,slate);
    let grass = tile(s,side,moss);
    let n = tile(s,side,detail);
    let data = tile(s,side,orm);
    Material { albedo:float3_1,roughness:1,metallic:1,texture:rock,
        normal_texture:n,normal_scale:1.13,metallic_roughness_texture:data,occlusion_texture:data,
        projection:triplanar::Mapping { space:space,tiles:0.91,sharpness:5,y_color:grass } }
}

fn draw(s: Scene&, f: Frame) {
    let surface = add_material(s,minerals(s,f.param("axes") > 0,f.param("world") > 0));
    let up = v(0,1,0);
    let freeze = f.param("baked") > 0;
    for center,i in [v(-0.49,0,0.121),v(0.47,0,-0.249),v(0.67,0,0.532),v(-1.1,0,0.864),v(0.004,0,0.853)] {
        let size = [v(1.69,1.39,1.32),v(1.37,1.02,1.04),v(0.77,0.568,0.744),
                    v(0.52,0.446,0.55),v(0.481,0.329,0.483)][i];
        let spec = rock::Profile { seed:72+(i as u32)*19,size:size,bedding:v(0.2,1,-0.08),
            detail_size:0.14,chips:0.051,cuts:8,wear:0.34,levels:2 };
        var shape = Mesh {};
        var info = rock::Info {};
        assert(rock::build(shape,info,spec) == "");
        shape.uvs.clear();
        let pose,ok = rock::seat(shape,center+v(f.param("slide"),0,0),up,0.17);
        assert(ok);
        let side: i64 = if i < 2 { 512 } else { 256 };
        if freeze {
            var layout = unwrap::Layout {};
            let cfg = unwrap::Settings { width:side,height:side,density:78,angle:0,target:0 };
            let issue = unwrap::pack(shape,layout,cfg);
            if issue != "" { print(issue); }
            assert(issue == "");
        }
        let id = s.instances.len;
        instance(s,add_mesh(s,shape),pose,surface);
        if freeze { assert(triplanar::bake(s,id,side,side,2) == ""); }
    }
    var bed = Mesh {};
    plane(bed,80,80);
    instance(s,add_mesh(s,bed),Transform {},Material { albedo:v(0.029,0.052,0.063),roughness:0.68 });
    s.camera = Camera { eye:v(1.67,2.07,4.38),aim:v(-0.16,0.47,0.14),fov:23 };
    directional(s,v(0.33,-0.66,-0.55),4,v(5.3,4.89,3.98));
    directional(s,v(-0.65,-0.5,0.31),12,v(1.49,1.77,2.1));
    directional(s,v(0.12,-0.8,0.47),19,v(0.66,0.79,0.92));
    s.environment = v(0.33,0.39,0.46);
}

fn main() {
    film(Film { title:"Outcrop",frames:1,fps:24,render:Render { width:512,height:288,spp:8 },
        params:[Param { "axes",0,0,1 },Param { "world",0,0,1 },
                Param { "slide",0,-0.4,0.4 },Param { "baked",0,0,1 }] },draw);
}
