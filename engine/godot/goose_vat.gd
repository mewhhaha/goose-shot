extends RefCounted

# A single fixed-topology mesh with direct texture-backed playback.
# Constructing ArrayMesh here keeps VERTEX_ID in the original slot order.
const VAT_SHADER = preload("goose_vat.gdshader")

var model: MeshInstance3D
var material: ShaderMaterial
var ids: PackedInt32Array
var times: PackedFloat32Array
var position_image: Image
var normal_image: Image
var first := 0
var second := 0
var weight := 0.0


func _vec(data: PackedByteArray, offset: int) -> Vector3:
    return Vector3(data.decode_float(offset), data.decode_float(offset + 4), data.decode_float(offset + 8))


func _point(image: Image, index: int) -> Vector3:
    var width := image.get_width()
    var c := image.get_pixel(index % width, floori(float(index) / width))
    return Vector3(c.r, c.g, c.b)


func load_cache(path: String, max_side := 4096, max_bytes := 268435456) -> String:
    if max_side < 1 or max_side > 16384 or max_bytes < 64 or max_bytes > 536870912:
        return "Invalid vertex animation limits"
    var stream := FileAccess.open(path, FileAccess.READ)
    if not stream or stream.get_length() < 64 or stream.get_length() > max_bytes:
        return "Missing or oversized vertex animation"
    var data := stream.get_buffer(stream.get_length())
    if data.size() < 64 or data.slice(0, 8).get_string_from_ascii() != "GSVAT001":
        return "Unknown vertex animation header"
    var count := data.decode_u32(8)
    var triangles := data.decode_u32(12)
    var frames := data.decode_u32(16)
    var width := data.decode_u32(20)
    var height := data.decode_u32(24)
    var flags := data.decode_u32(28)
    var low := _vec(data, 32)
    var high := _vec(data, 44)
    var start := data.decode_u32(56)
    var total := data.decode_u32(60)
    if width < 1 or height < 1 or width > max_side or height > max_side or flags > 1:
        return "Incompatible vertex texture dimensions"
    if count < 3 or frames < 1 or triangles < 1 or count > width * height or frames > width * height:
        return "Invalid sample counts"
    if not low.is_finite() or not high.is_finite() or low.min(high) != low or not (high - low).is_finite():
        return "Invalid deformation bounds"
    var pixels := width * height * 16
    if start != 64 + frames * 4 + count * (12 + 8 * flags) + triangles * 12:
        return "Invalid mesh layout"
    if total != data.size() or start + pixels * 2 != total or count * frames > width * height:
        return "Invalid texture payload"
    var cursor := 64
    var keys := data.slice(cursor, cursor + frames * 4).to_float32_array()
    cursor += frames * 4
    for i in frames:
        if not is_finite(keys[i]) or keys[i] < 0 or (i > 0 and keys[i - 1] >= keys[i]):
            return "Invalid time sequence"
    var labels := data.slice(cursor, cursor + count * 4).to_int32_array()
    cursor += count * 4
    var seen := {}
    for value in labels:
        if value < 0 or seen.has(value):
            return "Duplicate or negative vertex ID"
        seen[value] = true
    var arrays := []
    arrays.resize(Mesh.ARRAY_MAX)
    for channel in 1 + flags:
        var uv := data.slice(cursor, cursor + count * 8).to_vector2_array()
        cursor += count * 8
        for p in uv:
            if not p.is_finite():
                return "Invalid texture coordinates"
        arrays[Mesh.ARRAY_TEX_UV + channel] = uv
    var faces := data.slice(cursor, start).to_int32_array()
    for i in faces.size():
        if faces[i] < 0 or faces[i] >= count:
            return "Invalid vertex index"
    # Godot front faces wind clockwise. Keep vertex slots untouched.
    for i in range(0, faces.size(), 3):
        var old := faces[i + 1]
        faces[i + 1] = faces[i + 2]
        faces[i + 2] = old
    arrays[Mesh.ARRAY_INDEX] = faces
    var pos := Image.create_from_data(width, height, false, Image.FORMAT_RGBAF, data.slice(start, start + pixels))
    var norm := Image.create_from_data(width, height, false, Image.FORMAT_RGBAF, data.slice(start + pixels, total))
    if not pos or not norm:
        return "Could not create vertex images"
    var rest := PackedVector3Array()
    var normals := PackedVector3Array()
    rest.resize(count)
    normals.resize(count)
    var actual_low := high
    var actual_high := low
    for i in count * frames:
        var x := i % width
        var y := floori(float(i) / width)
        var position := pos.get_pixel(x, y)
        var normal := norm.get_pixel(x, y)
        if position.a != 1 or normal.a != 0:
            return "Invalid vertex animation channels"
        var p := Vector3(position.r, position.g, position.b)
        var n := Vector3(normal.r, normal.g, normal.b)
        if not p.is_finite() or not n.is_finite() or absf(n.length_squared() - 1) > 0.00002:
            return "Invalid vertex animation samples"
        actual_low = actual_low.min(p)
        actual_high = actual_high.max(p)
        if i < count:
            rest[i] = p
            normals[i] = n
    if actual_low != low or actual_high != high:
        return "Deformation bounds do not match samples"
    arrays[Mesh.ARRAY_VERTEX] = rest
    arrays[Mesh.ARRAY_NORMAL] = normals
    var surface := ArrayMesh.new()
    surface.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
    if surface.get_surface_count() != 1:
        return "Could not create vertex mesh"
    var shader := ShaderMaterial.new()
    shader.shader = VAT_SHADER
    shader.set_shader_parameter("pose_positions", ImageTexture.create_from_image(pos))
    shader.set_shader_parameter("pose_normals", ImageTexture.create_from_image(norm))
    shader.set_shader_parameter("texture_width", width)
    shader.set_shader_parameter("vertex_count", count)
    if is_instance_valid(model):
        model.free()
    model = MeshInstance3D.new()
    model.mesh = surface
    model.material_override = shader
    model.custom_aabb = AABB(low, high - low).grow(0.0001)
    ids = labels
    times = keys
    material = shader
    position_image = pos
    normal_image = norm
    seek(keys[0])
    return ""


func seek(seconds: float) -> bool:
    if not is_finite(seconds) or times.is_empty():
        return false
    second = clampi(times.bsearch(seconds), 0, times.size() - 1)
    first = maxi(second - 1, 0)
    weight = 0.0 if first == second else clampf((seconds - times[first]) / (times[second] - times[first]), 0, 1)
    material.set_shader_parameter("frame_a", first)
    material.set_shader_parameter("frame_b", second)
    material.set_shader_parameter("frame_weight", weight)
    return true


# Optional CPU probe for sockets, QA and collision proxies. The shader
# reads the same integer texel addresses with no filtering or mipmaps.
func vertex(index: int) -> Array[Vector3]:
    if index < 0 or index >= ids.size():
        return []
    var a := first * ids.size() + index
    var b := second * ids.size() + index
    var p := _point(position_image, a) * (1.0 - weight) + _point(position_image, b) * weight
    var n := _point(normal_image, a)
    var mixed := n.lerp(_point(normal_image, b), weight)
    return [p, mixed.normalized() if mixed.length_squared() > 1e-12 else n]
