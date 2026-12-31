extends SceneTree

const ANIMALS := ["dog", "cat", "horse"]


# Predict support independently of the played poses. Integrate the walk-to-trot
# change of cadence and blend each phase along the shorter arc around the cycle.
func planted(species: int, h: float, leg: int, t: float) -> bool:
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


func verify(game: Node, species: int, seconds: int) -> String:
    game.select(species)
    if game.durations[species] != seconds or game.controls.slider.max_value != seconds * 60:
        return "Wrong duration or last frame"
    var model: Node3D = game.models[species]
    var arms := model.find_children("*", "Skeleton3D", true, false)
    var coat := model.find_child("Coat", true, false) as MeshInstance3D
    if arms.size() != 1 or not coat or not coat.skin or coat.get_node(coat.skeleton) != arms[0]:
        return "Coat detached from skeleton"
    var arm: Skeleton3D = arms[0]
    var sockets: Array[Node3D] = []
    for bone in arm.get_bone_count():
        var name := arm.get_bone_name(bone).trim_prefix("Skin_0_")
        sockets.append(model.find_child(name, true, false) as Node3D)
    if sockets.size() != 25 or null in sockets:
        return "Missing logical joints"
    var h: float = [0.55, 0.25, 1.40][species]
    var sole: float = h * [0.075, 0.08, 0.085][species]
    var anchors := {}
    var steps := [0, 0, 0, 0]
    var peak := [0.0, 0.0]
    var low := 0.0
    var travel := 0.0
    var joint_error := 0.0
    for tick in (seconds * 120 + 1):
        var t := tick / 120.0
        game.sample_at(t)
        for bone in sockets.size():
            var pose := arm.global_transform * arm.get_bone_global_pose(bone)
            var logical := sockets[bone].global_transform
            # Near 90 degrees Godot rounds the cat's rigid hock to a right
            # angle while Skeleton3D preserves the original quaternion.
            joint_error = maxf(joint_error, pose.origin.distance_to(logical.origin))
            if (joint_error > 0.00015
                or absf(pose.basis.get_rotation_quaternion().dot(logical.basis.get_rotation_quaternion())) < 0.99999):
                return "Skin and %s diverged at %.4f seconds" % [sockets[bone].name, t]
        var z: float = game.roots[species].position.z - game.start_z[species]
        if tick > 0 and z <= travel:
            return "Root stalled or reversed at %.4f seconds" % t
        travel = z
        var half := tick % 2
        for leg in 4:
            var foot: Node3D = game.feet[species][leg]
            var point := foot.to_global(Vector3(0, -sole, 0))
            low = minf(low, point.y)
            # For a halfway sample, both bracketing keys must be planted.
            if not planted(species, h, leg, t - half / 120.0) or not planted(species, h, leg, t + half / 120.0):
                anchors.erase(leg)
                continue
            if not anchors.has(leg):
                anchors[leg] = Vector3(point.x, 0, point.z)
                steps[leg] += 1
            peak[half] = maxf(peak[half], point.distance_to(anchors[leg]))
    print(ANIMALS[species], " ", seconds, "s, contacts ", steps, ", max slip (key, halfway) ",
          peak, " m, lowest point ", low, " m, max socket error ", joint_error, " m")
    if steps.min() < seconds or travel < h * seconds:
        return "Insufficient strides or forward motion"
    if peak[0] > 0.00001 or peak[1] > h * 0.002 or low < -h * 0.002:
        return "Planted foot slid or passed through the trail"
    return ""


func framing(game: Node, species: int) -> String:
    # Test the screen position of all four contact points through every
    # camera, including the more foreshortened front view.
    var size := root.get_visible_rect().size
    for view in 3:
        game.view = view
        for frame in 241:
            game.sample_at(frame / 60.0)
            for foot in game.feet[species]:
                var sole: float = game.HEIGHTS[species] * game.SOLES[species]
                var p: Vector2 = game.camera.unproject_position(foot.to_global(Vector3(0, -sole, 0))) / size
                if p.x < 0.05 or p.x > 0.95 or p.y < 0.12 or p.y > 0.85:
                    return "Foot behind controls at view %d frame %d: %s" % [view, frame, p]
    game.view = 0
    return ""


func render(game: Node, species: int) -> String:
    game.sample_at(0.8 if species == 0 else 2.85)
    await RenderingServer.frame_post_draw
    await RenderingServer.frame_post_draw
    var image := root.get_texture().get_image()
    game.models[species].visible = false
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
    if image.save_png("res://footfall-" + ANIMALS[species] + ".png") != OK:
        return "Could not save frame"
    return ""


func run() -> void:
    var packed := load("res://main.tscn") as PackedScene
    var scene := packed.instantiate()
    root.add_child(scene)
    scene.playing = false
    var chest: Transform3D
    for i in 3:
        var problem := verify(scene, i, 4)
        if not problem:
            problem = framing(scene, i)
        if i == 0:
            scene.sample_at(1.63)
            chest = scene.models[i].find_child("Chest", true, false).global_transform
        if not problem and "--render" in OS.get_cmdline_user_args():
            problem = await render(scene, i)
        if problem:
            printerr(ANIMALS[i], ": ", problem)
            quit(1)
            return
    scene.free()
    var custom := packed.instantiate()
    custom.dog_clip = "res://dip.glb"
    root.add_child(custom)
    custom.playing = false
    var problem := verify(custom, 0, 2)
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
