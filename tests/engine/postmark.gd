extends SceneTree


func read_model(path: String) -> Node:
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file("res://" + path, state) != OK:
        return null
    var model := doc.generate_scene(state, 60, false, false)
    if not model:
        return null
    root.add_child(model)
    # Godot 4.7.2 keeps COLOR_0 but can disable it on imported materials.
    # All three painted meshes share a dedicated white "Markings" material.
    for name in ["Face", "Brush", "Tunic"]:
        var part: MeshInstance3D = model.find_child(name, true, false)
        if not part or not part.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]:
            return null
        var mat: BaseMaterial3D = part.get_active_material(0)
        mat.vertex_color_use_as_albedo = true
    for path0 in ["Pelvis/Chest/ShoulderL/ElbowL/Grip/MailSocket/Letter/WaxSeal",
                  "Pelvis/Chest/ShoulderR/ElbowR/Paw",
                  "Pelvis/Chest/Head/Jaw/LipPlane/Mouth", "Pelvis/Chest/Head/EyeR/IrisR",
                  "Pelvis/HipL/KneeL/FootL/SoleL", "Pelvis/HipR/KneeR/FootR/SoleR"]:
        if not model.has_node(path0):
            return null
    var players := model.find_children("*", "AnimationPlayer", true, false)
    if players.size() != 1:
        return null
    var player: AnimationPlayer = players[0]
    var names := player.get_animation_list()
    if names.size() != 1 or not is_equal_approx(player.get_animation(names[0]).length, 3.0):
        return null
    player.speed_scale = 0
    player.play(names[0])
    return model


func verify(scene: Node, tall: bool, plain: Node) -> String:
    var pelvis: Node3D = scene.get_node("Pelvis")
    var chest: Node3D = pelvis.get_node("Chest")
    var grip: Node3D = chest.get_node("ShoulderL/ElbowL/Grip")
    var letter: Node3D = grip.get_node("MailSocket/Letter")
    var paw: Node3D = chest.get_node("ShoulderR/ElbowR/Paw")
    var jaw: Node3D = chest.get_node("Head/Jaw")
    var mouth: Node3D = jaw.get_node("LipPlane/Mouth")
    var iris: Node3D = chest.get_node("Head/EyeR/IrisR")
    var feet: Array[Node3D] = [pelvis.get_node("HipL/KneeL/FootL"), pelvis.get_node("HipR/KneeR/FootR")]
    var soles: Array[Node3D] = [feet[0].get_node("SoleL"), feet[1].get_node("SoleR")]
    var arms := scene.find_children("*", "Skeleton3D", true, false)
    if arms.size() != 1:
        return "Expected one skeleton shared by all garments and the brush"
    var arm: Skeleton3D = arms[0]
    var joints: Array[Node3D] = []
    for bone in arm.get_bone_count():
        var logical := arm.get_bone_name(bone).trim_prefix("Skin_0_")
        var joint: Node3D = scene.find_child(logical, true, false)
        if not joint:
            return "Missing logical joint " + logical
        joints.append(joint)
    for part in ["BootL", "BootR", "TrouserL", "TrouserR", "Brush", "Tunic"]:
        var garment: MeshInstance3D = scene.find_child(part, true, false)
        if not garment or not garment.skin or garment.get_node(garment.skeleton) != arm:
            return "Unbound surface " + part
    var player: AnimationPlayer = scene.find_children("*", "AnimationPlayer", true, false)[0]
    var control: AnimationPlayer = plain.find_children("*", "AnimationPlayer", true, false)[0]
    var thigh := 0.326 if tall else 0.18
    var shin := 0.246 if tall else 0.225
    var width := 0.124 if tall else 0.099
    for foot in feet:
        if absf(foot.get_parent().position.y + thigh) > 0.00001 or absf(foot.position.y + shin) > 0.00001:
            return "Incorrect leg lengths"
    var boot_error := [0.0, 0.0]
    var ankle_error := [0.0, 0.0]
    var lowest := 0.0
    # From the cue centres, expressed as mouth width, height and jaw rotation.
    var cues := {12: Vector3(0.053, 0.009, 0), 42: Vector3(0.053, 0.004, 0),
        66: Vector3(0.053, 0.04155, 0.2139), 86: Vector3(0.06848, 0.0176, 0.0817),
        198: Vector3(0.028, 0.031, 0.17), 336: Vector3(0.053, 0.009, 0)}
    for tick in 361:
        var time := tick / 120.0
        player.seek(time, true)
        control.seek(time, true)
        for bone in joints.size():
            var posed := arm.global_transform * arm.get_bone_global_pose(bone)
            var logical := joints[bone].global_transform
            if (posed.origin.distance_to(logical.origin) > 0.00001
                or absf(posed.basis.get_rotation_quaternion().dot(logical.basis.get_rotation_quaternion())) < 0.99999):
                return "Skin and socket transforms diverged at %d, %s" % [tick, joints[bone].name]
        if absf(pelvis.global_position.z - (time * 0.54 - 0.81)) > 0.00001:
            return "Wrong root travel"
        if tick == 0 and absf(pelvis.global_position.y - (0.07 + 0.975 * (thigh + shin) - 0.027)) > 0.00001:
            return "Pelvis did not follow new leg lengths"
        var local := grip.global_transform.affine_inverse() * letter.global_transform
        if local.origin.distance_to(Vector3(0.129, 0.027, 0.042)) > 0.00001 or not local.basis.is_equal_approx(Basis.IDENTITY):
            return "Letter slipped in the paw"
        if chest.to_local(grip.global_position).distance_to(Vector3(-0.217, 0.105, 0.242)) > 0.00001:
            return "Grip did not follow the chest"
        if tick in cues and Vector3(mouth.scale.x, mouth.scale.y, jaw.rotation.x).distance_to(cues[tick]) > 0.0001:
            return "Cues lost at tick %d" % tick
        if tick == 105 and iris.scale.y > 0.005:
            return "Missing blink"
        if tick > 84 and tick < 240 and chest.to_local(paw.global_position).y < 0.36:
            return "Greeting arm dropped during the wave"
        if not tall:
            for node in [letter, feet[0], feet[1]]:
                var idle: Node3D = plain.get_node(scene.get_path_to(node))
                if not node.global_transform.is_equal_approx(idle.global_transform):
                    return "Disabling wave and dialogue moved " + node.name
            if tick == 198:
                var resting: Node3D = plain.get_node(scene.get_path_to(paw))
                var quiet: Node3D = plain.get_node(scene.get_path_to(mouth))
                if resting.global_position.distance_to(paw.global_position) < 0.5 or quiet.scale.y > 0.01:
                    return "Wave or dialogue switch had no effect"
        for side in 2:
            var n := 2 * floori(time - side * 0.5) + side
            var stance := time * 2 - n <= 1
            var target := Vector3((2 * side - 1) * width, 0.07, (n - 2.5) * 0.27)
            var ankle := feet[side].global_position
            var key := tick % 2
            if stance:
                ankle_error[key] = maxf(ankle_error[key], ankle.distance_to(target))
            # A single point at the toe can miss heel lift or roll about
            # the boot's long axis. Bound the full sole, including swing.
            for x in [-0.079, 0.079]:
                for z in [-0.1195, 0.1195]:
                    var point := soles[side].to_global(Vector3(x, -0.019, z))
                    lowest = minf(lowest, point.y)
                    if stance:
                        var goal := target + Vector3(x, -0.07, 0.04 + z)
                        boot_error[key] = maxf(boot_error[key], point.distance_to(goal))
    print("Tall=", tall, " max ankle error (key, halfway) ", ankle_error,
          " m, sole corners ", boot_error, " m, lowest corner ", lowest, " m")
    if maxf(ankle_error[0], boot_error[0]) > 0.00001 or maxf(ankle_error[1], boot_error[1]) > 0.0001 or lowest < -0.0001:
        return "Plant slipped or boot passed through the floor"
    return ""


func render_check(scene: Node, tall: bool) -> String:
    var view := SubViewport.new()
    view.size = Vector2i(360, 400)
    view.transparent_bg = true
    view.own_world_3d = true
    view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    root.add_child(view)
    scene.reparent(view)
    var camera := Camera3D.new()
    camera.projection = Camera3D.PROJECTION_ORTHOGONAL
    camera.size = 1.7 if tall else 1.55
    view.add_child(camera)
    camera.current = true
    var light := DirectionalLight3D.new()
    light.rotation_degrees = Vector3(-35, -25, 0)
    view.add_child(light)
    var env := Environment.new()
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color(0.66, 0.78, 0.86)
    env.ambient_light_energy = 0.55
    camera.environment = env
    var player: AnimationPlayer = scene.find_children("*", "AnimationPlayer", true, false)[0]
    var counts := []
    for frame in [0, 76, 158, 76]:
        player.seek(frame / 60.0, true)
        var focus := Vector3(0, 0.705 if tall else 0.62, scene.get_node("Pelvis").global_position.z)
        camera.look_at_from_position(focus + Vector3(-1.28, 0.52, 3.8), focus)
        await RenderingServer.frame_post_draw
        await RenderingServer.frame_post_draw
        var image := view.get_texture().get_image()
        image.save_png("res://postmark-%s-%d.png" % ["tall" if tall else "short", frame])
        var bounds := image.get_used_rect()
        if bounds.size.y < 280 or not Rect2i(2, 2, 356, 396).encloses(bounds):
            return "Missing or clipped model"
        var painted := 0
        for y in range(85, 130):
            for x in range(135, 225):
                var c := image.get_pixel(x, y)
                if c.r > c.g + 0.18:
                    painted += 1
        if painted < 500:
            return "Missing red forehead markings"
        var raised := 0
        for y in range(65, 155):
            for x in range(254, 360):
                raised += int(image.get_pixel(x, y).a > 0.5)
        counts.append(raised)
    print("Raised paw region, occupied pixels ", counts)
    if counts[1] < maxi(counts[0], counts[2]) + 500 or counts[1] != counts[3]:
        return "Rendered arm did not rise or replay"
    view.free()
    return ""


func run():
    var control := read_model("control.glb")
    for path in ["postmark.glb", "tall.glb"]:
        var scene := read_model(path)
        var tall: bool = path == "tall.glb"
        var issue := "Missing model or clip"
        if scene and control:
            issue = verify(scene, tall, control)
            if not issue and "--render" in OS.get_cmdline_user_args():
                issue = await render_check(scene, tall)
            else:
                scene.free()
        if issue:
            printerr(path + " " + issue)
            quit(1)
            return
    print("Replayed Postmark and verified both builds across 361 samples each.")
    quit(0)


func _initialize():
    run.call_deferred()
