extends Node3D

# Replace a path in the inspector to review another exported Footfall take.
@export_file("*.glb") var dog_clip := "res://dog.glb"
@export_file("*.glb") var cat_clip := "res://cat.glb"
@export_file("*.glb") var horse_clip := "res://horse.glb"
@export_enum("Dog", "Cat", "Horse") var start_animal := 0

const HEIGHTS := [0.55, 0.25, 1.40]
const SOLES := [0.075, 0.08, 0.085]
const VIEWS := [0.38, 0.0, 1.08]
const SPEEDS := [1.0, 0.5, 0.25]
const HZ := 60.0

var models: Array[Node3D] = []
var roots: Array[Node3D] = []
var players: Array[AnimationPlayer] = []
var feet: Array[Array] = []
var durations: Array[float] = []
var start_z: Array[float] = []
var camera := Camera3D.new()
var meadow := preload("meadow.gd").new()
var controls := preload("controls.gd").new()
var animal := 0
var view := 0
var speed := 0
var contacts := false
var playing := true
var time := 0.0


func add_clip(path: String) -> bool:
    # Direct GLB loading works in a freshly unpacked folder and after import.
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file(path, state) != OK:
        return false
    var model := doc.generate_scene(state, HZ, false, false) as Node3D
    if not model:
        return false
    var clips := model.find_children("*", "AnimationPlayer", true, false)
    var coat := model.find_child("Coat", true, false) as MeshInstance3D
    var root := model.get_node_or_null("Pelvis") as Node3D
    var pivots: Array[Node3D] = []
    for label in ["ForeL", "ForeR", "HindL", "HindR"]:
        pivots.append(model.find_child(label, true, false) as Node3D)
    if not root or not coat or null in pivots or clips.size() != 1:
        model.free()
        return false
    var player: AnimationPlayer = clips[0]
    var names := player.get_animation_list()
    if names.size() != 1 or player.get_animation(names[0]).length <= 0.0:
        model.free()
        return false
    # Goose exports linear vertex paint. The Compatibility renderer shades
    # in sRGB, so only that backend needs a transfer before lighting.
    var paint := ShaderMaterial.new()
    paint.shader = Shader.new()
    paint.shader.code = """
        shader_type spatial;
        void vertex() {
            if (OUTPUT_IS_SRGB) {
                vec3 c = COLOR.rgb;
                COLOR.rgb = mix(12.92*c, 1.055*pow(c, vec3(1./2.4))-0.055, step(0.0031308, c));
            }
        }
        void fragment() { ALBEDO = COLOR.rgb; ROUGHNESS = 0.83; }
    """
    coat.material_override = paint
    add_child(model)
    player.speed_scale = 0
    player.play(names[0])
    player.seek(0, true)
    models.append(model)
    roots.append(root)
    feet.append(pivots)
    players.append(player)
    durations.append(player.get_animation(names[0]).length)
    start_z.append(root.position.z)
    return true


func sample_at(seconds: float) -> void:
    time = clampf(seconds, 0, durations[animal])
    players[animal].seek(time, true)
    var h: float = HEIGHTS[animal]
    var travel := roots[animal].position.z - start_z[animal]
    # Follow the horizontal travel. Preserve the gait's bounce and sway.
    var aim := Vector3(0, [0.82, 0.985, 0.92][animal] * h, travel + 0.11 * h)
    var yaw: float = VIEWS[view]
    var span: float = [2.95, 3.54, 3.22][animal] + (0.18 if view == 2 else 0.0)
    var distance := span * h / (2 * tan(deg_to_rad(camera.fov) * 0.5))
    var direction := Vector3(-cos(yaw), 0.10, sin(yaw)).normalized()
    camera.look_at_from_position(aim + direction * distance, aim)
    meadow.mark(foot_positions(), h * SOLES[animal], contacts)
    controls.update_state(animal, roundi(time * HZ), roundi(durations[animal] * HZ),
                          playing, view, speed, contacts)


func foot_positions() -> Array[Vector3]:
    var points: Array[Vector3] = []
    for foot in feet[animal]:
        points.append(foot.global_position)
    return points


func select(index: int) -> void:
    var phase := time / durations[animal]
    animal = index
    for i in models.size():
        models[i].visible = i == animal
    meadow.scale = Vector3.ONE * HEIGHTS[animal]
    sample_at(phase * durations[animal])


func scrub(tick: float) -> void:
    playing = false
    sample_at(tick / HZ)


func toggle() -> void:
    playing = not playing
    sample_at(time)


func replay() -> void:
    playing = true
    sample_at(0)


func cycle_view() -> void:
    view = (view + 1) % VIEWS.size()
    sample_at(time)


func cycle_speed() -> void:
    speed = (speed + 1) % SPEEDS.size()
    sample_at(time)


func show_contacts() -> void:
    contacts = not contacts
    sample_at(time)


func _ready() -> void:
    camera.fov = 28
    add_child(camera)
    camera.current = true
    add_child(meadow)
    for path in [dog_clip, cat_clip, horse_clip]:
        if not add_clip(path):
            push_error("Could not load a Footfall clip from " + path)
            set_process(false)
            set_process_unhandled_key_input(false)
            return
    add_child(controls)
    for i in controls.tabs.size():
        controls.tabs[i].pressed.connect(select.bind(i))
    controls.toggle.pressed.connect(toggle)
    controls.restart.pressed.connect(replay)
    controls.slider.value_changed.connect(scrub)
    controls.view.pressed.connect(cycle_view)
    controls.speed.pressed.connect(cycle_speed)
    controls.contacts.pressed.connect(show_contacts)
    select(start_animal)


func _unhandled_key_input(event: InputEvent) -> void:
    if event is InputEventKey and event.pressed:
        match event.keycode:
            KEY_LEFT: scrub(roundi(time * HZ) - 1)
            KEY_RIGHT: scrub(roundi(time * HZ) + 1)
        if event.echo:
            return
        match event.keycode:
            KEY_1, KEY_2, KEY_3: select(event.keycode - KEY_1)
            KEY_SPACE: toggle()
            KEY_R: replay()
            KEY_V: cycle_view()
            KEY_S: cycle_speed()
            KEY_C: show_contacts()


func _process(delta: float) -> void:
    if playing:
        sample_at(fmod(time + delta * SPEEDS[speed], durations[animal]))
