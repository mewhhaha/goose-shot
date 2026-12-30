import shot from "../src";

fn square(r: f32,z: f32) -> float3[4] {
    [v(-r,-r,z),v(r,-r,z),v(r,r,z),v(-r,r,z)]
}

fn ring_pair(m: Mesh&, a: float3[4], b: float3[4]) {
    for i in 4 {
        let j = (i+1)%4;
        let first = m.positions.len;
        let n = normalize(cross(a[j]-a[i],b[i]-a[i]));
        mesh_vertex(m,a[i],n,float2_0);
        mesh_vertex(m,a[j],n,float2 { 1,0 });
        mesh_vertex(m,b[i],n,float2 { 0,1 });
        mesh_vertex(m,b[j],n,float2_1);
        mesh_strip(m,first,first+2,1);
    }
}

fn bevel(m: Mesh&) {
    let edge = square(0.5,0);
    let foot = square(0.36,0);
    let top = square(0.22,0.1);
    ring_pair(m,edge,foot);
    ring_pair(m,foot,top);
    rectangle(m,v(0,0,0.1),v(0.44,0,0),v(0,0.44,0));
}

// The primary charts intentionally overlap. The second set contains a
// mirrored right half with eight pixels of clearance between the halves.
fn split(m: Mesh&) {
    rectangle(m,v(-0.25,0,0),v(0.5,0,0),v(0,1,0));
    rectangle(m,v( 0.25,0,0),v(0.5,0,0),v(0,1,0));
    for uv,i in m.uvs {
        let x = if i < 4 { 4+56*uv.x } else { 124-56*uv.x };
        m.uvs1.push(float2 { x/128,(8+112*uv.y)/128 });
    }
}

fn fixture() {
    var high = Mesh {};
    var low = Mesh {};
    bevel(high);
    split(low);
    let xf = Transform { v(-0.7,0.3,0.2),spin(normalize(v(0.3,1,0.5)),0.36),v(-1.3,1.1,0.82) };
    var scene = Scene {};
    instance(scene,add_mesh(scene,high),xf,Material {});
    let mesh = add_mesh(scene,low);
    scene.instances.push(Instance { mesh,0,xf });
    var out = normal_bake::Result {};
    var cfg = normal_bake::Settings { width:128,height:128,outward:0.11,inward:0.02,uv_set:1,padding:2 };
    let id,err = normal_bake::bake(scene,out,0,1,cfg);
    assert(err == "" && id == 0 && scene.materials.len == 2);
    assert(scene.instances[0].material == 0 && scene.materials[0].normal_texture == -1);
    assert(scene.instances[1].material == 1 && scene.materials[1].normal_texture == id);
    assert(scene.materials[1].uv_sets.normal == 1 && scene.materials[1].normal_scale == 1);
    let stats = out.stats;
    assert(stats.hits == 112*112 && stats.missed == 0 && stats.covered == stats.hits);
    assert(stats.padded == 2*(60*116-56*112) && abs(stats.peak_distance-0.082) < 0.00001);
    assert(out.coverage[0] == 0 && out.coverage[10*128+3] == 2 && out.coverage[10*128+4] == 1);
    let neutral = v(0.5,0.5,1);
    assert(out.pixels[0] == neutral && length(out.pixels[40*128+53]-neutral) < 0.00001);
    assert(out.pixels[64*128+25].x < 0.4 && out.pixels[64*128+89].x < 0.4);
    assert(out.pixels[30*128+52].y < 0.4 && out.pixels[96*128+52].y > 0.6);
    let file = "build/tests/normal-bake.glb";
    assert(save_scene(scene,file) == "");
    var reload = Scene {};
    assert(load_scene(reload,file) == "");
    let material = reload.materials[reload.instances[1].material];
    assert(material.uv_sets.normal == 1 && material.normal_texture == 0);
    for p,i in out.pixels { assert(length(p-reload.texels[i]) < 0.004); }
    cfg.outward = 0.015;
    assert(normal_bake::project(out,high,low,cfg,xf,xf) == "");
    assert(out.stats.missed > 4000 && out.stats.hits+out.stats.missed == stats.hits);
    assert(out.stats.peak_distance <= 0.0151);
    for code,i in out.coverage { if code == 3 { assert(out.pixels[i] == neutral); } }
    print("Projected ",stats.hits," texels, ",stats.padded," padded, ",out.stats.missed," misses at reduced reach");
    cfg.outward = 0.11;
    cfg.min_cos = 0.99;
    assert(normal_bake::project(out,high,low,cfg,xf,xf) == "");
    assert(out.stats.missed > 2000 && out.stats.hits > 2000);
}

fn limits() {
    var source = Mesh {};
    var target = Mesh {};
    panel(source);
    panel(target);
    var out = normal_bake::Result {};
    var cfg = normal_bake::Settings { width: 16,height: 16,outward: 0,inward: 0.125 };
    assert(normal_bake::project(out,source,target,cfg,at(v(0,0,-0.125))) == "");
    assert(out.stats.hits == 256 && out.stats.peak_distance == 0.125);
    assert(normal_bake::project(out,source,target,cfg,at(v(0,0,0.001))) == "");
    assert(out.stats.missed == 256 && out.stats.padded == 0);
    assert(normal_bake::project(out,source,target,cfg) == "" && out.stats.hits == 256);
    // Opposite winding and coincident back walls must never win a hit.
    for &f in source.faces { swap(f.y,f.z); }
    assert(normal_bake::project(out,source,target,cfg) == "" && out.stats.missed == 256);
    for &f in source.faces { swap(f.y,f.z); }
    var empty = Scene {};
    instance(empty,add_mesh(empty,source),at(v(0,0,-1)),Material {});
    instance(empty,add_mesh(empty,target),Transform {},Material {});
    let missing,err = normal_bake::bake(empty,out,0,1,cfg);
    assert(missing == -1 && err != "" && out.stats.missed == 256);
    assert(empty.texels.len == 0 && empty.materials[1].normal_texture == -1);
    empty.instances[0].transform = Transform {};
    empty.materials[1].uv_offset = float2_1;
    let _,bad = normal_bake::bake(empty,out,0,1,cfg);
    assert(bad != "" && empty.textures.len == 0);
    cfg.inward = 0;
    assert(normal_bake::project(out,source,target,cfg) != "");
    cfg.outward = 0.1;
    cfg.uv_set = 1;
    assert(normal_bake::project(out,source,target,cfg) != "");
    cfg.uv_set = 0;
    target.uvs[0] = target.uvs[1];
    assert(normal_bake::project(out,source,target,cfg) == "" && out.stats.degenerate_uv == 1);
    target.uvs[3] = target.uvs[1];
    assert(normal_bake::project(out,source,target,cfg) != "" && out.stats.degenerate_uv == 2);
    var overlapping = Mesh {};
    split(overlapping);
    assert(normal_bake::project(out,source,overlapping,cfg) != "" && out.stats.failed_face == 2);
    overlapping.faces[0].x = -1;
    assert(normal_bake::project(out,source,overlapping,cfg) != "");
}

fn variants() {
    var m = Mesh {};
    panel(m);
    var s = Scene {};
    let id = add_mesh(s,m);
    instance(s,id,Transform {},Material {});
    instance(s,id,Transform {},Material {});
    assert(name_material(s,1,"Paint") == "");
    assert(add_variant(s,"Alternate") == "" && bind_variant(s,0,"Alternate",1) == "");
    var out = normal_bake::Result {};
    let cfg = normal_bake::Settings { width: 16,height: 16 };
    let baked,err = normal_bake::bake(s,out,0,1,cfg);
    assert(baked == 0 && err == "" && s.instances[1].material == 2 && material_name(s,2) == "Paint");
    assert(s.materials[1].normal_texture == -1 && s.materials[2].normal_texture == baked);
    assert(select_variant(s,"Alternate") == "" && s.instances[0].material == 1);
    let _,bad = normal_bake::bake(s,out,1,0,cfg);
    assert(bad != "" && s.materials[1].normal_texture == -1);
}

fn main() {
    variants();
    fixture();
    limits();
}
