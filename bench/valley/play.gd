extends Node3D

var valley := preload("valley.gd").new()
var yaw := -1.5
var pitch := -0.1
var time := 0.0
var ready_to_walk := false


func _ready() -> void:
    add_child(valley)
    if valley.build() != OK:
        push_error("Could not load valley assets")
        return
    valley.spawn()
    Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
    ready_to_walk = true


func _unhandled_input(event: InputEvent) -> void:
    if event.is_action_pressed("ui_cancel"):
        Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
    if event is InputEventMouseButton and event.pressed:
        Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
    if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
        yaw -= event.relative.x * 0.0025
        pitch = clampf(pitch - event.relative.y * 0.0025, -1.42, 1.42)


func _physics_process(delta: float) -> void:
    if not ready_to_walk:
        return
    time += delta
    var travel := Vector3(
        int(Input.is_physical_key_pressed(KEY_D)) - int(Input.is_physical_key_pressed(KEY_A)),
        0,
        int(Input.is_physical_key_pressed(KEY_S)) - int(Input.is_physical_key_pressed(KEY_W)))
    var velocity := travel.normalized().rotated(Vector3.UP, yaw) * 4.5
    valley.step(delta, velocity, Input.is_physical_key_pressed(KEY_SPACE))
    var camera := valley.lighting.camera
    camera.position = valley.player.position + Vector3.UP * 1.56
    camera.rotation = Vector3(pitch, yaw, 0)
    valley.animate(time)
