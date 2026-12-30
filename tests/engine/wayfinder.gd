extends SceneTree

const Teams = preload("res://goose_variants.gd")
const LIGHT = preload("res://wayfinder.gdshader")
const SIDE := 384

var failed := false
var view := SubViewport.new()
var prop := Teams.new()
var camera: Camera3D

func check(ok: bool, message: String) -> void:
    if not ok:
        push_error(message)
        failed = true

func frame() -> Image:
    await RenderingServer.frame_post_draw
    await RenderingServer.frame_post_draw
    return view.get_texture().get_image()

func runtime() -> void:
    var face := prop.model.get_node("Wayfinder/Enamel") as MeshInstance3D
    var band := prop.model.get_node("Wayfinder/Rim") as MeshInstance3D
    var grip := prop.model.get_node("Wayfinder/Grip") as MeshInstance3D
    var mesh := face.mesh
    var brass := band.get_active_material(0)
    var leather := grip.get_active_material(0)
    check(brass.resource_name == "Brass" and leather.resource_name == "Leather", "wrong hardware")
    var partial := Teams.new()
    check(partial.load_glb("res://partial.glb") == "", "missing partial variant")
    var other := partial.model.get_node("Wayfinder/Enamel") as MeshInstance3D
    check(partial.select("Ember") and other.get_active_material(0).resource_name == "Ember", "failed partial selection")
    check(partial.select("Tide") and other.get_surface_override_material(0) == null, "unmapped variant retained Ember")
    partial.free()
    var mixed := Teams.new()
    check(mixed.load_glb("res://painted.glb") == "", "missing painted surface")
    var plain := mixed.model.get_node("Wayfinder/Enamel") as MeshInstance3D
    var painted := mixed.model.get_node("Wayfinder/Painted") as MeshInstance3D
    var first := painted.get_active_material(0)
    for label in ["", "Ember", "Tide", "Ember", ""]:
        check(mixed.select(label), "missing team on painted surface")
        var a := plain.get_active_material(0) as BaseMaterial3D
        var b := painted.get_active_material(0) as BaseMaterial3D
        check(not a.vertex_color_use_as_albedo and b.vertex_color_use_as_albedo, "paint switch leaked or lost")
        check(a.albedo_texture == b.albedo_texture and b.resource_name == ("Ember" if label == "Ember" else "Tide"),
            "painted fallback changed team")
        check(label == "Ember" or first == b, "paint switch made a new default material every time")
    mixed.free()
    var original := face.get_active_material(0) as StandardMaterial3D
    check(original.resource_name == "Tide", "wrong default")
    check(prop.variants == PackedStringArray(["Tide", "Ember"]), "missing team")
    var tangent: PackedFloat32Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_TANGENT]
    check(tangent.size() == 513*4, "missing glTF tangents")
    for i in 513:
        check(tangent[4*i+3] == -1, "bitangent sign was lost")
    for team in ["Ember", "Tide", "Ember"]:
        check(prop.select(team), "failed team switch")
        var paint := face.get_active_material(0) as StandardMaterial3D
        check(paint.resource_name == team, "incorrect material")
        check(paint.normal_enabled and paint.normal_texture != null and paint.normal_texture == original.normal_texture, "changed relief")
        check(paint.metallic_texture != null and paint.metallic_texture == original.metallic_texture and
            paint.roughness_texture == original.metallic_texture, "changed packed maps")
        check((paint.albedo_texture == original.albedo_texture) == (team == "Tide"), "wrong paint map")
        check(face.mesh == mesh and mesh.surface_get_material(0) == original, "mutated shared mesh")
        check(band.get_active_material(0) == brass and band.get_surface_override_material(0) == null, "changed brass")
        check(grip.get_active_material(0) == leather, "changed grip")
    check(not prop.select("Missing") and prop.selected == "Ember", "unknown label changed selection")
    var before := prop.model
    for bad in ["duplicate", "fractional", "unknown", "bad-material"]:
        check(not prop.load_glb("res://%s.glb" % bad).is_empty(), "accepted invalid variant")
        check(prop.model == before and face.get_active_material(0).resource_name == "Ember", "bad reload replaced prop")
    check(prop.select("") and face.get_active_material(0) == original and face.get_surface_override_material(0) == null, "failed reset")

func studio() -> void:
    camera = Camera3D.new()
    var sky := Environment.new()
    sky.background_mode = Environment.BG_COLOR
    sky.background_color = Color(0.095, 0.116, 0.158)
    sky.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    sky.ambient_light_color = Color(0.48, 0.57, 0.75)
    sky.ambient_light_energy = 0.47
    camera.environment = sky
    camera.projection = Camera3D.PROJECTION_ORTHOGONAL
    camera.size = 1.2
    camera.position = Vector3(0, 0, 4)
    view.add_child(camera)
    var key := DirectionalLight3D.new()
    key.light_color = Color(1, 0.92, 0.84)
    key.light_energy = 1.43
    view.add_child(key)
    key.look_at(Vector3(0.52, -0.61, -1))
    var fill := DirectionalLight3D.new()
    fill.light_color = Color(0.67, 0.85, 1)
    fill.light_energy = 0.54
    view.add_child(fill)
    fill.look_at(Vector3(-0.41, 0.28, -1))

func capture() -> void:
    studio()
    var tide := await frame()
    check(prop.select("Ember"), "missing Ember")
    var ember := await frame()
    tide.save_png("res://godot-Tide.png")
    ember.save_png("res://godot-Ember.png")
    var changed := 0
    var rim := 0
    var drift := 0
    # In the orthographic view these radii lie strictly inside the
    # separate rim. Exclude its silhouette and the painted boundary.
    for y in SIDE:
        for x in SIDE:
            var r := Vector2(x+0.5-SIDE/2, y+0.5-SIDE/2).length() * camera.size / SIDE
            var a := tide.get_pixel(x, y)
            var b := ember.get_pixel(x, y)
            if r < 0.45 and b.r > a.r + 0.1 and b.b < a.b - 0.1:
                changed += 1
            if r > 0.475 and r < 0.515:
                rim += 1
                if a != b:
                    drift += 1
    print("Wayfinder changed team pixels ", changed, ", invariant brass pixels ", rim-drift, "/", rim)
    check(changed > 20000 and rim > 10000 and drift == 0, "unexpected team or rim pixels")
    check(prop.select("Tide"), "missing Tide")
    var restore := await frame()
    check(restore.get_data() == tide.get_data(), "team round trip changed pixels")

    var enamel := prop.model.get_node("Wayfinder/Enamel") as MeshInstance3D
    var glow := ShaderMaterial.new()
    glow.shader = LIGHT
    enamel.material_overlay = glow
    camera.projection = Camera3D.PROJECTION_PERSPECTIVE
    camera.fov = 31
    for sign0 in [-1, 1]:
        camera.position = Vector3(sign0, 0.11, 1.93)
        camera.look_at(Vector3(0, 0, 0.075))
        glow.set_shader_parameter("rim_tint", Vector3.ZERO)
        var off := await frame()
        glow.set_shader_parameter("rim_tint", Vector3(0.17, 1.28, 1.74))
        var on := await frame()
        var left := 0.0
        var right := 0.0
        for y in SIDE:
            for x in SIDE:
                var gain := on.get_pixel(x,y).b-off.get_pixel(x,y).b
                if x < SIDE/2:
                    left += gain
                else:
                    right += gain
        print("Camera side ", sign0, " blue gain ", left, " / ", right)
        if sign0 > 0:
            check(left > 2*right and left > 100, "expected glow on left")
            on.save_png("res://godot-cyan.png")
            glow.set_shader_parameter("rim_tint", Vector3(1.95, 0.045, 0.32))
            var pink := await frame()
            pink.save_png("res://godot-pink.png")
            check(on.get_data() != pink.get_data() and pink.get_data() != off.get_data(), "rim tint was not editable")
            check(prop.select("Ember") and enamel.material_overlay == glow, "switch lost the overlay")
            var new_team := await frame()
            check(pink.get_data() != new_team.get_data(), "the overlay hid the team switch")
        else:
            check(right > 2*left and right > 100, "expected glow on right")

func run() -> void:
    root.add_child(view)
    view.size = Vector2i(SIDE, SIDE)
    view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    view.add_child(prop)
    var issue := prop.load_glb("res://wayfinder.glb")
    check(issue.is_empty(), issue)
    if not failed:
        runtime()
    if not failed and "--render" in OS.get_cmdline_user_args():
        await capture()
    view.free()
    if not failed:
        print("Wayfinder Godot checks passed")
    quit(1 if failed else 0)

func _initialize() -> void:
    run.call_deferred()
