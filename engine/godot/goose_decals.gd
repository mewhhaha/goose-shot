## Runtime adapter for Goose Shot 1.0 decal bundles. Load the GLB and
## JSON together. Artwork is linear RGB in a single non-mipmapped atlas.
extends Node3D

const Surface = preload("goose_decals.gdshader")
const MAX_MARKS := 8
const STRIDE := 12
var targets: Dictionary = {}
var materials: Dictionary = {}
var _slots: Dictionary = {}
var _scene: Node3D
var _sheet: ImageTexture
var _rects: Dictionary = {}

static func _number(x: Variant) -> bool:
    return typeof(x) in [TYPE_FLOAT, TYPE_INT] and is_finite(float(x)) and absf(float(x)) <= 3.4028235e38

static func _unit(x: Variant) -> bool:
    return _number(x) and x >= 0 and x <= 1

static func _integer(x: Variant, low: int = 0) -> bool:
    return _number(x) and x >= low and x <= 2147483647 and floor(x) == x

static func _vector(x: Variant, count: int = 3) -> bool:
    return x is Array and x.size() == count and x.all(_number)

static func _v(a: Array) -> Vector3:
    return Vector3(a[0], a[1], a[2])

static func _four(v: Vector3, w: float) -> Vector4:
    return Vector4(v.x, v.y, v.z, w)

static func _axis(v: Vector3) -> Vector3:
    var h := maxf(absf(v.x), maxf(absf(v.y), absf(v.z)))
    return (v/h).normalized() if h > 0 else Vector3.ZERO

static func _atlas(images: Array, rects: Dictionary, alpha: Dictionary) -> ImageTexture:
    var height := 1
    var width := 1
    rects[-1] = Vector4(0, 0, 1, 1)
    for it in images:
        if not it is Dictionary or not _integer(it.get("id")) or rects.has(int(it.id)) or \
                not _integer(it.get("width"), 1) or not _integer(it.get("height"), 1) or not it.get("png") is String:
            return null
        rects[int(it.id)] = Vector4(0, height, it.width, it.height)
        height += int(it.height)
        width = maxi(width, int(it.width))
        if height > 8192 or width > 8192 or width*height > 16777216:
            return null
    var sheet := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
    sheet.set_pixel(0, 0, Color.WHITE)
    for it in images:
        var image := Image.new()
        if image.load_png_from_buffer(Marshalls.base64_to_raw(it.png)) != OK or \
                image.get_width() != it.width or image.get_height() != it.height:
            return null
        if image.get_format() == Image.FORMAT_RGBA8:
            alpha[int(it.id)] = true
        image.convert(Image.FORMAT_RGBA8)
        sheet.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), Vector2i(0, int(rects[int(it.id)].y)))
    return ImageTexture.create_from_image(sheet)

static func _map(rects: Dictionary, x: Variant) -> bool:
    return _integer(x, -1) and rects.has(int(x))

static func _paint(a: Variant, rects: Dictionary) -> bool:
    if not a is Dictionary or not _vector(a.get("color")) or not _vector(a.get("emission")) or \
            not _map(rects, a.get("color_map")) or not _unit(a.get("roughness")) or not _unit(a.get("metallic")):
        return false
    return _v(a.color).abs() == _v(a.color) and _v(a.emission).abs() == _v(a.emission)

static func _pack(p: Variant, rects: Dictionary, data: PackedVector4Array, k: int) -> bool:
    if not p is Dictionary or not _integer(p.get("id")) or not _integer(p.get("order"), -2147483648) or \
            not _vector(p.get("center")) or not _vector(p.get("outward")) or not _vector(p.get("up")) or \
            not _vector(p.get("size"), 2) or minf(p.size[0], p.size[1]) <= 0 or not _unit(p.get("opacity")) or \
            not _unit(p.get("edge")) or p.edge > 0.5 or not _number(p.get("cutoff_deg")) or \
            p.cutoff_deg < 0 or p.cutoff_deg > 90 or not _number(p.get("behind")) or not _number(p.get("ahead")) or \
            minf(p.ahead, p.behind) < 0 or p.ahead+p.behind <= 0 or not _map(rects, p.get("mask")) or \
            not _integer(p.get("channel")) or p.channel > 3 or not _paint(p.get("paint"), rects):
        return false
    var a: Dictionary = p.paint
    for key in ["color_mix", "roughness_mix", "metallic_mix", "emission_mix", "normal_mix"]:
        if not _unit(a.get(key)):
            return false
    var axis := _axis(_v(p.outward))
    var right := _axis(_v(p.up)).cross(axis)
    if right.length_squared() <= 1e-10 or not _vector(a.get("normal")) or a.normal[2] <= 0 or not _map(rects, a.get("normal_map")):
        return false
    var extent := Vector4(p.size[0], p.size[1], p.behind, p.ahead)
    if minf(extent.x, extent.y) <= 0 or extent.z + extent.w <= 0 or _v(a.normal).z <= 0:
        return false
    data[k] = _four(_v(p.center), p.opacity)
    data[k+1] = _four(axis, cos(deg_to_rad(p.cutoff_deg)))
    data[k+2] = _four(right.normalized(), p.edge)
    data[k+3] = extent
    data[k+4] = _four(_v(a.color), a.color_mix)
    data[k+5] = Vector4(a.roughness, a.roughness_mix, a.metallic, a.metallic_mix)
    data[k+6] = _four(_v(a.emission), a.emission_mix)
    data[k+7] = _four(_axis(_v(a.normal)), a.normal_mix)
    data[k+8] = rects[int(p.mask)]
    data[k+9] = rects[int(a.color_map)]
    data[k+10] = Vector4.ZERO if a.normal_map == -1 else rects[int(a.normal_map)]
    var channel := Vector4.ZERO
    channel[int(p.channel)] = 1.0
    data[k+11] = channel
    return true

static func _bind(entry: Dictionary, sheet: Texture2D, rects: Dictionary, alpha: Dictionary, slots: Dictionary) -> ShaderMaterial:
    if not _paint(entry.get("base"), rects) or not _map(rects, entry.base.get("orm_map")) or \
            not _map(rects, entry.base.get("emission_map")) or not entry.get("stack") is Array or \
            entry.stack.is_empty() or entry.stack.size() > MAX_MARKS:
        return null
    var data := PackedVector4Array()
    data.resize(STRIDE*MAX_MARKS)
    for i in entry.stack.size():
        var p = entry.stack[i]
        if not _pack(p, rects, data, i*STRIDE) or slots.has(int(p.id)):
            return null
        if p.mask >= 0 and p.channel == 3 and not alpha.has(int(p.mask)):
            return null
        if i > 0:
            var prev: Dictionary = entry.stack[i-1]
            if p.order < prev.order or (p.order == prev.order and p.id < prev.id):
                return null
        slots[int(p.id)] = i*STRIDE
    var mat := ShaderMaterial.new()
    mat.shader = Surface
    mat.set_shader_parameter("gs_sheet", sheet)
    mat.set_shader_parameter("gs_color", _v(entry.base.color))
    mat.set_shader_parameter("gs_emission", _v(entry.base.emission))
    mat.set_shader_parameter("gs_finish", Vector2(entry.base.roughness, entry.base.metallic))
    for channel in ["color", "emission", "orm"]:
        mat.set_shader_parameter("gs_"+channel+"_rect", rects[int(entry.base[channel+"_map"])])
    mat.set_shader_parameter("gs_marks", data)
    mat.set_shader_parameter("gs_count", entry.stack.size())
    return mat

func load_bundle(prefix: String) -> String:
    var d = JSON.parse_string(FileAccess.get_file_as_string(prefix + ".decals.json"))
    if not d is Dictionary or d.get("format") != "goose-shot.decals" or d.get("version") != 1 or \
            d.get("space") != "instance-local" or d.get("transfer") != "linear" or d.get("uv") != "top-left, clamp" or \
            not d.get("images") is Array or not d.get("receivers") is Array or d.receivers.is_empty():
        return "Invalid Goose Shot decal manifest."
    var rects := {}
    var alpha := {}
    var sheet := _atlas(d.images, rects, alpha)
    if not sheet:
        return "Invalid or oversized decal images."
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file(prefix + ".glb", state) != OK:
        return "Unable to load decal GLB."
    var scene := doc.generate_scene(state, 60, false, false) as Node3D
    if not scene:
        return "Unable to instantiate decal GLB."
    var nodes := state.get_nodes()
    var found := {}
    var overrides := {}
    var indices := {}
    var bound := {}
    for entry in d.receivers:
        if not entry is Dictionary or not _integer(entry.get("instance")) or not _integer(entry.get("node")) or \
                not _integer(entry.get("mesh")) or not _integer(entry.get("material")) or \
                entry.node >= nodes.size() or bound.has(int(entry.node)) or found.has(int(entry.instance)):
            scene.free()
            return "Invalid or duplicate decal receiver."
        if entry.get("unsupported_godot") != "":
            scene.free()
            return "Unsupported receiver feature: " + str(entry.get("unsupported_godot"))
        var id := int(entry.node)
        var receiver := int(entry.instance)
        var path: NodePath = nodes[id].get_scene_node_path(state)
        var target := scene.get_node_or_null(path) as MeshInstance3D
        if not target or not target.mesh or target.mesh.get_surface_count() != 1 or \
                state.json.nodes[id].get("mesh") != entry.mesh or \
                state.json.meshes[int(entry.mesh)].primitives[0].get("material") != entry.material:
            scene.free()
            return "Decal receiver does not match model."
        var slots := {}
        var mat := _bind(entry, sheet, rects, alpha, slots)
        if not mat:
            scene.free()
            return "Invalid decal data or more than eight marks on a receiver."
        target.material_override = mat
        bound[id] = true
        found[receiver] = target
        overrides[receiver] = mat
        indices[receiver] = slots
    if is_instance_valid(_scene):
        _scene.free()
    _scene = scene
    _rects = rects
    _sheet = sheet
    targets = found
    materials = overrides
    _slots = indices
    add_child(_scene)
    return ""

## Live edits change only this target's uniforms. An opacity of zero
## temporarily hides a mark while retaining its layer order.
func update_mark(receiver: int, id: int, center: Vector3, opacity: float) -> bool:
    if not _slots.has(receiver) or not _slots[receiver].has(id) or not _unit(opacity) or not center.is_finite():
        return false
    var mat: ShaderMaterial = materials[receiver]
    var data: PackedVector4Array = mat.get_shader_parameter("gs_marks")
    data[_slots[receiver][id]] = _four(center, opacity)
    mat.set_shader_parameter("gs_marks", data)
    return true


## Swap a sponsor mark or its mask. An image ID can be shared by
## multiple projectors. All references see the same replacement.
func replace_image(index: int, artwork: Image, source_srgb: bool = true) -> bool:
    if index < 0 or not _rects.has(index) or artwork == null or artwork.is_compressed():
        return false
    var rect: Vector4 = _rects[index]
    if artwork.get_width() != rect.z or artwork.get_height() != rect.w:
        return false
    var copy := artwork.duplicate() as Image
    copy.clear_mipmaps()
    copy.convert(Image.FORMAT_RGBA8)
    if source_srgb:
        copy.srgb_to_linear()
    var sheet := _sheet.get_image()
    sheet.blit_rect(copy, Rect2i(Vector2i.ZERO, copy.get_size()), Vector2i(int(rect.x),int(rect.y)))
    _sheet.update(sheet)
    return true
