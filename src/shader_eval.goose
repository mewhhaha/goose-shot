namespace shader;
import .shader;
import .sampling;
import .trig;

fn limit(v0: float3) -> float3 {
    v(clamp(v0.x,0.0,1.0),clamp(v0.y,0.0,1.0),clamp(v0.z,0.0,1.0))
}

// Keep the squared length in [1,3] for every nonzero finite vector.
fn direction(a: float3) -> float3 {
    let scale = max(abs(a.x),max(abs(a.y),abs(a.z)));
    if scale == 0 { return float3_0; }
    unit(v(a.x/scale,a.y/scale,a.z/scale))
}

// A surface hit has no heap allocation or graph traversal. Compiled
// operations use registers in evaluation order and explicit output slots.
fn shade(s: const Scene&, index: i32, pt: const SamplePoint&, wo: float3,
         var sample: Pigment) -> Pigment {
    let b = s.shader_bindings[index];
    let p = s.shader_programs[b.program];
    if p.simple.image >= 0 {
        let scale = if p.simple.tint >= 0 { s.shader_values[b.start+p.simple.tint] } else { p.simple.scale };
        let c = texture::sample(s,p.simple.image,pt.uv,pt.p)*scale;
        sample.albedo = if finite(c) { limit(c) } else { float3_0 };
        return sample;
    }
    return interpret(s,p,b,pt,wo,sample);
}

fn interpret(s: const Scene&, p: Program, b: Binding, pt: const SamplePoint&,
             wo: float3, var sample: Pigment) -> Pigment {
    var reg: float3[..MAX_NODES] = [];
    execute(s,p,b,pt,wo,reg);
    let out = p.outputs;
    if out.color >= 0 { sample.albedo = limit(reg[out.color]); }
    if out.roughness >= 0 { sample.roughness = clamp(reg[out.roughness].x,0.0,1.0); }
    if out.metallic >= 0 { sample.metallic = clamp(reg[out.metallic].x,0.0,1.0); }
    if out.emission >= 0 {
        let e = reg[out.emission];
        sample.emission = v(max(e.x,0.0),max(e.y,0.0),max(e.z,0.0));
    }
    sample
}

fn execute(s: const Scene&, p: Program, b: Binding, pt: const SamplePoint&, wo: float3, reg: float3[..MAX_NODES]&) {
    for &n in s.shader_operations[p.start..p.start+p.size] {
        let q = match n.op {
            Constant => if n.kind == Kind.Scalar { rgb(n.value.x) } else { n.value },
            Uniform => {
                let value = s.shader_values[b.start+n.index];
                if n.kind == Kind.Scalar { rgb(value.x) } else { value }
            },
            UV => v(pt.uv.x,pt.uv.y,0),
            UV1 => v(pt.uv1.x,pt.uv1.y,0),
            Position => pt.p,
            Normal => if pt.normal_flipped { -pt.n } else { pt.n },
            View => wo,
            Time => rgb(b.seconds),
            Image => {
                let uv = reg[n.a];
                texture::sample(s,n.index,float2 { uv.x,uv.y },pt.p)
            },
            Add => reg[n.a]+reg[n.b],
            Multiply => reg[n.a]*reg[n.b],
            Dot => rgb(dot(reg[n.a],reg[n.b])),
            Unit => direction(reg[n.a]),
            Invert => float3_1-reg[n.a],
            Saturate => limit(reg[n.a]),
            Mix => lerp(reg[n.a],reg[n.b],reg[n.c].x),
            Power => rgb(trig::pow(max(0.0,reg[n.a].x),clamp(reg[n.b].x,0.0001,128.0))),
            Sin => rgb(trig::sin(reg[n.a].x)),
            X => rgb(reg[n.a].x), Y => rgb(reg[n.a].y), Z => rgb(reg[n.a].z),
        };
        reg.push(if finite(q) { q } else { float3_0 });
    }
}
