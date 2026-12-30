import render from "../src";

// Large projections may have the low bits of an on-screen coordinate.
// Check the half-open pixel rule before and after each clamp.
fn check_span_limits() {
    let xs: f64[13] = [-1.0e30,-4294967295.0,-0.5,-0.0,0.125,1.0,1.00001,
                       31.9999,32.0,32767.5,32768.0,4294967303.0,1.0e30];
    for bound in [0,1,32,32768] {
        for x in xs {
            let expected = ceil(clamp(x,0.0,bound as f64)) as i64;
            assert(span_limit(x,bound) == expected);
        }
    }
}

// The sample offset can move a triangle by half a pixel. Test both sides
// of each strip boundary and keep submission order in every touched strip.
fn check_bands(height: i64, top: f32, bottom: f32, first: i64, end: i64) {
    var w = World {};
    let cam = View { float3_0, v(1,0,0), v(0,1,0), v(0,0,1), 32,height,1,0,0,0.1 };
    for middle in [top,bottom] {
        let start = w.vertices.len as i32;
        for p in [v(2,-top,1),v(27,-middle,1),v(5,-bottom,1)] {
            w.vertices.push(Vertex { p, float3_0, float2_0 });
        }
        // Both horizontal edge cases, in all six permutations.
        for f in [int3 {0,1,2},int3 {0,2,1},int3 {1,0,2},
                  int3 {1,2,0},int3 {2,0,1},int3 {2,1,0}] {
            let ids = int3 { f.x+start, f.y+start, f.z+start };
            w.facets.push(Facet { ids, 0,0, v(0,0,1) });
        }
    }
    var plan: EdgeSetup[>..] = [];
    var offsets: i32[>..] = [];
    var order: i32[>..] = [];
    plan_tiles(w,cam,plan,offsets,order);
    assert(plan.len == 12 && order.len == 12*(end-first));
    for edge,i in plan {
        assert(edge.ay == top && edge.cy == bottom && edge.id == i);
        assert(edge.dx == 0.0 && edge.dy == 0.0);
    }
    for i in offsets.len-1 {
        let strip = order[offsets[i]..offsets[i+1]];
        if i >= first && i < end {
            assert(strip.len == 12);
            for id,j in strip { assert(id == j); }
        } else { assert(strip.len == 0); }
    }
}

fn check_patches() {
    var s = Scene {};
    var w = World {};
    let points = [v(-0.2,0.3,-1.7),v(1,-0.8,-1.9),v(2.1,0.15,-3.2)];
    let g = unit(cross(points[1]-points[0],points[2]-points[0]));
    let normals = [unit(v(1,2,3)),unit(v(-1,4,0)),unit(v(3,5,-2))];
    for mode in 3 {
        let base = w.vertices.len as i32;
        for p,i in points {
            let n = if mode == 0 { normals[i] } else if mode == 1 { normals[0] } else { float3_0 };
            w.vertices.push(Vertex { p, n, float2_0 });
        }
        w.facets.push(Facet { int3 {base,base+1,base+2},mode as i32,0,g });
    }
    var shaders = Shading {};
    var lut = Energy {};
    camera_setup(s,Render { pass: Pass.Normal },w,lut,shaders);
    assert(shaders.patches.len == 3);
    let u = points[1]-points[0];
    let h = points[2]-points[0];
    let scale = 1.0/length(cross(u,h));
    for patch,i in shaders.patches {
        assert(patch.material == i && patch.anchor == points[0]);
        assert(patch.du == cross(h,g)*scale && patch.dv == cross(g,u)*scale);
        assert(patch.flat == (i != 0));
        assert(patch.normal == (if i == 2 { g } else { normals[0] }));
        let a = w.vertices[i*3].n;
        assert(patch.dn1 == w.vertices[i*3+1].n-a && patch.dn2 == w.vertices[i*3+2].n-a);
    }
}

fn main() {
    check_span_limits();
    assert(shadow_resolution(0,1,true) == 128);
    assert(shadow_resolution(60000,320*180,true) == 256);
    assert(shadow_resolution(60000,1920*1080,true) == 384);
    assert(shadow_resolution(60000,1920*1080*4,true) == 512);
    assert(shadow_resolution(60000,320*180,false) == 512);
    check_bands(1,-0.5,0.5,0,1);
    let tile: f32 = TILE_H;
    let height = 2*TILE_H + 1;
    check_bands(height,-1e12,1e12,0,3);
    check_bands(height,0,tile-0.5001,0,1);
    check_bands(height,0,tile-0.5,0,2);
    check_bands(height,tile+0.4999,2*tile-0.5001,0,2);
    check_bands(height,tile+0.5,2*tile-0.5,1,3);
    check_bands(height,2*tile+0.5,1e12,2,3);
    let last = 32767/TILE_H;
    check_bands(32768,last*tile+0.5,1e12,last,last+1);
    check_patches();
    print("projection tests passed");
}
