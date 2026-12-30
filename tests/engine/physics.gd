extends SceneTree

const Bodies = preload("res://goose_bodies.gd")

func _initialize():
    run.call_deferred()

func verify(scene: Node) -> String:
    if not scene:
        return "physics scene failed to load"
    if scene.find_children("*", "AnimationPlayer", true, false):
        return "physics must own the transforms exclusively"
    var all := scene.find_children("*", "RigidBody3D", true, false)
    if all.size() != 11 or scene.find_children("*", "CollisionShape3D", true, false).size() != 11:
        return "expected 11 bodies and 11 colliders"
    for body in all:
        body.gravity_scale = 0.0
        var parts := body.find_children("*", "MeshInstance3D", false, false)
        var shapes := body.find_children("*", "CollisionShape3D", false, false)
        if parts.size() != 2 or shapes.size() != 1 or not shapes[0].shape is BoxShape3D:
            return "expected tile, inlay and box under each body"
        if not shapes[0].shape.size.is_equal_approx(Vector3(0.16, 1.08, 0.62)):
            return "wrong collider extent"
        if not is_equal_approx(body.mass, 0.55) or not is_equal_approx(body.physics_material_override.friction, 0.73):
            return "wrong body material or mass"
    root.add_child(scene)
    var first: RigidBody3D = scene.get_node("Domino0")
    var start := first.global_position
    if not start.is_equal_approx(Vector3(-1.84, 0.54, -0.128064)):
        return "wrong initial pose"
    await physics_frame
    first.apply_impulse(Vector3(-0.5, 0, 0), Vector3(0, 0.3, 0))
    for tick in 8:
        await physics_frame
    if first.global_position.x >= start.x - 0.025 or absf(first.rotation.z) < 0.01:
        return "impulse did not move and rotate the first domino"
    for part in first.find_children("*", "MeshInstance3D", false, false):
        if not first.global_transform.is_equal_approx(part.global_transform):
            return "visual detached under physics"
    return ""

func run():
    var scene := Bodies.load_scene("res://cascade.glb")
    var error := await verify(scene)
    if scene:
        scene.free()
    var fixed := Bodies.load_scene("res://static-sphere.glb")
    if not fixed or not fixed.get_node_or_null("Ball") is StaticBody3D:
        error = "sphere needs a static body"
    else:
        var shapes := fixed.find_children("*", "CollisionShape3D", true, false)
        if shapes.size() != 1 or not shapes[0].shape is SphereShape3D or \
                not is_equal_approx(shapes[0].shape.radius, 0.3) or \
                not shapes[0].position.is_equal_approx(Vector3(0.1, 0, 0)):
            error = "wrong sphere collider or local offset"
    if fixed:
        fixed.free()
    var playback := Bodies.load_scene("res://cascade.glb", false)
    if not playback or playback.find_children("*", "PhysicsBody3D", true, false) or \
            playback.find_children("*", "AnimationPlayer", true, false).size() != 1:
        error = "playback must own the transforms exclusively"
    if playback:
        playback.free()
    if error:
        printerr(error)
    else:
        print("Godot physics drove 11 dominoes, tile and inlay stayed attached after an impulse.")
    quit(0 if error.is_empty() else 1)
