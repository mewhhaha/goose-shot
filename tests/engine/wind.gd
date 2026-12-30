extends SceneTree

const Wind = preload("res://goose_wind.gd")

func _initialize():
    run.call_deferred()

func verify(adapter) -> String:
    if adapter.nodes.size() != 5:
        return "missing wind instances"
    if adapter.nodes[0].mesh != adapter.nodes[2].mesh or adapter.nodes[1].mesh != adapter.nodes[3].mesh:
        return "identical bindings allocated separate geometry"
    var bark: MeshInstance3D = adapter.nodes[0]
    var material := bark.material_override as ShaderMaterial
    var streams: Array = bark.mesh.surface_get_arrays(0)
    if streams[Mesh.ARRAY_TEX_UV2] == null or material.get_shader_parameter("occlusion") == null:
        return "lost lightmap UV or AO texture"
    var tiled := adapter.nodes[2].material_override as ShaderMaterial
    if not material.get_shader_parameter("occlusion_uv2") or not tiled.get_shader_parameter("occlusion_uv2"):
        return "AO must address the authored second UV set on both materials"
    if not is_equal_approx(material.get_shader_parameter("occlusion_strength"), 0.32):
        return "lost AO strength"
    if tiled.get_shader_parameter("base_uv2") or tiled.get_shader_parameter("tile_scale") != Vector2(2, 3):
        return "lost base UV selection or scale"
    var rotation: Vector2 = tiled.get_shader_parameter("tile_rotation")
    if not rotation.is_equal_approx(Vector2.from_angle(0.25)):
        return "lost UV rotation"
    for i in streams[Mesh.ARRAY_VERTEX].size():
        var first: Vector2 = streams[Mesh.ARRAY_TEX_UV][i]
        var second: Vector2 = streams[Mesh.ARRAY_TEX_UV2][i]
        if not second.is_equal_approx(first * 0.75):
            return "shared bark swapped or discarded authored UV sets"
    for channel in 4:
        if streams[Mesh.ARRAY_CUSTOM0 + channel].size() != streams[Mesh.ARRAY_VERTEX].size() * 4:
            return "missing a custom weight stream"
    var expected = JSON.parse_string(FileAccess.get_file_as_string("res://wind-probes.json"))
    var peaks := {}
    var peak_times := {}
    var error := 0.0
    var normal_error := 0.0
    for sample in expected:
        var id := int(sample[0])
        var t := float(sample[1])
        var vertex := int(sample[2])
        var actual: Array = adapter.probe(id, vertex, t)
        var point := Vector3(sample[3], sample[4], sample[5])
        var normal := Vector3(sample[6], sample[7], sample[8])
        error = maxf(error, point.distance_to(actual[0]))
        normal_error = maxf(normal_error, normal.distance_to(actual[1]))
        if absf(actual[2] - sample[9]) > 0.00001:
            return "wind amplitude differs"
        if actual[2] > peaks.get(id, 0.0):
            peaks[id] = actual[2]
            peak_times[id] = t
        var node: MeshInstance3D = adapter.nodes[id]
        var rest: Vector3 = node.mesh.surface_get_arrays(0)[0][vertex]
        if rest.distance_to(actual[0]) > node.extra_cull_margin + 0.00001:
            return "wind exceeds displacement bound"
    print("Wind samples ", expected.size(), " maximum position error ", error,
          " normal error ", normal_error, " peaks ", peak_times)
    if error > 0.00002 or normal_error > 0.001:
        return "wind pose mismatch"
    if peak_times != {0: 1.0, 1: 1.0, 2: 3.0, 3: 3.0, 4: 2.0}:
        return "wind arrived at the wrong time"
    return ""

func render_check(adapter) -> String:
    # Exercise the actual game shader with the Compatibility renderer.
    var view := SubViewport.new()
    view.size = Vector2i(320, 320)
    view.transparent_bg = true
    view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    root.add_child(view)
    adapter.model.reparent(view)
    for i in [2, 3, 4]:
        adapter.nodes[i].visible = false
    var camera := Camera3D.new()
    camera.projection = Camera3D.PROJECTION_ORTHOGONAL
    camera.size = 8.0
    camera.position = Vector3(2, 3.2, 10)
    view.add_child(camera)
    camera.current = true
    var sun := DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(-35, -25, 0)
    view.add_child(sun)
    var centers: Array[float] = []
    for t in [0.0, 1.0, 9.0, 3.0]:
        adapter.seek(t)
        await RenderingServer.frame_post_draw
        await RenderingServer.frame_post_draw
        var image := view.get_texture().get_image()
        image.save_png("res://wind-%d.png" % int(t))
        var count := 0
        var total := 0.0
        for y in image.get_height():
            for x in image.get_width():
                if image.get_pixel(x, y).a > 0.5:
                    total += x
                    count += 1
        if count < 500:
            return "shader produced no tree"
        centers.append(total / count)
    print("Wind silhouette centres ", centers)
    if centers[1] < centers[0] + 4 or absf(centers[1] - centers[2]) > 0.1 or absf(centers[0] - centers[3]) > 0.1:
        return "rendered gust did not travel or repeat"
    return ""

func run():
    var adapter := Wind.new()
    var error: String = adapter.load_bundle("res://wind")
    if error.is_empty():
        root.add_child(adapter.model)
        error = verify(adapter)
        if error.is_empty() and "--render" in OS.get_cmdline_user_args():
            error = await render_check(adapter)
        adapter.model.free()
    if not error.is_empty():
        printerr(error)
    quit(0 if error.is_empty() else 1)
