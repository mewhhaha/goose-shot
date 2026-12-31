// One browser seek calls the film's motion code directly. Rigid socket
// rotations share the same local space as the exported animation tracks.
import gait_impact from "../src";
import gait_impact.gait_run;
import footfall_motion from "../studies";

extern fn bone(id: i32, tx: f32, ty: f32, tz: f32, x: f32, y: f32, z: f32, w: f32);
extern fn socket(id: i32, x: f32, y: f32, z: f32, w: f32);
extern fn contact(id: i32, planted: i32, load: f32, x: f32, y: f32, z: f32, residual: f32);
extern fn effort(travel: f32, speed: f32, cycle: f32, angle: f32, mass: f32,
                 capacity: f32, impulse: f32, limited: i32);

export fn pose(time: f32, animal: f32, mode: f32, lead_left: f32,
               strength: f32, brace: f32, impact: f32, hit_time: f32) -> f32 {
    if !(time >= 0 && time <= 4 && (animal == 0 || animal == 1 || animal == 2) &&
         (mode == 0 || mode == 1 || mode == 2 || mode == 3) && (lead_left == 0 || lead_left == 1) &&
         strength >= 0.2 && strength <= 2 && brace >= 0 && brace <= 1 &&
         impact >= -1 && impact <= 1 && hit_time >= 0 && hit_time <= 4) { return -1; }
    var actor = rig::Skeleton {};
    let kind = animal as i64;
    let shape = footfall::breed(kind);
    let ids,err = quad::build(actor,shape);
    if err != "" { return -1; }
    let e = gait::Effort { strength,brace,impact,hit_time };
    let take = footfall::perform(actor,ids,shape,kind,mode as i64,time,e,lead_left == 1);
    let hit = take.hit;
    if hit.message != "" { return -1; }
    for j,i in actor.joints {
        let local = rig::combine(j.bind,j.delta);
        let p = local.translation;
        let q = local.rotation;
        bone(i as i32,p.x,p.y,p.z,q.x,q.y,q.z,q.w);
    }
    for q,i in take.ears { socket(i as i32,q.x,q.y,q.z,q.w); }
    if kind == footfall::HORSE {
        let q = take.fringe;
        socket(2,q.x,q.y,q.z,q.w);
        for turn,i in take.mane {
            socket((i+3) as i32,turn.x,turn.y,turn.z,turn.w);
        }
    }
    for foot,i in hit.feet {
        let p = foot.ground;
        contact(i as i32,if foot.planted { 1 } else { 0 },foot.load,p.x,p.y,p.z,foot.residual);
    }
    let report = take.report;
    effort(report.travel,report.speed,report.cycle,hit.angle,hit.mass,hit.capacity,hit.impulse,
           if hit.limited { 1 } else { 0 });
    return hit.activation;
}
fn main() {}
