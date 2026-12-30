// One shared clock for transform keys and selected material factors.
// Values are frame-major. Emission stores linear RGB with a zero W.
import .types;

enum MaterialProperty { BaseColor, Emission }
struct MaterialTarget { material: i64, property: MaterialProperty }
let EMPTY_FACTORS: MaterialTarget[0] = [];
let EMPTY_VALUES: float4[0] = [];
struct MaterialKeys {
    targets: const MaterialTarget[:] = EMPTY_FACTORS[..],
    values: const float4[:] = EMPTY_VALUES[..],
}

fn material_value(m: const Material&, property: MaterialProperty) -> float4 {
    let c = if property == MaterialProperty.Emission || m.unlit_base { m.emission } else { m.albedo };
    float4 { c.x,c.y,c.z,if property == MaterialProperty.Emission { 0.0 } else { m.alpha } }
}

fn append_material_pose(values: float4[>..]&, s: const Scene&, targets: const MaterialTarget[:]) -> const u8[:] {
    for target in targets {
        if target.material < 0 || target.material >= s.materials.len {
            return asset::factor_issue(target,"index out of range");
        }
        if target.property == MaterialProperty.Emission && s.materials[target.material].unlit_base {
            return asset::factor_issue(target,"unlit materials use base color");
        }
    }
    for target in targets { values.push(material_value(s.materials[target.material],target.property)); }
    ""
}

fn asset::factor_path(property: MaterialProperty) -> const u8[:] {
    if property == MaterialProperty.Emission { "/emissiveFactor" }
    else { "/pbrMetallicRoughness/baseColorFactor" }
}

// Diagnostics are bounded to one short message. The next factor issue
// replaces the borrowed text, like the existing missing-UV diagnostic.
var factor_message: u8[256] = [0;256];
fn asset::factor_issue(target: MaterialTarget, problem: const u8[:]) -> const u8[:] {
    return factor_diagnostic(str("material ",target.material,factor_path(target.property)," ",problem));
}

fn asset::factor_diagnostic(msg: const u8[:]) -> const u8[:] {
    let count = min(msg.len,factor_message.len);
    factor_message[..count].move_from(msg[..count]);
    factor_message[..count]
}

fn asset::factor_plan(s: const Scene&, frames: i64, keys: MaterialKeys,
                      strengths: f32[>..]&) -> const u8[:] {
    let stride = keys.targets.len;
    if stride == 0 && keys.values.len == 0 { return ""; }
    if stride == 0 || frames < 2 || keys.values.len%stride != 0 || keys.values.len/stride != frames {
        return "expected one material value per property and key time";
    }
    var seen: u8[>..] = [];
    seen.resize(s.materials.len,0);
    strengths.resize(s.materials.len,1);
    for target,i in keys.targets {
        let id = target.material;
        if id < 0 || id >= s.materials.len { return factor_issue(target,"index out of range"); }
        let base = target.property == MaterialProperty.BaseColor;
        let bit: u8 = if base { 1 } else { 2 };
        if (seen[id] & bit) != 0 { return factor_issue(target,"duplicate animation target"); }
        seen[id] = seen[id] | bit;
        let m .= s.materials[id];
        if m.unlit_base && !base { return factor_issue(target,"unlit materials use base color"); }
        if keys.values[i] != material_value(m,target.property) {
            return factor_issue(target,"first key must match the fallback material");
        }
        for f in frames {
            let v0 = keys.values[f*stride+i];
            if base {
                if !valid_color(v0) { return factor_issue(target,"key outside [0,1]"); }
            } else {
                if !is_finite(v0.x) || !is_finite(v0.y) || !is_finite(v0.z) ||
                   min(v0.x,min(v0.y,v0.z)) < 0 || v0.w != 0 {
                    return factor_issue(target,"expected finite nonnegative RGB and zero W");
                }
                // Encode all keys under one emissiveStrength. Changing
                // normalization between keys would distort interpolation.
                strengths[id] = max(strengths[id],max(v0.x,max(v0.y,v0.z)));
            }
        }
    }
    ""
}
