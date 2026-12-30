## Breakwater player for Godot 4 Compatibility. Keep the GLB and VAT files
## on disk together. Add this node to a viewport before calling load_clip.
extends Node3D
const VAT = preload("res://goose_vat.gd")

var stage: Node3D
var player: AnimationPlayer
var lens: Camera3D
var ring := VAT.new()
var canvas := VAT.new()
var sea := VAT.new()
var seconds := 0.0
var duration := 0.0
var playing := false


func _parts(path: String, parts: Array) -> String:
    for label in ["tube", "canvas", "sea"]:
        var part := VAT.new()
        var issue := part.load_cache(path.path_join(label + ".gsvat"))
        if not issue.is_empty():
            return issue
        parts.append(part)
        if part.times != parts[0].times or absf(part.times[-1] - duration) > 0.00001:
            return "The three surfaces must share the stage clock."
    var sheet = parts[2]
    var size: Vector2i = sheet.position_image.get_size()
    var mask := FileAccess.get_file_as_bytes(path.path_join("foam.r8"))
    if mask.size() != size.x * size.y:
        return "Foam needs one R8 texel per sea animation texel."
    var image := Image.create_from_data(size.x, size.y, false, Image.FORMAT_R8, mask)
    sheet.material.set_shader_parameter("pose_mask", ImageTexture.create_from_image(image))
    sheet.material.set_shader_parameter("mask_color", Color(0.66, 0.89, 0.95).linear_to_srgb())
    return ""


func _surface(part, color: Color, roughness: float) -> void:
    part.material.set_shader_parameter("base_color", color.linear_to_srgb())
    part.material.set_shader_parameter("surface_roughness", roughness)
    add_child(part.model)


func load_clip(path := "res://") -> String:
    if is_instance_valid(stage):
        return "Create a new player for another clip."
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file(path.path_join("harbor.glb"), state) != OK:
        return "Cannot read harbor.glb."
    var scene := doc.generate_scene(state, 24, false, false) as Node3D
    if not scene:
        return "Cannot instantiate the harbor."
    var anim := scene.get_node_or_null("AnimationPlayer") as AnimationPlayer
    var camera := scene.get_node_or_null("Dolly") as Camera3D
    if not camera or not anim or not anim.has_animation("Breakwater"):
        scene.free()
        return "Missing Breakwater camera or animation."
    duration = anim.get_animation("Breakwater").length
    var parts := []
    var issue := _parts(path, parts)
    if not issue.is_empty():
        for part in parts:
            part.model.free()
        scene.free()
        return issue

    stage = scene
    player = anim
    lens = camera
    ring = parts[0]
    canvas = parts[1]
    sea = parts[2]
    add_child(stage)
    _surface(ring, Color(0.96, 0.061, 0.009), 0.305)
    _surface(canvas, Color(0.95, 0.84, 0.61), 0.52)
    _surface(sea, Color(0.007, 0.114, 0.159), 0.24)
    # Godot imports photometric values directly. Use the same 683 lm/W
    # scale as Goose Shot and a studio exposure for Compatibility.
    for light in stage.find_children("*", "Light3D", true, false):
        light.light_energy *= (0.28 if light is DirectionalLight3D else 0.085) / 683.0
        light.shadow_enabled = light is DirectionalLight3D
    var sky := Environment.new()
    sky.background_mode = Environment.BG_COLOR
    sky.background_color = Color(0.049, 0.17, 0.17)
    sky.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    sky.ambient_light_color = Color(0.102, 0.158, 0.232).linear_to_srgb()
    sky.ambient_light_energy = 0.29
    lens.environment = sky
    lens.current = true
    player.play("Breakwater")
    player.pause()
    seek(0)
    return ""


func seek(t: float) -> bool:
    if not is_finite(t) or not is_instance_valid(player):
        return false
    seconds = clampf(t, 0, duration)
    player.seek(seconds, true)
    return ring.seek(seconds) and canvas.seek(seconds) and sea.seek(seconds)


func _process(delta: float) -> void:
    if playing and is_instance_valid(player):
        seek(seconds + delta)
        if seconds >= duration:
            playing = false
