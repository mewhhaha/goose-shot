## Runtime adapter for trusted Goose Shot Godot 4 shader bundles.
## A GLB also works on its own, using the original static factors.
extends Node3D

var materials: Dictionary = {}
var targets: Dictionary = {}
var _types: Dictionary = {}
var _scene: Node3D

static func _number(value: Variant) -> bool:
    # Godot script numbers are wider than shader uniforms.
    return typeof(value) in [TYPE_INT, TYPE_FLOAT] and is_finite(float(value)) and absf(float(value)) <= 3.4028235e38

static func _index(value: Variant) -> bool:
    return _number(value) and value >= 0 and value <= 2147483647 and value == floor(value)

static func _value(kind: String, value: Variant) -> bool:
    if kind == "scalar":
        return _number(value)
    return kind in ["vector", "color"] and value is Array and value.size() == 3 and \
            _number(value[0]) and _number(value[1]) and _number(value[2])

func seek(seconds: float) -> void:
    if not _number(seconds):
        return
    for id in materials:
        materials[id].set_shader_parameter("surface_seconds", seconds)
        if _types[id].has("vertex_seconds"):
            materials[id].set_shader_parameter("vertex_seconds", seconds)

func set_input(id: int, key: String, value: Variant) -> bool:
    if not _types.has(id) or not _types[id].has(key):
        return false
    if _types[id][key] == "scalar":
        if not _number(value):
            return false
        value = float(value)
    elif not value is Vector3 or not value.is_finite():
        return false
    materials[id].set_shader_parameter(key, value)
    return true

static func _surface(prefix: String, entry: Dictionary, maps: Dictionary, typed: Dictionary) -> ShaderMaterial:
    if entry.get("source") != ".node-%d.gdshader" % int(entry.node) or \
            not entry.get("uniforms") is Array or not entry.get("textures") is Array:
        return null
    var source := FileAccess.get_file_as_string(prefix + entry.source)
    if source.is_empty():
        return null
    var material := ShaderMaterial.new()
    var code := Shader.new()
    code.code = source
    material.shader = code
    for field in entry.uniforms:
        if not field is Dictionary or not field.get("name") is String or typed.has(field.name) or \
                not field.get("type") is String or not _value(field.type, field.get("default")) or \
                not _value(field.type, field.get("value")):
            return null
        typed[field.name] = field.type
        var value = field.value
        if field.type == "scalar":
            value = float(value)
        else:
            value = Vector3(value[0], value[1], value[2])
        material.set_shader_parameter(field.name, value)
    for tex in entry.textures:
        if not tex is Dictionary or not _index(tex.get("index")):
            return null
        var index := int(tex.index)
        if tex.get("file") != ".tex-%d.png" % index or tex.get("name") != "gs_map_%d" % index or tex.get("transfer") != "linear":
            return null
        if not maps.has(index):
            var img := Image.load_from_file(prefix + tex.file)
            if not img or img.is_empty():
                return null
            maps[index] = ImageTexture.create_from_image(img)
        material.set_shader_parameter(tex.name, maps[index])
    return material

func load_bundle(prefix: String) -> String:
    var data = JSON.parse_string(FileAccess.get_file_as_string(prefix + ".shaders.json"))
    if not data is Dictionary or data.get("version") != 1 or not data.get("bindings") is Array or data.bindings.is_empty():
        return "Invalid Goose shader manifest."
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file(prefix + ".glb", state) != OK:
        return "Unable to load shader GLB."
    var scene := doc.generate_scene(state, 60, false, false) as Node3D
    if not scene:
        return "Unable to instantiate shader GLB."
    var nodes := state.get_nodes()
    var next := {}
    var instances := {}
    var parameters := {}
    var maps := {}
    for entry in data.bindings:
        if not entry is Dictionary or not _index(entry.get("node")) or not _index(entry.get("mesh")) or \
                not _index(entry.get("material")) or not _index(entry.get("instance")) or \
                not _number(entry.get("margin")) or entry.margin < 0:
            scene.free()
            return "Invalid shader binding."
        var id := int(entry.node)
        if id >= nodes.size() or next.has(id):
            scene.free()
            return "Invalid or duplicate shader node."
        var path: NodePath = nodes[id].get_scene_node_path(state)
        var target := scene.get_node_or_null(path) as MeshInstance3D
        if not target or not target.mesh or target.mesh.get_surface_count() != 1:
            scene.free()
            return "Missing shader mesh."
        var mesh: int = state.json.nodes[id].mesh
        if mesh != int(entry.mesh) or int(state.json.meshes[mesh].primitives[0].material) != int(entry.material):
            scene.free()
            return "Shader material does not match the model."
        var typed := {}
        var material := _surface(prefix, entry, maps, typed)
        if not material:
            scene.free()
            return "Unable to bind shader for node %d." % id
        target.material_override = material
        target.extra_cull_margin = entry.margin
        next[id] = material
        instances[id] = target
        parameters[id] = typed
    if is_instance_valid(_scene):
        _scene.free()
    _scene = scene
    materials = next
    targets = instances
    _types = parameters
    add_child(_scene)
    return ""
