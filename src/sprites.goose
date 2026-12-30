// Fixed-size game frames. Store the sheet and one frame at a time.
// The same layout and pixel copier also serve multi-view prop bakes.
namespace sprite;
import .image;
import .file_info;
import .window;
import .types;
import json;

let MAX_EDGE = 8192;
let MAX_FRAMES = 65536;

struct Settings {
    columns: i64 = 0, // auto
    padding: i64 = 1, // transparent pixels outside the extrusion, per side
    extrude: i64 = 1, // clamp the edge texels into this border
    pivot: float2 = float2 { -1,-1 }, // source pixels, default center
    limit: i64 = MAX_EDGE,
}

struct Layout {
    width: i64 = 0, height: i64 = 0, columns: i64 = 0, rows: i64 = 0,
    frame_width: i64 = 0, frame_height: i64 = 0, count: i64 = 0,
    padding: i64 = 0, extrude: i64 = 0, pivot: float2 = float2_0,
}

root struct Sheet {
    layout: Layout = Layout {},
    pixels: u8[>..] = [],
    frames: i64[>..] = [],
}

// Validate each term before multiplying. Empty cells also consume space.
fn plan(dst: Layout&, w: i64, h: i64, count: i64, settings: Settings = Settings {}) -> const u8[:] {
    let edge = settings.limit;
    if edge < 1 || edge > MAX_EDGE { return "atlas edge limit must be in [1,8192]"; }
    if count < 1 || count > MAX_FRAMES { return "atlas needs 1 to 65536 frames"; }
    if w < 1 || w > edge || h < 1 || h > edge { return "atlas frame exceeds the texture limit"; }
    if settings.columns < 0 || settings.columns > edge || settings.padding < 0 || settings.padding > edge ||
       settings.extrude < 0 || settings.extrude > edge { return "invalid atlas columns, padding or extrusion"; }
    let border = settings.padding+settings.extrude;
    let cw = w+2*border;
    let ch = h+2*border;
    let across = edge/cw;
    let down = edge/ch;
    if across*down < count { return "atlas exceeds the texture limit including borders"; }
    var cols = settings.columns;
    if cols == 0 {
        // Fit a near-square grid, constrained to both available axes.
        let ideal = ceil(sqrt((count*ch as f64)/cw)) as i64;
        cols = clamp(ideal,(count+down-1)/down,min(count,across));
    }
    let rows = (count+cols-1)/cols;
    if cols > across || rows > down { return "atlas grid exceeds the texture limit"; }
    var pivot = settings.pivot;
    if pivot == (float2 { -1,-1 }) { pivot = float2 { w*0.5,h*0.5 }; }
    if !(pivot.x >= 0 && pivot.x <= w && pivot.y >= 0 && pivot.y <= h) {
        return "atlas pivot must be in source pixel coordinates";
    }
    dst = Layout { cols*cw,rows*ch,cols,rows,w,h,count,settings.padding,settings.extrude,pivot };
    ""
}

fn rect(layout: const Layout&, index: i64) -> Window {
    assert(index >= 0 && index < layout.count);
    let border = layout.padding+layout.extrude;
    Window { (index%layout.columns)*(layout.frame_width+2*border)+border,
             (index/layout.columns)*(layout.frame_height+2*border)+border,
             layout.frame_width,layout.frame_height }
}

fn begin(dst: Sheet&, w: i64, h: i64, count: i64, settings: Settings = Settings {}) -> const u8[:] {
    var layout = Layout {};
    let issue = plan(layout,w,h,count,settings);
    if issue.len != 0 { return issue; }
    dst.layout = layout;
    dst.frames.clear();
    dst.pixels.clear();
    dst.pixels.resize(4*layout.width*layout.height,0);
    ""
}

fn push(sheet: Sheet&, frame: i64, rgba: const u8[:]) -> const u8[:] {
    let grid .= sheet.layout;
    let i = sheet.frames.len;
    if i >= grid.count { return "atlas has no free cell"; }
    if frame < 0 || frame > 2147483647 || (i > 0 && frame <= sheet.frames[i-1]) {
        return "atlas frames must be increasing distinct 32-bit frame numbers";
    }
    if rgba.len != grid.frame_width*grid.frame_height*4 { return "expected a full straight RGBA frame"; }
    let cell = rect(grid,i);
    let e = grid.extrude;
    // Copy complete rows and duplicate border texels, including the corners.
    for y in cell.y-e..cell.y+cell.height+e {
        let start = 4*(y*grid.width+cell.x);
        let src = 4*clamp(y-cell.y,0,cell.height-1)*cell.width;
        let size = 4*cell.width;
        sheet.pixels[start..start+size].move_from(rgba[src..src+size]);
        for k in e {
            let left = start-4*(k+1);
            let right = start+size+4*k;
            for c in 4 {
                sheet.pixels[left+c] = rgba[src+c];
                sheet.pixels[right+c] = rgba[src+size-4+c];
            }
        }
    }
    sheet.frames.push(frame);
    ""
}

fn metadata(out: u8[>..]&, sheet: const Sheet&, path: const u8[:], fps: i64, srgb: bool) -> const u8[:] {
    let grid .= sheet.layout;
    if sheet.frames.len == 0 || grid.count != sheet.frames.len { return "atlas is incomplete"; }
    if fps < 1 || fps > 2147483647 { return "atlas needs a positive 32-bit frame rate"; }
    if !file_format::has_suffix(path,".png") { return "atlas requires a PNG file"; }
    var start = 0;
    for ch,i in path { if ch == '/' { start = i+1; } }
    out.clear();
    out.append("{\"version\":1,\"image\":");
    json::format_string(out,path[start..]);
    format(out,",\"origin\":\"top-left\",\"alpha\":\"straight\",\"color_space\":\"",
           if srgb { "srgb" } else { "linear" },"\",\"size\":[",grid.width,",",grid.height,
           "],\"source_size\":[",grid.frame_width,",",grid.frame_height,"],\"pivot\":[",grid.pivot.x,",",grid.pivot.y,
           "],\"columns\":",grid.columns,",\"rows\":",grid.rows,",\"padding\":",grid.padding,
           ",\"extrude\":",grid.extrude,",\"fps\":",fps,",\"frames\":[");
    for number,i in sheet.frames {
        if i > 0 { out.push(','); }
        let box = rect(grid,i);
        let ticks = if i+1 < sheet.frames.len { sheet.frames[i+1]-number } else { 1 };
        format(out,"{\"source\":",number,",\"rect\":[",box.x,",",box.y,",",box.width,",",box.height,
               "],\"ticks\":",ticks,",\"seconds\":",(ticks as f64)/fps,"}");
    }
    out.append("]}\n");
    ""
}

fn sidecar(dst: u8[>..]&, path: const u8[:]) -> const u8[:] {
    if !file_format::has_suffix(path,".png") { return "atlas requires a PNG file"; }
    dst.clear();
    dst.append(path[..path.len-4]);
    dst.append(".json");
    ""
}

// Reject an existing directory or special file before replacing either
// output. The CLI also does this before rendering the first frame.
fn check_paths(json_path: u8[>..]&, path: const u8[:]) -> const u8[:] {
    let err = sidecar(json_path,path);
    if err.len > 0 { return err; }
    if !regular_or_missing(path) || !regular_or_missing(json_path) {
        return "atlas PNG and metadata paths must name regular files";
    }
    ""
}

fn save(sheet: const Sheet&, path: const u8[:], fps: i64, srgb: bool = true) -> const u8[:] {
    var manifest: u8[>..] = [];
    let problem = metadata(manifest,sheet,path,fps,srgb);
    if problem.len > 0 { return problem; }
    var json_path: u8[>..] = [];
    let err = check_paths(json_path,path);
    if err.len > 0 { return err; }
    let issue = save_rgba(path,sheet.layout.width,sheet.layout.height,sheet.pixels,srgb);
    if issue.len > 0 { return issue; }
    if !write_file_atomic(json_path,manifest) { return "unable to write sprite atlas metadata"; }
    ""
}
