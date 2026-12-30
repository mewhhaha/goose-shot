extends Node3D
## Cascade uses the same raw GLB for both Jolt and the original Goose clip.
const Bodies = preload("res://goose_bodies.gd")
const Controls = preload("res://controls.gd")
const FILE = "res://cascade.glb"
const COUNT = 11

var live := true
var started := false
var time := 0.0
var tiles: Array[Node3D] = []
var stage: Node
var player: AnimationPlayer
var controls := Controls.new()

func _ready() -> void:
    var env := Environment.new()
    env.background_mode = Environment.BG_SKY
    env.sky = Sky.new()
    env.sky.sky_material = ProceduralSkyMaterial.new()
    env.sky.sky_material.energy_multiplier = 1.45
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color("#d6e0fc")
    env.ambient_light_energy = 0.19
    env.tonemap_mode = Environment.TONE_MAPPER_ACES
    $Camera.environment = env
    add_child(controls)
    controls.start.pressed.connect(push)
    controls.reset.pressed.connect(restart)
    controls.mode.pressed.connect(switch_mode)
    get_viewport().size_changed.connect(frame_row)
    restart()

func floor_body() -> StaticBody3D:
    # The visible curved backdrop is part of the GLB. Add just the collider.
    var ground := StaticBody3D.new()
    var collider := CollisionShape3D.new()
    var box := BoxShape3D.new()
    box.size = Vector3(16, 0.25, 12)
    collider.shape = box
    collider.position.y = -box.size.y / 2.0
    ground.add_child(collider)
    ground.physics_material_override = PhysicsMaterial.new()
    ground.physics_material_override.friction = 0.73
    return ground

func switch_mode() -> void:
    live = not live
    restart()

func restart() -> void:
    # Tear down the old world synchronously, including any running clip.
    if stage:
        stage.free()
    tiles.clear()
    player = null
    started = false
    time = 0
    frame_row()
    stage = Bodies.load_scene(FILE, live)
    if stage:
        for i in COUNT:
            var tile := stage.get_node_or_null("Domino%d" % i) as Node3D
            if tile and (tile is RigidBody3D) == live:
                tiles.append(tile)
        if live:
            stage.add_child(floor_body())
        else:
            var players := stage.find_children("*", "AnimationPlayer", true, false)
            if players.size() == 1:
                player = players[0]
    if tiles.size() != COUNT or (not live and (not player or player.get_animation_list().size() != 1)):
        if stage:
            stage.free()
        tiles.clear()
        controls.error()
        return
    add_child(stage)
    controls.ready_row(live)

func push() -> void:
    if tiles.is_empty() or started:
        return
    started = true
    if live:
        var first := tiles[0] as RigidBody3D
        first.apply_impulse(Vector3(0.61, 0, 0), Vector3(0, 0.39, 0))
    else:
        player.play(player.get_animation_list()[0])
    controls.start.disabled = true

func _unhandled_key_input(event: InputEvent) -> void:
    if event.is_pressed() and not event.is_echo():
        match event.keycode:
            KEY_SPACE: push()
            KEY_R: restart()
            KEY_M: switch_mode()

func frame_row() -> void:
    var u := smoothstep(0.0, 2.5, time)
    $Camera.position = Vector3(2.85 - 0.44*u, 1.89 + 1.09*u, 5.58)
    $Camera.look_at(Vector3(0.33 + 0.27*u, 0.43 - 0.18*u, 0.15))
    # A stronger baked impulse carries the last tile farther than Jolt.
    # Keep the entire row on screen in taller windows, too.
    var size := get_viewport().get_visible_rect().size
    var half_angle := deg_to_rad(13.5 if live else 14.5)
    if size.x > 0.0:
        $Camera.fov = rad_to_deg(2.0 * atan(tan(half_angle) * maxf(1, 16.0 / 9.0 * size.y / size.x)))

func _process(delta: float) -> void:
    if not started:
        return
    time += delta
    frame_row()
    var fallen := 0
    for tile in tiles:
        if tile.global_basis.y.y < cos(PI / 4):
            fallen += 1
    controls.score(fallen)
