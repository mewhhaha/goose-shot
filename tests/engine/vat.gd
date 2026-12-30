extends SceneTree
const VAT = preload("goose_vat.gd")


func probe(player, dense: bool) -> String:
    var raw := FileAccess.get_file_as_bytes("res://vat-reference.bin")
    var samples := raw.decode_u32(0)
    var count := raw.decode_u32(4)
    if count != player.ids.size() or samples != 9:
        return "Probe count mismatch"
    var cursor := 8
    var arrays: Array = player.model.mesh.surface_get_arrays(0)
    var maximum := Vector2.ZERO
    var transport := Vector2.ZERO
    for sample_index in samples:
        var time := raw.decode_float(cursor)
        cursor += 4
        var span := count * 12
        var expected := raw.slice(cursor, cursor + span).to_vector3_array()
        var normals := raw.slice(cursor + span, cursor + 2 * span).to_vector3_array()
        var baked := cursor + (4 if dense else 2) * span
        var points := raw.slice(baked, baked + span).to_vector3_array()
        var directions := raw.slice(baked + span, baked + 2 * span).to_vector3_array()
        cursor += 6 * span
        if not player.seek(time):
            return "Direct seek failed"
        var errors := Vector2.ZERO
        for i in count:
            var got: Array[Vector3] = player.vertex(i)
            if player.ids[i] != i or got.size() != 2 or not player.model.custom_aabb.has_point(got[0]):
                return "Invalid vertex identity or culling bounds"
            if sample_index == 0 and got[0].distance_to(arrays[Mesh.ARRAY_VERTEX][i]) > 0.000001:
                return "Rest mesh differs from the first texture sample"
            errors.x = maxf(errors.x, got[0].distance_to(expected[i]))
            errors.y = maxf(errors.y, rad_to_deg(got[1].angle_to(normals[i])))
            transport.x = maxf(transport.x, got[0].distance_to(points[i]))
            transport.y = maxf(transport.y, rad_to_deg(got[1].angle_to(directions[i])))
        maximum = maximum.max(errors)
        if sample_index in [0, 1, 2, 7, 8] and (errors.x > 0.000002 or errors.y > 0.001):
            return "Keyed pose differs from the direct solver"
        print("Godot ", player.times.size(), " keys at ", time, " s ", errors.x, " m ", errors.y, " deg")
    print("Maximum errors against Goose playback ", transport, " and direct simulation ", maximum)
    if transport.x > 0.000002 or transport.y > 0.001:
        return "Packed vertex data disagrees with Goose reconstruction"
    if dense and (maximum.x > 0.000002 or maximum.y > 4.7):
        return "120 Hz sample error exceeded the limit"
    if not dense and (maximum.x > 0.026 or maximum.y > 87.2):
        return "30 Hz sample error exceeded the limit"
    return ""


func render_check(player) -> String:
    var view := SubViewport.new()
    view.size = Vector2i(320, 360)
    view.transparent_bg = true
    view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    root.add_child(view)
    player.model.reparent(view)
    var camera := Camera3D.new()
    camera.projection = Camera3D.PROJECTION_ORTHOGONAL
    camera.size = 3.8
    camera.position = Vector3(0, 1.52, 6)
    view.add_child(camera)
    camera.current = true
    var sun := DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(-35, -25, 0)
    view.add_child(sun)
    var centers: Array[float] = []
    for frame in [0, 19, 33, 19]:
        player.seek(frame / 30.0)
        await RenderingServer.frame_post_draw
        await RenderingServer.frame_post_draw
        var im := view.get_texture().get_image()
        im.save_png("res://vat-%d.png" % frame)
        var count := 0
        var total := 0.0
        for y in im.get_height():
            for x in im.get_width():
                if im.get_pixel(x, y).a > 0.5:
                    total += y
                    count += 1
        if count < 5000:
            return "Shader produced no candy"
        centers.append(total / count)
    print("Rendered silhouette centres ", centers)
    if centers[1] - centers[0] < 80 or centers[1] - centers[2] < 10 or absf(centers[1] - centers[3]) > 0.1:
        return "Rendered positions did not follow and replay the impact"
    return ""


func verify() -> String:
    var v := VAT.new()
    var problem: String = v.load_cache("res://bonbon.gsvat")
    if problem:
        return problem
    if v.times.size() != 66 or v.seek(NAN) or v.vertex(-1).size() > 0:
        return "Invalid playback domain"
    problem = probe(v, false)
    if problem:
        return problem
    var model = v.model
    for name in ["short", "index", "order", "normal", "bounds", "position_w", "normal_w"]:
        if v.load_cache("res://%s.gsvat" % name).is_empty() or v.model != model:
            return "Malformed bundle replaced a valid cache"
    if v.load_cache("res://bonbon.gsvat", 32).is_empty():
        return "Texture budget ignored"
    problem = v.load_cache("res://travel.gsvat")
    if problem or not v.seek(1.0) or v.vertex(0)[0].x != -13 or not v.seek(2.0) or v.vertex(0)[0].x != -13:
        return "Late seek lost the exact final position"
    problem = v.load_cache("res://cloth.gsvat")
    if problem or v.times.size() != 4 or not v.seek(0.335) or absf(v.weight - 0.5) > 0.00001:
        return "Nonuniform cloth sample failed"
    problem = v.load_cache("res://fine.gsvat")
    if problem:
        return problem
    root.add_child(v.model)
    problem = probe(v, true)
    if problem.is_empty() and "--render" in OS.get_cmdline_user_args():
        problem = await render_check(v)
    v.model.free()
    return problem


func run():
    var error := await verify()
    if error:
        printerr(error)
    quit(0 if error.is_empty() else 1)


func _initialize():
    run.call_deferred()
