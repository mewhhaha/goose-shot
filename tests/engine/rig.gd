extends SceneTree

# Use Godot's decoded vertex arrays, bind matrices and sampled skeleton.
# Works with the dummy rendering driver used in a headless build.
func _initialize():
    run.call_deferred()

func point(mesh: MeshInstance3D, rig: Skeleton3D, vertex: int) -> Vector3:
    var arrays := mesh.mesh.surface_get_arrays(0)
    var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
    var joints: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
    var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
    var stride := joints.size() / vertices.size()
    var total := Vector3.ZERO
    for i in stride:
        var k: int = vertex * stride + i
        if weights[k] <= 0.0:
            continue
        var bind := joints[k]
        var id := mesh.skin.get_bind_bone(bind)
        if id < 0:
            id = rig.find_bone(mesh.skin.get_bind_name(bind))
        var matrix := rig.global_transform * rig.get_bone_global_pose(id) * mesh.skin.get_bind_pose(bind)
        total += (matrix * vertices[vertex]) * weights[k]
    return total

func verify(scene: Node) -> String:
    var arms := scene.find_children("*", "Skeleton3D", true, false)
    var meshes := scene.find_children("*", "MeshInstance3D", true, false)
    var players := scene.find_children("*", "AnimationPlayer", true, false)
    if arms.size() != 1 or meshes.size() != 1 or players.size() != 1:
        return "missing rig, mesh or clip"
    var arm: Skeleton3D = arms[0]
    var mesh: MeshInstance3D = meshes[0]
    var player: AnimationPlayer = players[0]
    var elbow := arm.find_bone("Elbow")
    if elbow < 0 or arm.get_bone_parent(elbow) != arm.find_bone("Shoulder"):
        return "missing elbow hierarchy"
    if point(mesh,arm,1).distance_to(Vector3(3,0,0)) > 0.0001:
        return "unexpected bind pose"
    player.play(player.get_animation_list()[0])
    for time in [0.0, 0.5, 1.0, 1.5, 2.0]:
        player.seek(time, true)
        var a: float = minf(time,2.0-time)*PI/2
        var y: float = maxf(time-1.0,0)
        var pivot := Vector3(2,y,0)
        var tip := pivot + Vector3(cos(a),sin(a),0)
        var middle := pivot + Vector3(-0.25*sin(a),0.75+0.25*cos(a),0)
        if point(mesh,arm,1).distance_to(tip) > 0.0002 or point(mesh,arm,2).distance_to(middle) > 0.0002:
            return "wrong pose at %s, expected %s and %s, found %s and %s" % [time, tip, middle, point(mesh,arm,1),point(mesh,arm,2)]
    player.stop()
    arm.reset_bone_poses()
    arm.set_bone_pose_rotation(elbow,Quaternion(Vector3.BACK,-PI/2))
    if point(mesh,arm,1).distance_to(Vector3(2,-1,0)) > 0.0001:
        return "could not pose imported elbow"
    return ""

func run():
    for path in ["rig.glb","rig.gltf","translated.gltf"]:
        var doc := GLTFDocument.new()
        var state := GLTFState.new()
        if doc.append_from_file("res://" + path, state) != OK:
            quit(1)
            return
        var scene := doc.generate_scene(state)
        root.add_child(scene)
        var error := verify(scene)
        scene.free()
        if error:
            printerr(path + " " + error)
            quit(1)
            return
    print("Both rig formats passed Godot bind, motion and editable joint checks.")
    quit(0)
