extends SceneTree

func _initialize():
    run.call_deferred()

func verify(scene: Node, skinned: bool) -> String:
    var players := scene.find_children("*", "AnimationPlayer", true, false)
    if players.size() != 1:
        return "missing player"
    var player: AnimationPlayer = players[0]
    for name in ["Idle", "Walk", "InPlace"]:
        if not player.has_animation(name) or not is_equal_approx(player.get_animation(name).length,1.0):
            return "missing action or wrong duration " + name
    var bones := scene.find_children("*", "Skeleton3D", true, false)
    var prop := scene.get_node_or_null("Walker")
    if (skinned and bones.size() != 1) or (not skinned and not prop):
        return "missing walker"
    var meters := 0.0
    for cycle in 5:
        for name in ["Walk", "Idle", "InPlace"]:
            player.play(name)
            var previous := Vector3.ZERO
            for key in 61:
                player.seek(key / 60.0, true)
                var pose: Vector3 = bones[0].get_bone_pose_position(bones[0].find_bone("Hip")) if skinned else prop.position
                if (key == 0 or name != "Walk") and pose.length() > 0.0001:
                    return "drift after switching to " + name
                if name == "Walk" and key == 30 and absf(pose.x - 0.4) > 0.0001:
                    return "wrong walk midpoint"
                meters += (pose-previous).x
                previous = pose
        if absf(meters - cycle - 1) > 0.0001:
            return "wrong cumulative root travel"
    return ""

func run():
    for path in ["actions.glb","rig-actions.glb"]:
        var doc := GLTFDocument.new()
        var state := GLTFState.new()
        if doc.append_from_file("res://" + path, state) != OK:
            quit(1)
            return
        # Keep stationary channels so Idle resets the animated root.
        var scene := doc.generate_scene(state, 30, false, false)
        root.add_child(scene)
        var error := verify(scene,path.begins_with("rig"))
        scene.free()
        if error:
            printerr(path + " " + error)
            quit(1)
            return
    print("Five Walk cycles traveled five metres, Idle and InPlace did not drift.")
    quit(0)
