extends SceneTree

var ref: Dictionary

func _initialize():
    run.call_deferred()

func verify(model: Node, file: String, fps: int) -> String:
    var mesh := model.find_child("Silhouette", true, false) as MeshInstance3D
    var player := model.find_child("AnimationPlayer", true, false) as AnimationPlayer
    if not mesh or not mesh.skin or not player or not player.has_animation("Trace"):
        return "missing skinned mesh or Trace clip"
    var rig := mesh.get_node(mesh.skeleton) as Skeleton3D
    if not rig or rig.get_bone_count() != ref.parents.size():
        return "wrong bone count"
    for i in rig.get_bone_count():
        var parent := rig.get_bone_parent(i)
        var label := rig.get_bone_name(parent) if parent >= 0 else ""
        if ref.parents.get(rig.get_bone_name(i)) != label:
            return "wrong parent for " + rig.get_bone_name(i)
    if absf(player.get_animation("Trace").length - ref.times[-1]) > 0.00001:
        return "wrong clip duration"
    var arrays := mesh.mesh.surface_get_arrays(0)
    var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
    if arrays[Mesh.ARRAY_INDEX].size() != 3 * ref.triangles or vertices.size() != ref.vertices:
        return "wrong mesh size"
    # Check bind correspondence before comparing the same indices in motion.
    if vertices.to_byte_array() != FileAccess.get_file_as_bytes("res://bind.f32"):
        return "bind vertices differ"
    var material := mesh.get_active_material(0) as BaseMaterial3D
    if not material:
        return "no surface material"
    if file == "painted.glb":
        if not material.albedo_texture or material.albedo_color != Color.WHITE:
            return "missing or tinted projected material"
        var image := material.albedo_texture.get_image()
        if not image or image.get_size() != Vector2i(ref.width, ref.height):
            return "wrong albedo dimensions"
        image.clear_mipmaps()
        image.convert(Image.FORMAT_RGB8)
        if image.get_data() != FileAccess.get_file_as_bytes("res://texture.rgb"):
            return "projected image pixels differ"
        var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
        if uv.to_byte_array() != FileAccess.get_file_as_bytes("res://uv.f32"):
            return "UVs differ"
    else:
        var clay := Color(ref.clay[0], ref.clay[1], ref.clay[2])
        if material.albedo_texture or not material.albedo_color.srgb_to_linear().is_equal_approx(clay):
            return "wrong clay colour"

    # The headless driver has no rendering skeleton. Reconstruct the skinned
    # positions from Godot's decoded weights, inverse binds and played bones.
    var joints: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
    var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
    if joints.size() != vertices.size()*4 or weights.size() != joints.size():
        return "expected four influences per vertex"
    var bone := PackedInt32Array()
    for i in mesh.skin.get_bind_count():
        var id := mesh.skin.get_bind_bone(i)
        if id < 0:
            id = rig.find_bone(mesh.skin.get_bind_name(i))
        if id < 0:
            return "unknown skin joint"
        bone.append(id)
    var matrices: Array[Transform3D] = []
    matrices.resize(bone.size())
    var target := FileAccess.open("res://poses.f32", FileAccess.READ)
    var peak := 0.0
    var keys := 0.0
    # The 30 Hz import can interpolate across a 12 Hz key. Keep it
    # within one source pixel. At 60 Hz all keys fall on sample times
    # and only the quantized weights and matrix rounding remain.
    var limit: float = ref.metres_per_pixel if fps == 30 else 0.00005
    player.play("Trace")
    for tick in ref.times.size():
        player.seek(ref.times[tick], true)
        for i in bone.size():
            matrices[i] = rig.global_transform * rig.get_bone_global_pose(bone[i]) * mesh.skin.get_bind_pose(i)
        var xyz := target.get_buffer(vertices.size()*12).to_float32_array()
        var current := 0.0
        for i in vertices.size():
            var point := Vector3.ZERO
            for k in 4:
                var j := 4*i + k
                if weights[j] > 0:
                    point += (matrices[joints[j]] * vertices[i]) * weights[j]
            var d := point.distance_to(Vector3(xyz[3*i], xyz[3*i+1], xyz[3*i+2]))
            if not is_finite(d) or d > limit:
                return "vertex %d at %.6f seconds differs by %.9f m" % [i, ref.times[tick], d]
            current = maxf(current, d)
        peak = maxf(peak, current)
        if tick % 4 == 0:
            keys = maxf(keys, current)
    print("Trace Godot %s %d Hz peak distance at keys %.9f m, all samples %.9f m" % [file, fps, keys, peak])
    return ""

func run():
    ref = JSON.parse_string(FileAccess.get_file_as_string("res://preview.json"))
    for test in [["clay.glb", 60], ["painted.glb", 60], ["painted.glb", 30]]:
        var file: String = test[0]
        var fps: int = test[1]
        var doc := GLTFDocument.new()
        var state := GLTFState.new()
        if doc.append_from_file("res://" + file, state) != OK:
            quit(1)
            return
        var model := doc.generate_scene(state) if fps == 30 else doc.generate_scene(state, fps)
        root.add_child(model)
        var error := verify(model, file, fps)
        model.free()
        if error:
            printerr(file, " ", error)
            quit(1)
            return
    print("Trace Godot passed")
    quit(0)
