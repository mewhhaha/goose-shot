// Coastal game props. Each generator appends one named +Y-up subtree
// with its pivot at ground level. Only turntable changes the shot.
namespace headland;
import shot from "../src";

fn valid(s: const Scene&, name: const u8[:], pose: Transform, parent: i64) -> bool {
    name.len > 0 && events::valid_text(name) && asset::valid_transform(pose)
        && parent >= -1 && parent < s.nodes.len
}

fn finish(s: Scene&, name: const u8[:], m: Material) -> i32 {
    let id = add_material(s,m);
    assert(name_material(s,id,name) == "");
    id
}

fn part(s: Scene&, root: i64, name: const u8[:], mesh: i32, material: i32, pose: Transform = Transform {}) {
    instance(s,mesh,Transform {},material);
    add_node(s,root,pose,name,s.instances.len-1);
}

struct Cairn { seed: u32 = 31, stones: i64 = 5, width: f32 = 1 }

// Set the next stone on the actual crown of its neighbor. A little
// overlap hides the uneven contact between their chipped surfaces.
fn cairn(s: Scene&, name: const u8[:], pose: Transform, p: Cairn = Cairn {}, parent: i64 = -1) -> i64 {
    if !valid(s,name,pose,parent) || p.stones < 3 || p.stones > 6
        || !(p.width >= 0.75 && p.width <= 1.25) { return -1; }
    let root = add_node(s,parent,pose,name);
    let slate = finish(s,str(name," slate"),Material { albedo:v(0.18,0.28,0.36),roughness:0.79 });
    let sandstone = finish(s,str(name," ochre"),Material { albedo:v(0.84,0.396,0.155),roughness:0.71 });
    let chalk = finish(s,str(name," chalk"),Material { albedo:v(0.79,0.73,0.57),roughness:0.84 });
    var seed = p.seed;
    var y: f32 = 0;
    for i in p.stones {
        let t: f32 = i/(p.stones-1.0);
        let width = p.width*(1.17-0.8*t)*(0.94+0.12*next_random(seed));
        let height = (0.32-0.14*t)*(0.87+0.26*next_random(seed));
        let angle = TAU*next_random(seed);
        let shift = width*(next_random(seed)-0.5)*0.19;
        var stone = Mesh {};
        var info = rock::Info {};
        let cfg = rock::Profile { seed:mix_bits(seed),size:v(width,height,width*0.79),
            bedding:v(0.05,1,-0.17),detail_size:0.15,layer_spacing:0.092,
            boxiness:0.68,chips:0.08,cuts:9,wear:0.18,levels:3,masks:true };
        assert(rock::build(stone,info,cfg) == "");
        for mask in info.masks {
            let shade = clamp(0.94+0.18*mask.exposure-0.26*mask.weather-0.35*mask.cracks,0.0,1.0);
            stone.colors.push(float4 { shade,shade,shade,1 });
        }
        let material = if i == p.stones-1 { chalk } else if i == p.stones-2 { sandstone } else { slate };
        let pos = v(if i == 0 { 0.0 } else { shift },y,0);
        part(s,root,str("Stone",i+1),add_mesh(s,stone),material,Transform { pos,spin(v(0,1,0),angle) });
        y += info.hi.y*0.9;
    }
    root
}

fn turntable(s: Scene&, f: Frame, center: f32, span: f32, lift: f32 = 1.65) {
    let a: f32 = 0.42+TAU*f.time*f.fps/f.frames;
    let aim = v(0,center,0);
    s.camera = Camera { eye:aim+v(4*trig::sin(a),lift,4*trig::cos(a)),aim:aim,ortho_height:span };
    directional(s,v(0.49,-0.8,-0.42),7,v(4.5,4.05,3.54));
    directional(s,v(-0.74,-0.33,-0.4),16,v(1.38,1.7,2.1));
    directional(s,v(-0.4,-0.4,0.86),8,v(2.61,2.31,1.97));
    s.environment = v(0.043,0.067,0.099);
}

struct Rosette { seed: u32 = 17, leaves: i64 = 30, spread: f32 = 1 }

// A leaf has a raised midrib, two sharp margins and a fleshy underside.
// Give each of its four sides a smooth strip, keeping the folds hard.
fn leaf(m: Mesh&, angle: f32, radius: f32, height: f32, width: f32, color: float3) {
    let up = v(0,1,0);
    let out = v(trig::cos(angle),0,trig::sin(angle));
    let side = cross(up,out);
    let tip = v(1,0.19,0.057);
    let us: f32[5] = [0.115,0.36,0.62,0.82,0.94];
    let girth: f32[5] = [0.45,0.92,1,0.68,0.28];
    for i in 4 {
        let start = m.positions.len;
        mesh_vertex(m,float3_0,up,float2 { 0.5,0 });
        for u,k in us {
            let p = out*(radius*u*u)+up*(height*u*(1.38-0.38*u));
            let crest = unit(up*(2*radius*u)-out*(height*(1.38-0.76*u)));
            let ribs = [side,crest*0.43,-side,-crest*0.31];
            let j = m.positions.len;
            for edge in 2 {
                let v0 = p+ribs[(i+edge)%4]*(width*girth[k]);
                mesh_vertex(m,v0,up,float2 { edge,u });
            }
            if k == 0 { mesh_face(m,start,j+1,j); }
            else {
                mesh_face(m,j-2,j-1,j);
                mesh_face(m,j,j-1,j+1);
            }
        }
        let end = m.positions.len;
        mesh_vertex(m,out*radius+up*height,up,float2 { 0.5,1 });
        mesh_face(m,end-2,end-1,end);
        // mesh_vertex supplies white colors once this stream exists.
        m.colors.resize(m.positions.len,float4_1);
        m.colors[start] = float4 { 0.014,0.032,0.053,1 };
        for u,k in us {
            for edge in 2 {
                let margin = (i+edge)%2 == 0;
                let jade = color*(0.39+0.57*u);
                let shade = if margin { lerp(jade,v(0.94,0.81,0.34),0.19*u) } else { jade };
                let c = if k == 4 { lerp(shade,tip,0.79) } else { shade };
                m.colors[start+1+2*k+edge] = float4 { c.x,c.y,c.z,1 };
            }
        }
        m.colors[end] = float4 { tip.x,tip.y,tip.z,1 };
    }
}

fn rosette(s: Scene&, name: const u8[:], pose: Transform, p: Rosette = Rosette {}, parent: i64 = -1) -> i64 {
    if !valid(s,name,pose,parent) || p.leaves < 12 || p.leaves > 32
        || !(p.spread >= 0.65 && p.spread <= 1.4) { return -1; }
    let root = add_node(s,parent,pose,name);
    let wax = finish(s,str(name," wax"),Material { albedo:float3_1,roughness:0.51 });
    var seed = p.seed;
    let offset = TAU*next_random(seed);
    var blade: i64 = 0;
    for ring in 2 {
        var m = Mesh {};
        let count = if ring == 0 { p.leaves*2/3 } else { p.leaves-blade };
        for i in count {
            let t: f32 = blade/(p.leaves-1.0);
            let angle = offset+2.39996323*blade+0.24*(next_random(seed)-0.5);
            let r = p.spread*(0.74-0.692*t)*(0.9+0.2*next_random(seed));
            let h = (0.25+0.64*t)*(0.89+0.22*next_random(seed));
            let w = (0.144-0.08*t)*(0.85+0.3*next_random(seed));
            let hue = clamp(0.72*t+0.38*next_random(seed),0.0,1.0);
            leaf(m,angle,r,h,w,lerp(v(0.014,0.23,0.31),v(0.32,0.81,0.35),hue));
            blade++;
        }
        recompute_normals(m);
        part(s,root,if ring == 0 { "Skirt" } else { "Crown" },add_mesh(s,m),wax);
    }
    root
}

struct Lantern { seed: u32 = 59, posts: i64 = 5, globe: f32 = 0.62 }

fn rim(s: Scene&, root: i64, name: const u8[:], radius: f32, gauge: f32, y: f32, material: i32) {
    var m = Mesh {};
    torus(m,radius,gauge,20,6);
    part(s,root,name,add_mesh(s,m),material,at(v(0,y,0)));
}

fn lantern(s: Scene&, name: const u8[:], pose: Transform, p: Lantern = Lantern {}, parent: i64 = -1) -> i64 {
    if !valid(s,name,pose,parent) || p.posts < 4 || p.posts > 8
        || !(p.globe >= 0.45 && p.globe <= 0.9) { return -1; }
    var seed = p.seed;
    let eave = 0.39+0.091*next_random(seed);
    let pitch = 0.13+0.098*next_random(seed);
    let patina = lerp(v(0.018,0.07,0.12),v(0.021,0.37,0.286),next_random(seed));
    let root = add_node(s,parent,pose,name);
    let enamel = finish(s,str(name," enamel"),Material { albedo:patina,metallic:0.31,roughness:0.28 });
    let brass = finish(s,str(name," brass"),Material { albedo:v(0.93,0.48,0.11),metallic:0.68,roughness:0.31 });
    let iron = finish(s,str(name," iron"),Material { albedo:v(0.023,0.031,0.047),metallic:0.46,roughness:0.37 });
    let light = finish(s,str(name," amber"),Material { albedo:v(1,0.47,0.073),emission:v(1,0.33,0.048) });
    var base = Mesh {};
    lathe_profile(base,[float2 { 0,0 },float2 { 0.33,0 },float2 { 0.35,0.024 },
        float2 { 0.35,0.073 },float2 { 0.285,0.154 },float2 { 0.285,0.204 },
        float2 { 0.32,0.219 },float2 { 0.32,0.25 },float2 { 0,0.25 }],20,28,true);
    part(s,root,"Reservoir",add_mesh(s,base),enamel);
    rim(s,root,"Foot",0.344,0.014,0.064,brass);
    rim(s,root,"Collar",0.294,0.017,0.194,brass);
    let y = 0.25+p.globe;
    var globe = Mesh {};
    lathe_profile(globe,[float2 { 0,0.242 },float2 { 0.196,0.242 },
        float2 { 0.247,0.285 },float2 { 0.258,0.25+0.29*p.globe },
        float2 { 0.213,y-0.058 },float2 { 0.211,y+0.01 },float2 { 0,y+0.01 }],16,26,true);
    part(s,root,"Globe",add_mesh(s,globe),light);
    // Share one mesh across all uprights, keeping each one addressable.
    var bars = Mesh {};
    cylinder(bars,0.021,p.globe+0.024,8,true);
    let upright = add_mesh(s,bars);
    for i in p.posts {
        let a: f32 = TAU*i/p.posts;
        let pos = v(0.285*trig::cos(a),0.25+p.globe*0.5,0.285*trig::sin(a));
        part(s,root,str("Post",i+1),upright,iron,at(pos));
    }
    rim(s,root,"Guard",0.283,0.013,0.25+0.27*p.globe,brass);
    rim(s,root,"Brace",0.283,0.013,0.25+0.78*p.globe,brass);
    var canopy = Mesh {};
    lathe_profile(canopy,[float2 { 0,y },float2 { 0.33,y },float2 { eave,y+0.043 },
        float2 { eave,y+0.068 },float2 { 0.246,y+0.086 },float2 { 0.124,y+pitch },
        float2 { 0.104,y+pitch+0.048 },float2 { 0,y+pitch+0.048 }],20,27,true);
    part(s,root,"Canopy",add_mesh(s,canopy),enamel);
    rim(s,root,"Lip",eave,0.012,y+0.064,brass);
    let cap = y+pitch+0.04;
    var chimney = Mesh {};
    lathe_profile(chimney,[float2 { 0,cap },float2 { 0.117,cap },
        float2 { 0.117,cap+0.054 },float2 { 0.095,cap+0.083 },
        float2 { 0.095,cap+0.113 },float2 { 0,cap+0.113 }],12,28,true);
    part(s,root,"Chimney",add_mesh(s,chimney),iron);
    rim(s,root,"Crown",0.109,0.019,cap+0.103,brass);
    var bail = Mesh {};
    torus(bail,0.129,0.019,20,6);
    part(s,root,"Bail",add_mesh(s,bail),brass,Transform { v(0,cap+0.223,0),spin(v(1,0,0),PI*0.5) });
    root
}
