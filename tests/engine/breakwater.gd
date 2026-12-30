extends SceneTree
const Shot = preload("res://breakwater.gd")
var shot: Shot
var demo = preload("res://breakwater.tscn").instantiate()
var view := SubViewport.new()
var failed := false
var maximum := 0.0


func check(ok: bool, message: String) -> void:
    if not ok:
        push_error(message)
        failed = true


func same(point: Vector3, expected: Array) -> void:
    var error := point.distance_to(Vector3(expected[0], expected[1], expected[2]))
    maximum = maxf(maximum, error)
    check(error < 0.00002, "Off by %f at %f s" % [error, shot.seconds])


func spray_path(spray: Node) -> void:
    # Check engine interpolation on both sides of each visible path.
    var counts := [0, 0]
    var drift := 0.0
    for f in range(12, 47):
        check(shot.seek(f/24.0), "spray seek failed")
        var edge := spray.get_children().map(func(p): return p.position)
        for side in [0, 1]:
            var step := -1 if side == 0 else 1
            check(shot.seek((f+step)/24.0), "submerged seek failed")
            var hidden := spray.get_children().map(func(p): return p.position.y < -0.3)
            check(shot.seek((f-step)/24.0), "airborne seek failed")
            var neighbor := spray.get_children().map(func(p): return p.position)
            check(shot.seek((f+step*0.125)/24.0), "fractional spray seek failed")
            for i in edge.size():
                if edge[i].y < -0.3 or not hidden[i]:
                    continue
                counts[side] += 1
                var want: Vector3 = edge[i] + (edge[i]-neighbor[i])*0.125
                var delta: Vector3 = spray.get_child(i).position-want
                drift = maxf(drift, Vector2(delta.x, delta.z).length())
    print("Spray boundary checks ", counts, ", maximum lateral drift ", drift)
    check(counts == [144, 144] and drift < 0.000002, "spray swerved toward parked nodes")


func probe() -> void:
    var rows = JSON.parse_string(FileAccess.get_file_as_string("res://poses.json"))
    check(rows.size() == 49 and shot.ring.times.size() == 49, "missing samples")
    var spray := shot.stage.get_node("Spray")
    check(spray.get_child_count() == 144, "missing or extra spray nodes")
    var first := 0.0
    var flattened := 0.0
    for f in range(49) + [17, 0, 48, 14]:
        var row = rows[f]
        check(shot.seek(row.seconds), "seek failed")
        same(shot.lens.position, row.eye)
        same(-shot.lens.basis.z, row.direction)
        check(absf(shot.lens.fov-row.fov) < 0.00002, "wrong lens")
        same(shot.stage.get_node("Wake").position, row.wake)
        var tube := shot.ring.vertex(0)
        var inside := shot.ring.vertex(10)
        same(tube[0], row.tube)
        same(tube[1], row.normal)
        same(inside[0], row.inside)
        same(shot.canvas.vertex(1200)[0], row.rope)
        same(shot.sea.vertex(42*85+49)[0], row.water)
        var count := 0
        var distance := INF
        for bead in spray.get_children():
            if bead.position.y < -0.3:
                continue
            count += 1
            if row.has("bead"):
                var p: Array = row.bead
                distance = minf(distance, bead.position.distance_to(Vector3(p[0], p[1], p[2])))
        check(count == row.drops and (count == 0 or distance < 0.00002), "spray drift at frame %s" % f)
        if f == 0:
            first = tube[0].distance_to(inside[0])
        if f == 14:
            flattened = tube[0].distance_to(inside[0])
    check(flattened > 1.2*first, "ring stayed rigid at impact")
    spray_path(spray)
    print("Maximum camera, lamp and VAT probe error ", maximum, ". Tube width ", first, " -> ", flattened)
    check(shot.seek(14.5/24.0) and absf(shot.sea.weight-0.5) < 0.00001, "lost fractional sample")
    check(not shot.seek(NAN) and shot.seek(-1) and shot.seconds == 0, "invalid negative sample")
    check(shot.seek(4) and shot.seconds == 2, "failed to clamp final pose")


func image() -> Image:
    await RenderingServer.frame_post_draw
    await RenderingServer.frame_post_draw
    return view.get_texture().get_image()


func capture() -> void:
    demo.scrub(17)
    var controls := await image()
    controls.save_png("res://godot-controls.png")
    demo.get_node("HUD").visible = false
    var impact: Image
    var centers: Array[float] = []
    for frame in [0, 17, 48, 17]:
        check(shot.seek(frame/24.0), "capture seek failed")
        var pixels := await image()
        pixels.save_png("res://godot-%d.png" % frame)
        var count := 0
        var ysum := 0.0
        for y in pixels.get_height():
            for x in pixels.get_width():
                var p := pixels.get_pixel(x, y)
                if p.r > 0.43 and p.r > p.g*1.95 and p.b < 0.45:
                    count += 1
                    ysum += y
        print("Godot frame ", frame, " orange pixels ", count, " center ", ysum / maxi(1, count))
        check(count > 1200, "missing ring")
        centers.append(ysum / maxi(1, count))
        if frame == 17:
            if impact:
                check(impact.get_data() == pixels.get_data(), "replaying impact changed pixels")
            impact = pixels
    check(centers[1] > centers[0]+30, "ring did not fall")
    var clear := Color(0, 0, 0, 0)
    shot.sea.material.set_shader_parameter("mask_color", clear)
    var dry := await image()
    var spray := shot.stage.get_node("Spray")
    spray.visible = false
    var still := await image()
    var foam := 0
    var beads := 0
    for y in dry.get_height():
        for x in dry.get_width():
            var a := impact.get_pixel(x, y)
            var b := dry.get_pixel(x, y)
            var c := still.get_pixel(x, y)
            if a.r > b.r+0.075:
                foam += 1
            if b.b > c.b+0.1:
                beads += 1
    print("Godot pixels lifted by foam ", foam, " and spray ", beads)
    check(foam > 100 and beads > 100, "missing spray or masked foam")


func run() -> void:
    root.add_child(view)
    view.size = Vector2i(512, 288)
    view.msaa_3d = Viewport.MSAA_4X
    view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    var broken := Shot.new()
    view.add_child(broken)
    for arg in OS.get_cmdline_user_args():
        if arg.begins_with("res://"):
            var rejected := broken.load_clip(arg)
            check(rejected.begins_with("Foam needs") and not broken.stage, "accepted a short mask")
    broken.free()
    view.add_child(demo)
    shot = demo.shot
    check(shot.playing and shot.stage != null, "project failed to start")
    for i in 5:
        await process_frame
        var frame := roundi(shot.seconds * 24)
        check(demo.slider.value == frame and demo.clock.text == ("f%02d  /  48" % frame),
              "timeline lagged behind the rendered frame")
    check(shot.seconds > 0, "playhead did not advance")
    demo.slider.value = 17
    check(not shot.playing and absf(shot.seconds-17.0/24) < 1e-6, "scrubber failed")
    demo.play.pressed.emit()
    check(shot.playing, "play button failed")
    shot._process(2.0)
    check(shot.seconds == 2 and not shot.playing, "end did not hold")
    demo.play.pressed.emit()
    check(shot.playing and shot.seconds == 0, "replay failed")
    demo.toggle()
    if not failed:
        probe()
    if not failed and "--render" in OS.get_cmdline_user_args():
        await capture()
    view.free()
    if not failed:
        print("Breakwater playback passed")
    quit(1 if failed else 0)


func _initialize() -> void:
    run.call_deferred()
