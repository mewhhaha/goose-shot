import grade from "../src";

// Emulate the renderer supplying just the requested region and its halo.
// Compare the retained pixels against the corresponding full-frame bytes.
fn check_window(width: i64, height: i64, look: Grade, stride: i64) {
    var src: float3[>..] = [];
    for i in width*height {
        let v: f32 = ((i*179+17)%283)/160.0;
        src.push(float3 { v,0.17+0.12*v,if i%89 == 0 { 14.0 } else { 0.6 } });
    }
    var full: u8[>..] = [];
    develop(src,width,height,look,full,1,stride);
    let margin = grade_margin(look,stride,width,height);
    for crop in [Window { 0,0,1,1 },Window { width-1,height-1,1,1 },
                 Window { width/2,height/2,1,1 },
                 Window { 0,height/3,min(width,9),min(height,7) },
                 Window { width/3,0,min(width,11),min(height,5) },
                 Window { width/3,height/3,min(width,17),min(height,21) },
                 Window { width-min(width,13),height/3,min(width,13),min(height,27) }] {
        let x = max(0,crop.x-margin);
        let y = max(0,crop.y-margin);
        let w = min(width,crop.x+crop.width+margin)-x;
        let h = min(height,crop.y+crop.height+margin)-y;
        var pixels: float3[>..] = [];
        var bytes: u8[>..] = [];
        for row in y..y+h {
            let start = row*width+x;
            pixels.append(src[start..start+w]);
        }
        develop(pixels,w,h,look,bytes,1,stride,Window { x,y,w,h },width,height);
        for row in crop.y..crop.y+crop.height {
            let a = 3*(row*width+crop.x);
            let b = 3*((row-y)*w+crop.x-x);
            assert(full[a..a+3*crop.width] == bytes[b..b+3*crop.width]);
        }
    }
}

fn main() {
    var look = Grade { vignette: 0.76, exposure: 0.7, threshold: 0.37 };
    assert(grade_margin(look,4,179,157) == 0);
    check_window(179,157,look,1);
    look.bloom = 0.6;
    look.bloom_radius = 10.3;
    check_window(179,157,look,1);
    look.denoise = 0.92;
    look.denoise_range = 0.55;
    look.denoise_passes = 5;
    for stride in [1,2,4] {
        for radius in [0.0,2.1,10.3,17.0,550.0] {
            look.bloom_radius = radius as f32;
            check_window(179,157,look,stride);
        }
    }
    check_window(1,1,look,4);
    check_window(179,1,look,2);
    check_window(1,157,look,1);
    print("window grading tests passed");
}
