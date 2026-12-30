namespace pinna;
import shot from "../src";
import .pinna_form;

const WIDTH: i64 = 384;
const HEIGHT: i64 = 512;

fn projected_detail(stack: multires::Stack&, m: const cage::Model&, world: const World&, tree: const Tree&) {
    var fine = cage::Model {};
    checked(multires::evaluate(fine,m,stack,2));
    // Keep the open cuffs fixed. The sculpt is closed beyond the guides.
    for &p in fine.points {
        let w = 1-ease(ramp(abs(p.y),1.26,1.55),Ease.Smooth);
        if w == 0 { continue; }
        let radial = normalize(v(p.x,0,p.z));
        let pin,issue = retopo::snap(world,tree,retopo::Anchor { p,radial },retopo::Limits { 0.095,0.095 });
        checked(issue);
        p = lerp(p,pin.p,w);
    }
    checked(cage::seal(fine));
    checked(multires::capture(stack,m,fine,2));
}

fn layers(stack: multires::Stack&, base: const cage::Model&, world: const World&, tree: const Tree&) {
    elbow::crease(base,stack);
    if tree.nodes.len > 0 { projected_detail(stack,base,world,tree); }
    else { elbow::support(stack,base); }
    elbow::ridge(stack,base);
    // Two inlaid grooves taper toward the joint.
    for sign in [-1,1] {
        let path = [v(sign*0.282,0.45,0.282),v(sign*0.191,0.24,0.368),v(sign*0.07,0.145,0.408)];
        checked(multires::stroke(stack,base,3,multires::Brush { 0.072,-0.019 },path));
    }
}

// Signed area projected on the rest normal is a quadratic in the morph
// weight. Check its minimum across the entire interval, including extrema
// between keys. Positive projection bounds the actual area from below.
fn minimum(u: float3, v0: float3, x: float3, y: float3) -> f32 {
    let n = cross(u,v0);
    let dx = x-u;
    let dy = y-v0;
    let a = dot(n,cross(dx,dy))/length_sq(n);
    let b = dot(n,cross(dx,v0)+cross(u,dy))/length_sq(n);
    var least = min(1.0,1.0+a+b);
    if a > 0 {
        let t = clamp(-0.5*b/a,0.0,1.0);
        least = min(least,1+t*(b+a*t));
    }
    least
}

fn check_motion(rest: const cage::Model&, bent: const cage::Model&) -> f32 {
    assert(rest.points.len == bent.points.len);
    var least: f32 = 1;
    for face in rest.triangles {
        let a = rest.corners[face.x].vertex;
        let b = rest.corners[face.y].vertex;
        let c = rest.corners[face.z].vertex;
        let u = rest.points[b]-rest.points[a];
        let v0 = rest.points[c]-rest.points[a];
        let x = bent.points[b]-bent.points[a];
        let y = bent.points[c]-bent.points[a];
        let bound = minimum(u,v0,x,y);
        assert(bound > 0);
        least = min(least,bound);
    }
    least
}

fn flex(bent: cage::Model&, base: const cage::Model&, stack: const multires::Stack&) -> f32 {
    var end = cage::Model {};
    cage::copy(end,base);
    elbow::bend(end);
    var moves: retopo::Move[>..] = [];
    for p,i in end.points { moves.push(retopo::Move { i,p-base.points[i] }); }
    checked(retopo::pose(bent,base,moves));
    var rest = cage::Model {};
    var pose = cage::Model {};
    checked(multires::evaluate(rest,base,stack,1));
    checked(multires::evaluate(pose,bent,stack,1));
    let ratio = check_motion(rest,pose);
    checked(multires::evaluate(pose,bent,stack,3));
    ratio
}

// This first layout follows the ordered loops, with the seam at the front.
// The packed atlas is separate, with its seam along the back of the arm.
fn artwork(m: cage::Model&) {
    for f,i in m.faces {
        let u: f32 = (i%SIDES)*1.0/SIDES;
        let y: f32 = 1-(i/SIDES)*1.0/(ROWS-1);
        let u1: f32 = (i%SIDES+1)*1.0/SIDES;
        let y1: f32 = 1-(i/SIDES+1)*1.0/(ROWS-1);
        m.corners[f.first].uv = float2 { u,y };
        m.corners[f.first+1].uv = float2 { u,y1 };
        m.corners[f.first+2].uv = float2 { u1,y1 };
        m.corners[f.first+3].uv = float2 { u1,y };
    }
    checked(cage::seal(m));
}

fn atlas(mesh: Mesh&, layout: unwrap::Layout&) {
    var cuts: unwrap::Seam[>..] = [];
    for f in mesh.faces {
        let ids = [f.x,f.y,f.z];
        for a,i in ids {
            let b = ids[(i+1)%3];
            if abs(mesh.uvs[a].x-0.5) < 0.00001 && abs(mesh.uvs[b].x-0.5) < 0.00001 &&
               mesh.uvs[a].y > mesh.uvs[b].y {
                cuts.push(unwrap::Seam { a,b });
            }
        }
    }
    assert(cuts.len == 20);
    let cfg = unwrap::Settings { width:WIDTH,height:HEIGHT,density:105,gutter:10,angle:180,distortion:1.75 };
    checked(unwrap::pack(mesh,layout,cfg,cuts));
}

fn transfer(low: Mesh&, curves: rig::Delta[>..]&, result: normal_bake::Result&, layout: unwrap::Layout&,
            base: const cage::Model&, bent: const cage::Model&, stack: const multires::Stack&) {
    var rest = cage::Model {};
    var pose = cage::Model {};
    checked(multires::evaluate(rest,base,stack,1));
    checked(multires::evaluate(pose,bent,stack,1));
    var map = cage::RenderMap {};
    checked(cage::triangulate(low,map,rest));
    atlas(low,layout);
    var posed = Mesh {};
    var next = cage::RenderMap {};
    checked(cage::triangulate(posed,next,pose));
    assert(next.vertices == map.vertices);
    for id,i in layout.source {
        let p = posed.positions[id]-low.positions[i];
        let n = posed.normals[id]-low.normals[i];
        if p != float3_0 || n != float3_0 { curves.push(rig::Delta { i,p,n }); }
    }
    var high = Mesh {};
    checked(multires::evaluate(rest,base,stack,3));
    checked(cage::triangulate(high,map,rest));
    let cfg = normal_bake::Settings { width:WIDTH,height:HEIGHT,outward:0.14,inward:0.14,padding:4,uv_set:1 };
    checked(normal_bake::project(result,high,low,cfg));
}

// The wings and trim use UV0 in rest space. The baker samples them into
// UV1 so the gold, rough cloth and projected normals share a game atlas.
fn thread(scene: const Scene&, pt: baker::Point, var maps: baker::Maps) -> baker::Maps {
    let uv = pt.surface.uv;
    let x = min(uv.x,1-uv.x)*2.5;
    let y = (0.5-uv.y)*2.8;
    let h = abs(y);
    let wave0 = 0.036*trig::cos(uv.x*100.531);
    let edge = h+wave0;
    let grain = 0.88+0.12*trig::cos(uv.y*490)*trig::sin(uv.x*452.389);
    let sea = v(0.013,0.294,0.301);
    let ink = v(0.012,0.042,0.079);
    let cream = v(1,0.841,0.595);
    let gold = v(0.99,0.527,0.126);
    let red = v(0.92,0.127,0.042);
    var paint = lerp(sea,ink,ease(ramp(x,0.27,0.94),Ease.Smooth));
    var brass = false;
    if h < 0.122 || h > 1.075 { paint = ink; }
    if h > 1.23 && h < 1.30 { paint = red; }
    if abs(h-1.09) < 0.019 || abs(h-1.345) < 0.014 || h < 0.034 { brass = true; }
    if abs(edge-0.965) < 0.012 || (abs(h-1.178) < 0.014 && fract(uv.x*36) < 0.45) {
        paint = cream;
    }
    for i in 3 {
        let span: f32 = 0.588-0.086*i;
        let t = (x-0.081)/(span-0.081);
        let width = 0.08*(1-t*t);
        let axis = 0.013+(2-i)*0.154+0.251*t*t+0.12*t;
        if t >= 0 && t <= 1 && abs(h-axis) < width {
            paint = if i == 0 { cream } else if i == 1 { red } else { gold };
            brass = i == 2;
        }
    }
    let jewel = x*1.7+h*0.68;
    if jewel < 0.318 {
        paint = if jewel < 0.142 { red } else { ink };
        brass = (jewel > 0.244 && jewel < 0.291) || jewel < 0.064;
    }
    maps.color = if brass { gold } else { paint*grain };
    maps.metallic = if brass { 0.74 } else { 0.02 };
    maps.roughness = if brass { 0.286 } else { 0.79-0.22*grain };
    maps
}

fn publish(path: const u8[:], low: const Mesh&, curves: const rig::Delta[:], result: const normal_bake::Result&) {
    assert(result.stats.missed == 0 && result.stats.covered > 0);
    var game = Scene {};
    let id,err = texture_linear(game,WIDTH,HEIGHT,result.pixels);
    checked(err);
    let finish = Material { albedo:float3_1,metallic:1,roughness:1,normal_texture:id,uv_sets:UVSets { normal:1 } };
    let mesh = add_mesh(game,low);
    instance(game,mesh,Transform {},finish);
    add_node(game,-1,Transform {},"Pinna",0);
    let cfg = baker::Settings { width:WIDTH,height:HEIGHT,padding:4,uv_set:1,channels:baker::Channels { emission:false } };
    checked(baker::bake_with(game,0,cfg,finish,thread));
    checked(name_material(game,game.instances[0].material,"Wing stitch"));
    let times: f32[4] = [0,0.76,1.15,1.92];
    let weights: f32[4] = [0,1,1,0];
    let key = CurveTrack { 0,"weights",times[..],weights[..] };
    let issue,_ = save_morphs(game,path,mesh,[MorphTarget { "Flex",curves }],[],[key],"Guard",true);
    checked(issue);
}
