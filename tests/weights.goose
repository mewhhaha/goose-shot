import weights from "../src";

fn single(joint: i32, amount: f32 = 1.0) -> rig::Weights {
    rig::Weights { links: [rig::Influence { joint,amount }] }
}

fn share(record: rig::Weights, joint: i32) -> f32 {
    for link in record.links { if link.joint == joint { return link.weight; } }
    0.0
}

fn triangle(mesh: Mesh&, z: f32) {
    let n = mesh.positions.len as i32;
    mesh.positions.push(v(0,0,z));
    mesh.positions.push(v(3,0,z));
    mesh.positions.push(v(0,3,z));
    mesh.faces.push(int3 { n,n+1,n+2 });
}

fn check_projection(s: rig::Skeleton&) {
    var src = Mesh {};
    triangle(src,0);
    triangle(src,0.3);
    src.faces.push(int3 { 0,1,1 });
    var target = Mesh {};
    let points = [v(1,1,0),v(1.5,0,0),v(1,1,0.25),v(1,1,2),v(1.6,1.6,0),v(-0.2,0,0)];
    target.positions.append(points);
    target.normals.resize(points.len,v(0,0,1));
    let settings = weights::Settings { max_distance: 0.5,warn_distance: 0.2,inspect_joint: 0 };
    let allowed = [true,false,true];
    // Unequal raw totals, including a duplicate joint on the third corner.
    let values = [single(0,2.0),single(1,7.0),rig::pair(2,2,0.3),single(3),single(3),single(3)];
    var data = weights::Binding {};
    assert(weights::transfer(data,s,src,values,target,settings,allowed).len == 0);
    assert(data.unmapped == 1 && data.warnings == 3 && data.degenerate_faces == 1);
    assert(data.reports.len == points.len && data.weights.len == points.len);
    let centroid = data.weights[0];
    assert(centroid.links.len == 3);
    for id in 3 { assert(abs(share(centroid,id as i32)-1.0/3.0) < 1e-6); }
    assert(abs(data.reports[0].inspected-1.0/3.0) < 1e-6);
    let edge = data.weights[1];
    assert(edge.links.len == 2 && edge.links[0].joint == 0);
    assert(share(edge,0) == 0.5 && share(edge,1) == 0.5);
    assert(data.reports[1].barycentric == double3 { 0.5,0.5,0.0 });
    assert(data.reports[2].far && data.reports[2].distance == 0.25);
    assert(data.reports[2].face == 0 && data.reports[2].status == weights::Status.Projected);
    assert(data.reports[3].status == weights::Status.TooFar && data.weights[3].links.len == 0);
    assert(data.reports[4].barycentric == double3 { 0,0.5,0.5 });
    assert(share(data.weights[5],0) == 1.0);
    // At the centroid, the influence budget must break a three-way tie
    // by joint ID regardless of the ordering of triangle corners.
    let reversed = [single(2),single(1),single(0),single(3),single(3),single(3)];
    var limited = weights::Binding {};
    let one = weights::Settings { max_influences: 1 };
    assert(weights::transfer(limited,s,src,reversed,target,one,allowed).len == 0);
    assert(share(limited.weights[0],0) == 1.0);
    assert(abs(limited.reports[0].dropped - 2.0/3.0) < 1e-6);
    rig::orient(s,1,spin(v(0,0,1),1.57079633));
    var bent = Mesh {};
    rig::skin(bent,target,s,data.weights[..]);
    let q = spin(v(0,0,1),0.78539816);
    assert(distance(bent.positions[1],rotate(q,points[1])) < 1e-5);
    assert(bent.positions[3] == points[3]);
    rig::reset(s);

    swap(target.positions[0],target.positions[1]);
    assert(weights::transfer(data,s,src,values,target,settings).len == 0);
    assert(data.reports[2].face == 1 && !data.reports[2].far);
    assert(data.reports[2].inspected == 0.0 && share(data.weights[2],3) == 1.0);
    assert(data.weights[1].links == centroid.links && data.weights[0].links == edge.links);
    let edits = [weights::Correction { 3,rig::pair(4,5,0.25) }];
    for pass in 2 {
        target.positions[3] = if pass == 0 { points[3] } else { float3_0 };
        assert(weights::transfer(data,s,src,values,target,settings,allowed,edits).len == 0);
        assert(data.reports[3].status == weights::Status.Corrected && data.unmapped == 0);
        assert(share(data.weights[3],4) == 0.75 && share(data.weights[3],5) == 0.25);
    }
}

fn check_limits(s: const rig::Skeleton&) {
    var src = Mesh {};
    triangle(src,0);
    var target = Mesh {};
    target.positions.push(v(1.5,0,0));
    let a = rig::Weights { links: [rig::Influence { 4,1 },rig::Influence { 3,1 },
                                   rig::Influence { 5,1 },rig::Influence { 4,1 }] };
    let b = rig::Weights { links: [rig::Influence { 2,1 },rig::Influence { 1,1 },
                                   rig::Influence { 0,1 },rig::Influence { 3,1 }] };
    let values = [a,b,single(0)];
    var data = weights::Binding {};
    let settings = weights::Settings { max_influences: 3, inspect_joint: 4 };
    assert(weights::transfer(data,s,src,values,target,settings).len == 0);
    assert(data.reports[0].dropped == 0.375 && data.reports[0].inspected == 0.4);
    let result = data.weights[0];
    assert(result.links.len == 3 && result.links[0].joint == 3);
    assert(result.links[1].joint == 4 && result.links[2].joint == 0);
    assert(share(result,3) == 0.4 && share(result,0) == 0.2);
    assert(weights::transfer(data,s,src,values,target).len == 0);
    assert(data.weights[0].links.len == 4 && data.reports[0].dropped == 0.25);
    assert(weights::transfer(data,s,src,values,target,settings,[false]).len == 0);
    assert(data.reports[0].status == weights::Status.NoSurface && data.unmapped == 1);
    let blank = [rig::Weights {};3];
    assert(weights::transfer(data,s,src,blank,target).len == 0);
    assert(data.reports[0].status == weights::Status.Unweighted && data.unmapped == 1);

    // Every validation failure must preserve the previous binding.
    assert(weights::transfer(data,s,src,values,target,weights::Settings { max_influences: 5 }).len > 0);
    assert(weights::transfer(data,s,src,values,target,settings,[true,false]).len > 0);
    assert(weights::transfer(data,s,src,values[..2],target).len > 0);
    let bad = [single(0,-1),single(1),single(2)];
    assert(weights::transfer(data,s,src,bad,target).len > 0);
    let fixes = [weights::Correction { 0,a };2];
    assert(weights::transfer(data,s,src,values,target,settings,[],fixes).len > 0);
    src.faces[0].y = -1;
    assert(weights::transfer(data,s,src,values,target).len > 0);
    assert(data.reports[0].status == weights::Status.Unweighted && data.unmapped == 1);
}

fn check_index(s: const rig::Skeleton&) {
    var src = Mesh {};
    var values: rig::Weights[>..] = [];
    var target = Mesh {};
    // Shuffled depths and duplicate faces exercise pruning, oversized
    // leaves and the lowest-index tie break.
    for i in 97 {
        let layer = (i*37)%97;
        triangle(src,layer);
        for k in 3 { values.push(single((layer%6) as i32)); }
        target.positions.push(v(0.1,0.2,layer+0.125));
    }
    for i in 10 { src.faces.push(int3 { 0,1,2 }); }
    var data = weights::Binding {};
    assert(weights::transfer(data,s,src,values[..],target).len == 0 && data.unmapped == 0);
    for &entry,i in data.reports {
        assert(entry.face == i && entry.distance == 0.125);
        assert(share(data.weights[i],((i*37)%97%6) as i32) == 1.0);
    }
}

fn main() {
    var s = rig::Skeleton {};
    for i in 6 { rig::joint(s,-1,float3_0); }
    check_projection(s);
    check_limits(s);
    check_index(s);
    print("weight transfer checks passed\n");
}
