// Export the Blender scene and spray as transform tracks, three meshes
// as VATs and one beauty/depth/ID plate. Run from the checkout root.
import shot from "../src";
import breakwater from "../studies";
import os;

fn plate(s: const Scene&) {
    var result = layers::Frame {};
    let cfg = Render { width:512,height:288,spp:4,jobs:2 };
    let passes = layers::Passes { normal:false,emission:false,pairs:2 };
    let issue = layers::render(result,s,cfg,passes);
    if issue != "" { fail(issue); }
    assert(layers::save(result,"build/rescue/impact.exr") == "");
}

fn cache(path: const u8[:], c: const vat::Clip&) {
    let report = vat::plan(c);
    assert(report.status == vat::Status.Ok);
    let issue = vat::save(path,c);
    if issue != "" { fail(issue); }
    print(path," ",c.ids.len," vertices, ",c.times.len," poses, ",report.file_bytes," bytes");
}

// glTF interpolates toward the hidden slots as well. Continue each
// droplet's horizontal velocity under the water for the adjacent key.
// Otherwise the last visible samples shoot back toward the launch point.
fn submerged(edge: Transform, neighbor: Transform, y: f32) -> Transform {
    let p = edge.translation*2-neighbor.translation;
    Transform { v(p.x,y,p.z),edge.rotation,edge.scale }
}

fn park_spray(s: const Scene&, poses: Transform[>..]&) {
    let root = find_node(s,"Spray");
    assert(root >= 0);
    let frames = breakwater::FRAMES;
    let stride = poses.len/frames;
    for &node,i in s.nodes {
        if node.parent != root { continue; }
        let parked = node.local;
        var first: i64 = 0;
        var last: i64 = frames-1;
        while first < frames && poses[first*stride+i] == parked { first++; }
        while last > first && poses[last*stride+i] == parked { last--; }
        if last <= first { continue; }
        let a = first*stride+i;
        let b = last*stride+i;
        if first > 1 { poses[a-stride] = submerged(poses[a],poses[a+stride],parked.translation.y); }
        if last+1 < frames { poses[b+stride] = submerged(poses[b],poses[b-stride],parked.translation.y); }
    }
}

// A few direct Goose probes per pose. The player does not need these.
fn probes(out: u8[>..]&, s: const Scene&, mist: const water::Whitewater&, t: f32,
          tube: const Mesh&, cloth: const Mesh&, sea: const Mesh&) {
    if t > 0 { out.push(','); }
    format(out,"{\"seconds\":",t,",\"drops\":",mist.droplets.len,",\"fov\":",s.camera.fov);
    let camera = view(s.camera,512,288);
    let center = project(camera,float3_0);
    inspect::vector(out,"target",v((center.x+0.5)/512,(center.y+0.5)/288,center.z));
    inspect::vector(out,"eye",s.camera.eye);
    inspect::vector(out,"direction",unit(s.camera.aim-s.camera.eye));
    let wake = find_node(s,"Wake");
    if wake < 0 || s.nodes[wake].light < 0 || s.nodes[wake].parent >= 0 {
        fail("expected one Blender light named Wake at the scene root");
    }
    inspect::vector(out,"wake",s.nodes[wake].local.translation);
    inspect::vector(out,"tube",tube.positions[0]);
    inspect::vector(out,"inside",tube.positions[10]);
    inspect::vector(out,"normal",tube.normals[0]);
    inspect::vector(out,"rope",cloth.positions[1200]);
    inspect::vector(out,"water",sea.positions[42*85+49]);
    if mist.droplets.len > 0 { inspect::vector(out,"bead",mist.droplets[0].position); }
    out.push('}');
}

fn main() {
    let options = args();
    let path = if options.len > 1 { options[1] } else { breakwater::RIG };
    var ocean = water::State {};
    var mist = water::Whitewater {};
    var ring = vat::Clip {};
    var tape = vat::Clip {};
    var waves = vat::Clip {};
    var rest = Scene {};
    var poses: Transform[>..] = [];
    var mask: u8[>..] = [];
    var rows: u8[>..] = [];
    rows.push('[');
    for f in breakwater::FRAMES {
        let t = (f as f32)/breakwater::FPS;
        var s = Scene {};
        breakwater::dolly(s,t,path);
        var tube = Mesh {};
        var cloth = Mesh {};
        var sea = Mesh {};
        breakwater::buoy(tube,cloth,t);
        breakwater::waves(sea,ocean,mist,t);
        breakwater::spray(s,mist,true);
        if f == 0 { assert(apply_model(rest,s) == ""); }
        assert(vat::record(ring,tube,t).status == vat::Status.Ok);
        assert(vat::record(tape,cloth,t).status == vat::Status.Ok);
        assert(vat::record(waves,sea,t).status == vat::Status.Ok);
        for c in sea.colors { mask.push(floor(clamp(c.w,0.0,1.0)*255+0.5) as u8); }
        append_pose(poses,s);
        probes(rows,s,mist,t,tube,cloth,sea);
        if f == 17 {
            // Use the film's live geometry order. Exclude parked droplets
            // from secondary rays as well as the object manifest.
            var frame = Scene {};
            breakwater::dolly(frame,t,path);
            breakwater::surfaces(frame,tube,cloth,sea);
            breakwater::spray(frame,mist);
            assert(evaluate_nodes(frame) == "");
            plate(frame);
        }
    }
    park_spray(rest,poses);
    let issue = save_animation(rest,"build/rescue/game/harbor.glb",ring.times,poses,"Breakwater");
    if issue != "" { fail(issue); }
    cache("build/rescue/game/tube.gsvat",ring);
    cache("build/rescue/game/canvas.gsvat",tape);
    cache("build/rescue/game/sea.gsvat",waves);
    let info = vat::plan(waves);
    mask.resize(info.width*info.height,0);
    assert(write_file_atomic("build/rescue/game/foam.r8",mask));
    rows.push(']');
    assert(write_file_atomic("build/rescue/poses.json",rows));
}
