// The site calls the same solver as the film. Keep the GLB's jaw and
// expression tracks. All other bind-relative locals come from this pose.
import body from "../src";
import body.body_cone;
import body.viseme;
import body.retarget;
import body.action;
import body.options;
import postmark from "../studies";

extern fn bone(id: i32, tx: f32, ty: f32, tz: f32, x: f32, y: f32, z: f32, w: f32);
extern fn effort(shoulder: f32, elbow: f32, activation: f32, deflection: f32);

export fn pose(time: f32, tall: f32, strength: f32, brace: f32,
               load: f32, impact: f32, hit_time: f32) -> f32 {
    if !(time >= 0 && time <= 3 && (tall == 0 || tall == 1) &&
         strength >= 0.2 && strength <= 2 && brace >= 0 && brace <= 1 &&
         load >= 0 && load <= 0.5 && impact >= -1 && impact <= 1 &&
         hit_time >= 0 && hit_time <= 3) { return -1; }
    var line = viseme::Performance {};
    var actor = rig::Skeleton {};
    let e = postmark::Effort { strength,brace,load,impact,hit_time };
    let take = postmark::perform(actor,line,time,tall,1,true,false,e);
    for j,i in actor.joints {
        if i == postmark::JAW { continue; }
        let local = rig::combine(j.bind,j.delta);
        let p = local.translation;
        let q = local.rotation;
        bone(i as i32,p.x,p.y,p.z,q.x,q.y,q.z,q.w);
    }
    let stroke = take.stroke;
    effort(stroke.gain*stroke.shoulder_torque,stroke.gain*stroke.elbow_torque,
           stroke.gain*stroke.activation,take.deflection);
    return take.activation;
}
fn main() {}
