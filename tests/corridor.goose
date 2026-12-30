import shot from "../src";

fn stream(r: corridor::Route&) {
    let controls = [
        corridor::Knot { v(-0.9,0.3,-9),1.2,0.7,1.0,0.45 },
        corridor::Knot { v(0.6,0.15,-4),1.4,0.6,1.2,0.5 },
        corridor::Knot { v(0,0,0),1.6,0.5,1.1,0.6 },
        corridor::Knot { v(-0.5,-0.1,4),2.0,0.4,1.4,0.65 },
        corridor::Knot { v(0.7,-0.3,9),2.2,0.45,1.5,0.7 },
    ];
    let segment,err = corridor::build(r,controls,corridor::Kind.Stream,12,0.5);
    assert(err == "" && segment == -1 && r.stations.len == 49);
}

fn road(r: corridor::Route&, offset: f32) {
    let controls = [
        corridor::Knot { v(-9,0.8,-1.5),1.1,0.05,0.8 },
        corridor::Knot { v(-2.7,1.1,0),1.4,0.05,0.7,0,true },
        corridor::Knot { v(2.7,1.1,0),1.4,0.05,0.7 },
        corridor::Knot { v(6,0.9,offset),1.3,0.06,0.6 },
        corridor::Knot { v(9,0.6,1.5),1.2,0.05,0.65 },
    ];
    let segment,err = corridor::build(r,controls,corridor::Kind.Road,12,0.65);
    assert(err == "" && segment == -1);
}

fn ribbons(r: const corridor::Route&) {
    var whole = Mesh {};
    var split = Mesh {};
    assert(corridor::ribbon(whole,r,2) == "");
    assert(corridor::ribbon(split,r,2,0,2) == "");
    let start = split.positions.len;
    assert(corridor::ribbon(split,r,2,2,4) == "");
    assert(whole.faces.len == 96 && split.faces.len == 96);
    for j in 2 {
        assert(split.positions[start-2+j] == split.positions[start+j]);
        assert(split.normals[start-2+j] == split.normals[start+j]);
        assert(split.uvs[start-2+j] == split.uvs[start+j]);
    }
    for f in whole.faces {
        let a = whole.positions[f.x];
        assert(cross(whole.positions[f.y]-a,whole.positions[f.z]-a).y > 0);
    }
    for station,i in r.stations {
        let a = whole.positions[2*i];
        let b = whole.positions[2*i+1];
        assert(abs(length(a-b)-station.knot.width) < 0.00001);
        assert(whole.uvs[2*i].y == station.along/2 && whole.uvs[2*i+1].x == 1);
        assert(station.tangent.y > 0 && abs(length(station.tangent)-1) < 0.00001);
        if i > 0 { assert(whole.uvs[2*i].y > whole.uvs[2*i-2].y); }
    }
}

fn base(f: terrain::Field&, x: i64, size: i64) {
    let g = terrain::Grid { size,65,v(-8+0.25*x,0.9,-8),float2 { 0.25,0.25 } };
    assert(terrain::build(f,g) == "");
}

fn seams(f: const terrain::Field&, river: const corridor::Route&, trail: const corridor::Route&,
         water: const corridor::Sample[:], track: const corridor::Sample[:]) {
    var a = Mesh {};
    var b = Mesh {};
    assert(terrain::tile(a,f,0,0,33,65) == "");
    assert(terrain::tile(b,f,32,0,33,65) == "");
    for row in 65 {
        let k = row*33;
        assert(a.positions[k+32] == b.positions[k]);
        assert(a.normals[k+32] == b.normals[k]);
    }
    // Rasterize the same routes separately into adjoining world grids.
    for offset in [0,32] {
        var part = terrain::Field {};
        base(part,offset,33);
        var one: corridor::Sample[>..] = [];
        var two: corridor::Sample[>..] = [];
        assert(corridor::carve(part,one,river) == "");
        assert(corridor::carve(part,two,trail) == "");
        for h,i in part.heights {
            let j = (i/33)*65+offset+i%33;
            assert(h == f.heights[j] && one[i] == water[j] && two[i] == track[j]);
        }
    }
}

fn plants(f: const terrain::Field&, river: const corridor::Route&, trail: const corridor::Route&,
          water: const corridor::Sample[:], track: const corridor::Sample[:]) {
    var m = Mesh {};
    assert(terrain::tile(m,f,0,0,65,65) == "");
    var density: f32[>..] = [];
    for s,i in water { density.push(1-max(s.exclusion,track[i].exclusion)); }
    var s = Scene {};
    var blade = Mesh {};
    var c = grass::Clump {};
    assert(grass::grow(blade,c,grass::Patch { count: 8 },2) == "");
    let proto = scatter::Prototype { add_mesh(s,blade),add_material(s,Material {}) };
    let report,err = scatter::place(s,m,Transform {},[proto],scatter::Plan { count: 300,spacing: 0.2 },density);
    assert(err == "" && report.placed == 300);
    for obj in s.instances {
        let pt = obj.transform.translation;
        let wet,a = corridor::query(river,float2 { pt.x,pt.z });
        let path,b = corridor::query(trail,float2 { pt.x,pt.z });
        assert(a && b && wet.edge > 0 && path.edge > 0);
    }
}

fn invalid(r: corridor::Route&) {
    let a = corridor::Knot { v(0,0,0),1 };
    let b = corridor::Knot { v(2,0,0),1 };
    let c = corridor::Knot { v(4,1,0),1 };
    let id,err = corridor::build(r,[a,b,c],corridor::Kind.Stream);
    assert(id == 1 && err != "");
    let dup,e = corridor::build(r,[a,b,b]);
    assert(dup == 1 && e != "");
    let bad,f = corridor::build(r,[corridor::Knot { v(1,0,0),-1 },b]);
    assert(bad == 0 && f != "");
    let turn,g = corridor::build(r,[a,b,a]);
    assert(g != "" && turn >= 0 && r.stations.len == 49);
}

fn cross_section() {
    var r = corridor::Route {};
    let a = corridor::Knot { v(0,1,-2),2,0.1,1,0.6 };
    let b = corridor::Knot { v(0,1,2),2,0.1,1,0.6 };
    let id,err = corridor::build(r,[a,b]);
    assert(id == -1 && err == "");
    let crown,ok = corridor::query(r,float2 { 0,0 });
    let edge,boundary = corridor::query(r,float2 { 1,0 });
    let verge,inside = corridor::query(r,float2 { 1.5,0 });
    assert(ok && boundary && inside);
    assert(crown.target == 1 && abs(crown.along-2) < 0.00001);
    assert(edge.target == 0.9 && edge.edge == 0 && edge.blend == 1);
    assert(verge.blend == 0.5 && verge.exclusion == 0.5);
    let stream,e = corridor::build(r,[a,b],corridor::Kind.Stream);
    let bank,near = corridor::query(r,float2 { 1.5,0 });
    assert(e == "" && near && abs(bank.target-1.05) < 0.00001);
}

fn main() {
    cross_section();
    // A very steep reach can have a finite grade whose square overflows.
    var descent = corridor::Route {};
    let high = corridor::Knot { v(0,1.0e8,0),1 };
    let low = corridor::Knot { v(0,0,1.0e-12),1 };
    let id,issue = corridor::build(descent,[high,low],corridor::Kind.Stream,1);
    assert(id == -1 && issue == "");
    var steep = Mesh {};
    assert(corridor::ribbon(steep,descent) == "");
    for n in steep.normals { assert(abs(length(n)-1.0) < 1e-5 && n.y > 0 && n.z > 0); }
    var river = corridor::Route {};
    stream(river);
    ribbons(river);
    var f = terrain::Field {};
    base(f,0,65);
    var water: corridor::Sample[>..] = [];
    var track: corridor::Sample[>..] = [];
    assert(corridor::carve(f,water,river) == "");
    let center = 32*65+32;
    assert(abs(f.heights[center]+0.6) < 0.00001 && water[center].edge < -0.79);
    let bed = f.heights[center];
    var trail = corridor::Route {};
    road(trail,1.1);
    assert(corridor::carve(f,track,trail) == "");
    assert(f.heights[center] == bed && track[center].bridge && track[center].exclusion == 1);
    assert(track[center].level-water[center].level > 1);
    assert(f.heights[0] == 0.9 && track[0].blend == 0 && water[0].blend == 0);
    let old = center+24+4*65;
    let moved = center+24-4*65;
    assert(track[old].exclusion == 1 && track[moved].exclusion < 0.5);
    seams(f,river,trail,water,track);
    let stable = f.heights[center-22];
    road(trail,-1.1);
    base(f,0,65);
    assert(corridor::carve(f,water,river) == "");
    assert(corridor::carve(f,track,trail) == "");
    assert(track[old].exclusion < 0.5 && track[moved].exclusion == 1);
    assert(f.heights[center-22] == stable && f.heights[center] == bed);
    assert(corridor::carve(f,track,trail,128) != "" && track.len == 4225);
    plants(f,river,trail,water,track);
    invalid(trail);
}
