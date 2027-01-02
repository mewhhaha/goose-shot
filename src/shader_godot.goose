// Export compatible spatial programs without embedding engine code in glTF.
namespace godot;
import .shader_vertex;
import .shader_bake;
import os;

struct Vertex { instance_id: i64, binding: i32, margin: f32 }

fn type_name(kind: shader::Kind) -> const u8[:] {
    match kind { Scalar => "scalar", Vector => "vector", Color => "color" }
}

fn literal(out: u8[>..]&, kind: shader::Kind, v0: float3, json: bool) {
    if kind == shader::Kind.Scalar { format(out,v0.x); }
    else if json { format(out,"[",v0.x,",",v0.y,",",v0.z,"]"); }
    else { format(out,"vec3(",v0.x,",",v0.y,",",v0.z,")"); }
}

fn uniforms(out: u8[>..]&, meta: u8[>..]&, s: const Scene&, link: i32, tag: const u8[:]) {
    let b = s.shader_bindings[link];
    let p = s.shader_programs[b.program];
    format(out,"uniform float ",tag,"_seconds = ",b.seconds,";\n");
    if tag == "vertex" { meta.push(','); }
    format(meta,"{\"name\":\"",tag,"_seconds\",\"type\":\"scalar\",\"default\":",b.seconds,",\"value\":",b.seconds,"}");
    for &param,i in s.shader_parameters[p.inputs..p.inputs+p.count] {
        let kind = if param.kind == shader::Kind.Scalar { "float" } else { "vec3" };
        format(out,"uniform ",kind," ",tag,"_p_",param.name[..]," = ");
        literal(out,param.kind,param.value,false);
        out.append(";\n");
        format(meta,",{\"name\":\"",tag,"_p_",param.name[..],"\",\"type\":\"",type_name(param.kind),"\",\"default\":");
        literal(meta,param.kind,param.value,true);
        meta.append(",\"value\":");
        literal(meta,param.kind,s.shader_values[b.start+i],true);
        meta.push('}');
    }
}

fn emit(out: u8[>..]&, s: const Scene&, p: shader::Program, tag: const u8[:]) {
    let nodes = s.shader_operations[p.start..p.start+p.size];
    for &n,i in nodes {
        let type0 = if n.kind == shader::Kind.Scalar { "float" } else { "vec3" };
        format(out,"    ",type0," r",i," = ");
        let a = n.a;
        let b = n.b;
        match n.op {
            Constant => { literal(out,n.kind,n.value,false); },
            Uniform => { format(out,tag,"_p_",s.shader_parameters[p.inputs+n.index].name[..]); },
            UV => { out.append("vec3(UV,0.0)"); },
            UV1 => { out.append("vec3(UV2,0.0)"); },
            Position => { out.append("gs_point"); },
            Normal => { out.append("gs_normal"); },
            View => { out.append("gs_eye"); },
            Time => { format(out,tag,"_seconds"); },
            Image => { format(out,"texture(gs_map_",n.index,",r",a,".xy).rgb"); },
            Add => { format(out,"r",a," + r",b); },
            Multiply => { format(out,"r",a," * r",b); },
            Dot => { format(out,"dot(r",a,",r",b,")"); },
            Unit => { format(out,"gs_unit(r",a,")"); },
            Invert => { format(out,"1.0 - r",a); },
            Saturate => { format(out,"clamp(r",a,",0.0,1.0)"); },
            Mix => { format(out,"mix(r",a,",r",b,",r",n.c,")"); },
            Power => { format(out,"pow(max(0.0,r",a,"),clamp(r",b,",0.0001,128.0))"); },
            Sin => { format(out,"sin(r",a,")"); },
            X => { format(out,"r",a); if nodes[a].kind != shader::Kind.Scalar { out.append(".x"); } },
            Y => { format(out,"r",a); if nodes[a].kind != shader::Kind.Scalar { out.append(".y"); } },
            Z => { format(out,"r",a); if nodes[a].kind != shader::Kind.Scalar { out.append(".z"); } },
        }
        out.append(";\n");
    }
}

fn vertex_code(out: u8[>..]&, s: const Scene&, link: i32) {
    if link >= 0 {
        let p = s.shader_programs[s.shader_bindings[link].program];
        out.append("vec3 gs_warp(vec3 gs_point) {\n");
        emit(out,s,p,"vertex");
        format(out,"    return gs_point + r",p.outputs.offset,";\n}\n\n");
    }
    out.append("void vertex() {\n");
    if link >= 0 {
        out.append("    vec3 axis = abs(NORMAL.y) < 0.9 ? vec3(0,1,0) : vec3(1,0,0);\n");
        out.append("    vec3 t = gs_unit(cross(axis,NORMAL))*0.001;\n");
        out.append("    vec3 bit = gs_unit(cross(NORMAL,t))*0.001;\n");
        out.append("    vec3 a = gs_warp(VERTEX+t)-gs_warp(VERTEX-t);\n");
        out.append("    vec3 b = gs_warp(VERTEX+bit)-gs_warp(VERTEX-bit);\n");
        out.append("    NORMAL = gs_unit(cross(a,b));\n    VERTEX = gs_warp(VERTEX);\n");
    }
    // Godot orients fragment NORMAL toward the viewer on two-sided
    // surfaces. Send the authored orientation from the vertex stage.
    out.append("    gs_local = VERTEX;\n    gs_direction = NORMAL;\n");
    out.append("    gs_world_normal = gs_unit(MODEL_NORMAL_MATRIX * NORMAL);\n}\n\n");
}

fn fragment_code(out: u8[>..]&, s: const Scene&, m: Material, p: shader::Program) {
    let o = p.outputs;
    out.append("void fragment() {\n");
    out.append("    vec3 gs_point = (INV_VIEW_MATRIX * vec4(VERTEX,1.0)).xyz;\n");
    out.append("    vec3 gs_normal = gs_unit(gs_world_normal);\n");
    out.append("    vec3 gs_eye = gs_unit(mat3(INV_VIEW_MATRIX) * VIEW);\n");
    emit(out,s,p,"surface");
    out.append("    vec3 gs_color = ");
    if o.color >= 0 { format(out,"clamp(r",o.color,",0.0,1.0)"); }
    else { literal(out,shader::Kind.Color,m.albedo,false); }
    out.append(";\n    vec3 gs_glow = ");
    if o.emission >= 0 { format(out,"max(r",o.emission,",vec3(0.0))"); }
    else { literal(out,shader::Kind.Color,m.emission,false); }
    out.append(";\n    ROUGHNESS = ");
    if o.roughness >= 0 { format(out,"clamp(r",o.roughness,",0.0,1.0)"); }
    else { format(out,m.roughness); }
    out.append(";\n    METALLIC = ");
    if o.metallic >= 0 { format(out,"clamp(r",o.metallic,",0.0,1.0)"); }
    else { format(out,m.metallic); }
    format(out,";\n    CLEARCOAT = ",m.clearcoat,";\n    CLEARCOAT_ROUGHNESS = ",m.coat_roughness,";\n");
    out.append("    ALBEDO = OUTPUT_IS_SRGB ? gs_encode(gs_color) : gs_color;\n");
    out.append("    EMISSION = OUTPUT_IS_SRGB ? gs_encode(gs_glow) : gs_glow;\n");
    out.append("    if (gs_preview != 0) {\n");
    out.append("        vec3 debug_color = gs_color;\n");
    out.append("        if (gs_preview == 2) { debug_color = gs_glow; }\n");
    out.append("        if (gs_preview == 3) { debug_color = gs_normal*0.5+0.5; }\n");
    out.append("        if (gs_preview == 4) { debug_color = gs_local*0.25+0.5; }\n");
    out.append("        if (gs_preview == 5) { debug_color = gs_direction*0.5+0.5; }\n");
    out.append("        ALBEDO = vec3(0.0); SPECULAR = 0.0; CLEARCOAT = 0.0; METALLIC = 0.0;\n");
    out.append("        EMISSION = OUTPUT_IS_SRGB ? gs_encode(debug_color) : debug_color;\n");
    out.append("    }\n}\n");
}

fn generate(out: u8[>..]&, meta: u8[>..]&, used: bool[:], s: const Scene&,
            node: i64, id: i64, mesh: i64, stage: Vertex) -> const u8[:] {
    let item = s.instances[id];
    let m = s.materials[item.material];
    let p = s.shader_programs[s.shader_bindings[m.shader_id].program];
    if m.normal_texture >= 0 || m.alpha_mask || m.alpha_blend || m.transmission != 0 || m.occlusion_texture >= 0 ||
       m.thickness >= 0 || custom_specular(m) || diffusion_enabled(m) || m.anisotropy > 0 || m.sheen_color != float3_0 || has_layer_maps(m) || m.metallic_roughness_texture >= 0 || m.emission_texture >= 0 ||
       m.texture >= 0 || s.meshes[item.mesh].has_color {
        return "Godot graph needs opaque factors and explicit Image nodes without vertex colors";
    }
    out.append("shader_type spatial;\nrender_mode cull_disabled;\n\n");
    out.append("// Preview: 1 color, 2 emission, 3 world normal, 4 local position, 5 local normal.\n");
    out.append("uniform int gs_preview : hint_range(0,5) = 0;\n");
    format(meta,"{\"node\":",node,",\"instance\":",id,",\"mesh\":",mesh,",\"material\":",item.material,
           ",\"source\":\".node-",node,".gdshader\",\"margin\":",stage.margin,",\"uniforms\":[");
    uniforms(out,meta,s,m.shader_id,"surface");
    if stage.binding >= 0 { uniforms(out,meta,s,stage.binding,"vertex"); }
    meta.append("],\"textures\":[");
    var images: i32[..shader::MAX_NODES] = [];
    for &n in s.shader_operations[p.start..p.start+p.size] {
        if n.op != shader::Op.Image { continue; }
        var seen = false;
        for index in images { if index == n.index { seen = true; break; } }
        if seen { continue; }
        match s.textures[n.index] {
            Image _ => {},
            Procedural _ => { return shader::issue(n.source,"procedural Image needs shader::bake or an image texture"); },
        }
        if images.len > 0 { meta.push(','); }
        images.push(n.index);
        used[n.index] = true;
        format(meta,"{\"name\":\"gs_map_",n.index,"\",\"index\":",n.index,",\"file\":\".tex-",n.index,".png\",\"transfer\":\"linear\"}");
        format(out,"uniform sampler2D gs_map_",n.index," : filter_linear, repeat_enable;\n");
    }
    meta.append("]}");
    out.append("varying vec3 gs_local;\nvarying vec3 gs_direction;\nvarying vec3 gs_world_normal;\n\n");
    out.append("vec3 gs_unit(vec3 v) { float m = max(abs(v.x),max(abs(v.y),abs(v.z))); return m == 0.0 ? vec3(0.0) : normalize(v/m); }\n");
    out.append("vec3 gs_encode(vec3 c) {\n    return mix(12.92*c,1.055*pow(max(c,vec3(0.0)),vec3(1.0/2.4))-0.055,step(vec3(0.0031308),c));\n}\n\n");
    vertex_code(out,s,stage.binding);
    fragment_code(out,s,m,p);
    ""
}

struct Part { node: i64, start: i64, end: i64 }

// Finish validating and encoding every part before replacing any output.
// Publish the JSON manifest last so newly added bundles are discoverable.
fn save(s: const Scene&, prefix: const u8[:], stages: const Vertex[:] = []) -> const u8[:] {
    if prefix.len == 0 { return "missing Godot bundle prefix"; }
    let scene = validate(s);
    if scene.len > 0 { return scene; }
    var by_instance: Vertex[>..] = [];
    by_instance.resize(s.instances.len,Vertex { -1,-1,0 });
    for stage in stages {
        let i = stage.instance_id;
        if i < 0 || i >= by_instance.len || by_instance[i].binding >= 0 { return "invalid or duplicate Godot vertex instance"; }
        if stage.binding < 0 || stage.binding >= s.shader_bindings.len ||
           s.shader_programs[s.shader_bindings[stage.binding].program].outputs.offset < 0 {
            return "invalid Godot vertex binding";
        }
        if !is_finite(stage.margin) || stage.margin < 0 { return "invalid vertex cull margin"; }
        if s.materials[s.instances[i].material].shader_id < 0 { return "vertex stage needs a surface program"; }
        by_instance[i] = stage;
    }
    var nodes: SceneNode[>..] = [];
    let structure = asset::node_table(s,nodes);
    if structure.len > 0 { return structure; }
    var model: u8[>..] = [];
    var costs = asset::ExportCosts {};
    costs.node_meshes.resize(nodes.len,-1);
    let portable = asset::encode_document(model,s,true,asset::TransformClip {},costs,asset::SkinData {},[],[],asset::Shapes {},true);
    if portable.len > 0 { return portable; }
    var meta: u8[>..] = [];
    var source: u8[>..] = [];
    var parts: Part[>..] = [];
    var used: bool[>..] = [];
    used.resize(s.textures.len,false);
    meta.append("{\"version\":1,\"target\":\"Godot 4 spatial\",\"up\":\"+Y\",\"handedness\":\"right\",");
    meta.append("\"vertex\":\"object meters\",\"surface\":\"world meters, view toward eye\",");
    meta.append("\"time\":\"seconds\",\"uv\":\"top left, repeat, bilinear\",\"color\":\"linear RGB\",\"bindings\":[");
    for &node,i in nodes {
        let id = node.instance_id;
        if id < 0 { continue; }
        let item = s.instances[id];
        if item.original >= 0 { return "reset variants before exporting a Godot shader"; }
        if s.materials[item.material].shader_id < 0 { continue; }
        if node.source_mesh >= 0 { return "Godot shader export needs an unsheared mesh"; }
        if parts.len > 0 { meta.push(','); }
        let start = source.len;
        let err = generate(source,meta,used,s,i,id,costs.node_meshes[i],by_instance[id]);
        if err.len > 0 { return err; }
        parts.push(Part { i,start,source.len });
    }
    if parts.len == 0 { return "no surface shaders to export"; }
    meta.append("]}\n");
    var table = [GradeStep { 0.0,0 };2048];
    grade_table(Curve.Linear,table);
    var pngs: u8[>..] = [];
    var maps: Part[>..] = [];
    for needed,id in used {
        if !needed { continue; }
        match s.textures[id] {
            Image img => {
                let pixels = image_pixels(s,id as i32);
                for texel in pixels[img.first..img.first+img.width*img.height] {
                    if max(texel.x,max(texel.y,texel.z)) > 1 { return "Godot image input exceeds linear PNG range"; }
                }
            },
            Procedural _ => { return "expected a Godot image texture"; },
        }
        let start = pngs.len;
        let err = asset::write_image(pngs,s,asset::ImageUse { id as i32,false },table);
        if err.len > 0 { return err; }
        maps.push(Part { id,start,pngs.len });
    }
    for file in maps {
        if !write_file_atomic(str(prefix,".tex-",file.node,".png"),pngs[file.start..file.end]) { return "unable to write Godot image"; }
    }
    for file in parts {
        if !write_file_atomic(str(prefix,".node-",file.node,".gdshader"),source[file.start..file.end]) { return "unable to write spatial shader"; }
    }
    if !write_file_atomic(str(prefix,".glb"),model) || !write_file_atomic(str(prefix,".shaders.json"),meta) {
        return "unable to write Godot model or shader manifest";
    }
    ""
}
