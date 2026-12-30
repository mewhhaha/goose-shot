// A half-open rectangle in full-frame pixels, measured from the top left.
// The all-zero default selects the entire frame.
struct Window {
    x: i64 = 0, y: i64 = 0, width: i64 = 0, height: i64 = 0,
}

fn valid_window(area: Window, width: i64, height: i64) -> bool {
    area.x >= 0 && area.y >= 0 && area.width > 0 && area.height > 0 &&
        area.width <= width - area.x && area.height <= height - area.y
}

fn frame_window(crop: Window, width: i64, height: i64) -> Window {
    if crop == (Window {}) { return Window { 0,0,width,height }; }
    assert(valid_window(crop,width,height));
    crop
}

fn expand_window(area: Window, width: i64, height: i64, margin: i64) -> Window {
    let left = max(0,area.x-margin);
    let top = max(0,area.y-margin);
    let right = min(width,area.x+area.width+margin);
    let bottom = min(height,area.y+area.height+margin);
    Window { left,top,right-left,bottom-top }
}

fn format_window(line: u8[>..]&, crop: Window) {
    if crop.width > 0 {
        format(line,",\"crop\":[",crop.x,",",crop.y,",",crop.width,",",crop.height,"]");
    }
}
