// Rebuild the isotropic directional albedo integral used in src/bsdf.goose.
// The sampling convention follows Bloodshot's bsdf.c (see NOTICE).
import shot from "../src";
import os;

fn integrate(out: float2[>..]&) {
    var disk: float2[..512] = [];
    for i in 512 {
        var j = i;
        var rev = 0;
        for k in 9 { rev = (rev << 1) | (j & 1); j >>= 1; }
        let angle = TAU * (i + 0.5) / 512.0;
        let r = sqrt((rev + 0.5) / 512.0);
        disk.push(float2 { (trig::cos(angle)*r) as f32, (trig::sin(angle)*r) as f32 });
    }
    // Roughness runs down the rows. The direction samples in each row
    // are denser near grazing angles where the response changes rapidly.
    for row in 28 {
        let r: f32 = row;
        let a = max(0.0004, sq(r / 27.0));
        for i in 28 {
            let k: f32 = i;
            let vz = max(0.0001, sq(k / 27.0));
            let vy = sqrt(1.0 - vz*vz);
            let s = unit(v(0, vy*a, vz));
            let weight = 0.5 * (1.0 + s.z);
            var all: f32 = 0.0;
            var edge: f32 = 0.0;
            for p in disk {
                let y = lerp(sqrt(max(0.0, 1.0 - p.x*p.x)), p.y, weight);
                let z = sqrt(max(0.0, 1.0 - p.x*p.x - y*y));
                let h = unit(v(-a*p.x, a*(s.y*z - s.z*y), max(0.0, s.y*y + s.z*z)));
                let vh = vy*h.y + vz*h.z;
                let lz = 2.0 * vh * h.z - vz;
                if lz > 0.0 {
                    let g = smith(lz, a*a);
                    all += g;
                    edge += g * fifth(1.0 - cosine(vh));
                }
            }
            out.push(float2 { all * 0.001953125, edge * 0.001953125 });
        }
    }
}

fn main() {
    var table: float2[>..] = [];
    integrate(table);
    let bytes = bytes_of(table[..]);
    assert(bytes.len == 28*28*8);
    let a = args();
    if a.len == 2 && a[1] == "--write" {
        assert(write_file("build/ggx.f32",bytes));
        return;
    }
    assert(a.len == 1);
    assert(bytes == GGX_BYTES);
    var lookup = Energy {};
    prepare_energy(lookup);
    prepare_energy(lookup);
    assert(bytes_of(lookup.data[..]) == bytes);
    print("directional albedo table tests passed");
}
