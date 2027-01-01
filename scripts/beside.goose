// The compiled half of ./goose-shot beside. Renders poses of one clip from
// the side. poses.txt holds "seconds aim_y aim_z height" for each picture.
import shot from "../src";

fn main() {
    let a = args();
    if a.len != 7 { fail("expected MODEL CLIP POSES WIDTH HEIGHT SIDE"); }
    var text: u8[>..] = [];
    if !read_file(a[3],text) { fail("unable to read the poses"); }
    var values: f32[>..] = [];
    var from = 0;
    for i in text.len+1 {
        if i < text.len && text[i] != ' ' && text[i] != '\n' { continue; }
        if i > from {
            let x,ok = parse_flt(text[from..i]);
            if !ok { fail("invalid pose"); }
            values.push(x as f32);
        }
        from = i+1;
    }
    let w,ok_w = parse_int(a[4]);
    let h,ok_h = parse_int(a[5]);
    if !ok_w || !ok_h || values.len%4 != 0 { fail("invalid pose sheet"); }
    let side: f32 = if a[6] == "left" { 1 } else { -1 };
    let cfg = Render { width:w,height:h,spp:16,bounces:2,jobs:4 };
    for k in values.len/4 {
        var s = Scene {};
        var names: u8[>..] = [];
        let issue = load_action(s,a[1],a[2],values[4*k],names);
        if issue != "" { fail(issue); }
        let aim = v(0,values[4*k+1],values[4*k+2]);
        let tall = values[4*k+3];
        var floor = Mesh {};
        plane(floor,60*tall,60*tall);
        instance(s,add_mesh(s,floor),at(float3_0),Material { albedo:v(0.42,0.46,0.50),roughness:0.9 });
        s.camera = Camera { eye:aim+v(8*side,0.25,0)*tall,aim:aim,ortho_height:tall };
        s.environment = v(0.55,0.58,0.62);
        area_light(s,aim+v(2*side,3,1)*tall,aim,v(0,0,1),1.6*tall,1.6*tall,rgb(16*tall*tall));
        var frame: float3[>..] = [];
        render(s,cfg,frame);
        let unsaved = save_frame(str("o",k+1,".png"),cfg,Grade { denoise:0.5 },frame);
        if unsaved != "" { fail(unsaved); }
    }
}
