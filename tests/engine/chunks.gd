extends SceneTree

const Chunks := preload("goose_chunks.gd")
const FOLDER := "res://chunks-data"


func _initialize() -> void:
    run.call_deferred()


func fail(message: String) -> void:
    push_error(message)
    quit(1)


func ray(viewport: SubViewport, p: Vector3, mask: int) -> Dictionary:
    var query := PhysicsRayQueryParameters3D.create(p + Vector3.UP*10, p - Vector3.UP*10, mask)
    return viewport.world_3d.direct_space_state.intersect_ray(query)


func check_ids(level: Node3D) -> bool:
    var all := {}
    for tile in level.loaded.values():
        for id in tile.positions:
            if all.has(id):
                return false
            all[id] = true
    return all.size() == level.stats().instances and level.get_child_count() == level.loaded.size()


func check_wind(level: Chunks) -> String:
    # Mix three placements of the loaded grass mesh. Neither endpoint has
    # the largest scale. The exported prototype already has a 1.5× scale.
    var grass: Dictionary = Chunks.read(FOLDER + "/tile-0-0.json").instances[2]
    var group := [grass.duplicate(), grass, grass.duplicate()]
    for i in [0, 2]:
        group[i].id = "small-%d" % i
        group[i].scale = [0.5, 0.5, 0.5]
    var tile := {"node": Node3D.new(), "lod": 0, "positions": {}, "used": [], "triangles": 0}
    var margin := 0.0
    if level._populate(tile, group):
        for node in tile.node.get_children():
            if node is MultiMeshInstance3D and node.multimesh.instance_count == 3:
                margin = node.extra_cull_margin
    tile.node.free()
    var bound: float = level.assets["23/model"].wind.parameters.values()[0].displacement
    if bound <= 0.0 or not is_equal_approx(margin, 3.0 * bound):
        return "Scaled wind batch expected margin %s, got %s" % [3.0 * bound, margin]
    # Even distant grass must reject invalid input before the LOD filter.
    for lod in 2:
        for size in [[1, 2, 1], [1, 1], [1, 1, 1, 2], [1, "2", 1], [0, 0, 0], [1e99, 1e99, 1e99], null]:
            grass.scale = size
            level.problem = ""
            var invalid := {"node": Node3D.new(), "lod": lod, "positions": {}}
            var accepted := level._populate(invalid, [grass])
            invalid.node.free()
            if accepted or not level.problem.contains(grass.id):
                return "Accepted invalid wind scale %s or lost the offending placement ID" % [size]
    return ""


func run() -> void:
    var render := OS.get_cmdline_user_args().has("--render")
    var viewport := SubViewport.new()
    viewport.world_3d = World3D.new()
    viewport.size = Vector2i(640, 360)
    viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    root.add_child(viewport)
    var level := Chunks.new()
    viewport.add_child(level)
    var camera := Camera3D.new()
    viewport.add_child(camera)
    var sun := DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(-42, -22, 0)
    viewport.add_child(sun)
    var begin := Vector3(-24, 4, -6)
    if level.open(FOLDER) != OK or level.stream(begin, 3, 14) != OK:
        return fail("Initial stream failed")
    var p := level.world_position(begin)
    if absf(p[0] - 999999976.123) > 0.000001 or absf(p[2] + 2500000006.007) > 0.000001:
        return fail("World placement lost precision")
    var first := level.stats()
    if first.cards != 3 or first.tiles != 4 or first.assets != 4 or first.instances != 9 or first.colliders != 3:
        return fail("Initial counts %s" % first)
    if not level.loaded[Vector2i.ZERO].positions.has("9007199254740993"):
        return fail("Rounded 64-bit placement ID")
    var wind_error := check_wind(level)
    if not wind_error.is_empty():
        return fail(wind_error)
    var second := Vector2i(1, 0)
    var path := FOLDER + "/tile-1-0-0.glb"
    if DirAccess.rename_absolute(path, path + ".tmp") != OK:
        return fail("Cannot hide fixture")
    if level.stream(Vector3(-12, 4, -6), 3, 14) == OK or level.missing.get(second) != path:
        return fail("Unavailable tile should report its coordinate")
    if level.loaded[second].lod != 1 or not check_ids(level):
        return fail("Prior LOD should survive failed replacement")
    if DirAccess.rename_absolute(path + ".tmp", path) != OK:
        return fail("Cannot restore fixture")
    if level.stream(Vector3(-12, 4, -6), 3, 14) != OK or level.loaded[second].lod != 0:
        return fail("Failed to recover tile")
    var probes: Array = JSON.parse_string(FileAccess.get_file_as_string(FOLDER + "/checks.json"))
    for sample_point in probes:
        var target := Chunks.vector(sample_point)
        if level.stream(target, 3, 14) != OK:
            return fail("Seam load failed")
        await physics_frame
        var hit := ray(viewport, target, 1)
        if hit.is_empty() or hit.position.distance_to(target) > 0.0001:
            return fail("Ground mismatch at %s got %s" % [target, hit])
    if level.stream(begin, 3, 14) != OK:
        return fail("First tile failed to reload")
    await physics_frame
    if ray(viewport, Vector3(-28, 1, -5), 2).is_empty() or not ray(viewport, Vector3(-22, 1, -9), 2).is_empty():
        return fail("Expected a trunk collider and decorative grass")
    camera.look_at_from_position(begin, begin + Vector3(1, -0.17, 0), Vector3.UP)
    if render:
        for i in 6:
            await RenderingServer.frame_post_draw
    var samples := []
    for frame in 49:
        var x := 24 - absi(24 - frame) * 2
        var eye := Vector3(x, 4, -6)
        var direction := 1.0 if frame < 24 else -1.0
        camera.look_at_from_position(eye, eye + Vector3(direction, -0.17, 0), Vector3.UP)
        var start := Time.get_ticks_usec()
        if level.stream(eye, 3, 14) != OK:
            return fail("Route stream failed")
        level.seek(frame / 10.0)
        var updated := Time.get_ticks_usec()
        if render:
            await RenderingServer.frame_post_draw
        var end := Time.get_ticks_usec()
        if not check_ids(level):
            return fail("Duplicate instances after revisiting tile")
        var data := level.stats()
        data["x"] = x
        data["frame_ms"] = (end - start) / 1000.0 if render else null
        data["stream_ms"] = (updated - start) / 1000.0
        samples.append(data)
        if render and frame == 10:
            var view := viewport.get_texture().get_image()
            if view.get_pixel(320, 250).is_equal_approx(view.get_pixel(320, 0)):
                return fail("Missing terrain on the camera route")
    if level.stats() != first:
        return fail("Counts drifted during revisit")
    var route_peak := OS.get_static_memory_peak_usage()
    if level.stream(Vector3(100, 4, 100), 3, 14) != OK or not level.assets.is_empty() or level.get_child_count() != 0:
        return fail("Unused resources were retained")
    if level.stream(begin, 3, 14) != OK or level.stats() != first:
        return fail("Cannot reload evicted assets")
    if level.stream(begin, 3, NAN) != ERR_INVALID_PARAMETER or level.stats() != first:
        return fail("Invalid stream radius changed resident tiles")
    if level.stream(Vector3(INF, 0, 0), 3, 14) != ERR_INVALID_PARAMETER or level.stats() != first:
        return fail("Invalid camera changed resident tiles")
    if level.stream(begin, 3, 1.0e12) != OK or level.loaded.size() != 10 or not check_ids(level):
        return fail("Large radius lost tiles to index overflow")
    var output := FileAccess.open("res://route.json", FileAccess.WRITE)
    output.store_string(JSON.stringify({"samples": samples, "peak_bytes": route_peak}))
    output.close()
    print("Ground, colliders, IDs, wind, cards, missing tiles and cache eviction passed")
    level.clear()
    quit()
