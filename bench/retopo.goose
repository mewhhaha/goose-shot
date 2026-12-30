import shot from "../src";
import .retopo_head;

fn display(s: Scene&, m: const cage::Model&, file: const Scene&, offset: float3, angle: f32, wires: bool) {
    var head = Mesh {};
    let obj = file.instances[0];
    assert(extract_mesh(head,file,obj.mesh) == "");
    let xf = Transform { offset,spin(v(0,1,0),angle) };
    var glaze = file.materials[obj.material];
    if wires { glaze.normal_texture = -1; }
    else {
        let id,err = texture_linear(s,512,512,file.texels);
        assert(err == "");
        glaze.normal_texture = id;
    }
    let dark = Material { albedo: v(0.021,0.043,0.057),roughness: 0.28,metallic: 0.62 };
    let amber = Material { albedo: v(0.984,0.366,0.052),roughness: 0.33,metallic: 0.26 };
    instance(s,add_mesh(s,head),xf,glaze);
    var ball = Mesh {};
    sphere(ball,1,2);
    let id = add_mesh(s,ball);
    instance(s,id,Transform { offset,xf.rotation,puppet::radii*0.898 },dark);
    for side in [-1,1] {
        let p = offset+rotate(xf.rotation,v(side*0.965,0.064,0));
        let q = offset+rotate(xf.rotation,v(side*1.03,0.064,0));
        instance(s,id,Transform { p,xf.rotation,v(0.126,0.34,0.29) },dark);
        instance(s,id,Transform { q,xf.rotation,v(0.099,0.257,0.22) },amber);
    }
    var antenna = Mesh {};
    sweep(antenna,[v(0,1.05,0),v(0,1.245,0)],0.022,10,false);
    instance(s,add_mesh(s,antenna),xf,dark);
    instance(s,id,Transform { offset+v(0,1.277,0),xf.rotation,float3_1*0.088 },amber);
    if !wires { return; }
    var grid = Mesh {};
    var rim = Mesh {};
    for e in m.edges {
        let p = m.points[e.a];
        let q = m.points[e.b];
        if p.z < -0.3 && q.z < -0.3 { continue; }
        if e.second >= 0 { sweep(grid,[p,q],0.0038,4,false); }
        else { sweep(rim,[p,q],0.0105,6,false); }
    }
    instance(s,add_mesh(s,grid),xf,dark);
    instance(s,add_mesh(s,rim),xf,amber);
}

fn main() {
    var high = Mesh {};
    puppet::sculpt(high);
    var w = World {};
    var tree = Tree {};
    assert(retopo::reference(w,tree,high) == "");
    var m = cage::Model {};
    var left = retopo::Band {};
    var right = retopo::Band {};
    var mouth = retopo::Band {};
    var seams: cage::Pair[>..] = [];
    puppet::build(m,left,right,mouth,seams,w,tree);
    var report = retopo::Report {};
    assert(retopo::relax(m,report,w,tree,retopo::Relax { iterations: 3,strength: 0.36 },seams) == "");
    var ids: i64[>..] = [];
    let path = "build/puppet.glb";
    puppet::game(path,ids,high,m,seams,left,right,mouth);
    var file = Scene {};
    assert(load_scene_at(file,path,0,0) == "");
    var s = Scene {};
    display(s,m,file,v(-2.39,0,0),0.29,true);
    display(s,m,file,float3_0,0,false);
    assert(load_scene_at(file,path,0,0.6) == "");
    display(s,m,file,v(2.39,0,0),-0.31,false);
    var floor = Mesh {};
    plane(floor,160,160);
    instance(s,add_mesh(s,floor),at(v(0,-1.08,0)),Material { albedo: v(0.119,0.154,0.19),roughness: 0.8 });
    let target = v(0,0.12,0);
    s.camera = Camera { eye: v(0,1.7,10),aim: target,ortho_height: 2.98 };
    s.environment = v(0.2,0.26,0.29);
    area_light(s,v(-3,4.5,4),target,v(0,1,0),2.2,2.8,v(104,95,85));
    area_light(s,v(3.2,4.9,-1.7),target,v(0,1,0),2.2,2.5,v(51,72,97));
    area_light(s,v(3.1,2.8,3),target,v(0,1,0),3,3,v(31,35,39));
    area_light(s,v(0,0.09,4.7),target,v(0,1,0),5,2,v(27,30,42));
    let cfg = Render { width: 968,height: 380,spp: 32,bounces: 1,jobs: 2 };
    var color: float3[>..] = [];
    render(s,cfg,color);
    assert(save_frame("build/retopo.png",cfg,Grade { denoise: 0.55 },color) == "");
}
