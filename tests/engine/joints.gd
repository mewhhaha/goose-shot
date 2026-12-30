extends SceneTree
const Joints = preload("goose_joints.gd")


func hardware(scene: Node3D) -> String:
    if not scene:
        return "Could not load props"
    var hinges := scene.find_children("*", "HingeJoint3D", false, false)
    var locks := scene.find_children("*", "Generic6DOFJoint3D", false, false)
    if hinges.size() != 1 or locks.size() != 1 or scene.find_children("*", "PinJoint3D", false, false).size() != 7:
        return "Missing hinge, pin or fixed joint"
    var hinge: HingeJoint3D = hinges[0]
    if not hinge.exclude_nodes_from_collision or not hinge.get_flag(HingeJoint3D.FLAG_USE_LIMIT) or \
            not is_equal_approx(hinge.get_param(HingeJoint3D.PARAM_LIMIT_LOWER), -1.21) or \
            not is_equal_approx(hinge.get_param(HingeJoint3D.PARAM_LIMIT_UPPER), 0.1) or \
            not is_equal_approx(hinge.get_meta("goose_damping"), 0.65):
        return "Wrong hinge limits, damping or collision policy"
    for axis in ["x", "y", "z"]:
        if not locks[0].get("angular_limit_" + axis + "/enabled") or \
                not locks[0].get("linear_limit_" + axis + "/enabled"):
            return "Missing fixed joint axis"
    root.add_child(scene)
    var door: RigidBody3D = scene.get_node("Door")
    var end: RigidBody3D = scene.get_node("Weight")
    var post: StaticBody3D = scene.get_node("Post")
    var angle := 0.0
    var drift := 0.0
    await physics_frame
    door.apply_impulse(Vector3(0, 0, -2.16), Vector3(0.33, 0.22, 0))
    for tick in 35:
        await physics_frame
        angle = maxf(angle, door.rotation.y)
        drift = maxf(drift, post.position.distance_to(door.transform * Vector3(-0.46, 0, 0)))
    print(ProjectSettings.get_setting("physics/3d/physics_engine"), " hinge ", angle,
          " rad, drift ", drift, " m, weight y ", end.position.y, " m")
    if angle < 1.15 or angle > 1.5 or drift > 0.02 or end.position.y > 0.7 or end.position.y < 0.1:
        return "Unexpected door motion or detached weight"
    return ""


func actor(scene: Node3D) -> String:
    if not scene or scene.find_children("*", "HingeJoint3D", false, false).size() != 4 or \
            scene.find_children("*", "Joint3D", false, false).size() != 9:
        return "Missing ragdoll joints"
    var expected := ["Chest", "Helmet", "LeftArm", "LeftForearm", "RightArm", "RightForearm",
                     "LeftLeg", "LeftShin", "RightLeg", "RightShin"]
    for i in expected.size():
        var body := scene.get_node(expected[i])
        if body.get_meta("goose_joint") != i or not body.get_meta("goose_local") is Transform3D:
            return "Missing body-to-joint association"
    var chest: RigidBody3D = scene.get_node("Chest")
    var pelvis: Transform3D = chest.transform * chest.get_meta("goose_local").affine_inverse()
    if not pelvis.origin.is_equal_approx(Vector3(0, 0.91, 0)) or chest.linear_velocity.length() < 0.7:
        return "Wrong release pose or velocity"
    return ""


func run():
    var scene := Joints.load_scene("res://hardware.glb", "res://hardware.json")
    var problem := await hardware(scene)
    if scene:
        scene.free()
    var robot := Joints.load_scene("res://actor.glb", "res://actor.json")
    if not problem:
        problem = actor(robot)
    if robot:
        robot.free()
    for key in ["duplicate", "axis", "binding", "index", "limits", "pivot"]:
        var invalid := Joints.load_scene("res://actor.glb", "res://%s.json" % key)
        if invalid:
            invalid.free()
            problem = "Malformed joint metadata accepted for " + key
    var playback := Joints.load_scene("res://actor.glb", "", false)
    if not playback or playback.find_children("*", "PhysicsBody3D", true, false) or \
            playback.find_children("*", "Joint3D", true, false):
        problem = "Playback must not add physics owners"
    if playback:
        playback.free()
    if problem:
        printerr(problem)
    quit(0 if problem.is_empty() else 1)


func _initialize():
    run.call_deferred()
