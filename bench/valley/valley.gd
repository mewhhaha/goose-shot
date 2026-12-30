extends Node3D

const Chunks := preload("goose_chunks.gd")
const Daylight := preload("goose_daylight.gd")
const DATA := "res://data/"

var level := Chunks.new()
var lighting := Daylight.new()
var water := ShaderMaterial.new()
var route: Dictionary
var player: CharacterBody3D
var rail_shapes := 0
var fixed_triangles := 0
var near_radius := 2.8


func box(body: StaticBody3D, size: Vector3, center: Vector3) -> void:
    var collision := CollisionShape3D.new()
    var shape := BoxShape3D.new()
    shape.size = size
    collision.shape = shape
    collision.position = center
    body.add_child(collision)
    rail_shapes += 1


func build(full: bool = false) -> Error:
    route = Chunks.read(DATA + "route.json")
    add_child(level)
    near_radius = 120.0 if full else 2.8
    if route.is_empty() or level.open(DATA) != OK:
        return ERR_INVALID_DATA
    var deck := Chunks.model(DATA + "bridge.glb")
    var ribbon := Chunks.model(DATA + "water.glb")
    if not deck or not ribbon:
        return ERR_FILE_NOT_FOUND
    add_child(deck)
    add_child(ribbon)
    water.shader = preload("river.gdshader")
    for model in [deck, ribbon]:
        for node in model.find_children("*", "MeshInstance3D", true, false):
            fixed_triangles += node.mesh.get_faces().size() / 3
            if model == ribbon:
                node.material_override = water
    var body := StaticBody3D.new()
    body.collision_layer = 1
    add_child(body)
    var center := Chunks.vector(route.deck.center)
    var size := Chunks.vector(route.deck.size)
    box(body, size, center)
    for side in [-1, 1]:
        box(body, Vector3(size.x, 0.88, 0.16), center + Vector3(0, 0.46, 1.08 * side))
    lighting.install(self)
    if lighting.configure(DATA + "valley") != OK:
        return ERR_INVALID_DATA
    lighting.world.environment.tonemap_exposure = 0.67
    lighting.camera.near = 0.075
    lighting.camera.far = 155
    lighting.camera.fov = 54
    lighting.sun.directional_shadow_max_distance = 55
    return OK


func load_at(eye: Vector3) -> Error:
    return level.stream(eye, near_radius, 120.0)


func view(name: String) -> Error:
    var camera: Camera3D = lighting.camera
    var pose: Dictionary = route.views[name]
    camera.fov = 32 if name == "far" else 54
    camera.look_at_from_position(Chunks.vector(pose.eye), Chunks.vector(pose.aim), Vector3.UP)
    return load_at(camera.position)


func animate(seconds: float) -> void:
    level.seek(seconds)
    water.set_shader_parameter("elapsed", seconds)


func spawn() -> void:
    player = CharacterBody3D.new()
    player.collision_mask = 3
    player.floor_snap_length = 0.28
    player.floor_constant_speed = true
    var hit := CollisionShape3D.new()
    var shape := CapsuleShape3D.new()
    shape.radius = 0.28
    shape.height = 1.7
    hit.shape = shape
    hit.position.y = 0.85
    player.add_child(hit)
    add_child(player)
    player.position = Chunks.vector(route.trail[0]) + Vector3.UP * 0.015


func step(delta: float, velocity: Vector3, jump: bool = false) -> Error:
    if load_at(player.position) != OK:
        return ERR_FILE_NOT_FOUND
    var fall := player.velocity.y - delta * 14.0
    if player.is_on_floor():
        fall = 5.3 if jump else -0.5
    player.velocity = Vector3(velocity.x, fall, velocity.z)
    player.move_and_slide()
    if player.position.y < -3:
        player.position = Chunks.vector(route.trail[0]) + Vector3.UP * 0.015
        player.velocity = Vector3.ZERO
    return OK
