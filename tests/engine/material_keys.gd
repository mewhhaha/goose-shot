extends SceneTree

const MaterialKeys = preload("res://goose_material_keys.gd")
var failed := false

func check(ok: bool, message: String) -> void:
    if not ok:
        push_error(message)
        failed = true

func matches(color: Color, linear: Color) -> bool:
    var actual := color.srgb_to_linear()
    return (Vector3(actual.r, actual.g, actual.b).distance_to(Vector3(linear.r, linear.g, linear.b)) < 0.00001
            and is_equal_approx(actual.a, linear.a))

func sample(path: String, animated: bool) -> void:
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file(path, state) != OK:
        check(false, "Unable to load " + path)
        return
    var scene := doc.generate_scene(state, 60, false, false)
    root.add_child(scene)
    var player: AnimationPlayer = scene.find_children("*", "AnimationPlayer", true, false)[0]
    var alarm: BaseMaterial3D = scene.find_child("Alarm", true, false).get_active_material(0)
    var ready: BaseMaterial3D = scene.find_child("Ready", true, false).get_active_material(0)
    var toggle: Node3D = scene.find_child("Switch", true, false)
    check(matches(alarm.albedo_color, Color(0.47, 0.121, 0.0165)), "base fallback")
    check(matches(alarm.emission, Color(0.5, 0.105, 0.01)), "emission fallback")
    var name := player.get_animation_list()[0]
    check(is_equal_approx(player.get_animation(name).length, 0.5), "trimmed duration")
    MaterialKeys.attach(player)
    player.play(name)
    for t in [0.0, 0.125, 0.25, 0.125, 0.375, 0.5]:
        player.seek(t, true)
        var pulse := 1.0 - absf(t * 2 - 0.5)
        var strength := pulse if animated else 0.5
        var base := Color(0.13 + 0.68 * strength, 0.026 + 0.19 * strength, 0.004 + 0.025 * strength)
        check(matches(alarm.albedo_color, base), "base at " + str(t))
        check(matches(alarm.emission, Color(strength, 0.21 * strength, 0.02 * strength)), "emission at " + str(t))
        check(is_equal_approx(alarm.emission_energy_multiplier, 4), "constant HDR scale")
        check(matches(ready.emission, Color(0.016, 0.85, 0.55)), "steady teal lamp")
        check(absf(toggle.position.x - (pulse - 0.5) * 0.768) < 0.00001, "switch timing")
        check(MaterialKeys.apply(player) == (2 if animated else 0), "matched material track count")
    scene.free()

func run() -> void:
    sample("res://signal.glb", true)
    sample("res://core.gltf", false)
    if not failed:
        print("Godot signal keys, linear interpolation, steady neighbor and core fallback passed")
    quit(1 if failed else 0)

func _initialize() -> void:
    run.call_deferred()
