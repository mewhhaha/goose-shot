import shot from "../src";

fn tree_group(s: Scene&, pivot: float3) {
    var trunk = Mesh {};
    var leaves = Mesh {};
    var tree = species::Tree {};
    let grown = species::grow(trunk,leaves,tree,species::oak(17),species::Stage.Mature,species::Detail.Reduced);
    assert(grown == "");
    let lean = Transform { pivot,spin(v(0,0,1),-0.18) };
    let wood = add_mesh(s,trunk);
    instance(s,wood,lean,Material { albedo: v(0.43,0.18,0.05),emission: v(0.08,0.032,0.01) });
    instance(s,add_mesh(s,leaves),lean,Material { albedo: v(0.28,0.62,0.12),emission: v(0.022,0.075,0.008) });
    // Another placement of the trunk shares its source mesh. Its remote
    // location and blue material must never influence the selected bake.
    instance(s,wood,at(v(120,1,25)),Material { albedo: v(0,0,1) });
    directional(s,v(-0.2,-1,-0.5),0,rgb(3.2));
    directional(s,v(0.3,-0.4,1),0,rgb(1.7));
}

fn check_views(b: const impostor::RingBake&, count: i64) {
    let layout = b.sheet.layout;
    assert(b.views.len == count && b.span < 15 && b.span > 4.5);
    for f,i in b.views {
        assert(impostor::ring_index(b,f.direction) == i);
        let x = dot(b.pivot-f.eye,f.right);
        let y = dot(b.pivot-f.eye,f.up);
        assert(abs((0.5+x/b.span)*layout.frame_width-layout.pivot.x) < 0.001);
        assert(abs((0.5-y/b.span)*layout.frame_height-layout.pivot.y) < 0.001);
        assert(abs(dot(f.direction,f.up)) < 1e-5 && dot(f.forward,f.direction) < -0.99999);
        assert(abs(dot(f.right,f.direction)) < 1e-5);
        let tile = sprite::rect(layout,i);
        var occupied = 0;
        for row in tile.height {
            for col in tile.width {
                let px = 4*((tile.y+row)*layout.width+tile.x+col);
                let a = b.sheet.pixels[px+3];
                if a == 0 { continue; }
                occupied++;
                assert(row >= 1 && row+1 < tile.height && col >= 1 && col+1 < tile.width);
            }
        }
        assert(occupied > 250);
        if count > 1 {
            let neighbor = b.views[(i+1)%count].direction;
            assert(impostor::ring_index(b,f.direction*0.51+neighbor*0.49) == i);
            assert(impostor::ring_index(b,f.direction+neighbor) == (i+1)%count);
            assert(impostor::ring_index(b,f.direction*0.49+neighbor*0.51) == (i+1)%count);
        }
    }
}

fn main() {
    var s = Scene {};
    let pivot = v(3,0.25,-2);
    tree_group(s,pivot);
    var sheet = sprite::Sheet {};
    var bake = impostor::RingBake { sheet };
    var config = impostor::Ring { views: 1,size: 96,pivot: pivot,origin_deg: 15,spp: 4,jobs: 2 };
    let group: i32[2] = [0,1];
    let one = impostor::bake_ring(bake,s,group,config);
    if one.len > 0 { abort(one); }
    check_views(bake,1);
    assert(impostor::save_ring(bake,"build/card.png") == "");
    let span = bake.span;
    let anchor = sheet.layout.pivot;
    config.views = 8;
    config.columns = 4;
    config.fixed_light = false;
    assert(impostor::bake_ring(bake,s,group,config) == "");
    assert(span == bake.span && anchor == sheet.layout.pivot);
    check_views(bake,8);
    assert(impostor::save_ring(bake,"build/ring.png") == "");
    assert(impostor::ring_index(bake,v(0,1,0)) == 0);
    assert(impostor::ring_index(bake,float3_0) == -1);
    assert(impostor::ring_index(bake,v(0,0,1)) == 0);
    config.reverse = true;
    config.up = v(0,0,1);
    config.front = v(1,0,0);
    assert(impostor::bake_ring(bake,s,group,config) == "");
    check_views(bake,8);
    assert(impostor::bake_ring(bake,s,[0,0],config) != "");
    assert(impostor::bake_ring(bake,s,[3],config) != "");
    config.views = 2;
    config.columns = 2;
    config.origin_deg = -375;
    config.up = v(2,3,1);
    config.front = v(1,0,2);
    assert(impostor::bake_ring(bake,s,group,config) == "");
    assert(impostor::ring_index(bake,bake.views[0].right) == 0);
    assert(impostor::ring_index(bake,-bake.views[0].right) == 1);
    assert(impostor::ring_index(bake,bake.views[1].direction) == 1);
    config.front = config.up;
    assert(impostor::bake_ring(bake,s,group,config) != "");
    assert(s.instances.len == 3 && s.instances[0].transform.translation == pivot);
    // A mathematically centered anchor can still lose the whole asset
    // when the width of one float exceeds the width of a pixel.
    var far = Scene {};
    var cube = Mesh {};
    box(cube,v(4,4,4));
    let remote = v(1e8,0,1e8);
    instance(far,add_mesh(far,cube),at(remote),Material {});
    let tiny = impostor::Ring { size: 16,views: 16,origin_deg: 15,pivot: remote };
    assert(impostor::bake_ring(bake,far,[],tiny) != "");
    print("impostor ring checks passed");
}
