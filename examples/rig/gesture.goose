// The Atelier arm. Choose visible layers with a bit mask. The cutaway
// removes faces for inspection after all five solvers have evaluated.
import shot from "../../src";
import gesture from "../../studies";

fn finish(s: Scene&, sleeve: bool) -> Material {
    var pixels: float3[>..] = [];
    let dark = v(0.009,0.071,0.091);
    let gold = v(0.94,0.47,0.053);
    let pearl = v(0.94,0.845,0.58);
    for j in 384 {
        let v0: f32 = (j+0.5)/384.0;
        for i in 512 {
            let u: f32 = (i+0.5)/512.0;
            let x = fract(2*u);
            let edge = min(x,1-x);
            let band = min(v0,1-v0);
            let stitch = abs(fract(54*v0)-0.5);
            var p = v(0.63,0.207,0.098);
            if sleeve {
                let warp = fract(u*200);
                let shade = 0.91+0.13*warp;
                p = v(0.017,0.208,0.22)*shade;
                if abs(fract(12*v0)-0.5) < 0.061 { p *= 1.65; }
                if band < 0.12 { p = dark; }
                if abs(band-0.09) < 0.009 || abs(band-0.145) < 0.006 { p = pearl; }
                if band < 0.045 || abs(band-0.069) < 0.007 || edge < 0.072 { p = gold; }
                if abs(edge-0.094) < 0.009 && stitch < 0.27 { p = pearl; }
            } else {
                // Inlaid stripes and two circular landmarks follow the skin.
                if abs(u-0.25) < 0.0035 || abs(u-0.19) < 0.002 { p = dark; }
                if abs(v0-0.56) < 0.004 || abs(v0-0.78) < 0.004 { p = gold; }
                for center in [float2 { 0.25,0.74 },float2 { 0.25,0.156 }] {
                    let d = (u-center.x)*0.46;
                    let k = v0-center.y;
                    let radius = d*d+k*k;
                    if radius < 0.00055 { p = gold; }
                    if radius < 0.00038 { p = dark; }
                    if radius < 0.000057 { p = pearl; }
                }
            }
            pixels.push(p);
        }
    }
    let id,err = texture_linear(s,512,384,pixels[..]);
    if err.len > 0 { fail(err); }
    Material { albedo:float3_1,texture:id,roughness:if sleeve { 0.76 } else { 0.46 } }
}

fn shell(s: Scene&, source: const Mesh&, kind: i64, cut: bool, material: Material) {
    if !cut {
        instance(s,add_mesh(s,source),Transform {},material);
        return;
    }
    var mesh = Mesh {};
    asset::copy_part(mesh,source,asset::whole_mesh(source));
    mesh.faces.clear();
    let boundary: f32 = if kind == 16 { 0.23 } else if kind == 8 { 0.42 } else { 0.61 };
    for f in source.faces {
        let t = max(source.uvs[f.x].y,max(source.uvs[f.y].y,source.uvs[f.z].y));
        if t < boundary { mesh.faces.push(f); }
    }
    instance(s,add_mesh(s,mesh),Transform {},material);
}

fn hand(s: Scene&) {
    let gold = Material { albedo:v(0.94,0.49,0.102),metallic:0.84,roughness:0.25 };
    let ink = Material { albedo:v(0.015,0.053,0.079),metallic:0.33,roughness:0.33 };
    let ceramic = Material { albedo:v(0.63,0.72,0.69),roughness:0.29,clearcoat:0.13 };
    let palm = gesture::ids.palm;
    var socket = Mesh {};
    sphere(socket,0.046,1);
    instance(s,add_mesh(s,socket),rig::place(gesture::skeleton,gesture::ids.shoulder),ink);
    var mount = Mesh {};
    let anchor = gesture::model.bones[0].proximal;
    sweep(mount,[anchor*1.03,float3_0],0.017,24,true);
    instance(s,add_mesh(s,mount),rig::place(gesture::skeleton,gesture::ids.shoulder),gold);
    var cap = Mesh {};
    sphere(cap,0.023,1);
    instance(s,add_mesh(s,cap),rig::place(gesture::skeleton,gesture::ids.shoulder,at(anchor)),ink);
    var rim = Mesh {};
    ring(rim,0.021,0.04,0.021,0.004,40);
    let axis = spin(v(0,0,1),1.57079633);
    instance(s,add_mesh(s,rim),rig::place(gesture::skeleton,palm,Transform { v(0.004,0,0),axis }),gold);
    var glove = Mesh {};
    rounded_box(glove,v(0.095,0.045,0.093),0.019,5);
    instance(s,add_mesh(s,glove),rig::place(gesture::skeleton,palm,at(v(0.045,0,0))),ink);
    var plate = Mesh {};
    rounded_box(plate,v(0.051,0.012,0.067),0.005,4);
    instance(s,add_mesh(s,plate),rig::place(gesture::skeleton,palm,at(v(0.047,0.022,0))),ceramic);
    var stud = Mesh {};
    cylinder(stud,0.009,0.006,24,true);
    instance(s,add_mesh(s,stud),rig::place(gesture::skeleton,palm,at(v(0.047,0.028,0))),gold);
    instance(s,add_mesh(s,stud),rig::place(gesture::skeleton,gesture::ids.shoulder,
        Transform { v(0,0,0.045),spin(v(1,0,0),1.57079633) }),gold);
    var fingers = Mesh {};
    var joints = Mesh {};
    sphere(joints,0.0096,1);
    let id = add_mesh(s,joints);
    for n in 5 {
        let thumb = n == 4;
        let size: f32 = if thumb { 0.053 } else if n == 0 { 0.052 } else if n == 2 { 0.073 } else { 0.064 };
        let z: f32 = (n-1.5)*0.0215;
        let start = if thumb { v(0.028,0,0.034) } else { v(0.076,0,z) };
        let axis0 = if thumb { normalize(v(0.76,-0.27,0.62)) } else { normalize(v(1,-0.12,z*4.3)) };
        let middle = start+axis0*(0.54*size);
        let last = middle+normalize(axis0+v(0,-0.56,if thumb { -0.46 } else { 0.0 }))*(0.46*size);
        sweep(fingers,[start,middle],0.0092,12,true);
        sweep(fingers,[middle,last],0.0084,12,true);
        instance(s,id,rig::place(gesture::skeleton,palm,at(middle)),gold);
        instance(s,id,rig::place(gesture::skeleton,palm,at(last)),ink);
    }
    instance(s,add_mesh(s,fingers),rig::place(gesture::skeleton,palm),ceramic);
}

fn draw(s: Scene&, f: Frame) {
    let mask = floor(f.param("mask")+0.5) as i64;
    let cut = f.param("cutaway") > 0.5;
    let tick = min(gesture::LAST,floor(f.time*gesture::HZ+0.5) as i64);
    assert(gesture::seek(tick,f.param("reduced") > 0.5));
    let ivory = Material { albedo:v(0.92,0.787,0.54),roughness:0.38 };
    if (mask & 1) != 0 {
        for &bone0 in gesture::model.bones { assert(bone::draw(s,gesture::skeleton,bone0,ivory)); }
    }
    if (mask & 2) != 0 {
        let red = Material { albedo:v(0.64,0.049,0.026),roughness:0.37 };
        let wine = Material { albedo:v(0.35,0.023,0.038),roughness:0.43 };
        let tendon = Material { albedo:v(0.91,0.91,0.85),roughness:0.41 };
        assert(muscle::draw(s,gesture::flexor,red,tendon));
        assert(muscle::draw(s,gesture::extensor,wine,tendon));
    }
    if (mask & 4) != 0 {
        shell(s,gesture::padded,4,cut,Material { albedo:v(0.95,0.54,0.13),roughness:0.59 });
    }
    if (mask & 8) != 0 { shell(s,gesture::visible,8,cut,finish(s,false)); }
    if (mask & 16) != 0 { shell(s,gesture::jacket,16,cut,finish(s,true)); }
    if (mask & 32) != 0 { hand(s); }

    var floor0 = Mesh {};
    cyclorama(floor0,6,3,-1.34,0.62,3);
    instance(s,add_mesh(s,floor0),at(v(0,-0.079,0)),Material { albedo:v(0.026,0.057,0.071),roughness:0.75 });
    let pose = gesture::movement(tick*30.0/gesture::HZ);
    let bend = pose.bend/1.49;
    let lower = ramp(-pose.shoulder,0.02,0.452);
    let focus = v(0.325-0.192*bend+0.168*bend*(1-bend),0.425+0.194*bend-0.16*lower,0);
    let eye = focus+v(0.184,0.296,1.31);
    let field: f32 = max(25.5,40.4*f.height/f.width);
    s.camera = Camera { eye:eye,aim:focus,fov:field,focus:distance(eye,focus) };
    area_light(s,focus+v(-0.49,0.61,0.57),focus,v(0,1,0),0.76,0.64,v(8.9,8.35,7.36));
    area_light(s,focus+v(0.44,0.58,-0.56),focus,v(0,1,0),0.58,0.47,v(7.54,8.28,8.74));
    area_light(s,focus+v(0.32,0.02,0.83),focus,v(0,1,0),0.81,0.52,v(2.5,2.52,2.74));
    s.environment = v(0.074,0.082,0.103);
}

fn main() {
    film(Film { title:"Atelier arm",frames:61,fps:30,grade:Grade { denoise:0.94 },
        params:[Param { "mask",63,1,63 },Param { "cutaway",0,0,1 },Param { "reduced",0,0,1 }] },draw);
}
