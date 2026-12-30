namespace shader;
import .shader_eval;

fn warp(s: const Scene&, program: Program, b: Binding, p: float3) -> float3 {
    let pt = SamplePoint { p,float3_0,float2_0,float3_0,true };
    var reg: float3[..MAX_NODES] = [];
    execute(s,program,b,pt,float3_0,reg);
    p+reg[program.outputs.offset]
}

// Evaluate the same two independent directions used by the game shader.
// Centered differences follow a smooth position field without depending on
// triangle ordering or the presence of tangent attributes.
fn deform(s: const Scene&, binding_id: i32, p: float3, n: float3, seconds: f32) -> float3,float3,const u8[:] {
    if binding_id < 0 || binding_id >= s.shader_bindings.len { return p,n,"unknown vertex binding"; }
    var b = s.shader_bindings[binding_id];
    if b.program < 0 || b.program >= s.shader_programs.len || !finite(p) || !finite(n) ||
       !is_finite(seconds) || length_sq(n) < 1e-12 { return p,n,"invalid vertex sample"; }
    let program = s.shader_programs[b.program];
    if program.outputs.offset < 0 { return p,n,"expected a vertex program"; }
    b.seconds = seconds;
    let axis = if abs(n.y) < 0.9 { v(0,1,0) } else { v(1,0,0) };
    let t = unit(cross(axis,n))*0.001;
    let bit = unit(cross(n,t))*0.001;
    let a = warp(s,program,b,p+t)-warp(s,program,b,p-t);
    let c = warp(s,program,b,p+bit)-warp(s,program,b,p-bit);
    let normal = cross(a,c);
    let q = warp(s,program,b,p);
    if !finite(q) || !finite(normal) || length_sq(normal) < 1e-20 { return p,n,"singular shader deformation"; }
    return q,unit(normal),"";
}
