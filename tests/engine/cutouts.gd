extends SceneTree

func _initialize():
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file("res://cutouts.glb",state) != OK:
        quit(1)
        return
    var materials := state.get_materials()
    var error := verify(materials)
    if error:
        printerr(error)
    else:
        print("Godot imported alpha scissor, linear coverage and an opaque background.")
    quit(0 if error.is_empty() else 1)

func verify(materials: Array) -> String:
    if materials.size() != 2:
        return "expected two materials"
    var fence: BaseMaterial3D = materials[0]
    var back: BaseMaterial3D = materials[1]
    if fence.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR or \
            back.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
        return "incorrect alpha modes"
    if not is_equal_approx(fence.alpha_scissor_threshold,0.5) or absf(fence.albedo_color.a-0.75) > 0.005:
        return "incorrect threshold or alpha"
    if not fence.albedo_texture:
        return "missing checker texture"
    var pixels := fence.albedo_texture.get_image()
    if not pixels or pixels.get_size() != Vector2i(2,2):
        return "wrong texture dimensions"
    for y in 2:
        for x in 2:
            var coverage := fence.albedo_color.a * pixels.get_pixel(x,y).a
            if (coverage >= fence.alpha_scissor_threshold) != (x == y):
                return "checker mask mismatch"
    return ""
