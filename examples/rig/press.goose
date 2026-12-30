// A single moving attachment presses the centre of a silicone pad.
import shot from "../../src";

var silicone = solid::State {};

fn prepare_pad() {
    var cage = solid::Cage {};
    assert(solid::grid(cage,v(-1,-0.5,-0.5),v(1,0.5,0.5),int3 { 8,4,4 }));
    var anchors: i32[>..] = [];
    for p in cage.points {
        let press = p.x > 0.99 && abs(p.y) < 0.26 && abs(p.z) < 0.26;
        anchors.push(if p.x < -0.99 { 0 } else if press { 1 } else { -1 });
    }
    var rest = Mesh {};
    rounded_box(rest,v(2,1,1),0.105,9);
    assert(solid::bind(silicone,cage,rest,[],anchors[..]).status == solid::Status.Ok);
}

fn plate(s: Scene&, center: float3, size: float3, material: Material) {
    var mesh = Mesh {};
    rounded_box(mesh,size,0.026,4);
    instance(s,add_mesh(s,mesh),at(center),material);
}

fn draw(s: Scene&, f: Frame) {
    if silicone.elements.len == 0 { prepare_pad(); }
    let depth = f.param("depth");
    let down = rig::Pose { translation:v(-depth,0,0) };
    let hold = [solid::MotionKey { 0,solid::Target {} }];
    let keys = [solid::MotionKey { 0,solid::Target {} },
                solid::MotionKey { 0.4,solid::Target { down } },
                solid::MotionKey { 0.8,solid::Target { down } },
                solid::MotionKey { 0.825,solid::Target { down,0 } }];
    let drives = [solid::Drive { hold[..] },solid::Drive { keys[..] }];
    assert(solid::solve(silicone,f.time,drives).status == solid::Status.Ok);
    var mesh = Mesh {};
    assert(solid::surface(mesh,silicone));
    let checker = pattern_texture(s,Pattern {
        kind:PatternKind.Checker,a:v(0.018,0.46,0.42),b:v(0.045,0.62,0.53),scale:v(9,9,1)
    });
    instance(s,add_mesh(s,mesh),Transform {},Material {
        texture:checker,albedo:float3_1,roughness:0.31,clearcoat:0.22
    });
    let brass = Material { albedo:v(0.99,0.51,0.095),metallic:0.75,roughness:0.29 };
    let graphite = Material { albedo:v(0.115,0.16,0.21),metallic:0.56,roughness:0.23 };
    let grip = Material { albedo:v(0.025,0.059,0.065),roughness:0.41 };
    let ram = 1.0-depth*ramp(f.time,0,0.4)+(depth+0.13)*ramp(f.time,0.8,0.86);
    plate(s,v(ram+0.06,0,0),v(0.12,0.5,0.5),brass);
    plate(s,v(ram+1.12,0,0),v(2,0.29,0.29),graphite);
    plate(s,v(-1.04,0,0),v(0.08,1.04,1.04),grip);
    plate(s,v(-1.17,-0.16,0),v(0.21,1.39,1.12),graphite);
    plate(s,v(-1.17,-0.64,0),v(0.225,0.075,1.13),brass);
    var stage = Mesh {};
    cyclorama(stage,34,10,-3.9,1.5,8);
    instance(s,add_mesh(s,stage),at(v(0,-0.85,0)),Material { albedo:v(0.065,0.085,0.12) });
    s.camera = Camera { eye:v(3,1.56,3.8),aim:v(0.04,-0.08,0),fov:29 };
    area_light(s,v(-1,4,2),float3_0,v(0,1,0),2.5,2.1,v(105,92,81));
    area_light(s,v(2,1,-1.7),float3_0,v(0,1,0),1.1,2.7,v(64,85,110));
    area_light(s,v(2.6,-0.3,1.7),float3_0,v(0,1,0),2.4,1.2,v(24,20,19));
}

fn main() {
    film(Film { title:"Compression test",frames:61,fps:30,
        params:[Param { "depth",0.21,0.01,0.26 }],grade:Grade { denoise:0.9 } },draw);
}
