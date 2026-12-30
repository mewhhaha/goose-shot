import shot from "../src";
import os;
import json;

fn populate(f: terrain::Field&, a: biome::Atlas&, seed: u32) {
    let g = terrain::Grid { 17,9,v(-8,0,-2),float2 { 1,0.5 },0.5 };
    assert(terrain::build(f,g) == "");
    var moisture: f32[>..] = [];
    var shore: f32[>..] = [];
    var path: f32[>..] = [];
    for &h,i in f.heights {
        let x: f32 = i%17-8;
        h = max(0.0,abs(x)-1)*0.25 + 2.5*clamp(x-4,0.0,2.0);
        moisture.push(if abs(x) < 1 { 0.9 } else { 0.2 });
        shore.push(abs(x));
        path.push(if i/17 == 2 { 1 } else { 0 });
    }
    let rules = [
        biome::Layer { name: "Snow", elevation: biome::Band { 6,20,1 } },
        biome::Layer { name: "Cliff", slope: biome::Band { 50,90,10 }, vegetation: 0.05 },
        biome::Layer { name: "Gravel", moisture: biome::Band { 0.7,1,0.2 }, water: biome::Band { 0,0.2,0.8 } },
        biome::Layer { name: "Meadow", aspect: float2 { 1,0 }, influence: 0.5, strength: 0.8,
                       variation: 0.2, vegetation: 0.9 },
        biome::Layer { name: "Dry soil", strength: 0, vegetation: 0.1 },
    ];
    let paint = [biome::Paint { 0,1 },biome::Paint { 0,3,0.6 },biome::Paint { 0,2,0.5 }];
    assert(biome::build(a,f,rules,moisture,shore,path,paint,4,seed,2.5) == "");
}

fn dominant(a: const biome::Atlas&, sample: i64) -> i64 {
    var best = 0;
    let k = a.entries.len;
    for j in k {
        if a.weights[sample*k+j] > a.weights[sample*k+best] { best = j; }
    }
    return best;
}

fn inspect(a: const biome::Atlas&) {
    let row = 4*17;
    assert(a.entries.len == 5 && biome::name(a,4) == "Dry soil");
    assert(dominant(a,row+8) == 2 && dominant(a,row+4) == 3);
    assert(dominant(a,row+13) == 1 && dominant(a,row+15) == 0);
    assert(a.inputs[row+8].moisture == 0.9 && a.inputs[row+8].water == 0);
    assert(a.inputs[row+13].slope > 60 && a.inputs[row+4].aspect.x > 0.99);
    assert(a.weights[(row+4)*5+3] > a.weights[(row+11)*5+3]);
    assert(abs(a.weights[1]-0.2) < 0.00001 && a.weights[3] == 0.3 && a.weights[2] == 0.5);
    var meadow: f32[>..] = [];
    var all: f32[>..] = [];
    assert(biome::density(meadow,a,3) && biome::density(all,a));
    assert(meadow[row+4] > 0.5 && meadow[row+4] < all[row+4]);
    let cover,ok = biome::sample(a,float2 { -4,0 },-1,true);
    let missing,invalid = biome::sample(a,float2 { -9,0 },-1,true);
    let s,valid = biome::sample(a,float2 { -3.5,0 },3);
    let expected = 0.5*(a.weights[(row+4)*5+3]+a.weights[(row+5)*5+3]);
    assert(ok && cover == all[row+4] && !invalid && valid && abs(s-expected) < 0.00001);
    for q,i in a.inputs {
        var sum: f32 = 0;
        for w in a.weights[i*5..i*5+5] {
            assert(w >= 0 && w <= 1);
            sum += w;
        }
        assert(abs(sum-1) < 0.000001);
        assert(all[i] >= 0 && all[i] <= 1);
        if q.exclusion == 1 { assert(all[i] == 0 && meadow[i] == 0); }
    }
}

fn pack(a: const biome::Atlas&, t: biome::Tile, prefix: const u8[:], packed: u8[>..]&) {
    assert(biome::save(a,t,prefix) == "");
    var text: u8[>..] = [];
    assert(read_file(str(prefix,".json"),text));
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root,err = json::parse(text,nodes,decoded);
    assert(err.len == 0);
    let transfer,found = json::as_string(json::member(root,"transfer"));
    assert(found && transfer == "linear" && asset::array_len(json::member(root,"maps")) == 2);
    var scale: f32[2] = [0;2];
    var offset: f32[2] = [0;2];
    assert(asset::numbers(json::member(root,"uv_scale"),scale));
    assert(asset::numbers(json::member(root,"uv_offset"),offset));
    assert(abs((t.column-8)*scale[0]+offset[0]-0.5/9) < 0.00001);
    let count = t.columns*t.rows;
    packed.resize(count*6,0);
    var maps = asset::array_first(json::member(root,"maps"));
    for slot in 2 {
        assert(maps);
        var channel = asset::array_first(json::member(maps,"channels"));
        for k in 3 {
            let layer,ok = json::as_string(channel);
            let j = 3*slot+k;
            if j < 5 { assert(ok && layer == biome::name(a,j)); }
            else { assert(!ok); }
            if channel { channel .= channel.next; }
        }
        if maps { maps .= maps.next; }
        let file = str(prefix,"-",slot,".png");
        var rgb: u8[>..] = [];
        let width,height,problem = load_rgb(file,rgb);
        assert(problem == "" && width == t.columns && height == t.rows);
        for b,j in rgb { packed[(j/3)*6+slot*3+j%3] = b; }
    }
    for i in count {
        var value = 0;
        let sample = (i/t.columns)*17+t.column+i%t.columns;
        for j in 5 {
            let b = packed[i*6+j];
            value += b;
            assert(abs(a.weights[sample*5+j]-b/255.0) <= 1.0/255);
        }
        assert(value == 255 && packed[i*6+5] == 0);
    }
}

fn seam(f: const terrain::Field&, a: const biome::Atlas&) {
    let west = biome::Tile { 0,0,9,9 };
    let east = biome::Tile { 8,0,9,9 };
    var left: u8[>..] = [];
    var right: u8[>..] = [];
    pack(a,west,"build/tests/biome-west",left);
    pack(a,east,"build/tests/biome-east",right);
    for row in 9 {
        for j in 6 { assert(left[6*(row*9+8)+j] == right[6*row*9+j]); }
    }
    var s = Scene {};
    let paints = [
        biome::Surface { v(0.9,0.93,0.98),0.42 },
        biome::Surface { v(0.22,0.22,0.23),0.88,v(0,0,1),3 },
        biome::Surface { v(0.46,0.38,0.28),0.65,v(0,0,1),2 },
        biome::Surface { v(0.17,0.37,0.11),0.84 },
        biome::Surface { v(0.55,0.31,0.14),0.95 },
    ];
    let x,err = biome::material(s,a,west,paints);
    let y,other = biome::material(s,a,east,paints);
    assert(err == "" && other == "");
    for tile,i in [west,east] {
        var m = Mesh {};
        assert(terrain::tile(m,f,tile.column,0,9,9) == "");
        instance(s,add_mesh(s,m),Transform {},if i == 0 { x } else { y });
    }
    let encoded = texture::sample(s,x.normal_texture,x.uv_offset,float3_0);
    let encoded2 = texture::sample(s,y.normal_texture,y.uv_offset,float3_0);
    assert(length(encoded-encoded2) < 0.00001);
    assert(abs(length(encoded*2-float3_1)-1) < 0.00001 && encoded.x != 0.5);
    // Follow the centre ray of a downward-looking camera across the seam.
    var previous = float3_0;
    for i in 21 {
        let u: f32 = (i-10)*0.001;
        let camera = view(Camera { eye: v(u,5,0),aim: v(u,0,0) },33,33);
        let hit = camera.eye+camera_ray(camera,16,16)*5;
        let m = if hit.x <= 0 { x } else { y };
        let sample = sample_material(s,m,float2 { hit.x*0.5,hit.z*0.5 },hit);
        if i == 10 {
            assert(length(sample.albedo-paints[2].albedo) < 0.00001);
            assert(abs(sample.roughness-0.65) < 0.00001);
        }
        if i > 0 { assert(length(sample.albedo-previous) < 0.001); }
        previous = sample.albedo;
    }
    assert(save_scene(s,"build/tests/biome.glb") == "");
    var copy = Scene {};
    assert(load_scene(copy,"build/tests/biome.glb") == "");
    assert(copy.textures.len == 6 && copy.instances.len == 2);
}

fn distant_seam() {
    // At this distance one half-texel shift vanishes in a float32 world UV.
    var f = terrain::Field {};
    let g = terrain::Grid { 17,3,v(8000000,0,0),float2_1,0.5 };
    assert(terrain::build(f,g) == "");
    for &h,i in f.heights { h = if i%17 == 8 { 1 } else { 0 }; }
    let layers = [biome::Layer { name:"stripe",elevation:biome::Band { 1,1 } },
                  biome::Layer { name:"background" }];
    var a = biome::Atlas {};
    assert(biome::build(a,f,layers) == "");
    var s = Scene {};
    let surfaces = [biome::Surface { float3_1,1 },biome::Surface { float3_0,0 }];
    for t in [biome::Tile { 0,0,9,3 },biome::Tile { 8,0,9,3 }] {
        let baked,err = biome::material(s,a,t,surfaces);
        assert(err == "");
        var mat = baked;
        var m = Mesh {};
        assert(!biome::local_uv(m,t,mat) && mat == baked);
        assert(terrain::tile(m,f,t.column,t.row,t.columns,t.rows) == "");
        assert(biome::local_uv(m,t,mat));
        for uv,i in m.uvs {
            let sample = sample_material(s,mat,uv,m.positions[i]);
            let expected: f32 = if i%9+t.column == 8 { 1 } else { 0 };
            assert(abs(sample.albedo.x-expected) < 0.00001);
            assert(abs(sample.roughness-expected) < 0.00001);
        }
    }
}

fn main() {
    var f = terrain::Field {};
    var a = biome::Atlas {};
    var b = biome::Atlas {};
    populate(f,a,13);
    inspect(a);
    seam(f,a);
    distant_seam();
    populate(f,b,13);
    for w,i in a.weights { assert(w == b.weights[i]); }
    populate(f,b,14);
    assert(a.inputs[3].noise != b.inputs[3].noise && a.weights[18] != b.weights[18]);
    let lone = biome::Layer { name: "Dry", strength: 0 };
    assert(biome::build(b,f,[lone]) == "");
    for w in b.weights { assert(w == 1); }
    assert(biome::build(b,f,[lone,lone]) != "");
    assert(biome::build(b,f,[lone],[1,1]) != "");
    assert(biome::build(b,f,[lone],[],[],[],[biome::Paint { 0,1 }]) != "");
    assert(biome::save(b,biome::Tile { 15,0,3,3 },"build/tests/bad") != "");
    assert(biome::name(b,0) == "Dry");
}
