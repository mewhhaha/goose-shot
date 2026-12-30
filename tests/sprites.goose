import shot from "../src";

fn main() {
    var grid = sprite::Layout {};
    assert(sprite::plan(grid,8192,8192,1,sprite::Settings { padding: 0,extrude: 0 }) == "");
    assert(grid.width == 8192 && grid.height == 8192);
    assert(sprite::plan(grid,8192,8192,2) != "");
    assert(sprite::plan(grid,1,1,65537) != "");
    assert(sprite::plan(grid,1,1,0) != "");
    assert(sprite::plan(grid,2,2,5,sprite::Settings { limit: 12 }) != "");
    assert(sprite::plan(grid,2,2,4,sprite::Settings { limit: 12 }) == "");
    assert(grid.width == 12 && grid.height == 12 && grid.pivot == float2_1);
    // Auto layout respects long, thin textures.
    assert(sprite::plan(grid,48,4,7,sprite::Settings { limit: 64 }) == "");
    assert(grid.columns == 1 && grid.rows == 7);
    assert(sprite::plan(grid,4,48,7,sprite::Settings { limit: 64 }) == "");
    assert(grid.columns == 7 && grid.rows == 1);
    assert(sprite::plan(grid,1,1,1,sprite::Settings { pivot: float2 { 2,1 } }) != "");

    var sheet = sprite::Sheet {};
    assert(sprite::begin(sheet,2,2,2,sprite::Settings { columns: 2,padding: 1,extrude: 2 }) == "");
    let pattern: u8[16] = [255,0,0,255,0,200,0,128,0,0,128,83,60,70,80,40];
    assert(sprite::push(sheet,4,pattern) == "");
    assert(sprite::save(sheet,"build/invalid-atlas.png",24) != "");
    assert(sprite::push(sheet,4,pattern) != "");
    assert(sprite::push(sheet,8,pattern[..12]) != "");
    assert(sheet.frames.len == 1);
    let next: u8[16] = [222; 16];
    assert(sprite::push(sheet,10,next) == "");
    assert(sprite::push(sheet,11,next) != "");
    assert(sprite::save(sheet,"build/edge-atlas.png",24,false) == "");
    for y in 8 {
        for x in 16 {
            let at = 4*(y*16+x);
            let px = sheet.pixels[at..at+4];
            if y == 0 || y == 7 || x%8 == 0 || x%8 == 7 {
                for channel in px { assert(channel == 0); }
            } else if x < 8 {
                let j = 4*(clamp(y-3,0,1)*2+clamp(x-3,0,1));
                assert(px == pattern[j..j+4]);
            } else { assert(px == next[..4]); }
        }
    }
    // A reused allocation must not leak the previous sheet into an empty cell.
    assert(sprite::begin(sheet,2,2,2,sprite::Settings { columns: 2,padding: 1,extrude: 2 }) == "");
    for b in sheet.pixels { assert(b == 0); }
    print("sprite layout and extrusion tests passed");
}
