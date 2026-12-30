import shot from "../src";

fn end_to_end() {
    var s = Scene {};
    let pivot = v(2,-1,3);
    var cube = Mesh {};
    box(cube,float3_1);
    let id = add_mesh(s,cube);
    instance(s,id,at(pivot),Material { albedo: float3_1 });
    instance(s,id,Transform { translation: pivot+v(0.81,0,0),scale: v(0.62,0.25,0.25) },
             Material { albedo: v(1,0,0) });
    instance(s,id,Transform { translation: pivot+v(0,0.74,0),scale: v(0.3,0.48,0.3) },
             Material { albedo: v(0,1,0) });
    instance(s,id,Transform { translation: pivot+v(0,0,0.65),scale: v(0.35,0.35,0.30) },
             Material { albedo: v(0,0,1) });
    instance(s,id,Transform { translation: pivot-v(0,0.60,0),scale: v(0.2,0.2,0.2) },
             Material { albedo: v(1,1,0) });
    var color = sprite::Sheet {};
    var normal = sprite::Sheet {};
    var depth = sprite::Sheet {};
    var bake = impostor::OctBake { color,normal,depth };
    var config = impostor::Octahedral { grid: 5,size: 65,pivot: pivot,spp: 1 };
    var layout = sprite::Layout {};
    let bytes,issue = impostor::oct_plan(layout,config);
    assert(issue == "" && bytes == 345*345*12);
    config.texture_bytes = bytes-1;
    assert(impostor::bake_oct(bake,s,[],config) == "octahedral atlas exceeds texture budget");
    assert(color.pixels.len == 0 && normal.pixels.len == 0 && depth.pixels.len == 0);
    config.texture_bytes = bytes;
    config.limit = 344;
    assert(impostor::bake_oct(bake,s,[],config) != "");
    config.limit = 345;
    for hemi in [false,true] {
        config.hemisphere = hemi;
        let problem = impostor::bake_oct(bake,s,[],config);
        if problem.len != 0 { abort(problem); }
        assert(bake.views.len == 25 && color.layout == layout && normal.layout == layout && depth.layout == layout);
        assert(color.pixels.len+normal.pixels.len+depth.pixels.len == bytes);
        assert(impostor::save_oct(bake,if hemi { "build/hemi.png" } else { "build/oct.png" }) == "");
        for frame,i in bake.views {
            assert(abs(length(frame.direction)-1) < 1e-5);
            if hemi { assert(frame.direction.y > -1e-6); }
            let cell = sprite::rect(layout,i);
            let j = ((cell.y+32)*layout.width+cell.x+32)*4;
            assert(color.pixels[j+3] == 255);
            assert(abs(dot(frame.up,frame.direction)) < 1e-5);
            let z = (depth.pixels[j] as i64)*256+depth.pixels[j+1];
            let d = bake.depth_min+((bake.depth_max-bake.depth_min)*z)/65535.0;
            let p = impostor::reconstruct(frame,float2 { 0.5,0.5 },bake.span,d)-pivot;
            if frame.direction.y > 0.9999 { assert(distance(p,v(0,0.98,0)) < 0.00005); }
            if frame.direction.y < -0.9999 { assert(distance(p,v(0,-0.70,0)) < 0.00005); }
            if frame.direction.x > 0.9999 { assert(distance(p,v(1.12,0,0)) < 0.00005); }
            if frame.direction.z > 0.9999 { assert(distance(p,v(0,0,0.8)) < 0.00005); }
        }
        for i in color.pixels.len/4 {
            let at = 4*i+3;
            assert(color.pixels[at] == normal.pixels[at] && normal.pixels[at] == depth.pixels[at]);
        }
    }
    config.spp = 4;
    assert(impostor::bake_oct(bake,s,[0],config) == "");
    var partial = 0;
    for i in color.pixels.len/4 {
        let at = 4*i+3;
        let a = color.pixels[at];
        assert(a == normal.pixels[at] && a == depth.pixels[at]);
        if a != 0 && a != 255 { partial++; }
    }
    assert(partial > 100);
}

fn precision() {
    var s = Scene {};
    var m = Mesh {};
    box(m,float3_1);
    instance(s,add_mesh(s,m),Transform { scale:rgb(1e-5) },Material {});
    var color = sprite::Sheet {};
    var normal = sprite::Sheet {};
    var depth = sprite::Sheet {};
    var bake = impostor::OctBake { color,normal,depth };
    var config = impostor::Octahedral { size:15,grid:3,spp:256 };
    assert(impostor::bake_oct(bake,s,[],config) == "");
    let cell = sprite::rect(depth.layout,4);
    let j = ((cell.y+7)*depth.layout.width+cell.x+7)*4;
    let step = (bake.depth_max-bake.depth_min)/65535.0;
    let code = (depth.pixels[j] as i64)*256+depth.pixels[j+1];
    let y = bake.views[4].eye.y-(bake.depth_min+step*code);
    assert(depth.pixels[j+3] == 255 && abs(y-5e-6) <= step*0.51);
    // At 10^8 the eight-unit eye offset still projects onto the pivot,
    // even though the entire cube rounds onto a single YZ plane.
    config.pivot = v(1e8,0,0);
    s.instances[0].transform = Transform { translation:config.pivot,scale:rgb(4.618802) };
    assert(impostor::bake_oct(bake,s,[],config) != "");
    assert(bake.pivot == float3_0 && depth.frames.len == 9 && depth.pixels[j+3] == 255);
}

fn main() {
    for hemi in [false,true] {
        for j in 71 {
            for i in 83 {
                let uv = float2 { i/82.0,j/70.0 };
                let n = impostor::oct_decode(uv,hemi);
                let packed = impostor::oct_encode(n,hemi);
                assert(distance(impostor::oct_decode(packed,hemi),n) < 1e-5);
                assert(abs(length(n)-1.0) < 1e-5);
                if hemi { assert(n.y >= 0); }
            }
        }
    }
    assert(impostor::oct_decode(float2_0) == v(0,-1,0));
    assert(impostor::oct_decode(float2_1) == v(0,-1,0));
    assert(impostor::oct_decode(float2 { 0.5,0.5 }) == v(0,1,0));
    assert(impostor::oct_encode(v(1,-3,1),true) == impostor::oct_encode(v(1,0,1),true));
    assert(impostor::oct_encode(v(0,-1,0),true) == impostor::oct_encode(v(0,0,1),true));
    assert(impostor::oct_encode(float3_0) == (float2 { -1,-1 }));
    assert(impostor::oct_decode(float2 { -1,0 }) == float3_0);
    end_to_end();
    precision();
    print("octahedral mapping and reconstruction tests passed");
}
