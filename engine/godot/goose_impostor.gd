extends RefCounted
## One loaded atlas can serve many cards. Attach each card to the node
## whose local coordinates match the source meshes, then call update()
## when the camera or the node moves. See docs/impostors.md.

var meta := {}
var textures: Array[Texture2D] = []
var shader: Shader
var pivot := Vector3.ZERO
var span := 0.0
var texture_bytes := 0
var _axes: Array[Basis] = []
var _rects := PackedVector4Array()
var _distances := PackedFloat32Array()

static func _vector(a, size: int) -> bool:
    if not a is Array or a.size() != size:
        return false
    for v in a:
        if typeof(v) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(v) or abs(v) > 3.4e38:
            return false
    return true

static func _vec(a) -> Vector3:
    return Vector3(a[0], a[1], a[2])

static func _integer(a) -> bool:
    return typeof(a) in [TYPE_INT, TYPE_FLOAT] and is_finite(a) and floor(a) == a

# Reject files larger than the declared allocation before PNG decoding.
static func _matches_header(path: String, size: Vector2i) -> bool:
    var file := FileAccess.open(path,FileAccess.READ)
    if not file or file.get_length() < 33:
        return false
    file.big_endian = true
    if file.get_buffer(8).hex_encode() != "89504e470d0a1a0a" or file.get_32() != 13 or file.get_buffer(4).get_string_from_ascii() != "IHDR":
        return false
    return file.get_32() == size.x and file.get_32() == size.y and file.get_8() == 8 and file.get_8() == 6

func load_atlas(path: String, budget: int = 268435456) -> String:
    if not FileAccess.file_exists(path):
        return "missing impostor metadata"
    var data = JSON.parse_string(FileAccess.get_file_as_string(path))
    if not data is Dictionary or data.get("version") != 1 or data.get("kind") not in ["ring", "octahedral"]:
        return "unsupported impostor version or kind"
    if data.get("origin") != "top-left" or data.get("alpha") != "straight" or data.get("color_space") != "srgb":
        return "unsupported color, coverage or origin"
    if not _vector(data.get("size"), 2) or not _vector(data.get("pivot"), 3) or not _vector(data.get("pivot_px"), 2):
        return "invalid impostor dimensions or pivot"
    for side in data.size:
        if not _integer(side) or side < 1 or side > 8192:
            return "invalid impostor texture size"
    var size := Vector2i(data.size[0], data.size[1])
    if not _vector([data.get("span")], 1) or data.span <= 0 or not data.get("views") is Array or data.views.is_empty():
        return "invalid impostor span or empty views"
    var layers := ["image"]
    var oct: bool = data.kind == "octahedral"
    if not _vector(data.get("up"), 3) or not is_equal_approx(_vec(data.up).length_squared(),1.0):
        return "invalid impostor up axis"
    if oct:
        if not _vec(data.up).is_equal_approx(Vector3.UP):
            return "octahedral impostors require Y up"
        if not _integer(data.get("grid")) or data.grid < 3 or data.grid > 65 or int(data.grid) % 2 == 0:
            return "invalid octahedral grid"
        if data.views.size() != data.grid * data.grid or typeof(data.get("hemisphere")) != TYPE_BOOL:
            return "octahedral view count mismatch"
        if data.get("lighting") != "albedo" or data.get("normal_encoding") != "object-xyz-unorm8" or data.get("depth_encoding") != "axial-rg16be" or data.get("depth_units") != "scene":
            return "unsupported normal or depth encoding"
        if not _vector([data.get("depth_min"), data.get("depth_max")], 2) or data.depth_min < 0 or data.depth_max <= data.depth_min:
            return "invalid depth range"
        if not _vector(data.get("bounds"),3) or data.bounds[0] > 0 or data.bounds[1] < 0 or data.bounds[2] < 0:
            return "invalid prop bounds"
        layers.append_array(["normal", "depth"])
    else:
        if data.get("lighting") not in ["fixed", "albedo"] or not _vector([data.get("step_degrees")], 1):
            return "unsupported ring lighting or interval"
        if data.views.size() > 512 or abs(abs(data.step_degrees)*data.views.size()-360.0) > 0.001:
            return "ring must cover one turn"
    var required := size.x*size.y*4*layers.size()
    if required > budget or (oct and required != data.get("texture_bytes")):
        return "impostor texture budget or byte count mismatch"
    for key in ["padding","extrude"]:
        if not _integer(data.get(key)) or data[key] < 0 or data[key] > 8192:
            return "invalid tile padding or extrusion"
    var border := int(data.padding+data.extrude)
    var anchor := _vec(data.pivot)
    var axes: Array[Basis] = []
    var rects := PackedVector4Array()
    var distances := PackedFloat32Array()
    var tile := 0
    for sample in data.views:
        if not sample is Dictionary or not _vector(sample.get("rect"), 4):
            return "missing view rectangle"
        for component in sample.rect:
            if not _integer(component) or component < 0 or component > 8192:
                return "non-integral view rectangle"
        var r := Rect2i(sample.rect[0], sample.rect[1], sample.rect[2], sample.rect[3])
        if not Rect2i(Vector2i.ZERO, size).encloses(r) or r.size.x != r.size.y or r.size.x < 1:
            return "view rectangle outside image"
        if tile > 0 and r.size.x != tile:
            return "inconsistent tile sizes"
        tile = r.size.x
        var stride := tile+2*border
        var columns := size.x/stride
        var index := rects.size()
        if columns < 1 or size.x%stride != 0 or size.y%stride != 0 or (oct and columns != int(data.grid)):
            return "invalid impostor grid dimensions"
        if r.position != Vector2i(index%columns,index/columns)*stride+Vector2i.ONE*border:
            return "misplaced impostor tile"
        for key in ["right", "up", "forward", "eye", "direction"]:
            if not _vector(sample.get(key), 3):
                return "incomplete camera basis"
        var basis := Basis(_vec(sample.right), _vec(sample.up), _vec(sample.direction))
        if not basis.is_finite() or not (basis.transposed()*basis).is_equal_approx(Basis.IDENTITY) or basis.determinant() < 0.0 or (_vec(sample.forward)+basis.z).length() > 0.0001:
            return "invalid camera basis"
        var delta := _vec(sample.eye)-anchor
        var distance := delta.dot(basis.z)
        if not is_finite(distance) or distance <= 0 or (oct and (distance < data.depth_min or distance > data.depth_max)):
            return "invalid camera distance"
        var offset := Vector2(-delta.dot(basis.x),delta.dot(basis.y)) / float(data.span)
        var projected := (offset+Vector2.ONE*0.5)*tile
        var expected := Vector2(data.pivot_px[0],data.pivot_px[1])
        if not projected.is_finite() or projected.distance_to(expected) > 0.02:
            return "inconsistent camera pivot"
        if oct and not expected.is_equal_approx(Vector2.ONE*tile*0.5):
            return "octahedral views need a centered pivot"
        if not oct:
            if basis.y.distance_to(_vec(data.up)) > 0.001:
                return "misaligned ring up axis"
            if index > 0 and basis.z.distance_to(axes[0].z.rotated(axes[0].y,deg_to_rad(data.step_degrees*index))) > 0.001:
                return "misordered ring cameras"
        axes.append(basis)
        rects.append(Vector4(r.position.x, r.position.y, tile, tile))
        distances.append(distance)
    for component in data.pivot_px:
        if component < 0 or component > tile:
            return "impostor pivot outside tile"
    var seen := {}
    var images: Array[Texture2D] = []
    for key in layers:
        var name = data.get(key)
        if not name is String or name.is_empty() or name != name.get_file() or name.get_extension().to_lower() != "png":
            return "expected sibling impostor PNG"
        if seen.has(name):
            return "duplicate impostor PNG"
        seen[name] = true
        var file := path.get_base_dir().path_join(name)
        if not FileAccess.file_exists(file):
            return "missing impostor PNG"
        if not _matches_header(file,size):
            return "impostor PNG header mismatch"
        var image := Image.load_from_file(file)
        if image == null or image.get_size() != size or image.get_format() != Image.FORMAT_RGBA8:
            return "impostor PNG dimensions or format mismatch"
        images.append(ImageTexture.create_from_image(image))
    var file: String = get_script().resource_path.get_base_dir().path_join("goose_impostor.gdshader")
    if not FileAccess.file_exists(file):
        return "missing impostor shader"
    shader = Shader.new()
    shader.code = FileAccess.get_file_as_string(file)
    meta = data
    textures = images
    pivot = anchor
    span = data.span
    texture_bytes = required
    _axes = axes
    _rects = rects
    _distances = distances
    return ""

func make_card() -> MeshInstance3D:
    if meta.is_empty():
        return null
    var surface := QuadMesh.new()
    surface.size = Vector2.ONE*span
    var offset := Vector2(meta.pivot_px[0], meta.pivot_px[1]) / _rects[0].z
    surface.center_offset = Vector3(0.5-offset.x, offset.y-0.5, 0)*span
    var material := ShaderMaterial.new()
    material.shader = shader
    material.set_shader_parameter("color_map", textures[0])
    material.set_shader_parameter("relight", meta.lighting != "fixed")
    material.set_shader_parameter("use_depth", meta.kind == "octahedral")
    material.set_shader_parameter("span", span)
    material.set_shader_parameter("pivot_uv", offset)
    if meta.kind == "octahedral":
        material.set_shader_parameter("bounds", _vec(meta.bounds))
        material.set_shader_parameter("normal_map", textures[1])
        material.set_shader_parameter("depth_map", textures[2])
        material.set_shader_parameter("depth_range", Vector2(meta.depth_min, meta.depth_max))
    var card := MeshInstance3D.new()
    card.mesh = surface
    card.position = pivot
    card.material_override = material
    card.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    return card

static func oct_uv(direction: Vector3, hemi: bool) -> Vector2:
    var d := direction
    if hemi and d.y < 0:
        d.y = 0
        if d == Vector3.ZERO:
            d = Vector3.BACK
    var v: Vector2 = Vector2(d.x, d.z)/(abs(d.x)+abs(d.y)+abs(d.z))
    if hemi:
        v = Vector2(v.x+v.y, v.y-v.x)
    elif d.y < 0:
        v = Vector2((1-abs(v.y))*(-1 if v.x < 0 else 1), (1-abs(v.x))*(-1 if v.y < 0 else 1))
    return (v*0.5+Vector2.ONE*0.5).clamp(Vector2.ZERO, Vector2.ONE)

# Entries are (tile index, weight). An endpoint is present on both sides
# of each folded edge. Clamping keeps the edge sample in the final cell.
func select(direction: Vector3) -> Array:
    if not direction.is_finite() or direction.is_zero_approx() or meta.is_empty():
        return []
    var d := direction.normalized()
    if meta.kind == "ring":
        var axis := _axes[0]
        if _axes.size() == 1 or abs(d.dot(axis.y)) > 0.999999:
            return [Vector2(0,1)]
        var a := rad_to_deg(atan2(d.dot(axis.x), d.dot(axis.z)))
        var t := fposmod(a / float(meta.step_degrees), float(_axes.size()))
        var first := floori(t) % _axes.size()
        return [Vector2(first, 1-fposmod(t, 1)), Vector2((first+1)%_axes.size(), fposmod(t,1))]
    var n := int(meta.grid)
    var uv := oct_uv(d, meta.hemisphere)*(n-1)
    var cell := Vector2i(uv).min(Vector2i(n-2,n-2))
    var f := uv-Vector2(cell)
    var base := cell.y*n+cell.x
    return [Vector2(base,(1-f.x)*(1-f.y)),Vector2(base+1,f.x*(1-f.y)),
            Vector2(base+n,(1-f.x)*f.y),Vector2(base+n+1,f.x*f.y)]

# Use a sibling mesh for a hard distance switch. A zero distance keeps
# the card visible at every range. Both siblings share the group pivot.
func update(card: MeshInstance3D, camera: Camera3D, mesh: Node3D = null, switch_distance: float = 0) -> String:
    if card == null or camera == null or meta.is_empty() or not card.get_parent() is Node3D:
        return "attach a card to its prop root first"
    if not camera.is_inside_tree() or not card.is_inside_tree() or not card.material_override is ShaderMaterial or card.material_override.shader != shader:
        return "card and camera must be active and use this impostor atlas"
    if not is_finite(switch_distance) or switch_distance < 0:
        return "invalid impostor switch distance"
    var model: Transform3D = card.get_parent().global_transform
    if not model.is_finite() or abs(model.basis.determinant()) < 1e-10:
        return "singular prop transform"
    var to_camera := camera.global_position - model*pivot
    if not to_camera.is_finite():
        return "invalid camera displacement"
    if mesh != null and to_camera.length() < switch_distance:
        card.visible = false
        mesh.visible = true
        return ""
    if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
        to_camera = camera.global_basis.z
    var d := (model.basis.inverse()*to_camera).normalized()
    var chosen := select(d)
    if chosen.is_empty():
        return "invalid view direction"
    if mesh != null:
        # A hemisphere has no underside depth. Grazing source views
        # cannot reconstruct a ray coming from below the horizon.
        var below: bool = meta.kind == "octahedral" and meta.hemisphere and d.y < -0.00001
        card.visible = not below
        mesh.visible = below
        if below:
            return ""
    var up := _axes[0].y if meta.kind == "ring" else Vector3.UP
    if abs(up.dot(d)) > 0.99999:
        up = Vector3.FORWARD if d.y > 0 else Vector3.BACK
        if abs(up.dot(d)) > 0.99999:
            up = Vector3.UP
    var right := up.cross(d).normalized()
    var facing := Basis(right, d.cross(right), d)
    card.transform = Transform3D(facing, pivot)
    var material: ShaderMaterial = card.material_override
    material.set_shader_parameter("facing", facing)
    material.set_shader_parameter("normal_to_world", model.basis.inverse().transposed())
    var weights := Vector4.ZERO
    var rects := PackedVector4Array()
    var basis_x := PackedVector3Array()
    var basis_y := PackedVector3Array()
    var basis_z := PackedVector4Array()
    for i in 4:
        var index := int(chosen[i].x) if i < chosen.size() else 0
        if i < chosen.size():
            weights[i] = chosen[i].y
        rects.append(_rects[index])
        basis_x.append(_axes[index].x)
        basis_y.append(_axes[index].y)
        var z := _axes[index].z
        basis_z.append(Vector4(z.x,z.y,z.z,_distances[index]))
    material.set_shader_parameter("weights", weights)
    material.set_shader_parameter("rects", rects)
    material.set_shader_parameter("source_right", basis_x)
    material.set_shader_parameter("source_up", basis_y)
    material.set_shader_parameter("source_eye", basis_z)
    return ""
