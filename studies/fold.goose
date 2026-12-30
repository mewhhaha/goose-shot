namespace fold;
import shot from "../src";

fn panel(m: Mesh&, origin: float3, along: float3, across: float3, rows: i64, columns: i64) {
    let normal = normalize(cross(across,along));
    let stride = (columns+1) as i32;
    for i in rows+1 {
        let w: f32 = i*1.0/rows;
        for j in columns+1 {
            let u: f32 = j*1.0/columns;
            let a = m.positions.len as i32;
            m.positions.push(origin+along*w+across*u);
            m.normals.push(normal);
            m.uvs.push(float2 { u,w });
            if i < rows && j < columns {
                m.faces.push(int3 { a,a+1,a+stride });
                m.faces.push(int3 { a+1,a+1+stride,a+stride });
            }
        }
    }
}

fn cut(s: garment::State&, contacts: garment::Contacts&, rows: i64, columns: i64) {
    var rest = Mesh {};
    panel(rest,v(-0.34,0,-0.11),v(0.68,0,0),v(0,0,0.22),rows,columns);
    var pins: i32[>..] = [];
    for i in (rows/2+1)*(columns+1) { pins.push(i as i32); }
    let fabric = garment::Fabric { stretch:0.94,bend:0.018,damping:7 };
    let settings = garment::Settings { fabric:fabric,hz:120,iterations:16 };
    assert(garment::bind(s,rest,settings,[],[],pins[..]).status == garment::Status.Ok);
    assert(garment::configure(contacts,s,garment::ContactSettings { thickness:0.009,friction:0.19 }).status == garment::Status.Ok);
}

fn advance(s: garment::State&, c: garment::Contacts&, columns: i64) -> garment::Report {
    let time: f32 = (s.tick+1)*1.0/s.settings.hz;
    let slide = ease(ramp(time,0.0,1.0),Ease.Smooth);
    let angle = PI*slide;
    let x = 0.34*trig::cos(angle);
    let y = 0.34*trig::sin(angle)+0.01*slide;
    garment::predict(s);
    for i in s.particles.len-columns-1..s.particles.len {
        s.particles[i].movable = 0;
        s.work[i] = v(x,y,s.particles[i].rest.z);
    }
    for pass in s.settings.iterations { garment::relax(s,pass); }
    let result = garment::resolve(s,c);
    if result.status != garment::Status.Ok { return result; }
    garment::commit(s)
}

fn pose(s: garment::State&, c: garment::Contacts&, width: i64, seconds: f32) -> bool {
    var ticks = seconds*s.settings.hz;
    if !(ticks >= 0 && ticks < 16777216) { return false; }
    let nearest = floor(ticks+0.5);
    if seconds == nearest/s.settings.hz { ticks = nearest; }
    let goal = ceil(ticks) as i64;
    if s.tick > goal { garment::reset(s); }
    while s.tick < goal { if advance(s,c,width).status != garment::Status.Ok { return false; } }
    let weight = ticks-(goal-1);
    for &p,i in s.sample { p = if weight == 1 { s.current[i] } else { lerp(s.previous[i],s.current[i],weight) }; }
    true
}
