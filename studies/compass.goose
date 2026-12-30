// Height field shared by the brass relief study and the Wayfinder shield.
namespace compass;
import shot from "../src";

fn raised(x: f32) -> f32 {
    let a = clamp(x,0.0,1.0);
    return a*a*(3-2*a);
}

fn rose(x: f32,y: f32) -> f32 {
    let r = sqrt(x*x+y*y);
    let rim = raised((0.022-abs(r-0.393))/0.015)*0.015+raised((0.009-abs(r-0.446))/0.007)*0.006;
    let cardinals = max(0.0,1-max(abs(x),abs(y))/0.362-min(abs(x),abs(y))/0.095);
    let a = abs(x+y)*0.707107;
    let b = abs(x-y)*0.707107;
    let diagonals = max(0.0,1-max(a,b)/0.28-min(a,b)/0.068);
    let angle = trig::atan2(y,x);
    let ticks = raised((0.016-abs(r-0.338))/0.012)*raised((trig::cos(24*angle)-0.58)/0.41);
    let center = 0.051+sqrt(max(0.0,0.055*0.055-r*r));
    let star = max(0.073*cardinals,0.055*diagonals);
    return rim+max(max(ticks*0.012,star),center*raised((0.064-r)/0.013));
}
