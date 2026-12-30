namespace flare;
import shot from "../src";

enum Kind { Smoke, Dust, Flame }

fn camera() -> Camera {
    Camera { eye:v(0.35,1.27,3.8),aim:v(0,0.87,0),ortho_height:2.08,aspect:0.8 }
}

fn game_camera() -> Camera {
    Camera { eye:v(0,1.05,4),aim:v(0,1.05,0),ortho_height:2.1 }
}

fn flame(f: volume::Field&, g: volume::Grid, t: f32, seed: u64) -> volume::Report {
    let emitter = sim::Emitter { count:150,seed:seed,origin:v(0,0.34,0),jitter:v(0.084,0.025,0.078),
        velocity:v(0,1.78,0),spread:v(0.27,0.35,0.26),start:0.04,duration:1.35,lifetime:0.54,radius:0.14 };
    let air = sim::Physics { gravity:v(0.33,1.66,0),drag:0.49 };
    let points = sim::particles(emitter,air,t);
    var sources: volume::Source[>..] = [];
    for &p in points {
        let age = p.age/p.lifetime;
        let life = 1-age;
        let size = 0.35+0.65*life;
        let r = v(0.146,0.258,0.134)*size;
        let curl = age*v(0.075*trig::sin(12*t-7*age),0,0.064*trig::cos(10*t-6*age));
        let center = p.position+curl;
        let glow = lerp(v(2.4,0.081,0.004),v(5.5,0.97,0.026),life*life);
        sources.push(volume::Source { center,r,0.65*life,glow });
        let core = life*life;
        sources.push(volume::Source { center,r*v(0.45,0.94,0.45),0.52*core,v(17,9.3,1.0)*core });
    }
    let medium = volume::Medium { extinction:0.85,albedo:rgb(0.22) };
    let controls = volume::Settings { medium:medium,step:0.016 };
    let texture0 = volume::Variation { 3.9,v(9.1,3.7,9.1),v(0,-6.8*t,0),seed as u32,0.027 };
    volume::splat(f,g,controls,sources[..],texture0)
}

fn sample(f: volume::Field&, effect: Kind, t: f32, seed: u64 = 79) -> volume::Report {
    let g = volume::Grid { v(-0.94,0.18,-0.72),v(0.94,2.1,0.72),87,96,59 };
    if effect == Kind.Flame { return flame(f,g,t,seed); }
    let dust = effect == Kind.Dust;
    let emitter = sim::Emitter {
        count:62,seed:seed,origin:v(0,0.35,0),jitter:v(0.093,0.023,0.071),
        velocity:if dust { v(0.06,0.72,0) } else { v(0.04,1.18,0) },
        spread:if dust { v(0.9,0.25,0.7) } else { v(0.34,0.26,0.29) },
        start:0.055,duration:0.27,lifetime:1.57,radius:0.117,
    };
    let air = if dust { sim::Physics { gravity:v(0,-0.68,0),drag:1.8 } }
              else { sim::Physics { gravity:v(0.14,0.16,0),drag:1.22 } };
    let points = sim::particles(emitter,air,t);
    let style = if dust {
        volume::ParticleStyle { density:0.83,expansion:1.72,scale:v(1.06,0.61,1) }
    } else {
        volume::ParticleStyle { density:0.65,expansion:2.48 }
    };
    let variation = volume::Variation { 4.85,v(8.9,7.7,8.3),v(-0.18*t,-3.3*t,0),seed as u32,0.009 };
    let albedo = if dust { v(0.85,0.41,0.12) } else { v(0.77,0.87,0.94) };
    let medium = volume::Medium { extinction:if dust { 3.6 } else { 2.8 },albedo:albedo,phase:0.24 };
    let light = volume::Lighting { v(0.065,0.092,0.137),v(0.72,-0.59,0.42),v(12,10.6,10.5) };
    let c = volume::Settings { medium:medium,light:light,step:0.02,shadow_step:0.028 };
    volume::particles(f,g,c,points[..],style,variation)
}
