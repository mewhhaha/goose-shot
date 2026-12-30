namespace garment;
import .garment;
import .weights;

enum Space { PanelUV, Surface }
struct DetailPin { pin: rig::SurfacePin, rest: Transform, local: float3 }
root struct Detail {
    signature: u64 = 0,
    pins: DetailPin[>..] = [],
    positions: float3[>..] = [],
    normals: float3[>..] = [],
    uvs: float2[>..] = [],
    uvs1: float2[>..] = [],
    colors: float4[>..] = [],
    faces: int3[>..] = [],
}

// UV projection keeps matching corners on their own panels even in the
// presence of coincident seams. Use Surface for different texture charts.
fn bind_detail(out: Detail&, s: const State&, detail: const Mesh&,
               space: Space = Space.PanelUV, max_distance: f32 = 0.03) -> Report {
    if s.tick < 0 || !is_finite(max_distance) || max_distance < 0 ||
       detail.positions.len == 0 || detail.faces.len == 0 ||
       asset::check_mesh(detail,asset::whole_mesh(detail)).len > 0 { return Report { Status.BadDetail }; }
    var rest = Mesh {};
    if !coarse(rest,s,true) { return Report { Status.BadMesh }; }
    var projected = Mesh {};
    for p,i in rest.positions {
        let uv = rest.uvs[i];
        projected.positions.push(if space == Space.PanelUV { v(uv.x,uv.y,0) } else { p });
    }
    var facets: Facet[>..] = [];
    projected.faces.append(rest.faces);
    for f,i in projected.faces {
        let a = projected.positions[f.x];
        let normal = cross(projected.positions[f.y]-a,projected.positions[f.z]-a);
        if !mesh_positive(length_sq(normal)) { return Report { Status.BadDetail,-1,i }; }
        facets.push(Facet { f,0,i as i32,float3_0 });
    }
    var tree = Tree {};
    layer::build(tree,projected.positions[..],projected.faces[..]);
    var pins: DetailPin[>..] = [];
    for p,i in detail.positions {
        let uv = detail.uvs[i];
        let query = if space == Space.PanelUV { v(uv.x,uv.y,0) } else { p };
        let found = weights::nearest(projected,tree,facets[..],1,rig::pin_vector(query));
        if found.face < 0 || (space == Space.PanelUV && found.squared > 1e-10) {
            return Report { Status.BadDetail,i,found.face };
        }
        let w = found.bary;
        let pin = rig::SurfacePin { found.face,v(w.x as f32,w.y as f32,w.z as f32) };
        let frame,ok = rig::sample_pin(rest,pin);
        if !ok || distance(frame.translation,p) > max_distance { return Report { Status.BadDetail,i,found.face }; }
        let offset = rotate(conjugate(frame.rotation),p-frame.translation);
        pins.push(DetailPin { pin,frame,offset });
    }
    out.signature = s.signature;
    out.pins.clear();
    out.pins.append(pins);
    out.positions.clear();
    out.positions.append(detail.positions);
    out.normals.clear();
    out.normals.append(detail.normals);
    out.uvs.clear();
    out.uvs.append(detail.uvs);
    out.uvs1.clear();
    out.colors.clear();
    out.uvs1.append(detail.uvs1);
    out.colors.append(detail.colors);
    out.faces.clear();
    out.faces.append(detail.faces);
    Report {}
}

fn restore(out: Mesh&, detail: const Detail&) -> bool {
    if detail.pins.len == 0 { return false; }
    out.positions.clear();
    out.positions.append(detail.positions);
    out.normals.clear();
    out.normals.append(detail.normals);
    out.uvs.clear();
    out.uvs.append(detail.uvs);
    out.uvs1.clear();
    out.colors.clear();
    out.uvs1.append(detail.uvs1);
    out.colors.append(detail.colors);
    out.faces.clear();
    out.faces.append(detail.faces);
    true
}

// Apply the local frame change, or its inverse for an edited posed mesh.
fn remap(out: Mesh&, s: const State&, detail: const Detail&, edits: const float3[:]) -> Report {
    if s.tick < 0 || s.signature != detail.signature || detail.pins.len == 0 {
        return Report { Status.BadDetail };
    }
    var posed = Mesh {};
    if !surface(posed,s) { return Report { Status.BadMesh }; }
    var points: float3[>..] = [];
    for &p,i in detail.pins {
        let frame,ok = rig::sample_pin(posed,p.pin);
        if !ok { return Report { Status.BadDetail,i,p.pin.face }; }
        var point = detail.positions[i];
        if edits.len > 0 {
            let local = rotate(conjugate(frame.rotation),edits[i]-frame.translation);
            point = p.rest.translation+rotate(p.rest.rotation,local);
        } else if frame != p.rest {
            point = frame.translation+rotate(frame.rotation,p.local);
        }
        if !mesh_finite(point) { return Report { Status.BadDetail,i,p.pin.face }; }
        points.push(point);
    }
    if !restore(out,detail) { return Report { Status.BadDetail }; }
    for p,i in points { out.positions[i] = p; }
    recompute_normals(out);
    Report {}
}

fn drape(out: Mesh&, s: const State&, detail: const Detail&) -> Report {
    remap(out,s,detail,[])
}

fn unpose(out: Mesh&, s: const State&, detail: const Detail&, edited: const Mesh&) -> Report {
    if edited.faces != detail.faces || edited.positions.len != detail.pins.len ||
       edited.colors != detail.colors || edited.uvs != detail.uvs || edited.uvs1 != detail.uvs1 { return Report { Status.BadDetail }; }
    remap(out,s,detail,edited.positions[..])
}
