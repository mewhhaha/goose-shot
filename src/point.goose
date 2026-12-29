// Specialization of the one-bounce pass for a single point light. Keep
// ray setup, interpolation and GGX in registers. This is the same material
// and occlusion model used at later bounces.
import .shadow;
import .bsdf;
import .raster;

struct Patch {
    anchor: float3, normal: float3, dn1: float3, dn2: float3,
    du: float3, dv: float3, flat: bool, material: i32,
}
struct Term { compensation: f32, substrate: f32 }

fn make_terms(dst: Term[>..]&, f: const Finish&, lut: const Energy&) {
    let y = f.rough * 27.0;
    let j = min(26, y as! i64);
    for i in 28 {
        let k = 28*j + i;
        let e = lerp(lut.data[k], lut.data[k+28], y-j);
        let c = (1.0 - e.x) / max(0.0001, e.x);
        let d = f.dielectric;
        dst.push(Term { c, 1.0 - (1.0 + d*c) * (d*e.x + (1.0-d)*f.tail*e.y) });
    }
}

// Use scalar expressions inside the loop. The standalone Wasm ABI would
// otherwise materialize each intermediate vector in linear memory.
fn point_strip(s: const Scene&, grid: const ShadowGrid&, patches: const Patch[:],
               finishes: const Finish[:], terms: const Term[:], cam: const View&, band: Band,
               q: const f32[:], ids: const i32[:], out: float3[:], weight: f32) {
    let lamp = s.lights[0];
    let lx = lamp.center.x;
    let ly = lamp.center.y;
    let lz = lamp.center.z;
    let inv_f = 1.0 / cam.focal;
    let rx = cam.right.x * inv_f;
    let ry = cam.right.y * inv_f;
    let rz = cam.right.z * inv_f;
    let ex = cam.eye.x;
    let ey = cam.eye.y;
    let ez = cam.eye.z;
    for index in rows(band) {
        let y = band.top + index*band.stride;
        let row = index * cam.width;
        let output = out[y*cam.width..(y+1)*cam.width];
        let sy = (cam.cy - y) * inv_f;
        let ax = cam.forward.x + cam.up.x * sy;
        let ay = cam.forward.y + cam.up.y * sy;
        let az = cam.forward.z + cam.up.z * sy;
        for x in cam.width {
            let i = row + x;
            let dst .= output[x];
            if q[i] == 0.0 {
                dst.x += s.environment.x * weight;
                dst.y += s.environment.y * weight;
                dst.z += s.environment.z * weight;
                continue;
            }
            let id = ids[i];
            let f .= patches[id];
            let m .= s.materials[f.material];
            dst.x += m.emission.x * weight;
            dst.y += m.emission.y * weight;
            dst.z += m.emission.z * weight;
            let sx = x - cam.cx;
            let dx = ax + sx * rx;
            let dy = ay + sx * ry;
            let dz = az + sx * rz;
            let t = 1.0 / q[i];
            let px = ex + t*dx;
            let py = ey + t*dy;
            let pz = ez + t*dz;
            var nx = f.normal.x;
            var ny = f.normal.y;
            var nz = f.normal.z;
            if !f.flat {
                let x0 = px - f.anchor.x;
                let y0 = py - f.anchor.y;
                let z0 = pz - f.anchor.z;
                let u = x0*f.du.x + y0*f.du.y + z0*f.du.z;
                let b = x0*f.dv.x + y0*f.dv.y + z0*f.dv.z;
                nx += u*f.dn1.x + b*f.dn2.x;
                ny += u*f.dn1.y + b*f.dn2.y;
                nz += u*f.dn1.z + b*f.dn2.z;
                let inv = 1.0 / sqrt(max(1.0e-30, nx*nx + ny*ny + nz*nz));
                nx *= inv;
                ny *= inv;
                nz *= inv;
            }
            let to_x = lx - px;
            let to_y = ly - py;
            let to_z = lz - pz;
            var nv = -(nx*dx + ny*dy + nz*dz);
            var nl = nx*to_x + ny*to_y + nz*to_z;
            if nv < 0.0 { nl = -nl; nv = -nv; }
            if nl <= 0.0 || blocked_xyz(grid, px, py, pz, id) { continue; }
            let inv2 = 1.0 / max(1.0e-8, to_x*to_x + to_y*to_y + to_z*to_z);
            let il = sqrt(inv2);
            nl *= il;
            let mat .= finishes[f.material];
            let scale = inv2 * weight;
            var diffuse = nl * INV_PI;
            var spec: f32 = 0.0;
            var coat: f32 = 0.0;
            var comp: f32 = 0.0;
            var p5: f32 = 0.0;
            if mat.dielectric > 0.0 || m.metallic > 0.0 || mat.coat > 0.0 {
                let iv = 1.0 / sqrt(dx*dx + dy*dy + dz*dz);
                nv = clamp(nv * iv, 0.00001, 1.0);
                let vl = -(dx*to_x + dy*to_y + dz*to_z) * iv * il;
                let vh = sqrt(max(1.0e-16, 0.5 + 0.5 * vl));
                let nh = min(1.0, (nv + nl) * 0.5 / vh);
                p5 = fifth(1.0 - vh);
                let u = sqrt(nv)*27.0;
                let k = min(26, u as! i64);
                let j = f.material*28 + k;
                let a .= terms[j];
                let b .= terms[j+1];
                comp = a.compensation + (u-k)*(b.compensation-a.compensation);
                let substrate = a.substrate + (u-k)*(b.substrate-a.substrate);
                diffuse *= min(substrate, (1.0 - mat.dielectric)*(1.0 - mat.tail*p5));
                spec = specular(nv, nl, nh, mat.a2);
                if mat.coat > 0.0 {
                    let c = mat.coat * (0.04 + 0.96*p5);
                    coat = c * specular(nv, nl, nh, mat.coat_a2);
                    spec *= 1.0 - c;
                    diffuse *= 1.0 - c;
                }
            }
            let r = mat.f0.x;
            let g = mat.f0.y;
            let b = mat.f0.z;
            dst.x += scale*lamp.intensity.x*(diffuse*mat.kd.x + spec*(1.0+r*comp)*(r+(1.0-r)*p5) + coat);
            dst.y += scale*lamp.intensity.y*(diffuse*mat.kd.y + spec*(1.0+g*comp)*(g+(1.0-g)*p5) + coat);
            dst.z += scale*lamp.intensity.z*(diffuse*mat.kd.z + spec*(1.0+b*comp)*(b+(1.0-b)*p5) + coat);
        }
    }
}
