extends RefCounted

# Load a Goose wind bundle. The imported GLB remains a normal static model
# for clients without this adapter. Each unique binding builds one ArrayMesh.
const WIND_SHADER = preload("goose_wind.gdshader")

var model: Node3D
var field: Dictionary
var nodes: Dictionary = {}
var parameters: Dictionary = {}
var materials: Array[ShaderMaterial] = []

func seek(seconds: float) -> void:
    for m in materials:
        m.set_shader_parameter("wind_time", seconds)

func weighted_mesh(source: ArrayMesh, info: Dictionary, raw: PackedByteArray) -> ArrayMesh:
    if source.get_surface_count() != 1 or source.get_blend_shape_count() != 0:
        return null
    var a := source.surface_get_arrays(0)
    var count := int(info.vertices)
    var start := int(info.offset)
    if count <= 0 or a[Mesh.ARRAY_VERTEX].size() != count or start < 0 or count > (raw.size() - start) / 76:
        return null
    var source_positions: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
    var rest := raw.slice(start, start + count * 12).to_vector3_array()
    var tolerance := maxf(0.000002, source.get_aabb().size.length() * 0.00005)
    for i in count:
        if not rest[i].is_finite() or rest[i].distance_to(source_positions[i]) > tolerance:
            return null
    # Undo the importer's optional position quantization after checking order.
    a[Mesh.ARRAY_VERTEX] = rest
    var data := raw.slice(start + count * 12, start + count * 76).to_float32_array()
    var flags := 0
    for channel in 4:
        var index := Mesh.ARRAY_CUSTOM0 + channel
        if a[index] != null:
            return null
        var buf := PackedFloat32Array()
        buf.resize(count * 4)
        for i in count:
            for j in 4:
                var weight := data[16 * i + 4 * channel + j]
                if not is_finite(weight):
                    return null
                buf[4 * i + j] = weight
        a[index] = buf
        flags |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << (Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT + 3 * channel)
    var mesh := ArrayMesh.new()
    mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a, [], {}, flags)
    return mesh if mesh.get_surface_count() == 1 else null

func wind_material(source: BaseMaterial3D, response: float) -> ShaderMaterial:
    var m := ShaderMaterial.new()
    m.shader = WIND_SHADER
    m.set_shader_parameter("wind_direction", Vector2(field.direction[0], field.direction[1]))
    m.set_shader_parameter("wind_origin", Vector2(field.origin[0], field.origin[1]))
    m.set_shader_parameter("wind_period", field.loop_seconds)
    m.set_shader_parameter("wind_response", response)
    for key in ["phase", "speed", "width", "strength", "turbulence"]:
        m.set_shader_parameter("wind_" + key, field[key])
    if source:
        m.set_shader_parameter("base_color", source.albedo_color)
        m.set_shader_parameter("base_map", source.albedo_texture)
        m.set_shader_parameter("painted", source.vertex_color_use_as_albedo)
        if source.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
            m.set_shader_parameter("cutoff", source.alpha_scissor_threshold)
        m.set_shader_parameter("surface_roughness", source.roughness)
        m.set_shader_parameter("surface_metallic", source.metallic)
        m.set_shader_parameter("tile_scale", Vector2(source.uv1_scale.x, source.uv1_scale.y))
        m.set_shader_parameter("tile_offset", Vector2(source.uv1_offset.x, source.uv1_offset.y))
        if source is StandardMaterial3D:
            m.set_shader_parameter("rough_map", source.roughness_texture)
            m.set_shader_parameter("metal_map", source.metallic_texture)
        elif source is ORMMaterial3D:
            m.set_shader_parameter("rough_map", source.orm_texture)
            m.set_shader_parameter("metal_map", source.orm_texture)
        if source.ao_enabled:
            m.set_shader_parameter("occlusion", source.orm_texture if source is ORMMaterial3D else source.ao_texture)
            m.set_shader_parameter("occlusion_uv2", source.ao_on_uv2)
        if source.normal_enabled:
            m.set_shader_parameter("normal_map", source.normal_texture)
            m.set_shader_parameter("normal_depth", source.normal_scale)
    materials.append(m)
    return m

func load_bundle(prefix: String) -> String:
    if model:
        return "Load each wind bundle into a fresh adapter."
    var data = JSON.parse_string(FileAccess.get_file_as_string(prefix + ".wind.json"))
    if not data is Dictionary or data.get("version") != 1 or data.get("stride") != 64:
        return "Unsupported wind manifest."
    var raw := FileAccess.get_file_as_bytes(prefix + ".wind.bin")
    var state := GLTFState.new()
    var doc := GLTFDocument.new()
    if doc.append_from_file(prefix + ".glb", state) != OK:
        return "Missing or unreadable wind GLB."
    var scene := doc.generate_scene(state) as Node3D
    if not scene:
        return "Could not instantiate wind GLB."
    field = data.field
    var meshes := {}
    var cache := {}
    var sources := state.get_nodes()
    for entry in data.instances:
        var i := int(entry.node)
        var k := int(entry.binding)
        if i < 0 or i >= sources.size() or k < 0 or k >= data.meshes.size() or nodes.has(i):
            scene.free()
            return "Invalid wind node or mesh."
        var path: NodePath = sources[i].get_scene_node_path(state)
        var target := scene.get_node_or_null(path) as MeshInstance3D
        if not target or not target.mesh is ArrayMesh:
            scene.free()
            return "Wind node has no mesh."
        var source := target.get_active_material(0) as BaseMaterial3D
        if not meshes.has(k):
            meshes[k] = weighted_mesh(target.mesh, data.meshes[k], raw)
        if meshes[k] == null:
            scene.free()
            return "Invalid wind data, reordered vertices, or occupied CUSTOM attributes."
        var key := [source, entry.response]
        if not cache.has(key):
            cache[key] = wind_material(source, entry.response)
        target.mesh = meshes[k]
        target.material_override = cache[key]
        target.extra_cull_margin = entry.displacement
        nodes[i] = target
        parameters[i] = entry
    model = scene
    return ""

# Sample sockets for engine-side attachments or diagnostics without a GPU
# readback. Inputs are the same custom attributes consumed by the shader.
func probe(id: int, vertex: int, seconds: float) -> Array:
    var node: MeshInstance3D = nodes[id]
    var a := node.mesh.surface_get_arrays(0)
    var p: Vector3 = a[Mesh.ARRAY_VERTEX][vertex]
    var n: Vector3 = a[Mesh.ARRAY_NORMAL][vertex]
    var d := Vector2(field.direction[0], field.direction[1])
    var center := node.global_position
    var delta := Vector2(center.x - field.origin[0], center.z - field.origin[1])
    var t := fposmod(seconds, field.loop_seconds) if field.loop_seconds > 0 else seconds
    var front: float = delta.dot(d) - field.speed * t
    if field.loop_seconds > 0:
        var span: float = field.speed * field.loop_seconds
        front -= floor(front / span + 0.5) * span
    var u: float = front / field.width
    if absf(u) >= 1:
        return [p, n, 0.0]
    var side := Vector2(-d.y, d.x)
    var wave: float = delta.dot(side) * 1.73 + front * 2.37 + field.phase
    var heading := (d + side * float(field.turbulence) * sin(wave)).normalized()
    var axis := (node.global_basis.transposed() * Vector3(heading.y, 0, -heading.x)).normalized()
    var amplitude: float = field.strength * parameters[id].response * pow(1 - u * u, 2)
    for channel in [3, 2, 1, 0]:
        var v: PackedFloat32Array = a[Mesh.ARRAY_CUSTOM0 + channel]
        var offset := 4 * vertex
        var pivot := Vector3(v[offset], v[offset + 1], v[offset + 2])
        var k := v[offset + 3]
        if k == 0:
            continue
        if channel == 3:
            var rate: float = 43.982297 / field.loop_seconds if field.loop_seconds > 0 else 8.0
            k = 1.1 * sin(k + field.phase + t * rate)
        p = pivot + (p - pivot).rotated(axis, amplitude * k)
        n = n.rotated(axis, amplitude * k)
    return [p, n, amplitude]
