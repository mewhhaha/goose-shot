extends SceneTree

const Adapter = preload("res://goose_decals.gd")
var view := SubViewport.new()
var asset := Adapter.new()
var failed := false

func check(ok: bool, message: String) -> void:
    if not ok:
        push_error(message)
        failed = true

func capture(label: String, pose: int, mode: int) -> void:
    asset.materials[0].set_shader_parameter("gs_preview", mode)
    await RenderingServer.frame_post_draw
    await RenderingServer.frame_post_draw
    var image := view.get_texture().get_image()
    image.convert(Image.FORMAT_RGBA8)
    if pose == 1 and mode == 1:
        check(image.save_png("res://%s-1.png" % label) == OK, "failed to save comparison")
    var path := "res://%s-%d-%d.rgba" % [label, pose, mode]
    var f := FileAccess.open(path, FileAccess.WRITE)
    f.store_buffer(image.get_data())
    f.close()

func run() -> void:
    var render := "--render" in OS.get_cmdline_user_args()
    root.add_child(view)
    view.size = Vector2i(256,256)
    view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    view.add_child(asset)
    var camera := Camera3D.new()
    var env := Environment.new()
    env.background_mode = Environment.BG_COLOR
    env.background_color = Color.BLACK
    env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
    env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
    camera.environment = env
    camera.projection = Camera3D.PROJECTION_ORTHOGONAL
    camera.position = Vector3(0,0,4)
    camera.size = 2.4
    view.add_child(camera)
    camera.current = true
    for label in ["live", "partial"]:
        var err := asset.load_bundle("res://" + label)
        check(err == "", err)
        if failed:
            break
        check(asset.targets.size() == 1 and asset.targets.has(0), "invalid receiver index")
        var target: MeshInstance3D = asset.targets[0]
        var material: ShaderMaterial = asset.materials[0]
        check(target.name == "Crest", "bound a parent instead of the mesh")
        check(target.material_override == material and target.mesh.surface_get_material(0) is StandardMaterial3D, "missing fallback")
        check(material.get_shader_parameter("gs_count") == (3 if label == "live" else 2), "baked layer reappeared")
        check(not asset.update_mark(3, 11, Vector3.ZERO, 0), "accepted missing receiver")
        check(not asset.update_mark(0, 900, Vector3.ZERO, 0), "accepted missing ID")
        check(not asset.update_mark(0, 23, Vector3.ZERO, -0.5), "accepted negative coverage")
        if label == "live":
            for bad in ["fraction", "order", "mask", "alpha", "tiny", "axis", "unsupported", "version"]:
                check(asset.load_bundle("res://" + bad) != "", "accepted bad " + bad)
                check(asset.materials[0] == material, "failed import changed the previous scene")
        if render:
            for i in 4:
                target.position = Vector3(0.13,-0.08,0.07) if i == 1 else Vector3.ZERO
                target.rotation = Vector3(0,[0,0.46,PI,0][i],0)
                target.scale = Vector3(-0.88,1.08,0.79) if i == 3 else Vector3.ONE
                for mode in range(1,6):
                    await capture(label, i, mode)
            target.transform = Transform3D.IDENTITY
            if label == "live":
                check(asset.update_mark(0, 23, Vector3.ZERO, 0.0), "could not lift print")
                await capture("off", 0, 2)
                check(asset.update_mark(0, 23, Vector3(0.58,-0.52,0.235*(1-0.58*0.58-0.52*0.52)), 1.0), "could not move print")
                await capture("moved", 0, 2)
                var art := Image.create_empty(384,384,false,Image.FORMAT_RGBA8)
                art.fill(Color(0.5, 0.2, 0.9))
                check(not asset.replace_image(2, art), "accepted replacement of wrong size")
                check(asset.replace_image(0, art), "could not swap team logo")
                await capture("repaint", 0, 1)
    view.free()
    if not failed:
        print("Godot decal bindings passed")
    quit(1 if failed else 0)

func _initialize() -> void:
    run.call_deferred()
