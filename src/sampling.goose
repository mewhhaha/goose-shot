import .world;

// A sample is a pure function of the film seed, pixel, dimension and index.
// No running state escapes a pixel. Adjacent animation frames can share
// sample positions without tying their render order together.
fn mix_bits(var x: u32) -> u32 {
    x ^= x >> 16;
    x *= 0x7feb352d;
    x ^= x >> 15;
    x *= 0x846ca68b;
    x ^ (x >> 16)
}

fn uniform(x: u32) -> f32 {
    let n: f32 = mix_bits(x) >> 9;
    (n + 0.5) * 0.00000011920928955078125
}

fn next_random(state: u32&) -> f32 {
    state += 0x9e3779b9;
    uniform(state)
}

fn disk(u: f32, t: f32) -> float2 {
    let r = sqrt(u);
    let angle = t * 6.28318530718;
    float2 { r*trig::cos(angle), r*trig::sin(angle) }
}

fn pixel_sample(i: i64, count: i64, seed: u32) -> float2 {
    if count == 1 { return float2 { 0.5, 0.5 }; }
    if count == 4 {
        let pattern = [float2 { 0.375, 0.125 }, float2 { 0.875, 0.375 },
                       float2 { 0.125, 0.625 }, float2 { 0.625, 0.875 }];
        return pattern[i];
    }
    let j: f32 = i;
    let x = fract(uniform(seed+1) + j * 0.7548776662);
    let y = fract(uniform(seed+2) + j * 0.5698402910);
    float2 { x, y }
}

fn lens_sample(i: i64, count: i64, seed: u32, balanced: bool = false) -> float2 {
    if count == 1 { return float2_0; }
    if balanced && count == 4 {
        // Opposite pairs on perpendicular axes reproduce the centroid
        // and second moments of the unit disk with four camera samples.
        let a = disk(0.5,uniform(seed+3));
        let p = if i < 2 { a } else { float2 { -a.y,a.x } };
        return if i%2 == 0 { p } else { -p };
    }
    let j: f32 = i;
    // The light sampler stratifies U by i/count. A linear ramp in
    // squared lens radius would lock those two dimensions together.
    disk(fract(uniform(seed+4) + j * 0.41421356237),
         fract(uniform(seed+3) + j * 0.6180339887))
}
