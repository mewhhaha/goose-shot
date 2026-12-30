extends SceneTree

const Valley := preload("valley.gd")
const SIZE := Vector2i(640, 360)


func _initialize() -> void:
    run.call_deferred()


func fail(message: String) -> void:
    push_error(message)
    quit(1)


func run() -> void:
    var args := OS.get_cmdline_user_args()
    var full := args[0] == "full"
    var view := args[1]
    var count := int(args[2])
    var folder := args[3]
    var viewport := SubViewport.new()
    viewport.size = SIZE
    viewport.msaa_3d = Viewport.MSAA_2X
    viewport.world_3d = World3D.new()
    viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    root.add_child(viewport)
    var world := Valley.new()
    viewport.add_child(world)
    var start := Time.get_ticks_usec()
    if world.build(full) != OK or world.view(view) != OK:
        return fail("Failed to load " + view)
    var stats := world.level.stats()
    stats["triangles"] += world.fixed_triangles
    stats["colliders"] += world.rail_shapes
    stats["load_ms"] = (Time.get_ticks_usec() - start) / 1000.0
    stats["eye"] = world.route.views[view].eye
    stats["aim"] = world.route.views[view].aim
    stats["fov"] = world.lighting.camera.fov
    stats["resolution"] = [SIZE.x, SIZE.y]
    stats["frame_ms"] = []
    for frame in 6:
        world.animate(3.0)
        await RenderingServer.frame_post_draw
    for frame in count:
        var begin := Time.get_ticks_usec()
        world.animate(3.0 + frame / 30.0)
        if world.load_at(world.lighting.camera.position) != OK:
            return fail("Tile streaming failed")
        await RenderingServer.frame_post_draw
        stats.frame_ms.append((Time.get_ticks_usec() - begin) / 1000.0)
    stats["peak_bytes"] = OS.get_static_memory_peak_usage()
    var prefix := folder.path_join(view + "-" + args[0])
    var image := viewport.get_texture().get_image()
    if image.save_png(prefix + ".png") != OK:
        return fail("Cannot write comparison view")
    var out := FileAccess.open(prefix + ".json", FileAccess.WRITE)
    out.store_string(JSON.stringify(stats, "  "))
    out.close()
    print(view, " ", args[0], "  ", stats.triangles, " triangles, ", stats.instances, " instances, ",
          stats.cards, " cards, ", stats.load_ms, " ms load, ", stats.peak_bytes, " peak bytes")
    quit()
