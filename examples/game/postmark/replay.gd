extends Node3D

var controls := preload("controls.gd").new()
var camera := Camera3D.new()
var lanes: Array[Node3D] = []
var roots: Array[Node3D] = []
var players: Array[AnimationPlayer] = []
var time := 0.0
var playing := true
var mode := 0


func studio() -> void:
    camera.projection = Camera3D.PROJECTION_ORTHOGONAL
    add_child(camera)
    camera.current = true
    var env := Environment.new()
    env.background_mode = Environment.BG_COLOR
    env.background_color = Color("195263")
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color("d3e1f4")
    env.ambient_light_energy = 0.375
    camera.environment = env
    var sun := DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(-42, -31, 0)
    sun.light_color = Color("fff0d6")
    sun.light_energy = 0.665
    sun.shadow_enabled = true
    sun.directional_shadow_max_distance = 15
    add_child(sun)
    var rim := DirectionalLight3D.new()
    rim.rotation_degrees = Vector3(-16, 136, 0)
    rim.light_color = Color("aecfe6")
    rim.light_energy = 0.438
    add_child(rim)


func dock(lane: Node3D) -> void:
    var board := BoxMesh.new()
    board.size = Vector3(1.09, 0.06, 0.263)
    var wood := StandardMaterial3D.new()
    wood.vertex_color_use_as_albedo = true
    wood.roughness = 0.8
    board.material = wood
    var boards := MultiMesh.new()
    boards.transform_format = MultiMesh.TRANSFORM_3D
    boards.mesh = board
    boards.use_colors = true
    boards.instance_count = 22
    for i in boards.instance_count:
        var p := Vector3(0, -0.03, (i - 10.5) * 0.27)
        boards.set_instance_transform(i, Transform3D(Basis.IDENTITY, p))
        boards.set_instance_color(i, Color("835431") if i % 3 == 2 else Color("966240"))
    var pier := MultiMeshInstance3D.new()
    pier.multimesh = boards
    lane.add_child(pier)


func courier(path: String) -> bool:
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file(path, state) != OK:
        return false
    var model := doc.generate_scene(state, 60, false, false) as Node3D
    if not model or not model.has_node("Pelvis"):
        return false
    var clips := model.find_children("*", "AnimationPlayer", true, false)
    if clips.size() != 1:
        return false
    var player: AnimationPlayer = clips[0]
    var names := player.get_animation_list()
    if names.size() != 1 or not is_equal_approx(player.get_animation(names[0]).length, 3.0):
        return false
    # Godot 4.7.2 retains the GLB color arrays but does not always enable
    # them on the two meshes sharing the white Markings material.
    for part in ["Face", "Brush"]:
        var node: MeshInstance3D = model.find_child(part, true, false)
        var paint: BaseMaterial3D = node.get_active_material(0)
        paint.vertex_color_use_as_albedo = true
    var lane := Node3D.new()
    add_child(lane)
    lane.rotation.y = 0.325
    lane.add_child(model)
    dock(lane)
    lanes.append(lane)
    players.append(player)
    roots.append(model.get_node("Pelvis"))
    player.speed_scale = 0
    player.play(names[0])
    return true


func sample_at(seconds: float) -> void:
    time = clampf(seconds, 0, 3)
    for i in 2:
        players[i].seek(time, true)
        var lane := lanes[i]
        lane.visible = mode == 0 or mode == i + 1
        var center := (i * 2 - 1) * 0.707 if mode == 0 else 0.0
        # The boards and actor share a transform. Track forward travel
        # while retaining the side-to-side sway and planted world contacts.
        lane.position = Vector3(center, 0, 0) - lane.basis.z * roots[i].position.z
    var focus := Vector3(0, 0.611 if mode == 1 else 0.68, 0)
    camera.size = 1.85 if mode == 1 else 2.035
    camera.look_at_from_position(focus + Vector3(0, 0.51, 4), focus)
    controls.update_state(roundi(time * 60), playing, mode)


func toggle() -> void:
    playing = not playing
    sample_at(time)


func replay() -> void:
    playing = true
    sample_at(0)


func cycle() -> void:
    mode = (mode + 1) % 3
    sample_at(time)


func scrub(tick: float) -> void:
    playing = false
    sample_at(tick / 60.0)


func _ready() -> void:
    studio()
    if not courier("res://compact.glb") or not courier("res://tall.glb"):
        push_error("Could not load Postmark. Keep both GLBs beside the project.")
        set_process(false)
        set_process_unhandled_key_input(false)
        return
    add_child(controls)
    controls.toggle.pressed.connect(toggle)
    controls.restart.pressed.connect(replay)
    controls.view.pressed.connect(cycle)
    controls.slider.value_changed.connect(scrub)
    replay()


func _unhandled_key_input(event: InputEvent) -> void:
    if event is InputEventKey and event.pressed:
        match event.keycode:
            KEY_LEFT: scrub(roundi(time * 60) - 1)
            KEY_RIGHT: scrub(roundi(time * 60) + 1)
            KEY_SPACE: if not event.echo: toggle()
            KEY_R: if not event.echo: replay()
            KEY_V: if not event.echo: cycle()


func _process(delta: float) -> void:
    if playing:
        sample_at(fmod(time + delta, 3.0))
