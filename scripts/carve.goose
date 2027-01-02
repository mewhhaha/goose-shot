// The compiled half of ./goose-shot carve. scripts/carve.py checks the
// options and passes them on as KEY=VALUE.
import shot from "../src";

root struct Job {
    text: u8[>..] = [],
    keys: int2[>..] = [],
}

fn option(name: const u8[:]) -> const u8[:] {
    for a in args() {
        if a.len > name.len && a[..name.len] == name && a[name.len] == '=' { return a[name.len+1..]; }
    }
    ""
}

fn number(name: const u8[:]) -> f32 {
    let x,ok = parse_flt(option(name));
    if !ok { fail("invalid number"); }
    x as f32
}

fn count(name: const u8[:]) -> i64 { floor(number(name)+0.5) as i64 }

fn read(path: const u8[:], pixels: u8[>..]&) -> i64, i64 {
    var data: u8[>..] = [];
    if !read_file(path,data) { fail("unable to read the drawing"); }
    if data.len > 8 && data[..4] == "\x89PNG" {
        let w,h,error = png::decode(data,pixels,true);
        if error != "" { fail(error); }
        return w,h;
    }
    var rgb: u8[>..] = [];
    let w,h,error = jpeg::decode(data,rgb);
    if error != "" { fail(error); }
    for i in w*h { pixels.append([rgb[3*i],rgb[3*i+1],rgb[3*i+2],255]); }
    return w,h;
}

fn attach(d: carve::Drawings&, columns: i64) -> const u8[:] {
    var data: u8[>..] = [];
    if !read_file("relief.png",data) { return "missing, unreadable or oversized relief sheet"; }
    var pixels: u8[>..] = [];
    let w,h,error = png::decode(data,pixels,true);
    if error != "" { return "expected a PNG relief sheet"; }
    let kind = if option("relief") == "depth" { carve::Relief.Depth } else { carve::Relief.Normals };
    carve::relief(d,pixels,w,h,kind,columns)
}

// The drawings above, the carved model below, in the same poses.
fn proof(path: const u8[:], s: const Scene&, d: const carve::Drawings&, height: f32) -> const u8[:] {
    var w = World {};
    bake(w,s);
    var tree = Tree {};
    build_tree(tree,w);
    const N: i64 = 256;
    var wide = height;
    for &p in w.vertices { wide = max(wide,2*sqrt(p.p.x*p.p.x+p.p.z*p.p.z)); }
    let span = wide*1.08;
    let n = d.views.len;
    var bytes: u8[>..] = [];
    bytes.resize(3*n*N*2*N,0);
    let paper = v(0.80,0.82,0.85);
    for &view,k in d.views {
        let right,toward = carve::axes(view.yaw);
        for y in N {
            for x in N {
                let u = ((x+0.5)/N-0.5)*span;
                let t = height*0.5+(0.5-(y+0.5)/N)*span;
                let at = float2 { view.center+u*view.scale,view.ground-t*view.scale };
                let c = carve::covered(d,view,float2 { u,t });
                let drawn = paper*(1-c)+carve::paint_at(d,view,at)*c;
                let eye = right*u+v(0,t,0)+toward*10*span;
                let hit = trace(tree,eye,-toward,1e9,-1,false);
                var made = paper;
                if hit.id >= 0 {
                    let f .= w.facets[hit.id];
                    let uv = w.vertices[f.idx.x].uv*(1-hit.u-hit.v)+w.vertices[f.idx.y].uv*hit.u+w.vertices[f.idx.z].uv*hit.v;
                    made = texture::sample(s,s.materials[f.material].texture,uv,float3_0);
                }
                for q,row in [drawn,made] {
                    let o = 3*(((row*N)+y)*n*N+k*N+x);
                    bytes[o] = carve::byte(q.x);
                    bytes[o+1] = carve::byte(q.y);
                    bytes[o+2] = carve::byte(q.z);
                }
            }
        }
    }
    save_rgb(path,n*N,2*N,bytes)
}

fn main() {
    var d = carve::Drawings {};
    let columns = count("columns");
    var yaws: f32[..16] = [];
    var from = 0;
    let list = option("views");
    for i in list.len+1 {
        if i < list.len && list[i] != ',' { continue; }
        let x,ok = parse_flt(list[from..i]);
        if !ok || yaws.len == 16 { fail("invalid view list"); }
        yaws.push(x as f32);
        from = i+1;
    }
    let files = count("files");
    let key = carve::Key { tolerance: number("tolerance") };
    var pixels: u8[>..] = [];
    var slot = 0;
    for a in args() {
        if a.len < 6 || a[..6] != "image=" { continue; }
        pixels.clear();
        let w,h = read(a[6..],pixels);
        let error = if files == 1 { carve::add(d,pixels,w,h,yaws,columns,key) }
                    else { carve::add(d,pixels,w,h,yaws[slot..slot+1],1,key) };
        if error != "" { fail(error); }
        slot++;
    }
    let relief = option("relief");
    let ignored = if relief != "" { attach(d,columns) } else { "" };
    var s = Scene {};
    var r = carve::Report {};
    let height = number("height");
    let error = carve::place(s,d,r,
        carve::Settings { height: height,detail: count("detail"),roundness: number("roundness"),align: count("align") == 1 },
        carve::Paint { triangles: count("triangles"),texture: count("texture") });
    if error != "" { fail(error); }
    let saved = save_scene(s,option("out"));
    if saved != "" { fail(saved); }
    if option("proof") != "" {
        let issue = proof(option("proof"),s,d,height);
        if issue != "" { fail(issue); }
    }
    print("{\"vertices\":",r.vertices,",\"triangles\":",r.triangles,",\"patches\":",r.patches,
          ",\"dropped\":",r.dropped,",\"texels_per_metre\":",r.density,",\"unseen\":",r.unseen,",\"views\":[");
    for view,k in d.views {
        if k > 0 { print(","); }
        print("{\"yaw\":",view.yaw-view.turned,",\"drawn\":",view.yaw,",\"mismatch\":",r.disagreement[k],"}");
    }
    print("]");
    if relief != "" {
        let status = if ignored == "" { "applied" } else { "ignored" };
        print(",\"relief\":{\"status\":\"",status,"\",\"mapped\":",r.mapped,",\"moved\":",r.moved);
        if ignored != "" { print(",\"message\":\"",ignored,"\""); }
        print("}");
    }
    print("}");
}
