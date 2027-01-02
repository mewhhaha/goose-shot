extends SceneTree

const ANIMALS := ["dog", "cat", "horse"]


# Predict support independently of the played poses. Integrate the walk-to-trot
# change of cadence and blend each phase along the shorter arc around the cycle.
func planted(clip: int, h: float, leg: int, t: float, left_lead: bool) -> bool:
    var species := clip % 3
    if clip >= 3:
        var side := leg ^ 1 if left_lead else leg
        var period := 0.45 if species == 2 else 0.30
        var strike: float = [[0.481, 0.620, 0.165, 0], [0.5, 45.0/68, 11.0/68, 0],
                             [0.29, 0.49, 0, 0.175]][species][side]
        var support: float = [[0.215, 0.228, 0.241, 0.266], [20.0/68, 19.0/68, 16.0/68, 22.0/68],
                              [0.259, 0.26, 0.27, 0.259]][species][side]
        return fposmod(t / period - strike + 0.000004, 1) < support
    var walk: float = [0.70, 0.78, 0.63][species]
    var trot: float = [0.44, 0.49, 0.39][species]
    var offset: float = [0.23, 0.19, 0.25][species]
    var u := clampf((t - 1.3) / 1.25, 0, 1)
    var w := u * u * u * (10 + u * (6 * u - 15))
    var after := 1.25 * pow(u, 4) * (2.5 + u * (u - 3)) + maxf(0, t - 2.55)
    var cycle := ((t - after) / walk + after / trot) / sqrt(h / 0.55)
    var start: float = [offset, offset + 0.5, 0, 0.5][leg]
    var finish: float = [0.375, 0.875, 0.875, 0.375][leg]
    var phase := start + w * wrapf(finish - start, -0.5, 0.5)
    var duty := lerpf([0.64, 0.66, 0.62][species], [0.45, 0.47, 0.42][species], w)
    return fposmod(cycle - phase + 0.000002, 1) < duty


func verify(game: Node, clip: int, seconds: int, left_lead := false) -> String:
    var species := clip % 3
    game.select(clip)
    if game.durations[clip] != seconds or game.controls.slider.max_value != seconds * 60:
        return "Wrong duration or last frame"
    var model: Node3D = game.models[clip]
    var arms := model.find_children("*", "Skeleton3D", true, false)
    var coat := model.find_child("Coat", true, false) as MeshInstance3D
    if arms.size() != 1 or not coat or not coat.skin or coat.get_node(coat.skeleton) != arms[0]:
        return "Coat detached from skeleton"
    var shader := coat.get_active_material(0) as ShaderMaterial
    if not shader or not shader.get_shader_parameter("coat_map") is Texture2D:
        return "Missing coat map"
    if not (coat.mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_TEX_UV):
        return "Missing coat coordinates"
    var arm: Skeleton3D = arms[0]
    var sockets: Array[Node3D] = []
    for bone in arm.get_bone_count():
        var name := arm.get_bone_name(bone).trim_prefix("Skin_0_")
        if name in ["ForeL", "ForeR", "HindL", "HindR"]:
            var sign_x := 1.0 if name.ends_with("L") else -1.0
            if arm.get_bone_global_rest(bone).origin.x * sign_x <= 0.0:
                return "%s is on the wrong side of the bind pose" % name
        sockets.append(model.find_child(name, true, false) as Node3D)
    if sockets.size() != 25 or null in sockets:
        return "Missing logical joints"
    var h: float = [0.55, 0.25, 1.40][species]
    var soles: Array = [[0.036, 0.036], [0.06, 0.08], [0.085, 0.085]][species]
    var lifted := [0.0, 0.0, 0.0, 0.0]
    var anchors := {}
    var steps := [0, 0, 0, 0]
    var peak := [0.0, 0.0]
    var low := 0.0
    var airborne := 0
    var samples := {}
    game.sample_at(0)
    var start_z: float = game.roots[clip].position.z
    var travel := 0.0
    var joint_error := 0.0
    for tick in (seconds * 240 + 1):
        var t := tick / 240.0
        game.sample_at(t)
        for bone in sockets.size():
            var pose := arm.global_transform * arm.get_bone_global_pose(bone)
            var logical := sockets[bone].global_transform
            # This also checks the wrist and hock at right angles, where
            # a round trip through Euler angles used to separate the two.
            joint_error = maxf(joint_error, pose.origin.distance_to(logical.origin))
            if (joint_error > 0.00002
                or absf(pose.basis.get_rotation_quaternion().dot(logical.basis.get_rotation_quaternion())) < 0.99999):
                return "Skin and %s diverged at %.4f seconds" % [sockets[bone].name, t]
        var z: float = game.roots[clip].position.z - start_z
        if tick > 0 and z <= travel:
            return "Root stalled or reversed at %.4f seconds" % t
        travel = z
        if tick % 83 == 1:
            samples[t] = game.foot_positions()
        var subframe := 0 if tick % 4 == 0 else 1
        var clearance := h
        for leg in 4:
            var foot: Node3D = game.feet[clip][leg]
            # Measure the exported toe itself, independently of the player's
            # contact helper and regardless of the raised ankle height.
            var sole: float = h * soles[leg >> 1]
            var toe := (0.05730 if leg < 2 else 0.05168) * h if clip == 5 else 0.0
            var point := foot.to_global(Vector3(0, -sole, toe))
            var ring: Vector3 = game.meadow.markers[leg].global_position
            if Vector2(point.x - ring.x, point.z - ring.z).length() > 0.00002:
                return "Foot marker detached at %.4f seconds on leg %d" % [t, leg]
            low = minf(low, point.y)
            clearance = minf(clearance, point.y)
            # At quarter speed, both bracketing keys must be planted.
            if (not planted(clip, h, leg, floorf(tick / 4.0) / 60.0, left_lead)
                or not planted(clip, h, leg, ceilf(tick / 4.0) / 60.0, left_lead)):
                anchors.erase(leg)
                continue
            if clip == 5 and not subframe:
                lifted[leg] = maxf(lifted[leg], foot.to_global(Vector3(0, -sole, 0)).y)
            if not anchors.has(leg):
                anchors[leg] = Vector3(point.x, 0, point.z)
                steps[leg] += 1
            peak[subframe] = maxf(peak[subframe], point.distance_to(anchors[leg]))
        if not subframe and clearance > h * 0.01:
            airborne += 1
    var seeks := samples.keys()
    seeks.reverse()
    for t in seeks:
        game.sample_at(t)
        var replay: Array = game.foot_positions()
        for leg in 4:
            if replay[leg].distance_to(samples[t][leg]) > 0.00001:
                return "Foot pose depended on seek order"
    print(label(clip), " ", seconds, "s, contacts ", steps, ", max slip (key, interpolated) ",
          peak, " m, lowest point ", low, " m, max socket error ", joint_error, " m")
    if clip == 5:
        print("Horse sole centres at push-off (m) ", lifted)
        if lifted.min() < h * 0.002:
            return "Expected each hoof to roll over a fixed toe"
    if steps.min() < seconds or travel < h * seconds:
        return "Insufficient strides or forward motion"
    if clip >= 3 and airborne < seconds:
        return "Gallop lost its airborne phase"
    var tolerance := h * (0.0005 if clip >= 3 else 0.002)
    if peak[0] > 0.00001 or peak[1] > tolerance or low < -tolerance:
        return "Planted foot slid or passed through the trail"
    return ""


func label(clip: int) -> String:
    return ANIMALS[clip % 3] + ("-gallop" if clip >= 3 else "")


func framing(game: Node, clip: int) -> String:
    # Test the screen position of all four contact points through every
    # camera, including the more foreshortened front view.
    var size := root.get_visible_rect().size
    for view in 3:
        game.view = view
        for frame in (roundi(game.durations[clip] * 60) + 1):
            game.sample_at(frame / 60.0)
            for point in game.foot_positions(true):
                var p: Vector2 = game.camera.unproject_position(point) / size
                if p.x < 0.05 or p.x > 0.95 or p.y < 0.12 or p.y > 0.85:
                    return "Foot behind controls at view %d frame %d: %s" % [view, frame, p]
    game.view = 0
    return ""


func render(game: Node, clip: int) -> String:
    game.sample_at([48, 171, 171, 188, 187, 171][clip] / 60.0)
    await RenderingServer.frame_post_draw
    await RenderingServer.frame_post_draw
    var image := root.get_texture().get_image()
    # Compare against a second render with only the painted appendages
    # removed. The imported material's white base can hide the paint
    # even when vertex colours are present and the body looks correct.
    var detail_names := ["ManePoll", "Mane", "ManeWithers"] if clip % 3 == 2 else ["EarL", "EarR"]
    var details: Array[MeshInstance3D] = []
    for part in detail_names:
        var detail := game.models[clip].find_child(part, true, false) as MeshInstance3D
        if not detail:
            return "Missing detail " + part
        detail.visible = false
        details.append(detail)
    await RenderingServer.frame_post_draw
    await RenderingServer.frame_post_draw
    var without := root.get_texture().get_image()
    for detail in details:
        detail.visible = true
    var painted := 0
    var white := 0
    for y in range(90, 600, 2):
        for x in range(60, 1092, 2):
            var c := image.get_pixel(x, y)
            var back := without.get_pixel(x, y)
            if absf(c.r - back.r) + absf(c.g - back.g) + absf(c.b - back.b) > 0.18:
                painted += 1
                if minf(c.r, minf(c.g, c.b)) > 0.8:
                    white += 1
    if painted < 60 or white * 5 > painted:
        return "Ear or mane paint missing (%d bright white out of %d visible samples)" % [white, painted]
    game.models[clip].visible = false
    await RenderingServer.frame_post_draw
    await RenderingServer.frame_post_draw
    var empty := root.get_texture().get_image()
    var coverage := 0
    for y in range(90, 600, 4):
        for x in range(60, 1092, 4):
            var c := image.get_pixel(x, y)
            var bg := empty.get_pixel(x, y)
            if absf(c.r - bg.r) + absf(c.g - bg.g) + absf(c.b - bg.b) > 0.24:
                coverage += 1
    if coverage < 4000:
        return "Too little visible animal geometry: %d samples" % coverage
    if image.save_png("res://footfall-" + label(clip) + ".png") != OK:
        return "Could not save frame"
    return ""


func run() -> void:
    var packed := load("res://main.tscn") as PackedScene
    var scene := packed.instantiate()
    root.add_child(scene)
    scene.playing = false
    var chest: Transform3D
    for i in 6:
        var problem := verify(scene, i, 4)
        if not problem:
            problem = framing(scene, i)
        if i == 0:
            scene.sample_at(1.63)
            chest = scene.models[i].find_child("Chest", true, false).global_transform
        if not problem and "--render" in OS.get_cmdline_user_args():
            problem = await render(scene, i)
        if problem:
            printerr(label(i), ": ", problem)
            quit(1)
            return
    scene.free()
    var custom := packed.instantiate()
    custom.dog_clip = "res://dip.glb"
    custom.dog_gallop = "res://left.glb"
    custom.start_galloping = true
    root.add_child(custom)
    custom.playing = false
    if custom.clip != 3:
        printerr("Did not start in gallop mode")
        quit(1)
        return
    var problem := verify(custom, 3, 2, true)
    if not problem:
        problem = framing(custom, 3)
    if problem:
        printerr("Custom left lead failed: ", problem)
        quit(1)
        return
    problem = verify(custom, 0, 2)
    custom.sample_at(1.63)
    var dip: Transform3D = custom.models[0].find_child("Chest", true, false).global_transform
    if problem or chest.is_equal_approx(dip):
        printerr("Custom clip failed: ", problem)
        quit(1)
        return
    print("Played Footfall and the custom take")
    quit()


func _initialize() -> void:
    run.call_deferred()
