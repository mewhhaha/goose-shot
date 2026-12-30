// Forge one portable prop. The dense sculpt, scratch paint and live wear
// layers never enter the exported asset.
namespace wayfinder;
import shot from "../src";
import .compass;
import .lustre;

// Design the front in a two-unit UV square. Bake its scale into the
// vertices for a 1.046 m shield and a 54 mm grip at unit node scale.
fn metres(m: Mesh&) {
    for &p in m.positions { p *= 0.5; }
}

fn dome(x: f32, y: f32) -> float3 { v(x,y,0.28-0.25*(x*x+y*y)) }
fn normal(x: f32, y: f32) -> float3 { unit(v(0.5*x,0.5*y,1)) }

fn sample(x: f32, y: f32) -> float3 {
    dome(x,y)+normal(x,y)*(1.36*compass::rose(x*0.5,y*0.5))
}

fn sculpt(m: Mesh&, count: i64) {
    let d: f32 = 0.001;
    for j in count+1 {
        for i in count+1 {
            let u = (i as f32)/count;
            let v0 = (j as f32)/count;
            let x = 2*u-1;
            let y = 2*v0-1;
            let dx = sample(x+d,y)-sample(x-d,y);
            let dy = sample(x,y+d)-sample(x,y-d);
            mesh_vertex(m,sample(x,y),unit(cross(dx,dy)),float2 { u,v0 });
        }
        if j > 0 { mesh_strip(m,(j-1)*(count+1),j*(count+1),count); }
    }
}

// Concentric loops share a single planar chart. The edge runs slightly
// under the raised brass ring. The rear surface faces away from the enamel.
fn shell(m: Mesh&, rings: i64, sides: i64, back: bool) {
    let first = m.positions.len;
    let sign: f32 = if back { -1 } else { 1 };
    let offset = if back { v(0,0,-0.096) } else { float3_0 };
    mesh_vertex(m,dome(0,0)+offset,v(0,0,sign),float2 { 0.5,0.5 });
    for j in 1..rings+1 {
        let r: f32 = 0.967*j/rings;
        for i in sides {
            let a: f32 = sign*TAU*i/sides;
            let x = r*trig::cos(a);
            let y = r*trig::sin(a);
            mesh_vertex(m,dome(x,y)+offset,normal(x,y)*sign,float2 { 0.5+0.5*x,0.5+0.5*y });
        }
        let base = first+1+(j-1)*sides;
        for i in sides {
            let a = base+i;
            let b = base+(i+1)%sides;
            if j == 1 { mesh_face(m,first,a,b); }
            else {
                mesh_face(m,a-sides,a,b);
                mesh_face(m,a-sides,b,b-sides);
            }
        }
    }
}

fn image(s: Scene&, side: i64, pixels: const float3[:]) -> i32 {
    let id,error = texture_linear(s,side,side,pixels);
    assert(error == "");
    id
}

fn artwork(s: Scene&, side: i64) -> i32,i32 {
    var varnish: float3[>..] = [];
    var mask: float3[>..] = [];
    for j in side {
        for i in side {
            let x: f32 = (2*i+1.0)/side-1;
            let y: f32 = 1-(2*j+1.0)/side;
            let radius = sqrt(x*x+y*y);
            let angle = trig::atan2(y,x);
            let p = v(x,y,1);
            let fine = texture::noise(p*97,43);
            let mottling = texture::cloud(p*14,71);
            // Alternating sunburst panels and fine concentric tool marks.
            let ray = trig::cos(24*angle);
            let value = 0.6+0.13*ray+0.17*fine+0.046*trig::cos(315*radius);
            varnish.push(rgb(value));
            // Exposed metal includes worn edges and two slashing scratches
            // in the paint, as well as the intentionally gilded relief.
            let rim = max(0.0,1-abs(radius-0.922)*13);
            let scar = min(abs(y-0.73*x+0.32),abs(y-0.79*x+0.37));
            let scratch = max(0.0,1-52*scar)*max(0.0,1-abs(x+0.36)*3);
            let chip = 0.67*mottling+0.33*fine+0.16*rim+0.46*scratch;
            let exposed = clamp((chip-0.722)*29,0.0,1.0);
            let gold = clamp(compass::rose(x*0.5,y*0.5)*276,0.0,1.0);
            mask.push(rgb(max(exposed,gold)));
        }
    }
    return image(s,side,varnish),image(s,side,mask);
}

fn pixels(s: const Scene&, id: i32) -> const float3[:] {
    match s.textures[id] {
        Image im => { return s.texels[im.first..im.first+im.width*im.height]; },
        Procedural _ => { abort("expected a baked image"); },
    }
}

// Bake both paints with exactly the same wear. Only albedo differs,
// so keep one packed map and one projected normal for both variants.
fn finishes(s: Scene&, low: const Mesh&, side: i64, transfer: i32) {
    var paint = Scene {};
    let lacquer,mask = artwork(paint,side);
    let metal = add_material(paint,Material { albedo: v(0.87,0.51,0.146),metallic: 0.89,roughness: 0.34 });
    let shell_id = add_mesh(paint,low);
    var packed: i32 = -1;
    for tint,i in [v(0.006,0.319,0.417),v(0.774,0.032,0.013)] {
        let enamel = Material { albedo: tint,texture: lacquer,metallic: 0.15,roughness: 0.405 };
        instance(paint,shell_id,Transform {},enamel);
        assert(wear::bind(paint,i,metal,wear::Mask { texture: mask }) == "");
        assert(wear::bake(paint,i,side,side,5) == "");
        var baked = paint.materials[paint.instances[i].material];
        let orm = pixels(paint,baked.metallic_roughness_texture);
        if packed < 0 { packed = image(s,side,orm); }
        else { assert(pixels(s,packed) == orm); }
        baked.metallic_roughness_texture = packed;
        baked.texture = image(s,side,pixels(paint,baked.texture));
        baked.normal_texture = transfer;
        let name = if i == 0 { "Tide" } else { "Ember" };
        let id = add_material(s,baked);
        assert(name_material(s,id,name) == "" && add_variant(s,name) == "");
        if i == 0 { instance(s,add_mesh(s,low),Transform {},id); }
        assert(bind_variant(s,0,name,id) == "");
    }
}

// Use the spare top-left corner of the back chart for a wrapped grip.
fn hide(s: Scene&) -> i32 {
    var texels: float3[>..] = [];
    for j in 256 {
        for i in 256 {
            let x: f32 = (i-127.5)/128;
            let y: f32 = (j-127.5)/128;
            let r = sqrt(x*x+y*y);
            let p = v(x,y,0);
            let grain = texture::cloud(p*14,94)+texture::noise(p*101,1);
            let panel = (r < 0.53 || r > 0.81);
            let seam = min(abs(r-0.53),abs(r-0.81));
            let seam_angle = trig::atan2(y,x);
            var c = if panel { v(0.126,0.041,0.018) } else { v(0.245,0.085,0.038) };
            if seam < 0.013 { c *= 0.32; }
            if abs(seam-0.027) < 0.005 && trig::sin((if r < 0.7 { 67 } else { 102 })*seam_angle) > -0.5 {
                c = v(0.68,0.38,0.145);
            }
            if i < 19 && j < 52 {
                let w: f32 = (j-4.0)/44;
                let coil = fract(8*w+i/16.0);
                c = v(0.21,0.062,0.019)*(0.47+coil*0.52);
            }
            texels.push(c*(0.39+0.61*grain));
        }
    }
    image(s,256,texels)
}

fn hardware(s: Scene&, root: i64) {
    var band = Mesh {};
    let profile = [float2 { 0.923,-0.062 },float2 { 0.936,-0.088 },
        float2 { 1.013,-0.088 },float2 { 1.046,-0.055 },float2 { 1.046,0.057 },
        float2 { 1.025,0.082 },float2 { 1.006,0.088 },float2 { 0.961,0.088 },
        float2 { 0.952,0.1 },float2 { 0.932,0.1 },float2 { 0.918,0.083 },
        float2 { 0.923,-0.062 }];
    lathe_profile(band,profile,64,43,true);
    var rivet = Mesh {};
    uv_sphere(rivet,0.024,8,4);
    for j in 24 {
        let a: f32 = (j+0.5)*TAU/24;
        let center = v(0.984*trig::cos(a),0.087,0.984*trig::sin(a));
        assert(append_transformed(band,rivet,at(center)) == "");
        if j%2 == 0 {
            let back = v(0.873*trig::cos(a),-0.007,0.873*trig::sin(a));
            assert(append_transformed(band,rivet,at(back)) == "");
        }
    }
    var mount = Mesh {};
    rounded_box(mount,v(0.24,0.084,0.13),0.015,1);
    for sign in [-1,1] {
        let t = Transform { v(0,0.142,0.34*sign),spin(v(1,0,0),0.17*sign) };
        assert(append_transformed(band,mount,t) == "");
        for side in [-1,1] {
            let position = v(0.081*side,0.098,0.34*sign);
            assert(append_transformed(band,rivet,at(position)) == "");
        }
    }
    metres(band);
    let pose = Transform { rotation: spin(v(1,0,0),PI*0.5) };
    let brass = add_material(s,Material { albedo: v(0.975,0.542,0.172),roughness: 0.32,metallic: 0.84 });
    assert(name_material(s,brass,"Brass") == "");
    instance(s,add_mesh(s,band),pose,brass);
    add_node(s,root,pose,"Rim",1);

    var grip = Mesh {};
    shell(grip,4,48,true);
    let path = spline([v(0,-0.34,0.128),v(0,-0.314,0.046),v(0,-0.248,0),v(0,0,0),
                       v(0,0.248,0),v(0,0.314,0.046),v(0,0.34,0.128)],3,false);
    let first = grip.uvs.len;
    sweep(grip,path,0.054,10,true);
    for &uv in grip.uvs[first..] {
        uv = float2 { (1.5+16*uv.x)/256,(4+44*uv.y)/256 };
    }
    metres(grip);
    let leather = add_material(s,Material { albedo: float3_1,roughness: 0.68,texture: hide(s) });
    assert(name_material(s,leather,"Leather") == "");
    instance(s,add_mesh(s,grip),Transform {},leather);
    add_node(s,root,Transform {},"Grip",2);
}

fn forge(s: Scene&, side: i64 = 512, divisions: i64 = 256) -> normal_bake::Stats {
    var high = Mesh {};
    var low = Mesh {};
    sculpt(high,divisions);
    shell(low,8,64,false);
    metres(high);
    metres(low);
    var transfer = normal_bake::Result {};
    let cfg = normal_bake::Settings { width: side,height: side,outward: 0.09,inward: 0.01,padding: 5 };
    assert(normal_bake::project(transfer,high,low,cfg) == "");
    assert(transfer.stats.missed == 0);
    finishes(s,low,side,image(s,side,transfer.pixels));
    let root = add_node(s,-1,Transform {},"Wayfinder");
    add_node(s,root,Transform {},"Enamel",0);
    hardware(s,root);
    transfer.stats
}

fn glow(s: Scene&, tint: float3) {
    var g = shader::Graph {};
    g.outputs.emission = lustre::glow(g);
    let program,error = shader::compile(s,g);
    assert(error == "");
    let width = shader::Parameter { "width",shader::Kind.Scalar,rgb(0.87) };
    let edge = shader::Parameter { "rim",shader::Kind.Color,tint };
    assert(shader::bind(s,0,program,[edge,width]) == "");
}

fn lamps(s: Scene&, time: f32) {
    s.camera = Camera { eye: v(0.19,0.11,2.175),aim: v(0,0,0.075),fov: 31 };
    s.environment = v(0.021,0.033,0.055);
    point_light(s,v(2.5*time-1.25,0.395,1.2),v(6.5,5.5,4.25));
    directional(s,v(-0.75,-0.6,-0.8),0,v(1.05,1.57,2.56));
}
