extends RefCounted

# Load a fresh glTF scene in one of two mutually exclusive modes.
# Install bodies before entering the scene tree so no animation can run
# between loading a pose and the physics server taking ownership.
static func load_scene(path: String, simulate: bool = true) -> Node:
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file(path, state) != OK:
        return null
    var scene := doc.generate_scene(state)
    if not scene or not simulate:
        return scene
    for player in scene.find_children("*", "AnimationPlayer", true, false):
        player.free()
    var nodes: Array = state.json.get("nodes", [])
    for i in nodes.size():
        var extras = nodes[i].get("extras")
        if not extras is Dictionary or not extras.has("goose_body"):
            continue
        var root := state.get_scene_node(i)
        var data = extras.goose_body
        if not root or root.get_parent() != scene or not data is Dictionary or \
                not install(root, data):
            push_error("Unsupported goose_body on glTF node %d" % i)
            scene.free()
            return null
    return scene

static func number(value) -> bool:
    return (value is float or value is int) and is_finite(value)

static func vector(values) -> Vector3:
    if values is Array and values.size() == 3 and number(values[0]) and \
            number(values[1]) and number(values[2]):
        return Vector3(values[0], values[1], values[2])
    return Vector3.INF

static func install(old: Node3D, data: Dictionary) -> bool:
    if data.get("version") != 1 or old is MeshInstance3D or \
            old.find_children("*", "MeshInstance3D", true, false).is_empty():
        return false
    if not old.transform.is_finite() or not old.scale.is_equal_approx(Vector3.ONE) or \
            not old.basis.is_conformal():
        return false
    for key in ["mass", "friction", "restitution"]:
        if not number(data.get(key)) or data[key] < 0:
            return false
    var offset := vector(data.get("offset"))
    var velocity := vector(data.get("velocity"))
    var spin := vector(data.get("angular_velocity"))
    if data.restitution > 1 or not offset.is_finite() or not velocity.is_finite() or not spin.is_finite():
        return false
    var shape: Shape3D
    match data.get("shape"):
        "box":
            var half := vector(data.get("half"))
            if not half.is_finite() or half[half.min_axis_index()] <= 0:
                return false
            var box := BoxShape3D.new()
            box.size = 2 * half
            shape = box
        "sphere":
            if not number(data.get("radius")) or data.radius <= 0:
                return false
            var ball := SphereShape3D.new()
            ball.radius = data.radius
            shape = ball
        _:
            return false
    var material := PhysicsMaterial.new()
    material.friction = data.friction
    material.bounce = data.restitution
    var body: PhysicsBody3D
    if data.mass == 0:
        var fixed := StaticBody3D.new()
        fixed.physics_material_override = material
        body = fixed
    else:
        var moving := RigidBody3D.new()
        moving.mass = data.mass
        moving.linear_velocity = velocity
        moving.angular_velocity = spin
        moving.physics_material_override = material
        body = moving
    body.transform = old.transform
    var label := old.name
    old.replace_by(body)
    old.free()
    body.name = label
    var collider := CollisionShape3D.new()
    collider.shape = shape
    collider.position = offset
    body.add_child(collider)
    return true
