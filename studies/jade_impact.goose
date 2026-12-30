namespace jade_impact;
import shot from "../src";

const TARGET: i64 = 14;
const STRENGTH: f32 = 0.33;
const TAP: f32 = 0.05;
const STRIKE: f32 = 0.2;

fn cut(stone: fracture::Block&) {
    let size = v(2.05, 2.2, 1.45);
    var sites: float3[>..] = [];
    var r = rng { 9162 };
    for i in 26 {
        let p = v(rand_f32(r), rand_f32(r), rand_f32(r));
        sites.push((p - rgb(0.5)) * size);
    }
    let err = fracture::voronoi(stone, size, sites);
    if err.len > 0 { fail(err); }
}

fn strike(motion: rigid::State&, stone: const fracture::Block&, center: float3,
          t: f32, strength: f32 = STRENGTH, power: f32 = 1) -> bool {
    var bonds: rigid::Bond[>..] = [];
    if !fracture::bonds(bonds,stone,strength) { return false; }
    var bodies: rigid::Body[>..] = [];
    for p in stone.pieces {
        bodies.push(rigid::Body { shape:rigid::Shape.Sphere { p.radius },
                                 position:center+p.center,mass:p.volume });
    }
    let impulse = v(0.76,0.18,0.16);
    // A glancing strike along the lower edge spins the escaping corner.
    let offset = v(0,-0.057,0.025);
    var cfg = rigid::Config { gravity:float3_0,planes:[],hz:120 };
    cfg.impacts.push(rigid::Impact { TAP,TARGET,impulse*0.02,offset });
    cfg.impacts.push(rigid::Impact { STRIKE,TARGET,impulse*power,offset });
    rigid::solve(motion,bodies[..],cfg,t,[],bonds[..])
}
