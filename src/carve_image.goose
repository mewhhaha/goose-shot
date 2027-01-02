// Cut the subject out of each drawing. One picture can hold a single
// view or a sheet of them. Views keep their pixels and share a flat pool.
namespace carve;
import .textures;

const MAX_VIEWS: i64 = 16;

struct View {
    yaw: f32,              // degrees, 0 faces the camera and 90 shows its left side
    width: i64, height: i64,
    first: i64,            // offset into Drawings.cover and Drawings.color
    lo: float2, hi: float2, // outline bounds in pixels
    area: f32,             // covered pixels
    // Map metres to pixels. The ground line is Y = 0.
    scale: f32 = 1, center: f32 = 0, ground: f32 = 0,
    turned: f32 = 0, // degrees the carver moved yaw from the angle asked for
    origin: int2 = int2_0, // crop corner in the source sheet
}

root struct Drawings {
    views: View[>..] = [],
    cover: f32[>..] = [],   // subject coverage in [0,1]
    color: float3[>..] = [], // linear RGB, extended past the outline
    relief: float3[>..] = [], // optional view-space normals, zero where unavailable
    sheet: int2 = int2_0, // dimensions when all views came from one image
}

struct Key {
    tolerance: f32 = 40, // largest byte difference still read as backdrop
    speck: f32 = 0.002,  // drop pieces smaller than this share of a view
}

// The closest marked cell for every cell, or -1 when none is marked.
// Columns first, then a lower envelope of parabolas along each row.
fn nearest(out: i32[:], marks: const u8[:], w: i64, h: i64) {
    for x in w {
        var last: i64 = -1;
        for y in h {
            if marks[y*w+x] == 1 { last = y; }
            out[y*w+x] = last as i32;
        }
        last = -1;
        for k in h {
            let y = h-1-k;
            if marks[y*w+x] == 1 { last = y; }
            let up: i64 = out[y*w+x];
            if last >= 0 && (up < 0 || last-y < y-up) { out[y*w+x] = last as i32; }
        }
    }
    var row: i32[>..] = [];
    var sites: i64[>..] = [];
    var starts: f64[>..] = [];
    for y in h {
        row.clear();
        row.append(out[y*w..(y+1)*w]);
        sites.clear();
        starts.clear();
        for r,x in row {
            if r < 0 { continue; }
            let f: f64 = (r-y)*(r-y)+x*x;
            var from: f64 = -1e30;
            while sites.len > 0 {
                let q = sites[sites.len-1];
                let g: f64 = (row[q]-y)*(row[q]-y)+q*q;
                from = (f-g)/(2*(x-q));
                if from > starts[starts.len-1] { break; }
                sites.pop();
                starts.pop();
                from = -1e30;
            }
            sites.push(x);
            starts.push(from);
        }
        if sites.len == 0 { continue; }
        var k = 0;
        for x in w {
            while k+1 < sites.len && starts[k+1] <= x { k++; }
            let q = sites[k];
            out[y*w+x] = (row[q]*w+q) as i32;
        }
    }
}

fn reach(i: i64, target: i64, w: i64) -> f32 {
    let x: f32 = i%w-target%w;
    let y: f32 = i/w-target/w;
    sqrt(x*x+y*y)
}

fn median(bins: const i64[:], count: i64) -> i64 {
    var sum: i64 = 0;
    for n,i in bins {
        sum += n;
        if sum*2 >= count { return i; }
    }
    0
}

// Use alpha when the picture has a cut-out backdrop. Otherwise key the
// most common border colour. Return an empty string on success.
fn key(cover: f32[>..]&, tint: float3&, rgba: const u8[:], w: i64, h: i64, cfg: Key) -> const u8[:] {
    cover.clear();
    cover.resize(w*h,0);
    tint = float3_0;
    var border: i64 = 0;
    var clear: i64 = 0;
    var bins: i64[>..] = [];
    bins.resize(768,0);
    for y in h {
        for x in w {
            if x > 0 && x+1 < w && y > 0 && y+1 < h { continue; }
            let i = 4*(y*w+x);
            border++;
            if rgba[i+3] < 128 { clear++; }
            for k in 3 { bins[256*k+rgba[i+k]] += 1; }
        }
    }
    if 2*clear > border {
        for &c,i in cover { c = rgba[4*i+3]/255.0; }
        return "";
    }
    let back = [median(bins[..256],border),median(bins[256..512],border),median(bins[512..768],border)];
    // A grey or white page has no colour to spill onto the subject.
    let grey = (back[0]+back[1]+back[2])/3.0;
    let hue = v(back[0]-grey,back[1]-grey,back[2]-grey);
    if length(hue) > 60 { tint = hue/length_sq(hue); }
    var plain: i64 = 0;
    var open: i32[>..] = [];
    // Follow the backdrop in from the border. A white belly on a white page
    // stays solid because nothing connects it to the edge of the picture.
    var state: u8[>..] = []; // 1 is backdrop
    state.resize(w*h,0);
    for &c,i in cover {
        var d: f32 = 0;
        for k in 3 { d = max(d,abs((rgba[4*i+k]-back[k]) as f32)); }
        c = d;
        let x = i%w;
        let y = i/w;
        if x > 0 && x+1 < w && y > 0 && y+1 < h { continue; }
        if d <= cfg.tolerance { plain++; state[i] = 1; open.push(i as i32); }
    }
    if plain*10 < border*7 { return "needs a flat backdrop, or a transparent one"; }
    // Gaps between the legs are closed off from the border. Accept those
    // only when they match the backdrop closely.
    for c,i in cover {
        if state[i] == 0 && c <= cfg.tolerance*0.3 { state[i] = 1; open.push(i as i32); }
    }
    var at = 0;
    while at < open.len {
        let i: i64 = open[at];
        at++;
        let x = i%w;
        for step in [-1,1,-w,w] {
            let j = i+step;
            if j < 0 || j >= w*h || (step == -1 && x == 0) || (step == 1 && x+1 == w) { continue; }
            if state[j] == 0 && cover[j] <= cfg.tolerance { state[j] = 1; open.push(j as i32); }
        }
    }
    for &c,i in cover {
        // An antialiased edge moves gradually away from the backdrop.
        c = if state[i] == 1 { clamp(c/cfg.tolerance-0.5,0.0,0.49) } else { 1 };
    }
    ""
}

struct Piece { area: i64 = 0, x: f64 = 0, y: f64 = 0, x0: i64 = 1<<40, x1: i64 = -1, y0: i64 = 1<<40, y1: i64 = -1, cell: i64 = -1 }

fn pieces(ids: i32[>..]&, list: Piece[>..]&, cover: const f32[:], w: i64, h: i64) {
    ids.clear();
    ids.resize(w*h,-1);
    var open: i32[>..] = [];
    for seed in w*h {
        if ids[seed] >= 0 || cover[seed] < 0.5 { continue; }
        let id = list.len as i32;
        var p = Piece {};
        open.clear();
        open.push(seed as i32);
        ids[seed] = id;
        while open.len > 0 {
            let i: i64 = open[open.len-1];
            open.pop();
            let x = i%w;
            let y = i/w;
            p.area += 1;
            p.x += x;
            p.y += y;
            p.x0 = min(p.x0,x);
            p.x1 = max(p.x1,x);
            p.y0 = min(p.y0,y);
            p.y1 = max(p.y1,y);
            for dy in -1..2 {
                for dx in -1..2 {
                    if x+dx < 0 || x+dx >= w || y+dy < 0 || y+dy >= h { continue; }
                    let j = i+dy*w+dx;
                    if ids[j] < 0 && cover[j] >= 0.5 { ids[j] = id; open.push(j as i32); }
                }
            }
        }
        list.push(p);
    }
}

// Colours next to the outline mix with the backdrop. Replace them, and
// everything outside, with the closest clean pixel.
fn clean(d: Drawings&, view: const View&, rgb: const float3[:], stains: const u8[:]) {
    let n = view.width*view.height;
    let cover = d.cover[view.first..view.first+n];
    var marks: u8[>..] = [];
    var near: i32[>..] = [];
    marks.resize(n,0);
    near.resize(n,-1);
    for &m,i in marks { m = if cover[i] < 0.5 { 1 } else { 0 }; }
    nearest(near[..],marks[..],view.width,view.height);
    var depth: f32[>..] = [];
    for j,i in near { depth.push(if j < 0 { 1e9 } else { reach(i,j,view.width) }); }
    let limit = 0.04*(view.hi.y-view.lo.y);
    for &m,i in marks { m = if cover[i] >= 0.5 && depth[i] > 2.5 && (stains[i] == 0 || depth[i] > limit) { 1 } else { 0 }; }
    nearest(near[..],marks[..],view.width,view.height);
    for &m,i in marks {
        if m == 1 || cover[i] < 0.5 || stains[i] == 1 { continue; }
        // Strands of hair borrow from the coat beside them. Farther out,
        // the middle of a thin part is the best colour there is.
        if near[i] >= 0 && reach(i,near[i],view.width) < limit { continue; }
        let x = i%view.width;
        let y = i/view.width;
        if x == 0 || y == 0 || x+1 == view.width || y+1 == view.height { continue; }
        var top = true;
        for step in [-1,1,-view.width,view.width] { if depth[i+step] > depth[i] { top = false; } }
        if top { m = 1; }
    }
    nearest(near[..],marks[..],view.width,view.height);
    for j,i in near { d.color[view.first+i] = rgb[if j < 0 { i } else { j }]; }
}

// Read one picture. Views run left to right, then top to bottom.
fn add(d: Drawings&, rgba: const u8[:], w: i64, h: i64, yaws: const f32[:],
       columns: i64 = 1, cfg: Key = Key {}) -> const u8[:] {
    if !file_format::texture_size(w,h) || rgba.len != 4*w*h { return "expected four RGBA bytes per pixel"; }
    if yaws.len < 1 || d.views.len+yaws.len > MAX_VIEWS { return "expected 1 to 16 views"; }
    if columns < 1 || columns > yaws.len { return "invalid sheet columns"; }
    if !(cfg.tolerance >= 1 && cfg.tolerance <= 200 && cfg.speck >= 0 && cfg.speck < 1) { return "invalid key settings"; }
    for yaw in yaws { if !is_finite(yaw) { return "invalid view angle"; } }
    let rows = (yaws.len+columns-1)/columns;
    if w < 16*columns || h < 16*rows { return "a view needs at least 16 pixels"; }
    var cover: f32[>..] = [];
    var tint = float3_0;
    let error = key(cover,tint,rgba,w,h,cfg);
    if error != "" { return error; }
    var ids: i32[>..] = [];
    var list: Piece[>..] = [];
    pieces(ids,list,cover[..],w,h);
    var totals: i64[..16] = [];
    for y in yaws { totals.push(0); }
    for &p in list {
        let x = clamp(floor((p.x/p.area+0.5)*columns/w) as i64,0,columns-1);
        let y = clamp(floor((p.y/p.area+0.5)*rows/h) as i64,0,rows-1);
        let cell = y*columns+x;
        if cell >= yaws.len { continue; }
        // A tail may cross into the next cell. A piece that covers the
        // middle of two cells is two views drawn against each other.
        for other in yaws.len {
            if other == cell { continue; }
            let cx = (2*(other%columns)+1)*w/(2*columns);
            let cy = (2*(other/columns)+1)*h/(2*rows);
            if p.x0 <= cx && p.x1 >= cx && p.y0 <= cy && p.y1 >= cy && 200*p.area > w*h/yaws.len {
                return "two views touch, leave space between them";
            }
        }
        p.cell = cell;
        totals[cell] += p.area;
    }
    var curve: f32[256] = [0.0;256];
    for &c,i in curve {
        let x = i/255.0;
        c = if x <= 0.04045 { x/12.92 } else { trig::pow((x+0.055)/1.055,2.4) };
    }
    var rgb: float3[>..] = [];
    var staged: float3[>..] = [];
    var stains: u8[>..] = [];
    for i in w*h { rgb.push(v(curve[rgba[4*i]],curve[rgba[4*i+1]],curve[rgba[4*i+2]])); }
    let views = d.views.len;
    let pool = d.cover.len;
    for yaw,cell in yaws {
        var box = Piece {};
        for &p in list {
            if p.cell != cell { continue; }
            if p.area < cfg.speck*totals[cell] { p.cell = -1; continue; }
            box.area += p.area;
            box.x0 = min(box.x0,p.x0);
            box.x1 = max(box.x1,p.x1);
            box.y0 = min(box.y0,p.y0);
            box.y1 = max(box.y1,p.y1);
        }
        if box.area < 64 || box.y1-box.y0 < 15 || box.x1-box.x0 < 3 {
            d.views.resize(views);
            d.cover.resize(pool);
            d.color.resize(pool);
            return "a view is empty or too small";
        }
        let x0 = box.x0-3;
        let y0 = box.y0-3;
        let vw = box.x1-box.x0+7;
        let vh = box.y1-box.y0+7;
        var view = View { yaw,vw,vh,d.cover.len,
                          float2 { 3,3 },float2 { vw-3,vh-3 },box.area };
        view.origin = int2 { x0 as i32,y0 as i32 };
        staged.clear();
        stains.clear();
        for y in y0..y0+vh {
            for x in x0..x0+vw {
                var c: f32 = 0;
                var q = float3_0;
                var stain: u8 = 0;
                if x >= 0 && x < w && y >= 0 && y < h {
                    let i = y*w+x;
                    let id = ids[i];
                    // Partly covered pixels belong to the piece they border.
                    if id < 0 { c = cover[i]; } else if list[id].cell == cell { c = cover[i]; }
                    q = rgb[i];
                    // Fur lets the page shine through. That share of its
                    // colour shows along the hue of the page.
                    if dot(v(rgba[4*i],rgba[4*i+1],rgba[4*i+2]),tint) > 0.07 { stain = 1; }
                }
                d.cover.push(c);
                d.color.push(q);
                staged.push(q);
                stains.push(stain);
            }
        }
        d.views.push(view);
        clean(d,view,staged[..],stains[..]);
    }
    d.sheet = if views == 0 { int2 { w as i32,h as i32 } } else { int2_0 };
    d.relief.clear();
    ""
}
