// The road and verges stay fixed in world space. The camera tracks
// forward travel independently of the chest so weight shifts stay visible.
namespace footfall;
import .footfall;
import shot from "../src";

fn stripe(m: Mesh&, p: float3, c: float3) {
    mesh_vertex(m,p,v(0,1,0),float2_0);
    tint(m,c);
}

fn bank(z: f32, side: f32) -> f32 {
    0.48+0.062*trig::sin(3.47*z+side)+0.041*trig::sin(7.85*z+3*side)
}

fn road(s: Scene&, h: f32, extra: i64) {
    var m = Mesh {};
    let moss = v(0.184,0.195,0.058);
    let trail = v(0.379,0.245,0.134);
    let border = v(0.308,0.276,0.107);
    for row in (161+20*extra) {
        let z: f32 = 18+3*extra-row*0.15;
        let a = bank(z,-1);
        let b = bank(z,1);
        let offset = m.positions.len;
        for x,i in [(-4 as f32),-a-0.37,-a-0.08,-a+0.065,0,b-0.065,b+0.08,b+0.37,4.59] {
            let paint = if i == 2 || i == 6 { border } else if i > 2 && i < 6 { trail } else { moss };
            let grain = 0.964+0.024*trig::cos(24*z+7*x)+0.039*trig::sin(4.5*z+2*x);
            stripe(m,v(x,-0.0002,z)*h,paint*grain);
        }
        if row > 0 { mesh_strip(m,offset-9,offset,8); }
    }
    let grit = pattern_texture(s,Pattern { kind:PatternKind.Noise,
        a:rgb(0.12),b:rgb(1.82),scale:v(63,1,86)/h,seed:457 });
    instance(s,add_mesh(s,m),Transform {},Material { albedo:float3_1,roughness:1,ior:1.03,
        emission:v(0.008,0.009,0.006),texture:grit });
}

fn hedge(s: Scene&, h: f32, extra: i64) {
    // All the blades on a clump share one stable seed. Reuse an entire
    // family of flowers and pebbles along each side of the road.
    var stones = Mesh {};
    var info = rock::Info {};
    assert(rock::build(stones,info,rock::Profile { levels:1,boxiness:0.31,seed:81 }) == "");
    let pebble = add_mesh(s,stones);
    let taupe = finish(s,"Pebbles",v(0.387,0.273,0.159));
    let white = finish(s,"Daisies",v(1,0.936,0.827));
    let yellow = finish(s,"Buttercups",v(0.995,0.491,0.017));
    let green = add_material(s,Material { albedo:float3_1,roughness:0.98,ior:1.055,emission:v(0.018,0.025,0.016) });
    var seed: u32 = 4277;
    for patch in 3 {
        var tuft = Mesh {};
        var clump = grass::Clump {};
        let cfg = grass::Patch { seed:seed,count:42,radius:float2 { 0.097,0.161 },height:0.112,
            width:0.011,lean:0.21,variation:0.47,bend:0.36,root_tint:v(0.082,0.081,0.016),
            tip_tint:v(0.523,0.483,0.135) };
        assert(grass::grow(tuft,clump,cfg,3) == "");
        for vertex in clump.vertices {
            let c = vertex.tint;
            tuft.colors.push(float4 { c.x,c.y,c.z,1 });
        }
        let leaves = add_mesh(s,tuft);
        var petals = Mesh {};
        if patch > 0 {
            for j in [7,15,20] { assert(grass::bloom(petals,clump.blades[j],0.017,7)); }
        }
        let flowers = if patch > 0 { add_mesh(s,petals) } else { -1 };
        for side in [-1,1] {
            for j in (42+extra*6) {
                let t: f32 = -4+0.53*j+next_random(seed)*0.42;
                let x = bank(t,side)+0.022+0.26*next_random(seed);
                let scale = (0.26+0.50*next_random(seed))*h;
                let pose0 = Transform { v(x*side,0,t)*h,spin(v(0,1,0),TAU*next_random(seed)),rgb(scale) };
                instance(s,leaves,pose0,green);
                if side > 0 {
                    let distance = 0.15+0.37*next_random(seed);
                    let root = v(x+distance,-0.021,t-0.31)*h;
                    let tufts = v(1.54,0.76+distance*0.86,1.75)*h;
                    instance(s,leaves,Transform { root,pose0.rotation,tufts },green);
                }
                if flowers >= 0 { instance(s,flowers,pose0,if patch == 1 { yellow } else { white }); }
                let radius = 0.007+0.022*next_random(seed);
                let stone = v((x-0.26)*side,-0.009,t+0.27*next_random(seed));
                instance(s,pebble,Transform { stone*h,pose0.rotation,v(0.81,0.68,1.3)*radius*h },taupe);
            }
        }
    }
}

// Project the distant meadow behind the track. The verge moves with
// the ground, while the woods drift slowly in the opposite direction
// to the camera. Reflect alternate panels to join them without a cut.
fn meadow(s: Scene&, h: f32, angle: f32, running: bool, close_up: bool, travel: f32) {
    let extra: i64 = if running { 20 } else { 0 };
    road(s,h,extra);
    if !close_up { hedge(s,h,extra); }
    let sky,issue = load_texture(s,"examples/game/footfall/meadow.jpg");
    if issue != "" { fail(issue); }
    let forward = v(trig::cos(angle),0,-trig::sin(angle));
    let right = v(-forward.z,0,forward.x);
    let width: f32 = 6.35;
    let u = 0.53+0.141*right.z*travel/(width*h);
    var m = Mesh {};
    let start = floor(u) as i64;
    // Lay the lower edge among the tufts on the far bank. Lift the
    // top out of the way of the sun so the distant view casts no line.
    let near = 1.68+0.71*abs(right.x);
    let divisions = 108;
    for k in [start-1,start,start+1] {
        let base = m.positions.len;
        for row in 4 {
            let t: f32 = if row == 0 { 0 } else if row == 1 { 0.079 } else if row == 2 { 0.211 } else { 1 };
            for i in divisions+1 {
                let w = (i as f32)/divisions;
                let x = width*(k+w-u);
                let uv = float2 { if k%2 == 0 { w } else { 1-w },0.054+0.941*t };
                let z = x+travel*right.z/h;
                let edge = 0.051*trig::sin(21*z)+0.028*trig::sin(40*z);
                let d = if row == 0 { near+edge } else if row == 1 { near+0.64 } else if row == 2 { 3.18 } else { 4.93 };
                let y: f32 = if row == 0 { -0.003 } else if row == 1 { 0.032 } else if row == 2 { 0.313 } else { 2.04 };
                let p = (right*x+forward*d+v(0,y,0))*h+v(0,0,travel);
                mesh_vertex(m,p,-forward,uv*0.999+float2 { 0.0005,0.0005 });
                let shade: f32 = if row == 0 { 0.324+0.163*edge } else if row == 1 { 0.504 } else { 1 };
                tint(m,rgb(shade));
            }
        }
        for i in 3 {
            let lo = base+(divisions+1)*i;
            mesh_strip(m,lo,lo+divisions+1,divisions);
        }
    }
    instance(s,add_mesh(s,m),Transform {},Material {
        albedo:float3_0,roughness:1,ior:1.005,emission:v(1.20,1.22,1.26),emission_texture:sky,unlit_base:true });
}
