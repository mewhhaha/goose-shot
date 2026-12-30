// Shared by the Bonbon film and its independent playback probes.
namespace bonbon;
import shot from "../src";

fn pose(ball: Mesh&, candy: soft::State&, time: f32) {
    if candy.particles.len == 0 {
        var rest = Mesh {};
        uv_sphere(rest,0.78,72,30);
        for &p,i in rest.positions {
            let u = fract(rest.uvs[i].x);
            let rib = 1.0-0.045*trig::cos(12.0*TAU*u)*(1.0-p.y*p.y/0.6084);
            p = rotate(spin(v(0,1,0),0.47*p.y),p*v(rib,1,rib));
        }
        assert(soft::bind(candy,rest));
    }
    let drop = soft::Config {
        physics: sim::Physics { ground: true, bounce: 0.26 },
        translation: v(-0.15,2.1,0), velocity: v(0.24,0,0), angular_velocity: v(0,0.57,-0.25),
        stretch: 0.23, shape: 0.043
    };
    assert(soft::solve(candy,drop,time));
    assert(soft::surface(ball,candy));
}
