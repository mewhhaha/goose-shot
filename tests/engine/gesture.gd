extends SceneTree
const VAT = preload("goose_vat.gd")


func compare(players: Array) -> String:
    var raw := FileAccess.get_file_as_bytes("res://gesture.bin")
    var samples := raw.decode_u32(0)
    var counts := [raw.decode_u32(4), raw.decode_u32(8)]
    if counts != [2993, 504] or samples != 121 or raw.size() != 12 + samples * (counts[0] + counts[1]) * 24:
        return "Invalid direct solver reference"
    var cursor := 12
    var names := ["skin", "sleeve"]
    var worst := [Vector2.ZERO, Vector2.ZERO]
    for tick in samples:
        for index in 2:
            var count: int = counts[index]
            var player = players[index]
            var positions := raw.slice(cursor, cursor + count * 12).to_vector3_array()
            cursor += count * 12
            var normals := raw.slice(cursor, cursor + count * 12).to_vector3_array()
            cursor += count * 12
            if count != player.ids.size() or samples != player.times.size() or not player.seek(tick / 60.0):
                return "Baked sample counts or time range differ from the film"
            var errors := Vector2.ZERO
            for i in count:
                var got: Array[Vector3] = player.vertex(i)
                if player.ids[i] != i or got.size() != 2 or not player.model.custom_aabb.has_point(got[0]):
                    return "Invalid vertex identity or culling bounds"
                errors.x = maxf(errors.x, got[0].distance_to(positions[i]))
                errors.y = maxf(errors.y, rad_to_deg(got[1].angle_to(normals[i])))
            worst[index] = worst[index].max(errors)
            if tick in [0, 36, 54, 96, 120]:
                print(names[index], " tick ", tick, " ", errors.x, " m ", errors.y, " deg")
    for index in 2:
        print(names[index], " all ticks ", worst[index].x, " m ", worst[index].y, " deg")
        if worst[index].x > 0.000002 or worst[index].y > 0.001:
            return "Cache differs from the direct solver"
    return ""


func render_check(players: Array) -> String:
    var view := SubViewport.new()
    view.size = Vector2i(420, 400)
    view.transparent_bg = true
    view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    root.add_child(view)
    for player in players:
        player.model.reparent(view)
    players[0].material.set_shader_parameter("base_color", Color("e57845"))
    players[1].material.set_shader_parameter("base_color", Color("29989b"))
    var camera := Camera3D.new()
    camera.projection = Camera3D.PROJECTION_ORTHOGONAL
    camera.size = 0.8
    camera.position = Vector3(0.275, 0.455, 2)
    view.add_child(camera)
    camera.current = true
    var sun := DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(-35, -25, 0)
    view.add_child(sun)
    var centers: Array[float] = []
    for frame in [0, 18, 27, 48, 18]:
        for player in players:
            player.seek(frame / 30.0)
        await RenderingServer.frame_post_draw
        await RenderingServer.frame_post_draw
        var im := view.get_texture().get_image()
        im.save_png("res://gesture-%d.png" % frame)
        var skin := 0
        var sleeve := 0
        var total := 0.0
        for y in im.get_height():
            for x in im.get_width():
                var c := im.get_pixel(x, y)
                if c.a > 0.5:
                    total += y
                    if c.r > c.g:
                        skin += 1
                    else:
                        sleeve += 1
        if skin < 200 or sleeve < 6000:
            return "Missing skin or cloth in the shader output"
        centers.append(total / (skin + sleeve))
    print("Rendered silhouette centres ", centers)
    if centers[0] - centers[1] < 20 or centers[3] - centers[0] < 30 or absf(centers[1] - centers[4]) > 0.1:
        return "Rendered positions did not follow and replay the bend"
    return ""


func run():
    var players := []
    var problem := ""
    for key in ["skin", "sleeve"]:
        var player := VAT.new()
        problem = player.load_cache("res://%s.gsvat" % key)
        if problem:
            break
        root.add_child(player.model)
        players.append(player)
    if not problem:
        problem = compare(players)
    if not problem and "--render" in OS.get_cmdline_user_args():
        problem = await render_check(players)
    for player in players:
        player.model.free()
    if problem:
        printerr(problem)
    quit(0 if problem.is_empty() else 1)


func _initialize():
    run.call_deferred()
