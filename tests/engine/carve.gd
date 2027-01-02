extends SceneTree

func _initialize():
    run.call_deferred()

func run():
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file("res://applied.glb", state) != OK:
        quit(1)
        return
    var model := doc.generate_scene(state)
    root.add_child(model)
    var instance := model.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
    var mat := instance.get_active_material(0) as StandardMaterial3D
    if not mat or not mat.normal_enabled or not mat.normal_texture or mat.normal_scale != 1.0:
        push_error("No tangent space normal map on the carved material")
        quit(1)
        return
    var arrays := instance.mesh.surface_get_arrays(0)
    var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
    if tangents.size() != 4 * arrays[Mesh.ARRAY_VERTEX].size():
        push_error("Missing mesh tangents")
        quit(1)
        return
    for i in range(3, tangents.size(), 4):
        if tangents[i] != 1.0:
            push_error("Normal map has a reversed bitangent")
            quit(1)
            return
    var image := mat.normal_texture.get_image()
    image.convert(Image.FORMAT_RGB8)
    var data := image.get_data()
    var expected := FileAccess.get_file_as_bytes("res://normals.rgb")
    if image.get_size() != Vector2i(1024, 1024) or data != expected:
        push_error("Normal map size or pixel values changed on import")
        quit(1)
        return
    print("Carve Godot passed")
    quit()
