import shot from "../src";

fn test(path: const u8[:]) {
    var s = Scene {};
    var m = Mesh {};
    box(m,v(0.5,0.5,0.5));
    let mesh = add_mesh(s,m);
    instance(s,mesh,Transform {},Material {});
    instance(s,mesh,Transform {},Material {});
    add_node(s,-1,Transform {},"Switch",0);
    add_node(s,-1,Transform {},"SlidingDoor",1);
    let st: f32[3] = [0.0,0.5,1.0];
    let sv: f32[9] = [0.0,0,0,1,0,0,1,0,0];
    let dt: f32[3] = [0.0,0.25,1.25];
    let dv: f32[9] = [0.0,0,0,0.25,0,0,1,0,0];
    let incoming: f32[9] = [0.0,0,0,1,0,0,0.25,0,0];
    let outgoing: f32[9] = [0.5,0,0,1,0,0,0,0,0];
    let rt: f32[2] = [0.0,1.0];
    let rv: f32[8] = [0.0,0,0,1,0,0,1,0];
    let snap = CurveTrack { 0,"translation",st[..],sv[..],Interpolation.Step };
    let slide = CurveTrack { 1,"translation",dt[..],dv[..],
                             Interpolation.CubicSpline,incoming[..],outgoing[..] };
    let turn = CurveTrack { 0,"rotation",rt[..],rv[..] };
    let issue, channel = save_tracks(s,path,"Trigger",[snap,slide,turn]);
    if issue.len != 0 { abort(issue); }
    assert(channel == -1);
    let duplicate, bad = save_tracks(s,path,"Invalid",[snap,slide,snap]);
    assert(bad == 2 && duplicate == "duplicate curve target");
    let wrong = CurveTrack { 1,"translation",rt[..],sv[..6],Interpolation.CubicSpline };
    let wrong_data, which = save_tracks(s,path,"Invalid",[snap,wrong]);
    assert(which == 1 && wrong_data == "wrong curve tangent count");
    let short = CurveTrack { 1,"translation",dt[..],dv[..],Interpolation.CubicSpline,
                             incoming[..],outgoing[..6] };
    let missing, index = save_tracks(s,path,"Invalid",[snap,turn,short]);
    assert(index == 2 && missing == "wrong curve tangent count");
    let time = CurveTrack { 1,"scale",sv[..2],dv[..6] };
    let order, at_key = save_tracks(s,path,"Invalid",[time]);
    assert(at_key == 0 && order.len > 0);
    for t in [0.0,0.25,0.49999,0.5,0.75,1.25] {
        assert(load_scene_at(s,path,0,t as f32) == "");
        assert(s.instances[0].transform.translation.x == (if t < 0.5 { 0.0 } else { 1.0 }));
        if t == 0.75 { assert(abs(s.instances[1].transform.translation.x - 0.71875) < 1e-5); }
    }
}

fn main() {
    test("build/curves.gltf");
    test("build/curves.glb");
    print("explicit curve track tests passed");
}
