namespace sim;
import std;

// Exact tick times arrive rounded to f32. Identify them by round trip,
// keeping adjacent off-grid inputs distinct, for both strikes and seeks.
fn tick_at(seconds: f32, hz: i64) -> f64 {
    let ticks = (seconds as f64)*hz;
    let closest = floor(ticks+0.5);
    if seconds == (closest/hz) as f32 { return closest; }
    ticks
}
