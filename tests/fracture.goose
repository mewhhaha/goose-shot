import shot from "../src";

// Measure the emitted triangles independently of the clipping data.
fn reverse_edges(m: const Mesh&, a: float3, b: float3) -> i64 {
    var count = 0;
    for f in m.faces {
        let p = m.positions[f.x];
        let q = m.positions[f.y];
        let r = m.positions[f.z];
        if (p == b && q == a) || (q == b && r == a) || (r == b && p == a) { count++; }
    }
    count
}

fn check_piece(m: const Mesh&, piece: fracture::Piece, size: float3, sites: const float3[:], id: i64) {
    assert(m.faces.len >= 4 && m.positions.len == m.normals.len && m.positions.len == m.uvs.len);
    assert(piece.volume > 0.0 && piece.radius > 0.0);
    for a, i in m.positions {
        let p = a + piece.center;
        assert(abs(p.x) <= size.x*0.5 + 2e-6 && abs(p.y) <= size.y*0.5 + 2e-6);
        assert(abs(p.z) <= size.z*0.5 + 2e-6);
        for site in sites { assert(distance(p, sites[id]) <= distance(p, site) + 2e-6); }
        let uv = m.uvs[i];
        assert(uv.x >= 0.0 && uv.x <= 1.0 && uv.y >= 0.0 && uv.y <= 1.0);
    }
    var volume: f64 = 0.0;
    var moment = float3_0;
    for f in m.faces {
        let a = m.positions[f.x];
        let b = m.positions[f.y];
        let c = m.positions[f.z];
        let n = m.normals[f.x];
        assert(n == m.normals[f.y] && n == m.normals[f.z]);
        assert(abs(length(n) - 1.0) < 1e-6 && dot(n, unit(cross(b-a, c-a))) > 0.9999);
        assert(dot(n, a) >= piece.radius - 1e-6);
        for p in m.positions { assert(dot(n, p-a) <= 1e-6); }
        assert(reverse_edges(m,a,b) == 1 && reverse_edges(m,b,c) == 1 && reverse_edges(m,c,a) == 1);
        let weight = dot(a,cross(b,c)) / 6.0;
        volume += weight;
        moment += (a + b + c) * (weight * 0.25);
    }
    assert(abs(volume - piece.volume) < 2e-6);
    assert(length(moment) < 2e-6);
}

fn bisect() {
    var b = fracture::Block {};
    let size = v(4,2,2);
    let sites = [v(-1,0,0), v(1,0,0)];
    assert(fracture::voronoi(b, size, sites) == "");
    assert(b.pieces.len == 2);
    for p, i in b.pieces {
        assert(p.center == sites[i] && p.volume == 8.0 && p.radius == 1.0);
        var m = Mesh {};
        assert(fracture::mesh(m,b,i));
        assert(m.faces.len == 12);
        check_piece(m,p,size,sites,i);
    }

    // A diagonal plane clips the cube to a hexagon. Both sides share
    // exactly the same four triangles, with their winding reversed.
    let pair = [v(-1,-1,-1), v(1,1,1)];
    assert(fracture::voronoi(b, rgb(2), pair) == "");
    assert(abs(b.pieces[0].volume - 4.0) < 1e-6);
    assert(length(b.pieces[0].center + b.pieces[1].center) < 1e-6);
    var left = Mesh {};
    var right = Mesh {};
    assert(fracture::mesh(left,b,0,fracture::Surface.Cut));
    assert(fracture::mesh(right,b,1,fracture::Surface.Cut));
    assert(left.faces.len == 4 && right.faces.len == 4);
    for f, i in left.faces {
        let g = right.faces[i];
        assert(f.x == g.x && f.y == g.z && f.z == g.y);
    }
    for p, i in left.positions {
        let a = p + b.pieces[0].center;
        let c = right.positions[i] + b.pieces[1].center;
        assert(distance(a,c) < 1e-6 && abs(a.x+a.y+a.z) < 1e-6);
        assert(left.normals[i] == -right.normals[i]);
    }
}

fn grid() {
    var b = fracture::Block {};
    var sites: float3[>..] = [];
    for i in 8 {
        sites.push(v((i & 1)-0.5, ((i>>1) & 1)-0.5, ((i>>2) & 1)-0.5));
    }
    assert(fracture::voronoi(b, rgb(2), sites) == "");
    assert(b.pieces.len == 8);
    for p, i in b.pieces {
        assert(p.volume == 1.0 && p.center == sites[i] && p.radius == 0.5);
        var m = Mesh {};
        assert(fracture::mesh(m,b,i,fracture::Surface.Outer) && m.faces.len == 6);
        assert(fracture::mesh(m,b,i,fracture::Surface.Cut) && m.faces.len == 12);
        check_piece(m,p,rgb(2),sites,i);
    }
    sites.push(float3_0);
    assert(fracture::voronoi(b, rgb(2), sites) == "");
    var core = Mesh {};
    assert(!fracture::mesh(core,b,8,fracture::Surface.Outer));
    assert(fracture::mesh(core,b,8,fracture::Surface.Cut));
    check_piece(core,b.pieces[8],rgb(2),sites,8);
}

fn irregular() {
    let size = v(3,2,1.5);
    var sites: float3[>..] = [];
    var r = rng { 771 };
    for i in 23 {
        let u = v(rand_f32(r), rand_f32(r), rand_f32(r));
        sites.push((u - rgb(0.5)) * size);
    }
    var first = fracture::Block {};
    var second = fracture::Block {};
    assert(fracture::voronoi(first, size, sites) == "");
    assert(fracture::voronoi(second, size, sites) == "");
    assert(first.pieces.len == sites.len && first.pieces == second.pieces);
    var sum: f64 = 0.0;
    var moment = float3_0;
    for p, i in first.pieces {
        var m = Mesh {};
        var n = Mesh {};
        assert(fracture::mesh(m, first, i) && fracture::mesh(n, second, i));
        assert(m.faces == n.faces && m.positions == n.positions && m.normals == n.normals && m.uvs == n.uvs);
        check_piece(m,p,size,sites,i);
        sum += p.volume;
        moment += p.center * p.volume;
    }
    assert(abs(sum - 9.0) < 1e-6 && length(moment) < 1e-6);
}

fn invalid_inputs() {
    var b = fracture::Block {};
    let nan = binary::f32_of_bits(0x7fc00000);
    let sites = [float3_0];
    assert(fracture::voronoi(b, float3_1, sites) == "");
    for size in [float3_0, v(-1,1,1), v(1,nan,1), v(1,1,1e-9)] {
        assert(fracture::voronoi(b, size, sites) != "");
    }
    assert(fracture::voronoi(b, float3_1, []) != "");
    assert(fracture::voronoi(b, float3_1, [v(nan,0,0)]) != "");
    assert(fracture::voronoi(b, float3_1, [v(0,0.6,0)]) != "");
    assert(fracture::voronoi(b, float3_1, [float3_0, float3_0]) != "");
    assert(fracture::voronoi(b, float3_1, [float3_0, v(1e-7,0,0)]) != "");
    assert(fracture::voronoi(b, float3_1, [float3_0; 129]) != "");
    assert(b.pieces.len == 1 && b.pieces[0].volume == 1.0);
    var m = Mesh {};
    assert(fracture::mesh(m,b,0));
    assert(!fracture::mesh(m,b,-1) && !fracture::mesh(m,b,1));
    assert(!fracture::mesh(m,b,0,fracture::Surface.Cut));
    check_piece(m,b.pieces[0],float3_1,sites,0);
}

fn main() {
    invalid_inputs();
    bisect();
    grid();
    irregular();
    print("fracture tests passed");
}
