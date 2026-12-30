extends SceneTree

func verify() -> String:
    var args := OS.get_cmdline_user_args()
    if args.size() != 1:
        return "expected dialogue.glb"
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file(args[0], state) != OK:
        return "could not load dialogue.glb"
    var scene := doc.generate_scene(state)
    root.add_child(scene)
    var players := scene.find_children("*", "AnimationPlayer", true, false)
    var meshes := scene.find_children("*", "MeshInstance3D", true, false)
    if players.size() != 1:
        return "expected an animation player"
    var player: AnimationPlayer = players[0]
    var face: MeshInstance3D
    for mesh in meshes:
        if mesh.get_blend_shape_count() == 4:
            face = mesh
    if not face or not player.has_animation("Dialogue"):
        return "missing face shapes or Dialogue animation"
    var curves := ["press", "open", "purse", "blink"]
    # Independent checks at consonants, vowels, envelope overlaps and a pause.
    var expected := {
        0.1: [1, 0, 0, 0],
        0.2: [0.5, 0.4, 0, 0],
        0.35: [0, 0.8, 0, 0],
        0.7: [0, 0, 0, 1],
        1.0: [0, 0, 1, 0],
        1.15: [0, 0.5, 0.5, 0],
        1.35: [0, 1, 0, 0],
        1.65: [0.9, 0, 0, 0],
        1.9: [0, 0, 0, 0],
    }
    player.play("Dialogue")
    for t in expected:
        player.seek(t, true)
        for i in curves.size():
            var index := face.find_blend_shape_by_name(curves[i])
            if index < 0:
                return "missing curve " + curves[i]
            var value := face.get_blend_shape_value(index)
            if not is_finite(value) or absf(value - expected[t][i]) > 0.0001:
                return "%s at %f had weight %f" % [curves[i], t, value]
    return ""

func run():
    var error := verify()
    if error:
        push_error(error)
        quit(1)
    else:
        print("Godot confirmed three dialogue curves and the independent blink")
        quit(0)

func _initialize():
    run.call_deferred()
