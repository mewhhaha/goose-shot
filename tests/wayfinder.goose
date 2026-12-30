import shot from "../src";
import wayfinder from "../studies";

fn asset_data(s: const Scene&) {
    assert(s.instances.len == 3 && s.meshes.len == 3 && s.materials.len == 4 && s.textures.len == 5);
    assert(s.decals.len == 0 && s.wear_layers.len == 0);
    assert(find_node(s,"Wayfinder") == 0 && find_node(s,"Enamel",0) == 1);
    assert(find_node(s,"Rim",0) == 2 && find_node(s,"Grip",0) == 3);
    for node in s.nodes { assert(node.local.scale == float3_1); }
    assert(s.meshes[0].face_count == 960 && s.meshes[0].vertex_count == 513);
    assert(s.faces.len < 5400);
    var radius: f32 = 0;
    for p in s.positions { radius = max(radius,abs(p.x)); }
    assert(abs(radius-0.523) < 1e-6);
    let tide = s.materials[0];
    let ember = s.materials[1];
    let packed = tide.metallic_roughness_texture;
    let normal = tide.normal_texture;
    assert(material_name(s,0) == "Tide" && material_name(s,1) == "Ember");
    assert(material_name(s,2) == "Brass" && material_name(s,3) == "Leather");
    assert(tide.texture != ember.texture && packed == ember.metallic_roughness_texture);
    assert(normal >= 0 && packed >= 0 && normal != packed && normal == ember.normal_texture);
    let paint = wayfinder::pixels(s,tide.texture);
    let red = wayfinder::pixels(s,ember.texture);
    let relief = wayfinder::pixels(s,normal);
    let orm = wayfinder::pixels(s,packed);
    assert(orm.len == 512*512 && orm.len == paint.len && orm.len == red.len && orm.len == relief.len);
    // Opposite bevels on the raised east point, in the exported tangent
    // frame. Green points down the image on this particular chart.
    assert(relief[248*512+368].y < 0.37 && relief[263*512+368].y > 0.63);
    var brass = 0;
    var enamel = 0;
    var chips = 0;
    for q,i in orm {
        let x: f32 = (i%512-255.5)/256;
        let y: f32 = (255.5-i/512)/256;
        let r = sqrt(x*x+y*y);
        if r > 0.915 { continue; }
        if q.z > 0.889 {
            assert(abs(q.y-0.34) < 0.004 && distance(paint[i],red[i]) < 0.013);
            brass++;
            // Look for metal in the open enamel between the compass and
            // the inner ring. Exclude the gilded point edges and ticks.
            if r < 0.61 && r > 0.3 && compass::rose(x*0.47,y*0.47) == 0 { chips++; }
        }
        if q.z < 0.153 {
            assert(abs(q.y-0.405) < 0.004 && red[i].x > paint[i].x+0.12 && paint[i].z > red[i].z+0.08);
            enamel++;
        }
    }
    assert(enamel > 84000 && brass > 61000 && chips > 300);
    print("Wayfinder ",s.faces.len," triangles, ",brass," exposed texels including ",chips," field chips");
}

fn teams(s: Scene&) {
    s.camera = Camera { eye: v(0,0,2),aim: float3_0,ortho_height: 1.2 };
    let band = s.instances[1];
    let back = s.instances[2];
    let mesh = s.instances[0].mesh;
    let originals = s.materials[2];
    var left: float3[>..] = [];
    var right: float3[>..] = [];
    for pass in [Pass.Albedo,Pass.Normal,Pass.Roughness,Pass.Metallic] {
        let cfg = Render { width: 144,height: 144,spp: 1,pass: pass };
        assert(select_variant(s,"Tide") == "" && s.instances[0].material == 0);
        render(s,cfg,left);
        assert(select_variant(s,"Ember") == "" && s.instances[0].material == 1);
        assert(s.instances[0].mesh == mesh && s.instances[1] == band && s.instances[2] == back);
        assert(s.materials[2] == originals);
        render(s,cfg,right);
        if pass != Pass.Albedo { assert(left == right); continue; }
        var stable = 0;
        var switched = 0;
        for color,i in left {
            let r = length(float2 { i%144-71.5,i/144-71.5 })/120;
            if r > 0.475 && r < 0.515 {
                assert(color == right[i] && color == originals.albedo);
                stable++;
            }
            if r < 0.45 && distance(color,right[i]) > 0.12 { switched++; }
        }
        assert(stable > 1450 && switched > 4500);
        assert(select_variant(s,"") == "");
        render(s,cfg,right);
        assert(left == right);
    }
    assert(select_variant(s,"") == "");
    wayfinder::glow(s,v(0.17,1.28,1.74));
    let cfg = Render { width: 144,height: 144,spp: 1,pass: Pass.Emission };
    s.camera.ortho_height = 0;
    s.camera.fov = 31;
    for sign0 in [-1,1] {
        s.camera.eye = v(sign0,0.11,1.93);
        render(s,cfg,left);
        var gain: f32 = 0;
        for c,i in left { gain += c.z*(if i%144 < 72 { 1 } else { -1 }); }
        assert(gain*sign0 > 200);
    }
    assert(shader::set(s,0,shader::Parameter { "rim",shader::Kind.Color,v(1.95,0.045,0.32) }) == "");
    render(s,cfg,right);
    assert(left != right);
}

fn main() {
    var s = Scene {};
    let stats = wayfinder::forge(s);
    assert(stats.missed == 0 && stats.covered == stats.hits && stats.hits > 190000);
    assert(stats.peak_distance > 0.06 && stats.peak_distance < 0.09);
    assert(stats.degenerate_source == 0 && stats.degenerate_target == 0 && stats.degenerate_uv == 0);
    print("Wayfinder ",stats.hits," projected texels, peak distance ",stats.peak_distance);
    asset_data(s);
    let file = "build/tests/wayfinder.glb";
    assert(save_scene(s,file) == "");
    var copy = Scene {};
    assert(load_scene(copy,file) == "");
    asset_data(copy);
    teams(copy);
}
