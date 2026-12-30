namespace asset;
import .cutscene;
import .asset_buffers;
import .asset_variants;

fn punctual_extension(node: json::Node?) -> json::Node? {
    json::member(json::member(node,"extensions"),"KHR_lights_punctual")
}

fn read_cameras(s: Scene&, root: json::Node&, required: bool) -> const u8[:] {
    let list = json::member(root,"cameras");
    if list && array_len(list) <= 0 { return "invalid glTF cameras array"; }
    var item = array_first(list);
    while item {
        let name,named = json::as_string(json::member(item,"name"));
        if (!named && json::member(item,"name")) || !events::valid_text(name) { return "invalid camera name"; }
        let kind,_ = json::as_string(json::member(item,"type"));
        let p = json::member(item,"perspective");
        let o = json::member(item,"orthographic");
        var lens = cutscene::Lens {};
        if kind == "perspective" && object(p) && !o {
            let ratio = json::member(p,"aspectRatio");
            let far = json::member(p,"zfar");
            lens = cutscene::Lens { scalar(json::member(p,"yfov"),-1),scalar(ratio,0),
                                    scalar(json::member(p,"znear"),-1),scalar(far,0) };
            if (ratio && lens.aspect <= 0) || (far && lens.far <= 0) { return "invalid glTF camera aspect or far plane"; }
        } else if kind == "orthographic" && object(o) && !p {
            lens = cutscene::Lens {
                near: scalar(json::member(o,"znear"),-1),far: scalar(json::member(o,"zfar"),-1),
                xmag: scalar(json::member(o,"xmag"),-1),ymag: scalar(json::member(o,"ymag"),-1),
            };
            if lens.xmag <= 0 || lens.ymag <= 0 { return "invalid glTF orthographic magnification"; }
        } else { return "invalid glTF camera projection"; }
        if !cutscene::valid(lens) { return "invalid glTF camera parameters"; }
        cutscene::add_lens(s,lens,name);
        item .= item.next;
    }
    let extension = punctual_extension(root);
    if !required && !extension { return ""; }
    let lights = json::member(extension,"lights");
    if array_len(lights) <= 0 { return "missing KHR_lights_punctual lights"; }
    s.require_punctual = required;
    var light = array_first(lights);
    while light {
        let name,named = json::as_string(json::member(light,"name"));
        if (!named && json::member(light,"name")) || !events::valid_text(name) { return "invalid glTF light name"; }
        let kind,_ = json::as_string(json::member(light,"type"));
        let spot = json::member(light,"spot");
        let range = json::member(light,"range");
        var lamp = cutscene::Lamp { cutscene::Kind.Point };
        if kind == "point" && !spot {}
        else if kind == "directional" && !spot && !range { lamp.kind = cutscene::Kind.Directional; }
        else if kind == "spot" && object(spot) {
            lamp.kind = cutscene::Kind.Spot;
            lamp.inner = scalar(json::member(spot,"innerConeAngle"),0);
            lamp.outer = scalar(json::member(spot,"outerConeAngle"),0.78539816);
        } else { return "invalid KHR_lights_punctual type, range or spot cone"; }
        var color: f32[3] = [1;3];
        if !numbers(json::member(light,"color"),color) { return "invalid glTF punctual light color"; }
        lamp.color = v(color[0],color[1],color[2]);
        lamp.intensity = scalar(json::member(light,"intensity"),1);
        lamp.range = scalar(range,0);
        if (range && lamp.range <= 0) || !cutscene::valid(lamp) { return "invalid KHR_lights_punctual parameters"; }
        cutscene::add_lamp(s,lamp,name);
        light .= light.next;
    }
    return "";
}

fn bind_optics(s: Scene&, owner: i64, data: json::Node?) -> const u8[:] {
    let id = integer(json::member(data,"camera"));
    let ext = punctual_extension(data);
    let lamp = integer(json::member(ext,"light"));
    if id < -1 || id >= s.cameras.len { return "glTF camera index out of bounds"; }
    if ext && (lamp < 0 || lamp >= s.punctual.len) { return "glTF punctual light index out of bounds"; }
    if owner >= 0 {
        s.nodes[owner].camera = id;
        s.nodes[owner].light = lamp;
    }
    return "";
}

fn write_optic_name(out: u8[>..]&, s: const Scene&, label: cutscene::Label) {
    if label.size == 0 { return; }
    out.append("\"name\":");
    json::format_string(out,cutscene::text(s,label));
    out.push(',');
}

// Both material variants and punctual lights share the document-level
// extensions object. Never emit two JSON keys with that name.
fn write_cameras(out: u8[>..]&, s: const Scene&) {
    if s.cameras.len > 0 {
        out.append(",\"cameras\":[");
        for lens,i in s.cameras {
            if i > 0 { out.push(','); }
            out.push('{');
            write_optic_name(out,s,lens.label);
            if lens.ymag > 0 {
                format(out,"\"type\":\"orthographic\",\"orthographic\":{\"xmag\":",lens.xmag,",\"ymag\":",lens.ymag);
            } else {
                format(out,"\"type\":\"perspective\",\"perspective\":{\"yfov\":",lens.yfov);
                if lens.aspect > 0 { format(out,",\"aspectRatio\":",lens.aspect); }
            }
            format(out,",\"znear\":",lens.near);
            if lens.far > 0 { format(out,",\"zfar\":",lens.far); }
            out.append("}}");
        }
        out.push(']');
    }
    if s.variant_names.len == 0 && s.punctual.len == 0 { return; }
    if s.require_punctual { out.append(",\"extensionsRequired\":[\"KHR_lights_punctual\"]"); }
    out.append(",\"extensions\":{");
    write_variant_names(out,s);
    if s.punctual.len > 0 {
        if s.variant_names.len > 0 { out.push(','); }
        out.append("\"KHR_lights_punctual\":{\"lights\":[");
        for l,i in s.punctual {
            if i > 0 { out.push(','); }
            out.push('{');
            write_optic_name(out,s,l.label);
            let name = match l.kind {
                Point => "point", Spot => "spot", Directional => "directional",
            };
            format(out,"\"type\":\"",name,"\",\"intensity\":",l.intensity,
                   ",\"color\":[",l.color.x,",",l.color.y,",",l.color.z,"]");
            if l.range > 0 { format(out,",\"range\":",l.range); }
            if l.kind == cutscene::Kind.Spot {
                let outer: f64 = l.outer;
                format(out,",\"spot\":{\"innerConeAngle\":",l.inner,",\"outerConeAngle\":",min(outer,PI*0.5),"}");
            }
            out.push('}');
        }
        out.append("]}");
    }
    out.push('}');
}
