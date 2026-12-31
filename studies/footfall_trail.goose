// The road, flowers and distant hills never move. The camera tracks
// forward travel independently of the chest so weight shifts stay visible.
namespace footfall;
import .footfall;
import shot from "../src";

fn tint(mesh: Mesh&, c: float3) {
    let count = mesh.positions.len;
    if mesh.colors.len < count { mesh.colors.resize(count,float4_1); }
    mesh.colors[count-1] = float4 { c.x,c.y,c.z,1 };
}

fn stripe(m: Mesh&, p: float3, c: float3) {
    mesh_vertex(m,p,v(0,1,0),float2_0);
    tint(m,c);
}

fn bank(z: f32, side: f32) -> f32 {
    0.62+0.057*trig::sin(3.47*z+side)+0.041*trig::sin(7.85*z+3*side)
}

fn road(s: Scene&, h: f32, extra: i64) {
    var m = Mesh {};
    let moss = v(0.269,0.462,0.161);
    let trail = v(0.824,0.586,0.361);
    let border = v(0.619,0.561,0.234);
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
    instance(s,add_mesh(s,m),Transform {},Material { albedo:float3_1,roughness:1,ior:1.04,emission:v(0.018,0.021,0.014) });
}

// A few broad layers keep the fast-moving background quiet.
fn hills(s: Scene&, h: f32, extra: i64) {
    let up = v(0,1,0);
    var sky = Mesh {};
    rectangle(sky,v(8,1,4+1.5*extra)*h,v(0,0,50+3*extra)*h,up*11*h);
    instance(s,add_mesh(s,sky),Transform {},Material {
        albedo:v(0.254,0.539,0.742),emission:v(0.111,0.247,0.387),roughness:1 });
    var back = Mesh {};
    uv_sphere(back,1,20,14);
    let dune = add_mesh(s,back);
    for lane in 2 {
        let shade = if lane == 0 { v(0.101,0.369,0.303) } else { v(0.083,0.287,0.263) };
        let light = if lane == 0 { v(0.124,0.224,0.195) } else { v(0.055,0.141,0.123) };
        let green = add_material(s,Material { albedo:shade,emission:light,roughness:1 });
        for i in (12+extra) {
            let t: f32 = 6.42*i+7*lane;
            let x: f32 = if lane == 0 { 5.732 } else { 4.017 };
            let center = v(x,-0.142,3*i+lane-13);
            let shape = v(0.927,0.545+0.171*trig::sin(17.42*t),2.4+0.72*trig::cos(t*3));
            instance(s,dune,Transform { center*h,floatq_identity,shape*h },green);
        }
    }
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
        let cfg = grass::Patch { seed:seed,count:29,radius:float2 { 0.097,0.161 },height:0.124,
            width:0.025,lean:0.21,variation:0.47,bend:0.36,root_tint:v(0.046,0.189,0.093),
            tip_tint:v(0.355,0.709,0.16) };
        assert(grass::grow(tuft,clump,cfg,3) == "");
        for vertex in clump.vertices {
            let c = vertex.tint;
            tuft.colors.push(float4 { c.x,c.y,c.z,1 });
        }
        let leaves = add_mesh(s,tuft);
        var petals = Mesh {};
        if patch > 0 {
            for j in [7,15,20] { assert(grass::bloom(petals,clump.blades[j],0.034,7)); }
        }
        let flowers = if patch > 0 { add_mesh(s,petals) } else { -1 };
        for side in [-1,1] {
            for j in (17+extra*5/2) {
                let t: f32 = -4+1.26*j+next_random(seed)*0.97;
                let x = bank(t,side)+0.097+0.29*next_random(seed);
                let scale = (0.53+0.68*next_random(seed))*h;
                let pose0 = Transform { v(x*side,0,t)*h,spin(v(0,1,0),TAU*next_random(seed)),rgb(scale) };
                instance(s,leaves,pose0,green);
                if flowers >= 0 { instance(s,flowers,pose0,if patch == 1 { yellow } else { white }); }
                let radius = 0.021+0.033*next_random(seed);
                let stone = v((x-0.31)*side,-0.009,t+0.27*next_random(seed));
                instance(s,pebble,Transform { stone*h,pose0.rotation,v(0.85,0.61,1.3)*radius*h },taupe);
            }
        }
    }
}

fn orchard(s: Scene&, h: f32, extra: i64) {
    var seed: u32 = 561;
    let bark = add_material(s,Material { albedo:v(0.177,0.144,0.086),emission:v(0.094,0.137,0.097) });
    for lane in 2 {
        var wood = Mesh {};
        var leaves = Mesh {};
        let shape = foliage::Tree { seed:seed,height:0.64,radius:0.041,levels:2,forks:4,leaves:12,
            sides:6,crown_start:0.398,spread:39,leaf_length:0.163,leaf_width:0.145 };
        assert(foliage::grow(wood,leaves,shape));
        let trunk = add_mesh(s,wood);
        let crown = add_mesh(s,leaves);
        let color = if lane == 0 { v(0.129,0.316,0.153) } else { v(0.157,0.389,0.143) };
        let sap = add_material(s,Material { albedo:color,emission:v(0.092,0.184,0.134),roughness:0.99 });
        for i in (8+extra) {
            let z: f32 = -7+3.26*i+lane*0.45+0.57*next_random(seed);
            let scale = h*(0.522+0.259*next_random(seed));
            let x = 1.641+0.375*next_random(seed);
            let pose0 = Transform { v(x,-0.07,z)*h,spin(v(0,1,0),6.28*next_random(seed)),rgb(scale) };
            instance(s,trunk,pose0,bark);
            instance(s,crown,pose0,sap);
        }
    }
}

fn meadow(s: Scene&, h: f32, angle: f32, running: bool) {
    let extra: i64 = if running { 20 } else { 0 };
    road(s,h,extra);
    hedge(s,h,extra);
    if abs(angle) < 0.9 {
        hills(s,h,extra);
        orchard(s,h,extra);
    }
}
