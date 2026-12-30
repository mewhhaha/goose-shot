extends RefCounted

# A detached physics scene receives both the body nodes and the constraints
# before entering the tree. Playback mode never installs either.
const Bodies = preload("goose_bodies.gd")


static func load_scene(path: String, companion: String, simulate: bool = true) -> Node:
    var scene := Bodies.load_scene(path, simulate)
    if not scene or not simulate:
        return scene
    var data = JSON.parse_string(FileAccess.get_file_as_string(companion))
    if not data is Dictionary or not install(scene, data):
        scene.free()
        return null
    return scene


static func index(value, count: int) -> bool:
    return Bodies.number(value) and value >= 0 and value < count and value == floor(value)


static func frame(data):
    if not data is Dictionary:
        return null
    var offset := Bodies.vector(data.get("offset"))
    var q = data.get("rotation")
    if not offset.is_finite() or not q is Array or q.size() != 4:
        return null
    for value in q:
        if not Bodies.number(value):
            return null
    var turn := Quaternion(q[0], q[1], q[2], q[3])
    if not turn.is_normalized():
        return null
    return Transform3D(Basis(turn.normalized()), offset)


static func constraint(data, bodies: Array) -> Joint3D:
    if not data is Dictionary or not index(data.get("a"), bodies.size()) or \
            not index(data.get("b"), bodies.size()) or data.a == data.b:
        return null
    if not data.get("collide") is bool or not Bodies.number(data.get("lower")) or \
            not Bodies.number(data.get("upper")) or not Bodies.number(data.get("damping")):
        return null
    if data.lower < -PI - 0.000001 or data.upper > PI + 0.000001 or \
            data.lower > data.upper or data.damping < 0:
        return null
    var a: PhysicsBody3D = bodies[int(data.a)]
    var b: PhysicsBody3D = bodies[int(data.b)]
    if not (a is RigidBody3D or b is RigidBody3D):
        return null
    var local_a = frame(data.get("local_a"))
    var local_b = frame(data.get("local_b"))
    if local_a == null or local_b == null:
        return null
    var pivot: Transform3D = a.transform * local_a
    var second: Transform3D = b.transform * local_b
    # Joint3D builds both local frames from a single initial world pivot.
    if pivot.origin.distance_to(second.origin) > 0.0001:
        return null
    var kind = data.get("kind")
    if kind != "ball" and not pivot.basis.is_equal_approx(second.basis):
        return null
    if kind != "hinge" and (absf(data.lower + PI) > 0.000001 or absf(data.upper - PI) > 0.000001):
        return null
    var joint: Joint3D
    match kind:
        "ball":
            joint = PinJoint3D.new()
        "hinge":
            var hinge := HingeJoint3D.new()
            hinge.set_flag(HingeJoint3D.FLAG_USE_LIMIT, data.lower > -PI or data.upper < PI)
            # Godot reports A relative to B, the reverse of Goose's sign.
            hinge.set_param(HingeJoint3D.PARAM_LIMIT_LOWER, -data.upper)
            hinge.set_param(HingeJoint3D.PARAM_LIMIT_UPPER, -data.lower)
            joint = hinge
        "fixed":
            if data.damping != 0:
                return null
            var lock := Generic6DOFJoint3D.new()
            for axis in ["x", "y", "z"]:
                var linear: String = "linear_limit_" + axis
                var angular: String = "angular_limit_" + axis
                lock.set(linear + "/enabled", true)
                lock.set(angular + "/enabled", true)
                for end in ["lower", "upper"]:
                    lock.set(linear + "/" + end + "_distance", 0.0)
                    lock.set(angular + "/" + end + "_angle", 0.0)
            joint = lock
        _:
            return null
    joint.node_a = NodePath("../" + String(a.name))
    joint.node_b = NodePath("../" + String(b.name))
    joint.transform = pivot
    joint.exclude_nodes_from_collision = not data.collide
    # Godot has no equivalent per-axis exponential decay on all joint types.
    joint.set_meta("goose_damping", data.damping)
    return joint


static func install(scene: Node, data: Dictionary) -> bool:
    if data.get("version") != 1 or not data.get("bodies") is Array or data.bodies.is_empty() or \
            not data.get("joints") is Array or not data.get("bindings") is Array or \
            not index(data.get("skeleton_size"), 2147483648):
        return false
    var named := {}
    for child in scene.get_children():
        if child is PhysicsBody3D:
            named[String(child.name)] = child
    var bodies := []
    for label in data.bodies:
        if not label is String or not named.has(label):
            return false
        bodies.append(named[label])
        named.erase(label)
    if not named.is_empty():
        return false
    var used := {}
    for pair in data.bindings:
        if not pair is Dictionary or not index(pair.get("body"), bodies.size()) or \
                not index(pair.get("joint"), int(data.skeleton_size)) or used.has(pair.joint):
            return false
        used[pair.joint] = true
        var body: PhysicsBody3D = bodies[int(pair.body)]
        var local = frame(pair.get("local"))
        if local == null or not body is RigidBody3D or body.has_meta("goose_joint"):
            return false
        body.set_meta("goose_joint", int(pair.joint))
        body.set_meta("goose_local", local)
    for record in data.joints:
        var joint := constraint(record, bodies)
        if not joint:
            return false
        scene.add_child(joint)
    return true
