extends Node3D

# Replace a path in the inspector to review another exported Footfall take.
@export_file("*.glb") var dog_clip := "res://dog.glb"
@export_file("*.glb") var cat_clip := "res://cat.glb"
@export_file("*.glb") var horse_clip := "res://horse.glb"
@export_file("*.gltf", "*.glb") var dog_gallop := "res://dog-gallop.gltf"
@export_file("*.gltf", "*.glb") var cat_gallop := "res://cat-gallop.gltf"
@export_file("*.gltf", "*.glb") var horse_gallop := "res://horse-gallop.gltf"
@export_enum("Dog", "Cat", "Horse") var start_animal := 0
@export var start_galloping := false

const HEIGHTS := [0.55, 0.25, 1.40]
const LENGTHS := [1.08, 1.18, 1.06] # Pelvis to chest in shoulder heights
# Distance from the hoof centre to the forward edge of the flat sole,
# as a fraction of bind shoulder height. Only gallops use this pivot.
const TOE := [0.05730, 0.05168]
const VIEWS := [0.38, 0.0, 1.08]
const SPEEDS := [1.0, 0.5, 0.25]
const HZ := 60.0

var models: Array[Node3D] = []
var skins: Array[Skeleton3D] = []
var limb_bones: Array[Dictionary] = []
var roots: Array[Node3D] = []
var players: Array[AnimationPlayer] = []
var feet: Array[Array] = []
var soles: Array[PackedFloat32Array] = []
var durations: Array[float] = []
var camera := Camera3D.new()
var meadow := preload("meadow.gd").new()
var controls := preload("controls.gd").new()
# First the three standard clips, then their gallops in the same order.
var clip := 0
var animal := 0
var view := 0
var speed := 0
var contacts := false
var playing := true
var time := 0.0


func add_clip(path: String) -> bool:
    # Direct glTF loading works in a freshly unpacked folder and after import.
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
    var skin := coat.get_node_or_null(coat.skeleton) as Skeleton3D if coat else null
    var pivots: Array[Node3D] = []
    for label in ["ForeL", "ForeR", "HindL", "HindR"]:
        pivots.append(model.find_child(label, true, false) as Node3D)
    if not root or not skin or not coat.skin or null in pivots or clips.size() != 1:
        model.free()
        return false
    # Footfall exports four nodes from each shoulder or hip to the paw or
    # hoof. The same names identify their matching skin joints.
    var bones := {}
    for joint in pivots:
        for i in 4:
            var bone := skin.find_bone("Skin_0_" + joint.name) if joint else -1
            if bone < 0:
                model.free()
                return false
            bones[joint] = bone
            joint = joint.get_parent() as Node3D
    # In the bind pose every sole rests flat at y=0. Read its pivot height
    # from the coat, even if the first animation key is airborne.
    var offsets := {}
    for bind in coat.skin.get_bind_count():
        var id := coat.skin.get_bind_bone(bind)
        if id < 0:
            id = skin.find_bone(coat.skin.get_bind_name(bind))
        offsets[id] = coat.skin.get_bind_pose(bind).origin.y
    var sole := PackedFloat32Array()
    for pivot in pivots:
        if not offsets.has(bones[pivot]):
            model.free()
            return false
        sole.append(offsets[bones[pivot]])
    var player: AnimationPlayer = clips[0]
    var names := player.get_animation_list()
    if names.size() != 1 or player.get_animation(names[0]).length <= 0.0:
        model.free()
        return false
    # Goose exports linear vertex paint. The Compatibility renderer shades
    # in sRGB, so only that backend needs a transfer before lighting.
    # The fur map is sRGB. Multiply it by the soft shadow at each vertex.
    # Ears and eyes have just vertex paint, so their sampler stays white.
    var shader := Shader.new()
    shader.code = """
        shader_type spatial;
        uniform float roughness;
        uniform vec4 tint : source_color;
        uniform sampler2D coat_map : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
        void vertex() {
            if (OUTPUT_IS_SRGB) {
                vec3 c = COLOR.rgb;
                COLOR.rgb = mix(12.92*c, 1.055*pow(c, vec3(1./2.4))-0.055, step(0.0031308, c));
            }
        }
        void fragment() {
            ALBEDO = texture(coat_map, UV).rgb * COLOR.rgb * tint.rgb;
            ROUGHNESS = roughness;
        }
    """
    for node in model.find_children("*", "MeshInstance3D", true, false):
        var part := node as MeshInstance3D
        var mesh := part.mesh as ArrayMesh
        if not mesh:
            continue
        for index in mesh.get_surface_count():
            if not (mesh.surface_get_format(index) & Mesh.ARRAY_FORMAT_COLOR):
                continue
            var original := part.get_active_material(index) as BaseMaterial3D
            var paint := ShaderMaterial.new()
            paint.shader = shader
            paint.set_shader_parameter("tint", original.albedo_color if original else Color.WHITE)
            if original and original.albedo_texture:
                paint.set_shader_parameter("coat_map", original.albedo_texture)
            var finish := original.roughness if original else 0.83
            paint.set_shader_parameter("roughness", finish)
            part.set_surface_override_material(index, paint)
    add_child(model)
    player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
    player.play(names[0])
    player.seek(0, true)
    skins.append(skin)
    limb_bones.append(bones)
    models.append(model)
    roots.append(root)
    feet.append(pivots)
    soles.append(sole)
    players.append(player)
    durations.append(player.get_animation(names[0]).length)
    return true


func orient(joint: Node3D, basis: Basis) -> void:
    joint.quaternion = (joint.get_parent().global_basis.inverse() * basis).get_rotation_quaternion()
    skins[clip].set_bone_pose_rotation(limb_bones[clip][joint], joint.quaternion)


# Keep even the small corrections that a shortest-arc quaternion can round away.
func turn(a: Vector3, b: Vector3) -> Basis:
    var axis := a.cross(b).normalized()
    return Basis.IDENTITY if axis.is_zero_approx() else Basis(axis, a.angle_to(b))


# Godot interpolates rotations locally. Fast arcs can push the feet through
# the trail in slow motion. Treat the two links below the elbow or stifle as
# one rigid lever. Solve its bend by the cosine rule, retaining the toe angle.
func pin(foot: Node3D, goal: Vector3) -> void:
    var hinge := foot.get_parent().get_parent() as Node3D
    var base := hinge.get_parent() as Node3D
    var upper := hinge.global_position - base.global_position
    var lower := foot.global_position - hinge.global_position
    var reach := goal - base.global_position
    var axis := reach.normalized()
    var pole := upper.slide(axis).normalized()
    if pole.is_zero_approx() or axis.is_zero_approx():
        return
    var x := (upper.length_squared() + reach.length_squared() - lower.length_squared()) / (2 * reach.length())
    var target := x * axis + sqrt(maxf(0, upper.length_squared() - x * x)) * pole
    var first := turn(upper, target) * base.global_basis
    var second := turn(lower, reach - target) * hinge.global_basis
    var end := foot.global_basis
    orient(base, first)
    orient(hinge, second)
    orient(foot, end)


# Node3D rounds an interpolated rotation through Euler angles near a right
# angle. Keep the rigid limb sockets on the exact Skeleton3D quaternions.
func read_keys(t: float) -> void:
    players[clip].seek(t, true)
    var bones := limb_bones[clip]
    for joint in bones:
        joint.basis = Basis(skins[clip].get_bone_pose_rotation(bones[joint]))


func contact_offset(leg: int) -> Vector3:
    var toe: float = TOE[leg >> 1] if clip == 5 else 0.0
    return Vector3(0, soles[clip][leg], toe * HEIGHTS[animal])


func seek() -> void:
    var step := time * HZ
    if clip < HEIGHTS.size() or absf(step - roundf(step)) < 0.00001:
        read_keys(time)
        return
    # Use the surrounding 60 Hz keys even on random seeks or reversed leads.
    read_keys(floorf(step) / HZ)
    var before := foot_positions(true)
    read_keys(ceilf(step) / HZ)
    var after := foot_positions(true)
    read_keys(time)
    for i in 4:
        var foot: Node3D = feet[clip][i]
        # At push-off the hoof can rotate while the toe stays fixed.
        # Solve for the ankle that puts this local point on its anchor.
        var offset := foot.global_basis * contact_offset(i)
        var point := foot.global_position + offset
        if before[i].distance_to(after[i]) < 0.00001 and absf(before[i].y) < 0.00001:
            pin(foot, before[i] - offset)
        elif point.y < 0.0:
            point.y = 0.0
            pin(foot, point - offset)


func sample_at(seconds: float) -> void:
    time = clampf(seconds, 0, durations[clip])
    var h: float = HEIGHTS[animal]
    seek()
    # A trimmed take can start far down the trail. Follow the pelvis with
    # a fixed look-ahead so the gait keeps its vertical bounce and sway.
    var center: float = roots[clip].position.z + 0.5 * LENGTHS[animal] * h
    var aim := Vector3(0, [0.82, 0.985, 0.92][animal] * h, center + 0.11 * h)
    var yaw: float = VIEWS[view]
    var span: float = [2.95, 3.54, 3.22][animal] + (0.18 if view == 2 else 0.0)
    var distance := span * h / (2 * tan(deg_to_rad(camera.fov) * 0.5))
    var direction := Vector3(-cos(yaw), 0.10, sin(yaw)).normalized()
    camera.look_at_from_position(aim + direction * distance, aim)
    meadow.follow(center, yaw)
    meadow.mark(foot_positions(true), contacts)
    controls.update_state(animal, clip >= HEIGHTS.size(), roundi(time * HZ), roundi(durations[clip] * HZ),
                          playing, view, speed, contacts)


func foot_positions(at_surface := false) -> Array[Vector3]:
    var points: Array[Vector3] = []
    for i in 4:
        var foot: Node3D = feet[clip][i]
        points.append(foot.to_global(contact_offset(i)) if at_surface else foot.global_position)
    return points


func select(index: int) -> void:
    var phase := time / durations[clip]
    clip = index
    animal = clip % HEIGHTS.size()
    for i in models.size():
        models[i].visible = i == clip
    meadow.scale = Vector3.ONE * HEIGHTS[animal]
    sample_at(phase * durations[clip])


func choose_animal(index: int) -> void:
    select(index + (HEIGHTS.size() if clip >= HEIGHTS.size() else 0))


func choose_gait(gallop: bool) -> void:
    select(animal + (HEIGHTS.size() if gallop else 0))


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
    for path in [dog_clip, cat_clip, horse_clip, dog_gallop, cat_gallop, horse_gallop]:
        if not add_clip(path):
            push_error("Could not load a Footfall clip from " + path)
            set_process(false)
            set_process_unhandled_key_input(false)
            return
    add_child(controls)
    for i in controls.tabs.size():
        controls.tabs[i].pressed.connect(choose_animal.bind(i))
    controls.gaits[0].pressed.connect(choose_gait.bind(false))
    controls.gaits[1].pressed.connect(choose_gait.bind(true))
    controls.toggle.pressed.connect(toggle)
    controls.restart.pressed.connect(replay)
    controls.slider.value_changed.connect(scrub)
    controls.view.pressed.connect(cycle_view)
    controls.speed.pressed.connect(cycle_speed)
    controls.contacts.pressed.connect(show_contacts)
    select(start_animal + (HEIGHTS.size() if start_galloping else 0))


func _unhandled_key_input(event: InputEvent) -> void:
    if event is InputEventKey and event.pressed:
        match event.keycode:
            KEY_LEFT: scrub(roundi(time * HZ) - 1)
            KEY_RIGHT: scrub(roundi(time * HZ) + 1)
        if event.echo:
            return
        match event.keycode:
            KEY_1, KEY_2, KEY_3: choose_animal(event.keycode - KEY_1)
            KEY_G: choose_gait(clip < HEIGHTS.size())
            KEY_SPACE: toggle()
            KEY_R: replay()
            KEY_V: cycle_view()
            KEY_S: cycle_speed()
            KEY_C: show_contacts()


func _process(delta: float) -> void:
    if playing:
        sample_at(fmod(time + delta * SPEEDS[speed], durations[clip]))
