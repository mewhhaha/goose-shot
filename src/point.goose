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

// Keep the hot functions within wtime's fast calling convention. A slice
// expands into multiple Wasm parameters, so pass these views together.
// The record is built once per strip and borrows the existing scene data.
struct PointData {
    lamp: Light, weight: f32,
    facets: const Facet[:], patches: const Patch[:], finishes: const Finish[:], terms: const Term[:],
}

// Both the span samples and individual pixels have already turned
// the normal toward the eye and rejected light below its horizon.
fn point_color(data: const PointData&, material: i32, dx: f32, dy: f32, dz: f32,
               to_x: f32, to_y: f32, to_z: f32, var nv: f32, var nl: f32) -> float3 {
    let mat .= data.finishes[material];
    let terms = data.terms;
    let lamp .= data.lamp;
    let weight = data.weight;
    let inv2 = 1.0 / max(1.0e-8, to_x*to_x + to_y*to_y + to_z*to_z);
    let il = sqrt(inv2);
    nl *= il;

    let scale = inv2 * weight;
    var diffuse = nl * INV_PI;
    var spec: f32 = 0.0;
    var coat: f32 = 0.0;
    var comp: f32 = 0.0;
    var p5: f32 = 0.0;
    if mat.glossy || mat.coat > 0.0 {
        let iv = 1.0 / sqrt(dx*dx + dy*dy + dz*dz);
        nv = clamp(nv * iv, 0.00001, 1.0);
        let vl = -(dx*to_x + dy*to_y + dz*to_z) * iv * il;
        let vh = sqrt(max(1.0e-16, 0.5 + 0.5 * vl));
        let nh = min(1.0, (nv + nl) * 0.5 / vh);
        p5 = fifth(1.0 - vh);
        let u = sqrt(nv)*27.0;
        let cell = min(26.0, floor(u));
        let j = material*28 + small_index(cell);
        let a .= terms[j];
        let b .= terms[j+1];
        comp = a.compensation + (u-cell)*(b.compensation-a.compensation);
        let substrate = a.substrate + (u-cell)*(b.substrate-a.substrate);
        diffuse *= min(substrate, (1.0 - mat.dielectric)*(1.0 - mat.tail*p5));
        if mat.glossy { spec = specular(nv, nl, nh, mat.a2); }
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
    // Neutral reflections need only one Fresnel evaluation.
    if r == g && g == b {
        let reflection = spec*(1.0+r*comp)*(r+(mat.f90-r)*p5);
        let red = scale*lamp.intensity.x*(diffuse*mat.kd.x + reflection + coat);
        let green = scale*lamp.intensity.y*(diffuse*mat.kd.y + reflection + coat);
        let blue = scale*lamp.intensity.z*(diffuse*mat.kd.z + reflection + coat);
        return float3 { red, green, blue };
    }
    let red = scale*lamp.intensity.x*(diffuse*mat.kd.x + spec*(1.0+r*comp)*(r+(mat.f90-r)*p5) + coat);
    let green = scale*lamp.intensity.y*(diffuse*mat.kd.y + spec*(1.0+g*comp)*(g+(mat.f90-g)*p5) + coat);
    let blue = scale*lamp.intensity.z*(diffuse*mat.kd.z + spec*(1.0+b*comp)*(b+(mat.f90-b)*p5) + coat);

    return float3 { red, green, blue };
}

fn point_strip(s: const Scene&, grid: const ShadowGrid&, facets: const Facet[:], patches: const Patch[:],
               finishes: const Finish[:], terms: const Term[:], cam: const View&, band: Band,
               hits: const Visible[:], out: float3[:], weight: f32, interpolate: bool, area: Window,
               emitting: bool = true, transparent: bool = false) {
    let data = PointData { s.lights[0], weight, facets, patches, finishes, terms };
    let probe = shadow_probe(grid);
    // Most point-lit films have no emissive surfaces. Specialize once
    // per strip so unlit and shadowed samples need no RGB writes.
    if emitting {
        point_rows(s, probe, data, cam, band, hits, out, interpolate, area, transparent, with_emission);
    } else {
        point_rows(s, probe, data, cam, band, hits, out, interpolate, area, transparent, without_emission);
    }
}

inline fn with_emission() -> bool { true }
inline fn without_emission() -> bool { false }

let POINT_SPAN_MASK: i32 = 0x1ffff; // one bit per sample in a 17-pixel span

// Use scalar expressions inside the loop. The standalone Wasm ABI would
// otherwise materialize each intermediate vector in linear memory.
fn point_rows<Emits>(s: const Scene&, grid: const ShadowProbe&, data: const PointData&, cam: const View&, band: Band,
                     hits: const Visible[:], out: float3[:], interpolate: bool, area: Window, transparent: bool) {
    let weight = data.weight;
    let facets = data.facets;
    let patches = data.patches;
    let spans = interpolate && cam.focal >= 1024.0;
    let black = transparent || s.environment == float3_0;
    let safe = grid.unoccluded;
    let lamp .= data.lamp;
    let materials = s.materials[..];
    let finishes = data.finishes;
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
    // Interpolated spans advance from the start of the row. Preserve
    // that alignment when rendering a detail close to a span boundary.
    let left = if spans { 0 } else { area.x };
    let right = area.x+area.width;
    let top = max(0,area.y-band.top);
    let bottom = min(band.end,area.y+area.height)-band.top;
    for index in top..bottom {
        let y = band.top + index;
        let row = index * cam.width;
        let output = out[y*cam.width..(y+1)*cam.width];
        let sy = (cam.cy - y) * inv_f;
        let ax = cam.forward.x + cam.up.x * sy;
        let ay = cam.forward.y + cam.up.y * sy;
        let az = cam.forward.z + cam.up.z * sy;
        var x = left-1;
        while x < right-1 {
            x += 1;
            let i = row + x;
            let dst .= output[x];
            if hits[i].q == 0.0 {
                if black { continue; }
                dst.x += s.environment.x * weight;
                dst.y += s.environment.y * weight;
                dst.z += s.environment.z * weight;
                continue;
            }
            let id = hits[i].id;
            let f .= patches[id];

            // Interpolate only the slowly varying, unshadowed response on
            // flat, rough, untextured triangles. Keep coverage and shadow
            // tests at the actual sample location. Endpoints and the
            // midpoint define a quadratic advanced by forward differences.
            if spans && f.flat && x+16 < cam.width && hits[i+16].id == id && hits[i+16].q > 0.0 &&
               finishes[f.material].rough >= 0.35 && finishes[f.material].coat == 0.0 &&
               abs(hits[i+16].q - hits[i].q) < 0.02*hits[i].q {
                var full = true;
                for &pk in hits[i+1..i+16] { if pk.id != id || pk.q == 0.0 { full = false; break; } }
                if full {
                    let sx = x - cam.cx;
                    let nx = f.normal.x;
                    let ny = f.normal.y;
                    let nz = f.normal.z;
                    var light = [float3_0; 3];
                    var outside = 15;
                    var visible: i32 = -1; // no shadow query yet
                    var first = float3_0;
                    for j in 3 {
                        let dx = ax + (sx + j*8) * rx;
                        let dy = ay + (sx + j*8) * ry;
                        let dz = az + (sx + j*8) * rz;
                        let t = 1.0 / hits[i+j*8].q;
                        let tx = lx - (ex + t*dx);
                        let ty = ly - (ey + t*dy);
                        let tz = lz - (ez + t*dz);
                        var nv = -(nx*dx + ny*dy + nz*dz);
                        var nl = nx*tx + ny*ty + nz*tz;
                        if j == 0 { first = v(tx,ty,tz); }
                        if j == 2 {
                            let last = v(tx,ty,tz);
                            if length_sq(first-last) > 0.0009*length_sq(last) {
                                full = false;
                                break;
                            }
                        }
                        if abs(nv) < 0.08 || nl*nl < 0.0025*(tx*tx+ty*ty+tz*tz) {
                            full = false;
                            break;
                        }
                        if grid.planar && j != 1 {
                            let proj_x = grid.sx*(tx/ty)+grid.tx;
                            let proj_z = grid.sz*(tz/ty)+grid.tz;
                            if proj_x > -0.01 { outside &= 14; }
                            if proj_x < grid.size+0.01 { outside &= 13; }
                            if proj_z > -0.01 { outside &= 11; }
                            if proj_z < grid.size+0.01 { outside &= 7; }
                        }
                        // Once outside clears it cannot be set again. Test
                        // visibility now so a covered span needs no GGX.
                        // Still check the remaining span eligibility rules.
                        if j != 1 && visible < 0 && (outside == 0 || !grid.planar) && !safe[id] {
                            visible = span_visibility(grid,id,cam,lamp,sx,v(ax,ay,az),v(rx,ry,rz),hits[i..i+17]);
                        }
                        if visible == 0 { continue; }
                        if nv < 0.0 { nl = -nl; nv = -nv; }
                        if nl <= 0.0 { continue; }
                        light[j] = point_color(data,f.material,dx,dy,dz,tx,ty,tz,nv,nl);
                    }
                    if full {
                        if !Emits() && visible == 0 { x += 16; continue; }
                        var r = light[0].x;
                        var g = light[0].y;
                        var b = light[0].z;
                        let rr = (light[2].x+r-2.0*light[1].x)*0.015625;
                        let gg = (light[2].y+g-2.0*light[1].y)*0.015625;
                        let bb = (light[2].z+b-2.0*light[1].z)*0.015625;
                        var dr = (light[1].x-r)*0.125-rr*3.5;
                        var dg = (light[1].y-g)*0.125-gg*3.5;
                        var db = (light[1].z-b)*0.125-bb*3.5;
                        // Keep emission after the direct addition for tested spans.
                        if visible >= 0 && (Emits() || visible != POINT_SPAN_MASK) {
                            for &target,j in output[x..x+17] {
                                if (visible & (1 << j)) != 0 {
                                    target.x += r;
                                    target.y += g;
                                    target.z += b;
                                }
                                if Emits() {
                                    let e = materials[f.material].emission;
                                    target.x += e.x*weight;
                                    target.y += e.y*weight;
                                    target.z += e.z*weight;
                                }
                                r += dr; g += dg; b += db;
                                dr += rr; dg += gg; db += bb;
                            }
                        } else {
                            if Emits() {
                                let e = materials[f.material].emission;
                                r += e.x*weight; g += e.y*weight; b += e.z*weight;
                            }
                            for &target in output[x..x+17] {
                                target.x += r;
                                target.y += g;
                                target.z += b;
                                r += dr; g += dg; b += db;
                                dr += rr; dg += gg; db += bb;
                            }
                        }
                        x += 16;
                        continue;
                    }
                }
            }
            if Emits() {
                let e = materials[f.material].emission;
                dst.x += e.x * weight;
                dst.y += e.y * weight;
                dst.z += e.z * weight;
            }
            let sx = x - cam.cx;
            let dx = ax + sx * rx;
            let dy = ay + sx * ry;
            let dz = az + sx * rz;
            let t = 1.0 / hits[i].q;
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
                let n2 = nx*nx + ny*ny + nz*nz;
                if n2 < 5.0e-33 {
                    // Opposing interpolated normals can cancel exactly.
                    let g = facets[id].normal;
                    nx = g.x;
                    ny = g.y;
                    nz = g.z;
                } else {
                    let inv = 1.0 / sqrt(max(1.0e-32,n2));
                    nx *= inv;
                    ny *= inv;
                    nz *= inv;
                }
            }
            let to_x = lx - px;
            let to_y = ly - py;
            let to_z = lz - pz;
            var nv = -(nx*dx + ny*dy + nz*dz);
            var nl = nx*to_x + ny*to_y + nz*to_z;
            if nv < 0.0 { nl = -nl; nv = -nv; }
            if nl <= 0.0 || (!safe[id] && blocked_delta(grid, px-lx, py-ly, pz-lz, id)) { continue; }
            let direct = point_color(data,f.material,dx,dy,dz,to_x,to_y,to_z,nv,nl);
            dst.x += direct.x;
            dst.y += direct.y;
            dst.z += direct.z;
        }
    }
}

// All samples share a triangle. Reuse its candidate list, but evaluate
// every shadow at its own position. Match blocked_delta's planar grid
// projection exactly and use the standard query for hemispheres.
fn span_visibility(grid: const ShadowProbe&, id: i32, cam: const View&, lamp: const Light&,
                   sx: f32, row: float3, step: float3, hits: const Visible[:]) -> i32 {
    let ex = cam.eye.x; let ey = cam.eye.y; let ez = cam.eye.z;
    let lx = lamp.center.x; let ly = lamp.center.y; let lz = lamp.center.z;
    let ax = row.x; let ay = row.y; let az = row.z;
    let rx = step.x; let ry = step.y; let rz = step.z;
    if grid.blockers.len == 0 { return POINT_SPAN_MASK; }
    let local = if id < grid.local.len { grid.local[id].indices[..] } else { grid.list[..0] };
    let list = grid.list;
    let bins = grid.bins;
    let blockers = grid.blockers;
    let n: f32 = grid.size;
    var lit: i32 = 0;
    var last_cell = -1;
    var last_blocker: i32 = 0;
    for j in 17 {
        let t = 1.0 / hits[j].q;
        let dx = ex + t*(ax + (sx+j)*rx) - lx;
        let dy = ey + t*(ay + (sx+j)*ry) - ly;
        let dz = ez + t*(az + (sx+j)*rz) - lz;
        if !grid.planar {
            if !blocked_delta(grid,dx,dy,dz,id) { lit |= 1 << j; }
            continue;
        }
        var candidates = local;
        var cell = -2; // local candidate list, distinct from all grid cells
        if candidates.len == 0 {
            let inv = 1.0 / dy;
            let x = dx * inv * grid.sx + grid.tx;
            let z = dz * inv * grid.sz + grid.tz;
            if x < 0.0 || x >= n || z < 0.0 || z >= n { lit |= 1 << j; continue; }
            cell = small_index(floor(x)) + small_index(floor(z))*grid.size;
            let bin .= bins[cell];
            if abs(dy) > bin.far { continue; }
            if bin.first == bin.end { lit |= 1 << j; continue; }
            candidates = list[bin.first..bin.end];
        }
        // Check a previous blocker first only in the same list.
        if cell == last_cell && covers(blockers[last_blocker],dx,dy,dz,id) { continue; }
        var hit = false;
        for k in candidates {
            if covers(blockers[k],dx,dy,dz,id) {
                last_cell = cell;
                last_blocker = k;
                hit = true;
                break;
            }
        }
        if !hit { lit |= 1 << j; }
    }
    lit
}
