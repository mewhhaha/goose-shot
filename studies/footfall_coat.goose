// Paint in the standing pose, then keep the same map on the moving skin.
namespace footfall;
import .footfall_cat;
import .footfall_dog;
import .footfall_horse;
import shot from "../src";

const coat_size = 1536;

// Reflect the swatch at its borders. The grain runs from the nose to
// the tail on the trunk and down the length of the limbs.
fn hair(pixels: const u8[:], side: i64, v0: f32, u0: f32) -> f32 {
    let v = abs(v0-2*floor(v0/2+0.5));
    let u = abs(u0-2*floor(u0/2+0.5));
    let x = floor(v*(side-1)+0.5) as i64;
    let y = floor(u*(side-1)+0.5) as i64;
    (pixels[(y*side+x)*3+1]-135.0)/76.0
}

fn grain(p: float3, data: const u8[:], side: i64, kind: i64) -> f32 {
    let scale: f32 = if kind == CAT { 0.41 } else if kind == HORSE { 0.96 } else { 0.74 };
    let vertical = fade(p.y,0.82,0.38);
    let cross = p.x*0.49;
    let bend = 0.03*trig::sin(7*p.z+4*p.y)+0.016*trig::sin(11*p.x+7*p.y);
    let run = hair(data,side,0.46+scale*(-p.z+0.13*p.y),0.54-scale*(p.y+cross+bend));
    let fall = hair(data,side,0.26+scale*p.y,0.17+scale*(p.z-cross+bend));
    let fine = hair(data,side,0.82-0.18*p.z,0.91+0.34*p.y-0.17*p.x);
    lerp(run,fall,vertical)+0.34*fine
}

// A rolled leather edge with a thin shadow where the fur parts.
fn pad_surface(fur: float3, p: float3, cat: bool, t: f32, amount: f32) -> float3 {
    let leather = if cat { v(0.477,0.179,0.141) } else { v(0.061,0.045,0.042) };
    let pore = texture::noise(p*251,871)-0.5;
    let light = 0.341+0.838*fade(t,1.083,0.058)+0.362*pore;
    let shade = fade(t,1.997,0.846)*amount;
    lerp(fur*(1-0.641*shade),leather*light,fade(t,1.144,0.835)*amount)
}

// Each paw is a solid, tapered cushion. The fur parts towards the tips.
// Turn the paw over to see the central pad and the four digital pads.
fn paw_paint(fur: float3, p: float3, n: float3, a: const Anatomy&, cat: bool, fleck: f32) -> float3 {
    let front = p.z > 0;
    let foot = a.point[a.ids.legs[if front { 0 } else { 2 }].foot];
    if front {
        let mark = wrist_marks(p,a.point[a.ids.legs[0].ankle],foot,cat);
        let t = min(mark.carpal,mark.digit*2.07)+0.16*fleck;
        if t < 2 || mark.nail < 2 {
            let c = pad_surface(fur,p,cat,t,0.97);
            let horn = v(0.504,0.332,0.221)*(0.57+0.47*fade(mark.nail,1,0)+0.146*fleck);
            return lerp(c,horn,fade(mark.nail,1.26,0.701));
        }
        if p.y > 0.14 { return fur; }
    }
    let width: f32 = if cat { if front { 0.091 } else { 0.085 } } else if front { 0.060 } else { 0.064 };
    let reach: f32 = if cat { if front { 0.176 } else { 0.185 } } else if front { 0.152 } else { 0.195 };
    let across = (abs(p.x)-foot.x)/width;
    let x = abs(across);
    let z = (p.z-foot.z)/reach;
    let y = p.y/width;
    let front_edge = z+0.31*sq(x)+0.029*fleck;
    let outer = abs(x-0.459-0.137*(z-0.59));
    let join = min(abs(across+0.033*(1-z)),outer);
    let part = fade(front_edge,0.42,0.867)*fade(y,0.17,0.437);
    let seam = fade(join,0.139,0.0)*part;
    var c = fur*(1-0.579*seam-0.214*part*fade(join,0.237,0.0));
    if !cat {
        // A sliver of nail follows the toe down the front edge.
        let row = min(abs(x-0.232),abs(x-0.656));
        let root = 0.427-0.136*x;
        let nail = sq(row/0.111)+sq((y-root)/0.287);
        let edge = fade(front_edge,0.757,0.937)*fade(nail,1.31,0.673);
        let horn = lerp(v(0.039,0.020,0.015),v(0.353,0.235,0.139),fade(y,0.11,0.511));
        let glint = fade(abs(row-0.04),0.073,0)*fade(y,0.31,0.527);
        c = lerp(c,horn*(1+0.416*fleck+0.439*glint),edge);
    }
    if n.y > 0.13 || y > 0.48 { return c; }
    // One large pad and four staggered toes.
    let center = sq(x/0.477)+sq((z-0.243)/0.217);
    let wing = sq((x-0.359)/0.255)+sq((z-0.113-0.13*(x-0.359))/0.156);
    let third = sq(x/0.228)+sq((z-0.083)/0.171);
    let palm = add(center,min(third,wing),0.442);
    let toe = z+0.052*across;
    let middle = sq((x-0.224+0.256*(toe-0.618))/0.19)+sq((toe-0.631)/0.14);
    let side = sq((x-0.598+0.33*(toe-0.453))/0.161)+sq((toe-0.467)/0.132);
    let t = min(palm,min(middle,side))+0.121*fleck;
    let below = fade(y,0.48,0.17)*fade(n.y,0.13,-0.41);
    pad_surface(c,p,cat,t,below)
}

fn coat_color(p: float3, n: float3, a: const Anatomy&, kind: i64, fleck: f32) -> float3 {
    var c = float3_0;
    if kind == DOG {
        c = dog_coat(p,a);
    } else if kind == CAT {
        let head = a.point[a.ids.head];
        let q = p+(p-head)*((1/cat_face_scale-1)*fade(p.z,head.z-0.18,head.z+0.02)*fade(p.y,head.y-0.32,head.y-0.16));
        c = cat_coat(q,a);
    } else {
        let _,line = horse_flow(p,a);
        c = horse_paint(p,a,line);
    }
    let depth: f32 = if kind == CAT { 0.62 } else if kind == DOG { 0.43 } else { 0.33 };
    c *= clamp(1+depth*fleck,0.28,1.68);
    if p.y < 0.31 && kind != HORSE { c = paw_paint(c,p,n,a,kind == CAT,fleck); }
    v(min(1,c.x),min(1,c.y),min(1,c.z))
}

fn dress(m: Mesh&, binding: weights::Binding&, actor: const rig::Skeleton&, shape: quad::Shape,
         ids: quad::Ids, kind: i64, pixels: float3[>..]&) {
    var swatch: u8[>..] = [];
    let side,rows,error = load_rgb("examples/rig/shorthair.jpg",swatch);
    if error != "" { fail(error); }
    assert(side == rows);
    let curl = if kind == CAT { v(0,0.079,0.15) }
               else if kind == HORSE { v(0,-0.149,-0.073) } else { v(0,-0.068,-0.217) };
    let a = pattern(actor,shape,ids,curl);
    var atlas0 = carve::Atlas {};
    let rate = carve::lay_patches(atlas0,m,coat_size);
    assert(rate > 0);
    var out = Mesh {};
    var source: i32[>..] = [];
    var mask: u8[>..] = [];
    pixels.resize(coat_size*coat_size,float3_0);
    mask.resize(pixels.len,0);
    carve::paint_patches(out,source,m,atlas0,coat_size,rate) { at,face,point,n,o,u,w =>
        let p = (point-shape.origin)/shape.fore.height;
        let f = grain(p,swatch,side,kind);
        pixels[at] = coat_color(p,n,a,kind,f);
        mask[at] = 1;
    };
    atlas::dilate(pixels[..],mask[..],coat_size,carve::GUTTER/2+1);
    // Darken the hollows under the jaw and inside the legs. Duplicate
    // this tint together with the original joint weights at each UV seam.
    var sums: float3[>..] = [];
    neighbours(m,sums);
    var links: rig::Weights[>..] = [];
    m.colors.clear();
    for i in source {
        let depth = dot(sums[i]-m.positions[i],m.normals[i])/shape.fore.height;
        let shade = 1-0.32*fade(depth,0,0.0025);
        m.colors.push(float4 { shade,shade,shade,1 });
        links.push(binding.weights[i]);
    }
    binding.weights.clear();
    binding.weights.append(links);
    carve::replace(m,out);
}
