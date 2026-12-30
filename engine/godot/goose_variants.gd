## Runtime KHR_materials_variants reader for static Goose Shot GLBs.
## Keep shared meshes immutable. Apply a per-instance override only to
## primitives with mappings. An empty selection restores imported defaults.
extends Node3D

const EXT := "KHR_materials_variants"

var model: Node3D
var variants := PackedStringArray()
var selected := ""
var _slots: Array = []

static func _index(value: Variant, count: int) -> bool:
    return typeof(value) in [TYPE_INT, TYPE_FLOAT] and value >= 0 and value < count and value == floor(value)

static func _paint(material: Material, painted: bool, cache: Dictionary) -> Material:
    # Godot 4.7.2 can preserve COLOR_0 with its material switch disabled.
    # Painted and plain surfaces may share the same source material.
    if not material is BaseMaterial3D or material.vertex_color_use_as_albedo == painted:
        return material
    if not cache.has(material):
        var adapted := material.duplicate() as BaseMaterial3D
        adapted.vertex_color_use_as_albedo = painted
        cache[material] = adapted
    return cache[material]

static func _read(state: GLTFState, scene: Node3D, names: PackedStringArray, slots: Array) -> String:
    var data := state.json
    if not data.get("extensions") is Dictionary:
        return "Missing glTF extensions."
    var library = data.extensions.get(EXT)
    if not library is Dictionary or not library.get("variants") is Array:
        return "Missing material variants."
    for entry in library.variants:
        if not entry is Dictionary or not entry.get("name") is String or entry.name.is_empty() or names.has(entry.name):
            return "Invalid or duplicate variant name."
        names.append(entry.name)
    var nodes := state.get_nodes()
    var materials := state.get_materials()
    var paint_cache := {}
    for i in data.nodes.size():
        var node = data.nodes[i]
        if not node.has("mesh"):
            continue
        var primitives = data.meshes[int(node.mesh)].primitives
        for j in primitives.size():
            var ext = primitives[j].get("extensions", {})
            if not ext is Dictionary:
                return "Invalid primitive extensions."
            if not ext.has(EXT):
                continue
            if not ext[EXT] is Dictionary or not ext[EXT].get("mappings") is Array or ext[EXT].mappings.is_empty():
                return "Invalid material mappings."
            if i >= nodes.size():
                return "Missing variant node."
            var path: NodePath = nodes[i].get_scene_node_path(state)
            var target := scene.get_node_or_null(path) as MeshInstance3D
            if not target or not target.mesh or target.mesh.get_surface_count() != primitives.size():
                return "Variant primitives do not match the imported mesh."
            var painted := bool(target.mesh.surface_get_format(j) & Mesh.ARRAY_FORMAT_COLOR)
            var original := target.get_active_material(j)
            var adapted := _paint(original, painted, paint_cache)
            var fallback := target.get_surface_override_material(j) if adapted == original else adapted
            var overrides := {}
            for mapping in ext[EXT].mappings:
                if not mapping is Dictionary or not _index(mapping.get("material"), materials.size()) or \
                        not mapping.get("variants") is Array or mapping.variants.is_empty():
                    return "Invalid variant material or indices."
                var material = materials[int(mapping.material)]
                if not material is Material:
                    return "Missing variant material."
                for v in mapping.variants:
                    if not _index(v, names.size()) or overrides.has(names[int(v)]):
                        return "Invalid or duplicate variant on primitive."
                    overrides[names[int(v)]] = _paint(material, painted, paint_cache)
            slots.append({"target":target, "surface":j, "materials":overrides, "fallback":fallback})
    if slots.is_empty():
        return "No mapped mesh surfaces."
    return ""

func load_glb(path: String) -> String:
    var document := GLTFDocument.new()
    var state := GLTFState.new()
    if document.append_from_file(path, state) != OK:
        return "Unable to load variant GLB."
    var scene := document.generate_scene(state, 60, false, false) as Node3D
    if not scene:
        return "Unable to instantiate variant GLB."
    var names := PackedStringArray()
    var slots := []
    var problem := _read(state, scene, names, slots)
    if not problem.is_empty():
        scene.free()
        return problem
    if is_instance_valid(model):
        model.free()
    model = scene
    _slots = slots
    variants = names
    select("")
    add_child(model)
    return ""

func select(label: String) -> bool:
    if not is_instance_valid(model) or (not label.is_empty() and not variants.has(label)):
        return false
    for slot in _slots:
        if not is_instance_valid(slot.target) or not slot.target.mesh or slot.surface >= slot.target.mesh.get_surface_count():
            return false
    for slot in _slots:
        slot.target.set_surface_override_material(slot.surface, slot.materials.get(label, slot.fallback))
    selected = label
    return true
