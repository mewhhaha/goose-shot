// One invocation owns one pixel. The film builds the same world and
// depth-first triangle tree as the CPU. No backend-specific shader code.

// Both hosts specialize the same shader from the optional material tables.
// Keep the full renderer as the default for standalone shader users.
override projections: bool = true;
override graphs: bool = true;
override optics: bool = true;
override finishing: bool = true;
override paletteImages: bool = true;

struct Settings {
    size: vec2u, spp: u32, bounces: u32,
    crop: vec2u, width: u32, seed: u32,
    passId: u32, transparent: u32, lights: u32, suns: u32,
    textures: u32, nodes: u32, triangles: u32, lighting: u32,
    energy: array<vec2f,784>,
    sky: vec4f, panorama: vec4f,
    // Five vectors per camera, seven per local light, four per sun.
    data: array<vec4f>,
}
// Packed Goose float3 has 4-byte alignment. WGSL vec3f has 16.
struct Triple { x: f32, y: f32, z: f32 }
fn xyz(t: Triple) -> vec3f { return vec3f(t.x,t.y,t.z); }
struct Vertex { n: vec4f, uv: vec4f, tint: vec4f, tangent: vec4f }
struct Face { indices: vec3u, material: u32, object: u32, n: Triple }
struct Node { lo: Triple, hi: Triple, skip: u32, span: u32 }
struct Triangle { p: Triple, e1: Triple, e2: Triple, id: u32 }
@group(0) @binding(0) var<storage,read> cfg: Settings;
@group(0) @binding(1) var<storage,read> vertices: array<Vertex>;
@group(0) @binding(2) var<storage,read> faces: array<Face>;
@group(0) @binding(3) var<storage,read> tree: array<Node>;
@group(0) @binding(4) var<storage,read> triangles: array<Triangle>;
@group(0) @binding(5) var<storage,read> maps: array<vec4f>;
@group(0) @binding(6) var<storage,read> texels: array<f32>;
@group(0) @binding(7) var<storage,read_write> pixels: array<vec4f>;

const NONE = 0xffffffffu;
const FAR = 1e30;
const INV_PI = 0.31830988618;
const MAX_RECEIVER_DECALS = 256u;
fn sq(x: f32) -> f32 { return x*x; }
fn peak(v: vec3f) -> f32 { return max(v.x,max(v.y,v.z)); }
fn unit(v: vec3f) -> vec3f { return v*inverseSqrt(max(1e-32,dot(v,v))); }
fn qrot(q: vec4f, v: vec3f) -> vec3f {
    let t = 2.0*cross(q.xyz,v);
    return v+q.w*t+cross(q.xyz,t);
}
fn qinv(q: vec4f) -> vec4f { return vec4f(-q.xyz,q.w); }

fn mixBits(key: u32) -> u32 {
    var x = (key^(key >> 16u))*0x7feb352du;
    x = (x^(x >> 15u))*0x846ca68bu;
    return x^(x >> 16u);
}
fn random(key: u32) -> f32 { return (f32(mixBits(key)>>9u)+0.5)/8388608.0; }
fn panelSample(s: u32, key: u32) -> vec2f {
    let v = ((reverseBits(s)>>16u)^mixBits(key+3u))&65535u;
    return vec2f(2*fract(random(key)+f32(s)/f32(cfg.spp)),(f32(v)+0.5)/32768.0)-1;
}

// Film procedural maps use the same integer lattice and seed on every host.
fn noise(p: vec3f, seed: u32) -> f32 {
    let u = fract(p);
    let t = u*u*(3-2*u);
    let dx = 0x9e3779b9u;
    let dy = 0x85ebca77u;
    let dz = 0xc2b2ae3du;
    let cell = vec3u(vec3i(floor(p)));
    let k = seed+cell.x*dx+cell.y*dy+cell.z*dz;
    let a = mix(random(k),random(k+dx),t.x);
    let b = mix(random(k+dy),random(k+dy+dx),t.x);
    let c = mix(random(k+dz),random(k+dz+dx),t.x);
    let d = mix(random(k+dz+dy),random(k+dz+dy+dx),t.x);
    return mix(mix(a,b,t.y),mix(c,d,t.y),t.z);
}
fn cloud(p: vec3f, seed: u32) -> f32 {
    return 0.54*noise(p,seed)+0.26*noise(p*2.03,seed+1u)+
           0.14*noise(p*4.07,seed+2u)+0.06*noise(p*8.19,seed+3u);
}
fn pattern(i: u32, uv: vec2f, position: vec3f) -> vec3f {
    let a = maps[i];
    let b = maps[i+1u];
    let scale = maps[i+2u];
    let offset = maps[i+3u];
    let seed = bitcast<u32>(offset.w);
    let p = select(position,vec3f(uv,0),scale.w != 0 || a.w == -1)*scale.xyz+offset.xyz;
    if peak(abs(p)) >= 16777216.0 { return a.rgb; }
    var t = 0.0;
    if a.w == -1 {
        if (fract(p.x)<0.5) != (fract(p.y)<0.5) { t = 1; }
    } else if a.w == -2 {
        t = cloud(p,seed);
    } else if a.w == -3 {
        let fold = cloud(p*1.65,seed)-0.5;
        let x = abs(sin(3.14159265*(dot(p,vec3f(0.82,0.39,0.61))+b.w*1.75*fold)));
        let vein = max(0.0,1.0-x/(0.06+0.15*noise(p*19,seed+12u)));
        t = 0.04+0.1*fold+0.12*(1-x)+0.75*vein*vein;
    } else {
        let bend = cloud(p*vec3f(1.7,0.48,1.7),seed)-0.5;
        let rings = 9*length(p.xz)+2.2*b.w*bend;
        let phase = 0.5+0.5*cos(6.28318531*rings);
        t = 0.52+0.46*noise(p*vec3f(75,4,75),seed+5u)+0.22*bend-0.53*sq(sq(phase));
    }
    return mix(a.rgb,b.rgb,saturate(t));
}
fn coordinate(t: f32, mode: f32) -> f32 {
    if mode == 10497 { return fract(t); }
    if mode == 33071 { return saturate(t); }
    let p = abs(t)-2*floor(0.5*abs(t));
    return min(p,2-p);
}
// Image flags 0/1 are the original RGB/RGBA planes. In 2/3 each
// plane starts with 256 exact scalar values. The remaining triples
// hold three pixels apiece, one 24-bit RGB index per float.
fn imagePixel(image: vec4f, pixel: u32) -> vec3f {
    let start = 3u*u32(image.x);
    var at = vec3u(3u*pixel)+vec3u(0,1,2);
    if paletteImages && image.w >= 2 {
        let id = u32(texels[start+768u+pixel]);
        at = 3u*((vec3u(id)>>vec3u(0,8,16))&vec3u(255));
    }
    at += vec3u(start);
    return vec3f(texels[at.x],texels[at.y],texels[at.z]);
}
fn filtered(image: vec4f, mode: vec3f, uv: vec2f) -> vec3f {
    let q = vec2f(coordinate(uv.x,mode.x),coordinate(uv.y,mode.y))*image.yz;
    let size = vec2u(image.yz);
    if mode.z == 9728 {
        let ij = min(vec2u(q),size-vec2u(1));
        return imagePixel(image,ij.y*size.x+ij.x);
    }
    let wrap = mode.xy == vec2f(10497);
    let p = select(clamp(q-0.5,vec2f(0),image.yz-1),q-0.5,wrap);
    let base = vec2i(floor(p));
    let lo = vec2u(base+vec2i(size))%size;
    let hi = select(min(lo+vec2u(1),size-vec2u(1)),(lo+vec2u(1))%size,wrap);
    let a = lo.y*size.x;
    let b = hi.y*size.x;
    let t = fract(p);
    return mix(mix(imagePixel(image,a+lo.x),imagePixel(image,a+hi.x),t.x),
               mix(imagePixel(image,b+lo.x),imagePixel(image,b+hi.x),t.x),t.y);
}
fn imageIndex(slot: f32) -> u32 { return cfg.textures+4u*(u32(abs(slot))-1u); }
fn coords(slot: f32, uv: vec4f) -> vec2f { return select(uv.xy,uv.zw,slot<0); }
fn sampleTex(texId: u32, q: vec2f, p: vec3f) -> vec3f {
    let i = cfg.textures+4u*texId;
    if maps[i].w < 0 { return pattern(i,q,p); }
    return filtered(maps[i],maps[i+1u].xyz,q);
}
fn sampleMap(slot: f32, uv: vec4f, p: vec3f) -> vec3f {
    if slot == 0 { return vec3f(1); }
    return sampleTex(u32(abs(slot))-1u,coords(slot,uv),p);
}
// RGBA images store a second plane for opacity and specular strength.
fn hasAlphaPlane(image: vec4f) -> bool {
    return image.w == 1 || (paletteImages && image.w == 3);
}
fn planeStride(image: vec4f) -> f32 {
    if paletteImages && image.w == 3 { return f32(256u+(u32(image.y)*u32(image.z)+2u)/3u); }
    return image.y*image.z;
}
fn sampleAlpha(slot: f32, uv: vec4f) -> f32 {
    if slot == 0 { return 1; }
    let i = imageIndex(slot);
    var image = maps[i];
    if !hasAlphaPlane(image) { return 1; }
    image.x += planeStride(image);
    return saturate(filtered(image,maps[i+1u].xyz,coords(slot,uv)).x);
}
fn environment(dir: vec3f) -> vec3f {
    if cfg.sky.w <= 0 { return cfg.sky.rgb; }
    let image = maps[imageIndex(cfg.sky.w)];
    if image.w < 0 { return cfg.sky.rgb; }
    let uv = vec2f(0.5+(atan2(dir.x,-dir.z)+cfg.panorama.x)*0.5*INV_PI,
                   0.5-atan2(dir.y,length(dir.xz))*INV_PI);
    return filtered(image,vec3f(10497,33071,9729),uv)*cfg.panorama.y;
}
fn transformUV(m: u32, uv: vec4f) -> vec4f {
    let tr = maps[m+3u];
    let rot = maps[m+4u];
    let q = uv*tr.xyxy;
    return q*rot.x+q.yxwz*vec4f(-1,1,-1,1)*rot.y+tr.zwzw;
}
fn visible(f: Face, u: f32, v: f32, primary: bool) -> bool {
    let m = f.material*9u;
    if primary && maps[m+6u].w == 0 { return false; }
    let mask = maps[m+4u];
    if mask.w < 0 { return true; }
    let a = vertices[f.indices.x];
    let b = vertices[f.indices.y];
    let c = vertices[f.indices.z];
    var alpha = mask.z*(a.tint.w+(b.tint.w-a.tint.w)*u+(c.tint.w-a.tint.w)*v);
    let slot = maps[m+5u].x;
    if slot != 0 {
        let uv = transformUV(m,a.uv+(b.uv-a.uv)*u+(c.uv-a.uv)*v);
        alpha *= sampleAlpha(slot,uv);
    }
    return alpha >= mask.w;
}

struct Hit { id: u32, tri: u32, t: f32, u: f32, v: f32 }
fn trace(origin: vec3f, dir: vec3f, after: f32, limit: f32, ignore: u32, shadow: bool) -> Hit {
    var hit = Hit(NONE,0u,limit,0,0);
    // Axis-aligned orthographic rays are common. Keep 0*infinity out
    // of the box test when a ray starts exactly on a slab.
    let inv = select(vec3f(1),vec3f(-1),dir<vec3f(0))/max(abs(dir),vec3f(1e-30));
    var i = 0u;
    let count = min(cfg.nodes,arrayLength(&tree));
    let total = min(cfg.triangles,arrayLength(&triangles));
    while i < count {
        let node = tree[i];
        let a = (xyz(node.lo)-origin)*inv;
        let b = (xyz(node.hi)-origin)*inv;
        let left = max(peak(min(a,b)),after);
        let right = min(-peak(-max(a,b)),hit.t);
        i++;
        if left > right {
            i = max(i,node.skip);
            continue;
        }
        if node.skip != i { continue; }
        let first = node.span >> 3u;
        var end = first+(node.span&7u);
        if end == first {
            end = total;
            if i<count { end = tree[i].span>>3u; }
        }
        for (var j=first; j<min(end,total); j++) {
            let tri = triangles[j];
            if tri.id == ignore { continue; }
            let e1 = xyz(tri.e1);
            let e2 = xyz(tri.e2);
            let p = cross(dir,e2);
            let det = dot(p,e1);
            if abs(det) < 1e-20 { continue; }
            let da = origin-xyz(tri.p);
            let q = cross(da,e1);
            let u = dot(da,p)/det;
            let v = dot(dir,q)/det;
            // Adjacent triangles can round a shared edge outward on both
            // sides. Allow a few ulps for primary rays only. Shadow rays
            // must still clear their emitting face.
            if max(-u,max(-v,u+v-1))>select(0.0,2e-6,ignore==NONE) { continue; }
            let t = dot(e2,q)/det;
            if t>after && t<hit.t && visible(faces[tri.id],u,v,ignore==NONE) {
                hit = Hit(tri.id,j,t,u,v);
                if shadow { return hit; }
            }
        }
    }
    return hit;
}

struct Surface {
    p: vec3f, g: vec3f, n: vec3f, rawUV: vec2f, alpha: f32,
    color: vec3f, glow: vec3f, rough: f32, metal: f32, occlusion: f32,
    coat: f32, coatRough: f32, dielectric: f32, tail: f32,
    f0: vec3f, f90: f32, glossy: bool,
    aniso: f32, t: vec3f, b: vec3f, sheen: vec3f, sheenRough: f32,
}
struct Axes { t: vec3f, b: vec3f, ok: bool }
fn surfaceAxes(hit: Hit, n: vec3f, second: bool, authored: vec4f) -> Axes {
    let f = faces[hit.id];
    var side = sign(authored.w);
    var d = authored.xyz;
    if side == 0 {
        let tri = triangles[hit.tri];
        let a = vertices[f.indices.x].uv;
        let duv1 = vertices[f.indices.y].uv-a;
        let duv2 = vertices[f.indices.z].uv-a;
        let u = select(duv1.xy,duv1.zw,second);
        let v = select(duv2.xy,duv2.zw,second);
        let det = u.x*v.y-u.y*v.x;
        if abs(det)<1e-20 { return Axes(vec3f(0),vec3f(0),false); }
        side = sign(det);
        d = (xyz(tri.e1)*v.y-xyz(tri.e2)*u.y)*side;
    }
    let t = unit(d-n*dot(n,d));
    if dot(t,t)<0.5 { return Axes(vec3f(0),vec3f(0),false); }
    if dot(n,xyz(f.n)) < 0 { side = -side; }
    return Axes(t,cross(n,t)*side,true);
}
fn mappedNormal(hit: Hit, n: vec3f, wo: vec3f, authored: vec4f, p: vec3f, uv: vec4f) -> vec3f {
    let f = faces[hit.id];
    let m = f.material*9u;
    let slot = maps[m+5u].w;
    let scale = maps[m+7u].x;
    if slot == 0 || scale == 0 { return n; }
    let ax = surfaceAxes(hit,n,slot<0,authored);
    if !ax.ok { return n; }
    let local = sampleMap(slot,uv,p)*2-1;
    let mapped = unit((ax.t*local.x+ax.b*local.y)*scale+n*local.z);
    return select(n,mapped,dot(mapped,n)>0 && dot(mapped,wo)>0);
}

fn isFinite3(v: vec3f) -> bool {
    let e = bitcast<vec3u>(v) & vec3u(0x7f800000u);
    return all(e != vec3u(0x7f800000u));
}
fn direction(a: vec3f) -> vec3f {
    let scale = peak(abs(a));
    if scale == 0.0 { return vec3f(0.0); }
    let s = a/scale;
    return s*inverseSqrt(dot(s,s));
}
fn safePow(base: f32, exp0: f32) -> f32 {
    if base <= 0.0 { return 0.0; }
    return pow(base,clamp(exp0,0.0001,128.0));
}
fn textureEnd(count: u32) -> u32 {
    if cfg.data[4].z>0 { return u32(cfg.data[4].z); }
    if cfg.data[4].w>0 { return u32(cfg.data[4].w); }
    if cfg.panorama.w>0 { return u32(cfg.panorama.w); }
    return select(count,u32(cfg.panorama.z),cfg.panorama.z>0);
}
fn graphEntry(base: u32, matId: u32) -> i32 {
    let idx = base+(matId >> 2u);
    if idx >= arrayLength(&maps) { return 0; }
    let word = maps[idx];
    return i32(word[matId & 3u]);
}
fn evalGraph(at: u32, p: vec3f, authoredN: vec3f, wo: vec3f, raw: vec4f,
             color: ptr<function,vec3f>, rough: ptr<function,f32>,
             metal: ptr<function,f32>, glow: ptr<function,vec3f>) {
    let mapLen = arrayLength(&maps);
    if at+2u > mapLen { return; }
    let count = min(u32(maps[at].x),96u);
    if at+2u+count > mapLen { return; }
    let texEnd = textureEnd(mapLen);
    var reg = array<vec3f,16>();
    for (var i = 0u; i < count; i++) {
        let inst = maps[at+2u+i];
        let code = u32(inst.w);
        let op = code & 31u;
        let dst = (code >> 5u) & 15u;
        if op == 0u {
            reg[dst] = select(vec3f(0.0),inst.xyz,isFinite3(inst.xyz));
            continue;
        }
        let a = u32(inst.x) & 15u;
        let b = u32(inst.y) & 15u;
        let c = u32(inst.z) & 15u;
        var q = vec3f(0.0);
        switch op {
            case 1u: { q = vec3f(raw.xy,0.0); }
            case 2u: { q = vec3f(raw.zw,0.0); }
            case 3u: { q = p; }
            case 4u: { q = authoredN; }
            case 5u: { q = wo; }
            case 6u: {
                let texId = u32(inst.y);
                if cfg.textures+4u*texId+4u <= texEnd { q = sampleTex(texId,reg[a].xy,p); }
            }
            case 7u: { q = reg[a]+reg[b]; }
            case 8u: { q = reg[a]*reg[b]; }
            case 9u: { q = vec3f(dot(reg[a],reg[b])); }
            case 10u: { q = direction(reg[a]); }
            case 11u: { q = vec3f(1.0)-reg[a]; }
            case 12u: { q = saturate(reg[a]); }
            case 13u: { q = mix(reg[a],reg[b],reg[c].x); }
            case 14u: { q = vec3f(safePow(reg[a].x,reg[b].x)); }
            case 15u: {
                let angle = reg[a].x;
                if abs(angle) <= 1.0e12 { q = vec3f(sin(angle)); }
            }
            case 16u: { q = vec3f(reg[a].x); }
            case 17u: { q = vec3f(reg[a].y); }
            case 18u: { q = vec3f(reg[a].z); }
            default: {}
        }
        reg[dst] = select(vec3f(0.0),q,isFinite3(q));
    }
    let outs = maps[at+1u];
    if outs.x >= 0.0 { *color = saturate(reg[u32(outs.x) & 15u]); }
    if outs.y >= 0.0 { *rough = saturate(reg[u32(outs.y) & 15u].x); }
    if outs.z >= 0.0 { *metal = saturate(reg[u32(outs.z) & 15u].x); }
    if outs.w >= 0.0 { *glow = max(vec3f(0.0),reg[u32(outs.w) & 15u]); }
}
fn applyWear(at: u32, p: vec3f, raw: vec4f, tint: vec4f,
             color: ptr<function,vec3f>, rough: ptr<function,f32>, metal: ptr<function,f32>) {
    let mapLen = arrayLength(&maps);
    if at+2u > mapLen { return; }
    let w0 = maps[at];
    let w1 = maps[at+1u];
    let e = u32(w0.x)*9u;
    if e+9u > cfg.textures { return; }
    let flags = u32(w0.z);
    let ch = flags & 3u;
    var val = 1.0;
    if (flags & 8u) != 0u {
        val = tint[ch];
    } else if w0.y != 0.0 {
        let texEnd = textureEnd(mapLen);
        let texId = u32(abs(w0.y))-1u;
        if cfg.textures+4u*texId+4u <= texEnd {
            let q = coords(w0.y,raw)+w1.xy;
            let isLocal = (flags & 16u) != 0u;
            var samplePos = p;
            if isLocal && at+5u <= mapLen {
                let r0 = maps[at+2u];
                let r1 = maps[at+3u];
                let r2 = maps[at+4u];
                let d = p-vec3f(r0.w,r1.w,r2.w);
                samplePos = vec3f(dot(r0.xyz,d),dot(r1.xyz,d),dot(r2.xyz,d))+w1.xyz;
            }
            if ch == 3u {
                if !isLocal { val = sampleAlpha(w0.y,vec4f(q,q)); }
            } else if !isLocal || at+5u <= mapLen {
                let sample = sampleTex(texId,q,samplePos);
                val = sample[ch];
            }
        }
    }
    val = saturate(val);
    let weight = w0.w*select(val,1.0-val,(flags & 4u) != 0u);
    if weight <= 0.0 { return; }
    let euv = transformUV(e,raw);
    let ebase = maps[e];
    let eem = maps[e+1u];
    let eids = maps[e+5u];
    let ecolor = ebase.rgb*sampleMap(eids.x,euv,p);
    let emr = saturate(sampleMap(eids.z,euv,p).gb);
    *color = mix(*color,ecolor,weight);
    *rough = mix(*rough,ebase.w*emr.x,weight);
    *metal = mix(*metal,eem.w*emr.y,weight);
}

fn decalSample(slot: f32, uv: vec2f, alpha: bool) -> vec3f {
    let i = imageIndex(slot);
    if i+1u >= arrayLength(&maps) { return vec3f(0.0); }
    var image = maps[i];
    if image.w < 0.0 { return vec3f(0.0); }
    if alpha {
        if !hasAlphaPlane(image) { return vec3f(0.0); }
        image.x += planeStride(image);
    }
    return filtered(image,vec3f(33071.0,33071.0,9729.0),uv);
}

// Optional projection block appended to maps at cfg.panorama.w (0 when absent).
struct ProjHeader {
    valid: bool,
    matLimit: u32, matTable: u32, triBase: u32,
    objLimit: u32, objTable: u32, instBase: u32,
    decalCount: u32, decalBase: u32,
}
fn projHeader() -> ProjHeader {
    if !projections || cfg.panorama.w <= 0.0 { return ProjHeader(); }
    let base = u32(cfg.panorama.w);
    let n = arrayLength(&maps);
    if base+2u > n { return ProjHeader(); }
    let h0 = maps[base];
    let h1 = maps[base+1u];
    let total = u32(max(0.0,h1.y));
    if total < 4u || base+total > n { return ProjHeader(); }
    let matLimit = u32(max(0.0,h0.x));
    let triCount = u32(max(0.0,h0.y));
    let objLimit = u32(max(0.0,h0.z));
    let instCount = u32(max(0.0,h0.w));
    let decalCount = u32(max(0.0,h1.x));
    let matTable = base+2u;
    let triBase = matTable+((matLimit+3u)>>2u);
    let objTable = triBase+triCount*2u;
    let instBase = objTable+((objLimit+3u)>>2u);
    let decalBase = instBase+instCount*3u;
    if decalBase+decalCount*9u > base+total { return ProjHeader(); }
    return ProjHeader(true,matLimit,matTable,triBase,objLimit,objTable,instBase,decalCount,decalBase);
}

struct TriFrame {
    p: vec3f, n: vec3f, weights: vec3f,
    object: bool, rot: vec4f, scale: vec3f,
}
fn triplanarFrame(ph: ProjHeader, triIdx: u32, obj: u32, p: vec3f, n: vec3f) -> TriFrame {
    let t0 = maps[triIdx];
    let t1 = maps[triIdx+1u];
    var fp = p;
    var fn_ = n;
    var isObj = false;
    var rot = vec4f(0.0,0.0,0.0,1.0);
    var scale = vec3f(1.0);
    if t1.x < 0.0 && obj < ph.objLimit {
        let slot = u32(maps[ph.objTable+(obj>>2u)][obj&3u]);
        if slot > 0u && ph.instBase+slot*3u <= ph.decalBase {
            let inst = ph.instBase+(slot-1u)*3u;
            let pos = maps[inst].xyz;
            rot = maps[inst+1u];
            scale = maps[inst+2u].xyz;
            isObj = true;
            let inv = qinv(rot);
            fp = qrot(inv,p-pos)/scale;
            fn_ = direction(qrot(inv,n)*scale);
        }
    }
    fp = fp*t0.w+t0.xyz;
    let m = abs(fn_);
    let top = peak(m);
    if top == 0.0 { return TriFrame(fp,fn_,vec3f(0.0),isObj,rot,scale); }
    let q = m/top;
    let sharp = abs(t1.x);
    let w = select(vec3f(0.0),pow(max(q,vec3f(1e-30)),vec3f(sharp)),q>vec3f(0.0));
    let sum = w.x+w.y+w.z;
    let weights = select(vec3f(0.0),w/max(sum,1e-30),sum>0.0);
    return TriFrame(fp,fn_,weights,isObj,rot,scale);
}

struct TriPlane { u: vec3f, v: vec3f, axis: vec3f, colorSlot: f32, weight: f32 }
fn triplanarPlane(f: TriFrame, t1: vec4f, i: u32) -> TriPlane {
    if i == 0u {
        let d = select(1.0,-1.0,f.n.x<0.0);
        return TriPlane(vec3f(0.0,0.0,-d),vec3f(0.0,-1.0,0.0),vec3f(d,0.0,0.0),t1.y,f.weights.x);
    }
    if i == 1u {
        let d = select(1.0,-1.0,f.n.y<0.0);
        return TriPlane(vec3f(d,0.0,0.0),vec3f(0.0,0.0,1.0),vec3f(0.0,d,0.0),t1.z,f.weights.y);
    }
    let d = select(1.0,-1.0,f.n.z<0.0);
    return TriPlane(vec3f(d,0.0,0.0),vec3f(0.0,-1.0,0.0),vec3f(0.0,0.0,d),t1.w,f.weights.z);
}

fn triplanarNormal(ph: ProjHeader, triIdx: u32, m: u32, obj: u32, p: vec3f, n: vec3f) -> vec3f {
    let slot = maps[m+5u].w;
    let scale = maps[m+7u].x;
    if slot == 0.0 || scale == 0.0 { return n; }
    let f = triplanarFrame(ph,triIdx,obj,p,n);
    if all(f.weights == vec3f(0.0)) { return n; }
    let t1 = maps[triIdx+1u];
    let tr = maps[m+3u];
    let rot = maps[m+4u];
    let sx = select(1.0,-1.0,tr.x<0.0);
    let sy = select(1.0,-1.0,tr.y<0.0);
    var sum = vec3f(0.0);
    for (var i = 0u; i < 3u; i++) {
        let face = triplanarPlane(f,t1,i);
        if face.weight == 0.0 { continue; }
        let uv = vec2f(dot(f.p,face.u),dot(f.p,face.v));
        let q = transformUV(m,vec4f(uv,uv));
        let d = saturate(sampleMap(slot,q,f.p))*2.0-1.0;
        let dx = (rot.x*d.x+rot.y*d.y)*sx;
        let dy = (rot.x*d.y-rot.y*d.x)*sy;
        let bump = face.u*dx+face.v*dy;
        let rotated = bump-(face.axis+f.n)*(dot(bump,f.n)/(1.0+dot(face.axis,f.n)));
        let v0 = direction(rotated*scale+f.n*d.z);
        sum += select(f.n,v0,dot(v0,f.n)>0.0)*face.weight;
    }
    if f.object { sum = qrot(f.rot,sum/f.scale); }
    let mapped = direction(sum);
    return select(n,mapped,dot(mapped,n)>0.0);
}

struct TriPigment { color: vec3f, glow: vec3f, rough: f32, metal: f32, occlusion: f32 }
fn triplanarPigment(ph: ProjHeader, triIdx: u32, m: u32, obj: u32, p: vec3f, n: vec3f) -> TriPigment {
    let base = maps[m];
    let emission = maps[m+1u];
    let ids = maps[m+5u];
    let extra = maps[m+6u];
    let factors = maps[m+7u];
    var out = TriPigment(base.rgb,emission.rgb,base.w,emission.w,1.0);
    let f = triplanarFrame(ph,triIdx,obj,p,n);
    if all(f.weights == vec3f(0.0)) { return out; }
    let t1 = maps[triIdx+1u];
    var total = 0.0;
    for (var i = 0u; i < 3u; i++) {
        let face = triplanarPlane(f,t1,i);
        if face.weight == 0.0 { continue; }
        let uv = vec2f(dot(f.p,face.u),dot(f.p,face.v));
        let q = transformUV(m,vec4f(uv,uv));
        let cslot = select(face.colorSlot,ids.x,face.colorSlot==0.0);
        let col = base.rgb*sampleMap(cslot,q,f.p);
        let glw = emission.rgb*sampleMap(ids.y,q,f.p);
        let mr = saturate(sampleMap(ids.z,q,f.p).gb);
        let rgh = base.w*mr.x;
        let mtl = emission.w*mr.y;
        let occ = 1.0+factors.y*(saturate(sampleMap(extra.x,q,f.p).r)-1.0);
        total += face.weight;
        if total == face.weight {
            out = TriPigment(col,glw,rgh,mtl,occ);
            continue;
        }
        let t = face.weight/total;
        out.color = mix(out.color,col,t);
        out.glow = mix(out.glow,glw,t);
        out.rough = mix(out.rough,rgh,t);
        out.metal = mix(out.metal,mtl,t);
        out.occlusion = mix(out.occlusion,occ,t);
    }
    return out;
}

struct DecalState { color: vec3f, glow: vec3f, rough: f32, metal: f32, n: vec3f }
fn applyDecals(ph: ProjHeader, obj: u32, p: vec3f, g: vec3f, wo: vec3f,
               tint: vec3f, state: DecalState) -> DecalState {
    var out = state;
    if ph.decalCount == 0u || obj >= ph.objLimit { return out; }
    let slot = u32(maps[ph.objTable+(obj>>2u)][obj&3u]);
    if slot == 0u || ph.instBase+slot*3u > ph.decalBase { return out; }
    let inst = ph.instBase+(slot-1u)*3u;
    let rawCount = u32(max(0.0,maps[inst+2u].w));
    if rawCount == 0u { return out; }
    let first = u32(max(0.0,maps[inst].w));
    if first >= ph.decalCount { return out; }
    let count = min(min(rawCount,MAX_RECEIVER_DECALS),ph.decalCount-first);
    let pos = maps[inst].xyz;
    let rot = maps[inst+1u];
    let scale = maps[inst+2u].xyz;
    let inv = qinv(rot);
    let qPoint = qrot(inv,p-pos)/scale;
    let qNormal = direction(qrot(inv,g)*scale);
    let parity = select(1.0,-1.0,(scale.x<0.0)!=((scale.y<0.0)!=(scale.z<0.0)));
    for (var k = 0u; k < count; k++) {
        let j = ph.decalBase+(first+k)*9u;
        let d0 = maps[j];
        let delta = qPoint-d0.xyz;
        if dot(delta,delta) > d0.w { continue; }
        let d1 = maps[j+1u];
        let d = dot(delta,d1.xyz);
        let d2 = maps[j+2u];
        if d < d1.w || d > d2.w { continue; }
        let d3 = maps[j+3u];
        let cosine = dot(d1.xyz,qNormal);
        if cosine <= 0.0 || cosine+1e-6 < d3.z { continue; }
        let y = cross(d1.xyz,d2.xyz);
        let raw = vec2f(0.5+dot(delta,d2.xyz)/d3.x,0.5-dot(delta,y)/d3.y);
        if raw.x < -2e-6 || raw.y < -2e-6 || raw.x > 1.000002 || raw.y > 1.000002 { continue; }
        let uv = saturate(raw);
        let d4 = maps[j+4u];
        var strength = d4.x;
        if d3.w > 0.0 {
            let edge = min(min(uv.x,1.0-uv.x),min(uv.y,1.0-uv.y));
            let t = min(1.0,edge/d3.w);
            strength *= t*t*(3.0-2.0*t);
        }
        let mc = u32(max(0.0,d4.y));
        if mc != 0u {
            let mslot = f32(mc>>2u);
            let mch = mc&3u;
            let mask = decalSample(mslot,uv,mch==3u);
            let val = select(select(mask.x,mask.y,mch==1u),mask.z,mch==2u);
            strength *= saturate(val);
        }
        if strength <= 0.0 { continue; }
        let d5 = maps[j+5u];
        if d5.w > 0.0 {
            var c = d5.rgb;
            if d4.z > 0.0 { c *= decalSample(d4.z,uv,false); }
            out.color = mix(out.color,c*tint,strength*d5.w);
        }
        let d7 = maps[j+7u];
        if d7.y > 0.0 { out.rough += (d7.x-out.rough)*(strength*d7.y); }
        if d7.w > 0.0 { out.metal += (d7.z-out.metal)*(strength*d7.w); }
        let d6 = maps[j+6u];
        if d6.w > 0.0 { out.glow = mix(out.glow,d6.rgb,strength*d6.w); }
        let d8 = maps[j+8u];
        if d8.w > 0.0 {
            var val = d8.xyz;
            if d4.w > 0.0 { val = decalSample(d4.w,uv,false)*2.0-1.0; }
            if val.z > 0.0 && (val.x != 0.0 || val.y != 0.0) {
                let right = qrot(rot,d2.xyz*scale);
                let tangent = unit(right-out.n*dot(right,out.n));
                if dot(tangent,tangent) >= 0.5 {
                    let bitangent = cross(tangent,out.n)*parity;
                    let slope = mix(vec3f(0.0,0.0,1.0),direction(val),strength*d8.w);
                    let mapped = unit(tangent*slope.x+bitangent*slope.y+out.n*slope.z);
                    if dot(mapped,wo) > 0.0 { out.n = mapped; }
                }
            }
        }
    }
    return out;
}

fn triplanarIndex(ph: ProjHeader, material: u32) -> u32 {
    if !ph.valid || material>=ph.matLimit { return 0u; }
    let slot = u32(maps[ph.matTable+(material>>2u)][material&3u]);
    if slot==0u || slot>(ph.objTable-ph.triBase)/2u { return 0u; }
    return ph.triBase+(slot-1u)*2u;
}

fn shadingNormal(hit: Hit, n: vec3f, wo: vec3f, tangent: vec4f, p: vec3f, uv: vec4f,
                 ph: ProjHeader, triIdx: u32) -> vec3f {
    if !projections || triIdx==0u { return mappedNormal(hit,n,wo,tangent,p,uv); }
    let f = faces[hit.id];
    let m = f.material*9u;
    if maps[m+5u].w==0.0 || maps[m+7u].x==0.0 { return n; }
    let back = dot(n,xyz(f.n))<0.0;
    let mapped = triplanarNormal(ph,triIdx,m,f.object,p,select(n,-n,back));
    let oriented = select(mapped,mapped-n*(2.0*dot(mapped,n)),back);
    return select(n,oriented,dot(oriented,wo)>0.0);
}

fn surface(hit: Hit, p: vec3f, wo: vec3f) -> Surface {
    let f = faces[hit.id];
    let m = f.material*9u;
    let a = vertices[f.indices.x];
    let b = vertices[f.indices.y];
    let c = vertices[f.indices.z];
    let raw = a.uv+(b.uv-a.uv)*hit.u+(c.uv-a.uv)*hit.v;
    let tint = a.tint+(b.tint-a.tint)*hit.u+(c.tint-a.tint)*hit.v;
    let tangent = a.tangent+(b.tangent-a.tangent)*hit.u+(c.tangent-a.tangent)*hit.v;
    let uv = transformUV(m,raw);
    let fnGeom = xyz(f.n);
    let front = dot(fnGeom,wo)>=0.0;
    let g = select(-fnGeom,fnGeom,front);
    var n = unit(a.n.xyz+(b.n.xyz-a.n.xyz)*hit.u+(c.n.xyz-a.n.xyz)*hit.v);
    let fallback = dot(n,n)<0.5;
    let flipped = select(dot(n,g)<0.0,!front,fallback);
    if fallback { n = g; }
    else if flipped { n = -n; }
    let authoredN = select(n,-n,flipped);
    let base = maps[m];
    let emission = maps[m+1u];
    let layer = maps[m+2u];
    let ids = maps[m+5u];
    let extra = maps[m+6u];
    let factors = maps[m+7u];
    var color = vec3f(0.0);
    var glow = vec3f(0.0);
    var rough = base.w;
    var metal = emission.w;
    var occlusion = 1.0;
    var ph = ProjHeader();
    if projections && cfg.panorama.w > 0.0 { ph = projHeader(); }
    let triIdx = triplanarIndex(ph,f.material);
    if projections && triIdx > 0u {
        let tp = triplanarPigment(ph,triIdx,m,f.object,p,authoredN);
        color = tp.color*tint.rgb;
        glow = tp.glow;
        rough = tp.rough;
        metal = tp.metal;
        occlusion = tp.occlusion;
    } else {
        color = base.rgb*sampleMap(ids.x,uv,p);
        glow = emission.rgb*sampleMap(ids.y,uv,p);
        let mr = saturate(sampleMap(ids.z,uv,p).gb);
        rough = base.w*mr.x;
        metal = emission.w*mr.y;
        if graphs && cfg.panorama.z > 0.0 {
            let graphBase = u32(cfg.panorama.z);
            let entry = graphEntry(graphBase,f.material);
            if entry > 0 {
                evalGraph(graphBase+u32(entry),p,authoredN,wo,raw,&color,&rough,&metal,&glow);
            } else if entry < 0 {
                applyWear(graphBase+u32(-entry),p,raw,tint,&color,&rough,&metal);
            }
        }
        color *= tint.rgb;
        if layer.w != 0 { glow *= tint.rgb; }
        occlusion = 1+factors.y*(saturate(sampleMap(extra.x,uv,p).r)-1);
    }
    n = shadingNormal(hit,n,wo,tangent,p,uv,ph,triIdx);
    if projections && ph.valid && ph.decalCount > 0u && front {
        let ds = applyDecals(ph,f.object,p,g,wo,tint.rgb,DecalState(color,glow,rough,metal,n));
        color = ds.color;
        glow = ds.glow;
        rough = ds.rough;
        metal = ds.metal;
        n = ds.n;
    }
    if cfg.passId==0u {
        let away = dot(n,wo);
        let facing = dot(g,wo);
        if away<0.01 && facing>0 { n = unit(n+g*((0.01-away)/max(facing,0.01))); }
    }
    let coat = layer.y*saturate(sampleMap(extra.y,uv,p).r);
    let coatRough = layer.z*saturate(sampleMap(extra.z,uv,p).g);
    var d = layer.x;
    var tail = min(1.0,d*25);
    var f0 = mix(vec3f(d),color,metal);
    var f90 = 1.0;
    var glossy = d>0 || metal>0;
    let spec = maps[m+8u];
    let strength = factors.z*sampleAlpha(factors.w,uv);
    let tintColor = spec.rgb*saturate(sampleMap(spec.w,uv,p));
    if metal<1 && (strength!=1 || any(tintColor!=vec3f(1))) {
        let reflected = saturate(d*tintColor)*strength;
        glossy = (d>0 && strength>0) || metal>0;
        f0 = mix(reflected,color,metal);
        f90 = strength+(1-strength)*metal;
        d = peak(reflected);
        if d<1 && layer.x>0 { tail *= (strength-d)/(1-d); }
        else { tail = 0; }
    }
    var aniso = 0.0;
    var t = vec3f(0);
    var bt = vec3f(0);
    var sheen = vec3f(0);
    var sheenRough = 0.0;
    if finishing && cfg.passId==0u && cfg.data[4].z > 0 {
        let fm = u32(cfg.data[4].z)+f.material*4u;
        let f0m = maps[fm];
        let f1m = maps[fm+1u];
        let f2m = maps[fm+2u];
        if glossy { aniso = f0m.x; }
        var grain = vec2f(1,0);
        if aniso > 0 && f0m.w != 0 {
            let brush = saturate(sampleMap(f0m.w,uv,p));
            let dir = brush.xy*2-1;
            if dot(dir,dir) > 1e-12 { grain = normalize(dir); }
            aniso *= brush.z;
        }
        if aniso > 0 {
            let second = select(f0m.w < 0,ids.w < 0,ids.w != 0);
            let ax = surfaceAxes(hit,n,second,tangent);
            if ax.ok {
                t = ax.t*(f0m.y*grain.x-f0m.z*grain.y)+ax.b*(f0m.z*grain.x+f0m.y*grain.y);
                bt = cross(n,t);
            } else {
                aniso = 0.0;
            }
        }
        sheen = f1m.rgb;
        if any(sheen != vec3f(0)) {
            sheen *= saturate(sampleMap(f2m.x,uv,p));
            sheenRough = f1m.w*sampleAlpha(f2m.y,uv);
        }
    }
    return Surface(p,g,n,raw.xy,tint.w,color,glow,rough,metal,occlusion,coat,coatRough,d,tail,f0,f90,glossy,
                   aniso,t,bt,sheen,sheenRough);
}

fn dataPass(s: Surface, id: u32) -> vec3f {
    switch cfg.passId {
        case 1u: { return s.color; }
        case 2u: { return (s.n+1)*0.5; }
        case 4u: {
            let k = 3u*faces[id].object;
            return vec3f(random(k),random(k+1u),random(k+2u));
        }
        case 5u: { return vec3f(fract(s.rawUV),0); }
        case 6u: { return vec3f(s.rough); }
        case 7u: { return vec3f(s.metal); }
        case 8u: { return s.glow; }
        case 9u: { return (s.g+1)*0.5; }
        case 10u: { return s.p; }
        default: { return vec3f(s.alpha); }
    }
}

// GGX directional albedo. Both the LUT and the BRDF match src/bsdf.goose.
fn energy(nv: f32, rough: f32) -> vec2f {
    let p = vec2f(sqrt(nv),rough)*27;
    let ij = min(vec2u(p),vec2u(26));
    let j = ij.x+28u*ij.y;
    let t = p-vec2f(ij);
    return mix(mix(cfg.energy[j],cfg.energy[j+1u],t.x),
               mix(cfg.energy[j+28u],cfg.energy[j+29u],t.x),t.y);
}
fn smith(mu: f32, a2: f32) -> f32 { return mu+sqrt(a2+(1-a2)*mu*mu); }
fn fifth(x: f32) -> f32 { return sq(sq(x))*x; }
fn brushedMask(s: Surface, w: vec2f, dir: vec3f, mu: f32) -> f32 {
    let x = w.x*dot(dir,s.t);
    let y = w.y*dot(dir,s.b);
    return mu+sqrt(mu*mu+x*x+y*y);
}
fn brushedD(s: Surface, w: vec2f, h: vec3f, nh: f32) -> f32 {
    let d = sq(dot(h,s.t)/w.x)+sq(dot(h,s.b)/w.y)+sq(nh);
    return INV_PI/max(1e-20,w.x*w.y*sq(d));
}
fn clothSheen(base: vec3f, s: Surface, nv: f32, nl: f32, nh: f32) -> vec3f {
    let power = 1.0/max(0.001,sq(s.sheenRough));
    let sin2 = 1.0-nh*nh;
    var d = 0.0;
    if sin2 > 0.0 { d = (2.0+power)*(0.5*INV_PI)*pow(sin2,0.5*power); }
    let response = d*nl/max(1e-10,4.0*(nl+nv-nl*nv));
    let attenuate = 1.0-0.5*peak(s.sheen)*max(fifth(1.0-nl),fifth(1.0-nv));
    return base*attenuate+s.sheen*response;
}
struct View {
    wo: vec3f, nv: f32, kd: vec3f, comp: f32, substrate: f32,
    a2: vec2f, width: vec2f, gv: vec2f, weights: vec3f, sharp: bool,
}
fn viewTerms(s: Surface, wo: vec3f, terminal: bool) -> View {
    let nv = clamp(dot(s.n,wo),0.00001,1.0);
    let rough = clamp(s.rough,0.02,1.0);
    let ay = sq(rough);
    let width = vec2f(ay+(1.0-ay)*sq(s.aniso),ay);
    let a2 = vec2f(sq(ay),sq(sq(max(0.02,s.coatRough))));
    var baseGv = smith(nv,a2.x);
    if s.aniso > 0 { baseGv = brushedMask(s,width,wo,nv); }
    let gv = vec2f(baseGv,smith(nv,a2.y));
    let e = energy(nv,rough);
    let comp = (1-e.x)/max(0.0001,e.x);
    let d = s.dielectric;
    let substrate = 1-(1+d*comp)*(d*e.x+(1-d)*s.tail*e.y);
    let edge = fifth(1-nv);
    let kd = s.color*(1-s.metal);
    let r = peak(s.f0);
    let base = select(0.0,max(1e-7,r+(s.f90-r)*edge),s.glossy);
    let coat = select(0.0,max(1e-7,s.coat*(0.04+0.96*edge)),s.coat>0);
    var weights = vec3f(0,0,1);
    let sharp = terminal && (cfg.lighting&1u)!=0 && ((base>0 && rough<0.35) || (coat>0 && s.coatRough<0.35));
    if sharp {
        let part = base/(base+coat);
        weights = vec3f(part,1-part,0);
    } else if base+coat>0 {
        let diff = peak(kd)+peak(s.sheen);
        weights = vec3f(base,coat,diff)/(base+coat+diff);
    }
    return View(wo,nv,kd,comp,substrate,a2,width,gv,weights,sharp);
}
fn density(s: Surface, v: View, nl: f32, nh: f32, h: vec3f) -> f32 {
    let d = 1+(v.a2-1)*nh*nh;
    var pdf = v.a2*(0.5*INV_PI)/max(d*d*v.gv,vec2f(1e-20));
    if s.aniso > 0 { pdf.x = 0.5*brushedD(s,v.width,h,nh)/max(1e-20,v.gv.x); }
    return dot(v.weights,vec3f(pdf,nl*INV_PI));
}
fn evaluate(s: Surface, v: View, wi: vec3f, nl: f32, nh: f32, vh: f32, h: vec3f, diffuseOnly: bool) -> vec3f {
    if !s.glossy && s.coat == 0 && all(s.sheen == vec3f(0)) { return v.kd*(nl*INV_PI); }
    let p5 = fifth(1-saturate(vh));
    let diffuse = max(0.0,min((1-s.dielectric)*(1-s.tail*p5),v.substrate));
    var color = v.kd*(diffuse*nl*INV_PI);
    let coat = s.coat*(0.04+0.96*p5);
    if diffuseOnly {
        let sheen = 1-0.5*peak(s.sheen)*max(fifth(1-nl),fifth(1-v.nv));
        return color*(sheen*(1-coat));
    }
    let d = sq(nh)*(v.a2-1)+1;
    if s.glossy {
        var spec = 0.0;
        if s.aniso > 0 {
            spec = nl*brushedD(s,v.width,h,nh)/max(1e-20,v.gv.x*brushedMask(s,v.width,wi,nl));
        } else {
            spec = v.a2.x*nl*INV_PI/max(d.x*d.x*v.gv.x*smith(nl,v.a2.x),1e-20);
        }
        color += (1+s.f0*v.comp)*(s.f0+(s.f90-s.f0)*p5)*spec;
    }
    if any(s.sheen != vec3f(0)) { color = clothSheen(color,s,v.nv,nl,nh); }
    if s.coat <= 0 { return color; }
    let specCoat = v.a2.y*nl*INV_PI/max(d.y*d.y*v.gv.y*smith(nl,v.a2.y),1e-20);
    return color*(1-coat)+coat*specCoat;
}
fn heuristic(a: f32, b: f32) -> f32 {
    if a<=0.0 || b<=0.0 { return 1.0; }
    return 1/(1+sq(b/a));
}

// Local emitters are points, spots, or rectangular panels. A panel
// can block other lights while remaining invisible to the camera.
fn local(i: u32) -> u32 { return cfg.spp*5u+7u*i; }
fn sun(i: u32) -> u32 { return local(cfg.lights)+4u*i; }
fn intersectPanel(j: u32, p: vec3f, wi: vec3f) -> f32 {
    let n = cfg.data[j+4u].xyz;
    let cosine = -dot(n,wi);
    if abs(cosine)<1e-20 { return FAR; }
    let d = p-cfg.data[j].xyz;
    let t = dot(n,d)/cosine;
    if t<=0 { return FAR; }
    let q = d+wi*t;
    if abs(dot(q,cfg.data[j+5u].xyz))>1 || abs(dot(q,cfg.data[j+6u].xyz))>1 { return FAR; }
    return t;
}
fn nearestPanel(p: vec3f, wi: vec3f, limit: f32, ignore: u32) -> f32 {
    var distance = limit;
    if (cfg.lighting&2u)!=0 {
        for (var i=0u; i<cfg.lights; i++) {
            let j = local(i);
            if i!=ignore && cfg.data[j+6u].w!=0 && cfg.data[j].w>0 {
                distance = min(distance,intersectPanel(j,p,wi));
            }
        }
    }
    return distance;
}
struct Light { wi: vec3f, power: vec3f, distance: f32, pdf: f32 }
fn sampleLocal(i: u32, p: vec3f, sample: u32, key: u32) -> Light {
    let j = local(i);
    let center = cfg.data[j];
    let intensity = cfg.data[j+1u];
    let u = cfg.data[j+2u];
    let v = cfg.data[j+3u];
    let normal = cfg.data[j+4u];
    var delta = center.xyz-p;
    if center.w>0 {
        let q = panelSample(sample,key+i*0x351e2b99u);
        delta += u.xyz*q.x+v.xyz*q.y;
    }
    let d2 = max(1e-8,dot(delta,delta));
    let dist = sqrt(d2);
    let wi = delta/dist;
    var scale = 1/d2;
    var pdf = 0.0;
    let c = -dot(normal.xyz,wi);
    if center.w>0 {
        let side = select(c,abs(c),normal.w!=0);
        if side<=0 { return Light(); }
        scale *= side;
        pdf = 1/(center.w*scale);
    } else {
        if intensity.w>0 { scale *= 1-sq(sq(min(1.0,dist/intensity.w))); }
        if cfg.data[j+5u].w!=0 && c<u.w {
            if c<=v.w { return Light(); }
            scale *= smoothstep(v.w,u.w,c);
        }
    }
    return Light(wi,intensity.rgb*scale,dist,pdf);
}
fn sampleSun(i: u32, sample: u32, key: u32) -> Light {
    let j = sun(i);
    let x = cfg.data[j];
    let y = cfg.data[j+1u];
    var wi = cfg.data[j+2u].xyz;
    if x.w>0 {
        let uv = panelSample(sample,key+0x9b48e621u+i*0x351e2b99u);
        let z = x.w*(0.5+0.5*uv.x);
        let r = sqrt(z*(2-z));
        let phi = uv.y*3.14159265;
        wi = x.xyz*(r*cos(phi))+y.xyz*(r*sin(phi))+wi*(1-z);
    }
    return Light(wi,cfg.data[j+3u].xyz,FAR,y.w);
}
fn direct(s: Surface, v: View, id: u32, sample: u32, key: u32, paired: bool, diffuseOnly: bool) -> vec3f {
    var sum = vec3f(0);
    for (var i=0u; i<cfg.lights+cfg.suns; i++) {
        var l: Light;
        if i<cfg.lights { l = sampleLocal(i,s.p,sample,key); }
        else { l = sampleSun(i-cfg.lights,sample,key); }
        let nl = dot(s.n,l.wi);
        if nl<=0 || peak(l.power)<=0 { continue; }
        if nearestPanel(s.p,l.wi,l.distance,i)<l.distance { continue; }
        let hit = trace(s.p+s.g*0.00001,l.wi,1e-6,l.distance-0.00002,id,true);
        if hit.id!=NONE { continue; }
        let h = unit(l.wi+v.wo);
        let nh = saturate(dot(s.n,h));
        var weight = 1.0;
        if paired && l.pdf>0 && dot(s.g,l.wi)>0 {
            weight = heuristic(l.pdf,density(s,v,nl,nh,h));
        }
        sum += evaluate(s,v,l.wi,nl,nh,dot(v.wo,h),h,diffuseOnly)*l.power*weight;
    }
    return sum;
}

// Balance sampling a light directly with directions chosen from the
// surface response. Sharp highlights keep this second sample even on
// the last bounce. Random draws follow src/transport.goose.
fn reflected(p: vec3f, wi: vec3f, pdf: f32, limit: f32, sky: bool) -> vec3f {
    var sum = vec3f(0);
    for (var i=0u; i<cfg.lights; i++) {
        let j = local(i);
        let area = cfg.data[j].w;
        if area<=0 { continue; }
        let t = intersectPanel(j,p,wi);
        if t>=FAR || t>limit { continue; }
        let normal = cfg.data[j+4u];
        let c = -dot(normal.xyz,wi);
        let side = select(c,abs(c),normal.w!=0);
        if side<=0 { continue; }
        sum += cfg.data[j+1u].rgb*(heuristic(pdf,t*t/(area*side))/area);
    }
    if sky {
        for (var i=0u; i<cfg.suns; i++) {
            let j = sun(i);
            let d = wi-cfg.data[j+2u].xyz;
            let density = cfg.data[j+1u].w;
            if density>0 && dot(d,d)<=2*cfg.data[j].w {
                sum += cfg.data[j+3u].rgb*(density*heuristic(pdf,density));
            }
        }
    }
    return sum;
}
fn next(state: ptr<function,u32>) -> f32 {
    *state += 0x9e3779b9u;
    return random(*state);
}
fn unitDisk(state: ptr<function,u32>) -> vec2f {
    for (var i=0u; i<32u; i++) {
        let x = 2*next(state)-1;
        let y = 2*next(state)-1;
        if x*x+y*y<1 { return vec2f(x,y); }
    }
    return vec2f(0);
}
fn basis(n: vec3f) -> mat3x3f {
    let s = select(-1.0,1.0,n.z>=0);
    let a = -1/(s+n.z);
    let b = n.x*n.y*a;
    return mat3x3f(vec3f(1+s*n.x*n.x*a,s*b,-s*n.x),vec3f(b,s+n.y*n.y*a,-n.y),n);
}
fn visibleNormal(wo: vec3f, alpha: vec2f, p: vec2f) -> vec3f {
    let eye = unit(vec3f(wo.xy*alpha,max(0.00001,wo.z)));
    var t = vec3f(1,0,0);
    if eye.z<0.999999 { t = unit(vec3f(-eye.y,eye.x,0)); }
    let y = mix(sqrt(max(0.0,1-p.x*p.x)),p.y,0.5*(1+eye.z));
    let z = sqrt(max(0.0,1-p.x*p.x-y*y));
    let m = t*p.x+cross(eye,t)*y+eye*z;
    return unit(vec3f(m.xy*alpha,max(0.0,m.z)));
}
struct Optics {
    front: bool,
    transmission: f32,
    ior: f32,
    roughTail: f32,
    roughGlass: bool,
    thin: bool,
}
struct GlassPath {
    wi: vec3f,
    weight: vec3f,
}
fn opticsActive() -> bool {
    return arrayLength(&cfg.data)>4u && cfg.data[4].w>0.0 && cfg.data[4].w<f32(arrayLength(&maps));
}
fn loadOptics(hit: Hit, s: Surface, wo: vec3f) -> Optics {
    let base = u32(cfg.data[4].w);
    let f = faces[hit.id];
    let limit = arrayLength(&maps);
    if base==0u || base>=limit || f.material>=limit-base {
        return Optics(true,0.0,1.5,1.0,false,false);
    }
    let rec = maps[base+f.material];
    var trans = rec.x;
    if !(trans>0.0) { return Optics(true,0.0,1.5,1.0,false,false); }
    let m = f.material*9u;
    if rec.y!=0.0 {
        let a = vertices[f.indices.x];
        let b = vertices[f.indices.y];
        let c = vertices[f.indices.z];
        let raw = a.uv+(b.uv-a.uv)*hit.u+(c.uv-a.uv)*hit.v;
        trans *= saturate(sampleMap(rec.y,transformUV(m,raw),s.p).r);
    }
    let ior = max(1.0,rec.z);
    let flags = u32(max(0.0,rec.w));
    let roughGlass = (flags&1u)!=0u && ior>1.0 && s.rough>0.0;
    let thin = (flags&2u)!=0u;
    let taper = min(1.0,maps[m+2u].x*25.0);
    let roughTail = select(1.0,s.tail/taper,taper>0.0);
    return Optics(dot(xyz(f.n),wo)>=0.0,trans,ior,roughTail,roughGlass,thin);
}
fn applyOptics(v: ptr<function,View>, s: Surface, o: Optics, terminal: bool) -> f32 {
    (*v).kd *= 1.0-o.transmission;
    let edge = fifth(1.0-saturate(dot(s.n,(*v).wo)));
    let rough = clamp(s.rough,0.02,1.0);
    let reflection = s.coat*(0.04+0.96*edge);
    let tEdge = select(s.tail*edge,o.roughTail*edge*(1.0-rough),o.roughGlass);
    let g = (1.0-s.metal)*o.transmission*(1.0-s.dielectric)*(1.0-tEdge)*(1.0-reflection);
    let r = peak(s.f0);
    let base = select(0.0,max(1e-7,r+(s.f90-r)*edge),s.glossy);
    let coat = select(0.0,max(1e-7,reflection),s.coat>0.0);
    if base+coat>0.0 {
        let kd = peak((*v).kd)+peak(s.sheen);
        (*v).weights = vec3f(base,coat,kd)*((1.0-g)/(base+coat+kd));
    } else {
        (*v).weights = vec3f(0.0,0.0,1.0-g);
    }
    let sharp = terminal && (cfg.lighting&1u)!=0u &&
                (((*v).weights.x>0.0 && rough<0.35) || ((*v).weights.y>0.0 && s.coatRough<0.35));
    (*v).sharp = sharp;
    if sharp {
        let part = (*v).weights.x/((*v).weights.x+(*v).weights.y);
        (*v).weights = vec3f(part,1.0-part,0.0);
        return 0.0;
    }
    return g;
}
fn roughGlass(s: Surface, o: Optics, v: View, nv: f32, rough: f32, p: vec2f) -> GlassPath {
    var frame = basis(s.n);
    if s.aniso>0 { frame = mat3x3f(s.t,s.b,s.n); }
    let h = frame*visibleNormal(transpose(frame)*v.wo,v.width,p);
    let vh = saturate(dot(v.wo,h));
    if vh<=0.0 { return GlassPath(vec3f(0),vec3f(0)); }
    let eta = select(select(o.ior,1.0/o.ior,o.front),1.0,o.thin);
    let eta2 = eta*eta;
    let k = 1.0-eta2*max(0.0,1.0-vh*vh);
    let tir = !o.thin && !(k>0.0);
    var wi = vec3f(0);
    if o.thin {
        let r = h*(2.0*vh)-v.wo;
        wi = unit(r-s.n*(2.0*dot(s.n,r)));
        if dot(h,wi)>=0.0 { return GlassPath(vec3f(0),vec3f(0)); }
    } else if tir {
        wi = unit(h*(2.0*vh)-v.wo);
    } else {
        wi = unit(h*(eta*vh-sqrt(k))-v.wo*eta);
    }
    let cosineI = dot(s.n,wi);
    if select(cosineI>=0.0,cosineI<=0.0,tir) { return GlassPath(vec3f(0),vec3f(0)); }
    let nl = abs(cosineI);
    var mask = smith(nl,v.a2.x);
    if s.aniso>0 { mask = brushedMask(s,v.width,wi,nl); }
    let g1 = 2.0*nl/mask;
    let macroT = 1.0-o.roughTail*fifth(1.0-nv)*(1.0-rough);
    let travel = (1.0-o.roughTail*fifth(1.0-vh))/macroT;
    let tint = select(vec3f(1.0),s.color,o.thin || (o.front && !tir));
    let weight = tint*(travel*g1*select(eta2,1.0,tir));
    if !(peak(weight)>0.0 && peak(weight)<=3.4e38) { return GlassPath(vec3f(0),vec3f(0)); }
    return GlassPath(wi,weight);
}
fn scatterGlass(s: Surface, o: Optics, v: View, state: ptr<function,u32>) -> GlassPath {
    let nv = clamp(dot(s.n,v.wo),0.00001,1.0);
    if o.roughGlass {
        return roughGlass(s,o,v,nv,clamp(s.rough,0.02,1.0),unitDisk(state));
    }
    if o.thin { return GlassPath(-v.wo,s.color); }
    let eta = select(o.ior,1.0/o.ior,o.front);
    let eta2 = eta*eta;
    let k = 1.0-eta2*(1.0-nv*nv);
    if !(k>0.0) { return GlassPath(s.n*(2.0*nv)-v.wo,vec3f(1.0)); }
    let wi = unit(s.n*(eta*nv-sqrt(k))-v.wo*eta);
    let tint = select(vec3f(1.0),s.color,o.front);
    let weight = tint*eta2;
    if !(peak(weight)>0.0 && peak(weight)<=3.4e38) { return GlassPath(vec3f(0),vec3f(0)); }
    return GlassPath(wi,weight);
}
fn scatter(s: Surface, v: View, choice: f32, glass: f32, state: ptr<function,u32>) -> vec3f {
    let b = basis(s.n);
    let p = unitDisk(state);
    if choice<glass+v.weights.x+v.weights.y {
        let base = choice<glass+v.weights.x;
        var frame = b;
        if base && s.aniso>0 { frame = mat3x3f(s.t,s.b,s.n); }
        let alpha = select(vec2f(sqrt(v.a2.y)),v.width,base);
        let h = frame*visibleNormal(transpose(frame)*v.wo,alpha,p);
        return h*(2*dot(h,v.wo))-v.wo;
    }
    return b*vec3f(p,sqrt(max(0.0,1-dot(p,p))));
}
// Gather only diffuse light. Reproject a disk onto the actual surface
// and retain the original light at silhouettes, seams and open edges.
fn diffuseGather(s: Surface, v: View, id: u32, sample: u32, key: u32, paired: bool, medium: vec4f) -> vec3f {
    let source = direct(s,v,id,sample,key,paired,true);
    let frame = basis(s.g);
    let taps = select(select(1u,2u,cfg.spp<4u),4u,cfg.spp==1u);
    let f = faces[id];
    let front = dot(xyz(f.n),s.g)>=0;
    var difference = vec3f(0);
    for (var i=0u; i<taps; i++) {
        let j = f32(sample*taps+i);
        let u = (j+random(key+0xa1229dd3u))/f32(cfg.spp*taps);
        let radius = sqrt(1-sqrt(max(0.0,1-u)));
        let angle = 6.28318530718*fract(random(key+0x7d1548b9u)+j*0.381966011);
        let offset = frame[0]*(radius*cos(angle))+frame[1]*(radius*sin(angle));
        for (var k=0u; k<3u; k++) {
            let r = medium[k];
            if r<=0 || (k>=1u && r==medium.x) || (k==2u && r==medium.y) { continue; }
            let lift = max(0.00001,r*0.5);
            let start = s.p+offset*r+s.g*lift;
            let h = trace(start,-s.g,1e-6,lift*2,NONE,false);
            if h.id==NONE { continue; }
            let face = faces[h.id];
            if face.object!=f.object || face.material!=f.material { continue; }
            let g = xyz(face.n);
            if (dot(g,s.g)>=0)!=front || abs(dot(g,s.g))<0.5 { continue; }
            var other = s;
            other.p = start-s.g*h.t;
            if dot(other.p-s.p,other.p-s.p)>r*r { continue; }
            other.g = select(-g,g,front);
            let a = vertices[face.indices.x];
            let b = vertices[face.indices.y];
            let c = vertices[face.indices.z];
            var n = unit(a.n.xyz+(b.n.xyz-a.n.xyz)*h.u+(c.n.xyz-a.n.xyz)*h.v);
            if dot(n,n)<0.5 { n = other.g; }
            if dot(n,other.g)<0 { n = -n; }
            let tangent = a.tangent+(b.tangent-a.tangent)*h.u+(c.tangent-a.tangent)*h.v;
            let uv = transformUV(f.material*9u,a.uv+(b.uv-a.uv)*h.u+(c.uv-a.uv)*h.v);
            let ph = projHeader();
            other.n = shadingNormal(h,n,v.wo,tangent,other.p,uv,ph,triplanarIndex(ph,f.material));
            if projections && ph.valid && ph.decalCount>0u && front {
                let tint = a.tint+(b.tint-a.tint)*h.u+(c.tint-a.tint)*h.v;
                let paint = DecalState(vec3f(0),vec3f(0),0,0,other.n);
                other.n = applyDecals(ph,f.object,other.p,other.g,v.wo,tint.rgb,paint).n;
            }
            let donor = direct(other,v,h.id,sample,key,paired,true);
            difference += select(vec3f(0),donor-source,medium.xyz==vec3f(r));
        }
    }
    return difference*(medium.w/f32(taps));
}
fn radiance(first: Hit, pos: vec3f, eye: vec3f, key: u32, sample: u32) -> vec3f {
    var state = mixBits(key)^mixBits(sample+0x8efd1463u);
    var throughput = vec3f(1);
    var result = vec3f(0);
    var hit = first;
    var p = pos;
    var wo = eye;
    for (var bounce=0u; bounce<cfg.bounces; bounce++) {
        let s = surface(hit,p,wo);
        if cfg.passId!=0u { return dataPass(s,hit.id); }
        let last = bounce+1u==cfg.bounces;
        var v = viewTerms(s,wo,last);
        var glass = 0.0;
        var opt = Optics(true,0.0,1.5,1.0,false,false);
        if optics && opticsActive() {
            opt = loadOptics(hit,s,wo);
            if opt.transmission>0.0 { glass = applyOptics(&v,s,opt,last); }
        }
        let lightKey = key+bounce*0x36ab29d7u;
        let paired = !last || v.sharp;
        let lights = direct(s,v,hit.id,sample,lightKey,paired,false);
        result += throughput*(s.glow+lights);
        if finishing && cfg.data[4].z>0 && peak(v.kd)>0 && cfg.lights+cfg.suns>0u {
            let medium = maps[u32(cfg.data[4].z)+4u*faces[hit.id].material+3u];
            if medium.w>0 && peak(medium.xyz)>0 {
                result = max(vec3f(0),result+throughput*diffuseGather(s,v,hit.id,sample,lightKey,paired,medium));
            }
        }
        if last && !v.sharp { break; }
        let choice = next(&state);
        var wi = vec3f(0);
        var weight = vec3f(0);
        var pdf = 0.0;
        var refracted = false;
        if optics && choice<glass {
            let path = scatterGlass(s,opt,v,&state);
            wi = path.wi;
            weight = path.weight;
            refracted = true;
        }
        if !refracted {
            wi = scatter(s,v,choice,glass,&state);
            let nl = dot(s.n,wi);
            if nl<=0 { break; }
            let h = unit(wi+wo);
            let nh = saturate(dot(s.n,h));
            pdf = density(s,v,nl,nh,h);
            if pdf<=0 { break; }
            weight = evaluate(s,v,wi,nl,nh,dot(wo,h),h,false)/pdf;
        }
        throughput *= s.occlusion*weight;
        if !(peak(throughput)>0.0 && peak(throughput)<=3.4e38) { break; }
        if !last && bounce>=3u {
            let survival = clamp(peak(throughput),0.05,0.95);
            if next(&state)>=survival { break; }
            throughput /= survival;
        }
        let side = select(1.0,-1.0,dot(s.g,wi)<0.0);
        if side*dot(s.n,wi)<0.0 || (last && dot(s.g,wi)<=0.0) { break; }
        let origin = p+s.g*(side*0.00001);
        hit = trace(origin,wi,1e-6,FAR,hit.id,false);
        let limit = nearestPanel(p,wi,hit.t,NONE);
        let sky = hit.id==NONE && limit==FAR;
        result += throughput*reflected(p,wi,pdf,limit,sky);
        if last || limit<hit.t { break; }
        if sky {
            result += throughput*environment(wi);
            break;
        }
        p = origin+wi*hit.t;
        wo = -wi;
    }
    return result;
}

@compute @workgroup_size(8,8,1)
fn main(@builtin(global_invocation_id) id: vec3u) {
    if any(id.xy>=cfg.size) { return; }
    let pixel = id.xy+cfg.crop;
    let key = pixel.y*cfg.width+pixel.x+cfg.seed;
    var sum = vec3f(0);
    var hits = 0.0;
    for (var sample=0u; sample<cfg.spp; sample++) {
        let i = 5u*sample;
        let lens = cfg.data[i];
        let forward = cfg.data[i+1u];
        let right = cfg.data[i+2u];
        let up = cfg.data[i+3u];
        let clip = cfg.data[i+4u];
        let offset = right.xyz*((f32(pixel.x)-right.w)/lens.w)+up.xyz*((up.w-f32(pixel.y))/lens.w);
        var origin = lens.xyz;
        var dir = forward.xyz;
        if forward.w!=0 { origin += offset; }
        else { dir += offset; }
        let hit = trace(origin,dir,clip.x,select(FAR,clip.y,clip.y>0),NONE,false);
        let wo = unit(-dir);
        if hit.id==NONE {
            if cfg.passId==0u && cfg.transparent==0u { sum += environment(-wo); }
            continue;
        }
        hits += 1;
        let p = origin+dir*hit.t;
        if cfg.passId==3u { sum += vec3f(hit.t); }
        else { sum += radiance(hit,p,wo,key,sample); }
    }
    pixels[id.y*cfg.size.x+id.x] = vec4f(sum/f32(cfg.spp),hits);
}
