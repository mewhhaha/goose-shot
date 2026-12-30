extends SceneTree


func read_model(path: String) -> Node:
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file(path, state) != OK:
        return null
    var node := doc.generate_scene(state, 60, false, false)
    root.add_child(node)
    return node


func verify(scene: Node) -> String:
    var players := scene.find_children("*", "AnimationPlayer", true, false)
    var meshes := scene.find_children("*", "MeshInstance3D", true, false)
    if players.size() != 1 or meshes.size() != 1:
        return "Missing animation player or arm"
    var player: AnimationPlayer = players[0]
    var arm: MeshInstance3D = meshes[0]
    if arm.get_blend_shape_count() != 1 or not player.has_animation("Guard"):
        return "Missing morph or Guard action"
    var id := arm.find_blend_shape_by_name("Flex")
    if id != 0:
        return "Missing Flex shape"
    var mat: BaseMaterial3D = arm.get_active_material(0)
    if not mat.albedo_texture or not mat.normal_texture or not mat.metallic_texture:
        return "Missing game textures"
    var arrays := arm.mesh.surface_get_arrays(0)
    if arrays[Mesh.ARRAY_INDEX].size() != 3 * 960 or arrays[Mesh.ARRAY_TEX_UV2].size() != 572:
        return "Incorrect topology or chart"
    var rest: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
    var flex: PackedFloat32Array = arm.mesh.surface_get_blend_shape_arrays(0)[id][Mesh.ARRAY_TANGENT]
    if rest.size() != 4 * 572 or flex.size() != rest.size():
        return "Missing tangent frames"
    var turned := 0
    for i in range(0, rest.size(), 4):
        if rest[i + 3] != flex[i + 3]:
            return "The morph reversed the bitangent"
        var a := Vector3(rest[i], rest[i + 1], rest[i + 2])
        var b := Vector3(flex[i], flex[i + 1], flex[i + 2])
        if a.distance_to(b) > 0.5:
            turned += 1
    if turned < 250:
        return "Tangents stayed in the rest pose"
    player.speed_scale = 0
    player.play("Guard")
    for item in [Vector2(0, 0), Vector2(0.38, 0.5), Vector2(0.9, 1), Vector2(1.535, 0.5), Vector2(1.92, 0)]:
        player.seek(item.x, true)
        if absf(arm.get_blend_shape_value(id) - item.y) > 0.0001:
            return "Wrong weight at %f" % item.x
    return ""


func render_check(scene: Node, name: String) -> String:
    var view := SubViewport.new()
    view.size = Vector2i(320, 420)
    view.transparent_bg = true
    view.own_world_3d = true
    view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    root.add_child(view)
    scene.reparent(view)
    var camera := Camera3D.new()
    camera.projection = Camera3D.PROJECTION_ORTHOGONAL
    camera.size = 3.93
    view.add_child(camera)
    camera.current = true
    var focus := Vector3(0.6, 0, 0)
    camera.look_at_from_position(focus + Vector3(-2, 0.65, 8), focus)
    var light := DirectionalLight3D.new()
    light.rotation_degrees = Vector3(-25, -25, 0)
    view.add_child(light)
    var env := Environment.new()
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color(0.66, 0.78, 0.86)
    env.ambient_light_energy = 0.5
    camera.environment = env
    var player: AnimationPlayer = scene.find_children("*", "AnimationPlayer", true, false)[0]
    var rest := Rect2i()
    for frame in 49:
        player.seek(frame / 25.0, true)
        await RenderingServer.frame_post_draw
        await RenderingServer.frame_post_draw
        var image := view.get_texture().get_image()
        if image.save_png("res://%s-%02d.png" % [name, frame]) != OK:
            return "Could not write playback frame"
        var bounds := image.get_used_rect()
        if not Rect2i(12, 12, 296, 396).encloses(bounds):
            return "Clipped model at frame %d" % frame
        if frame == 0:
            rest = bounds
            if bounds.size.x > 105 or bounds.size.y < 340:
                return "Incorrect rest silhouette"
        if frame == 25 and (bounds.size.x < 205 or bounds.size.y > 300):
            return "The elbow did not flex"
        if frame == 48 and bounds != rest:
            return "The sleeve did not return to rest"
        if frame in [0, 25, 48]:
            var cloth := 0
            var trim := 0
            for y in range(bounds.position.y, bounds.end.y):
                for x in range(bounds.position.x, bounds.end.x):
                    var c := image.get_pixel(x, y)
                    if c.a < 0.5:
                        continue
                    if c.g > c.r + 0.2 and c.b > c.r + 0.2:
                        cloth += 1
                    if c.r > c.g + 0.18 and c.r > 0.5:
                        trim += 1
            if cloth < 7000 or trim < 800:
                return "Missing cloth or trim at frame %d" % frame
    view.free()
    return ""


func run():
    var args := OS.get_cmdline_user_args()
    if args.size() < 2:
        quit(1)
        return
    for path in args.slice(0, 2):
        var scene := read_model(path)
        var problem := "GLB load failed"
        if scene:
            problem = verify(scene)
            if not problem and "--render" in args:
                problem = await render_check(scene, path.get_file().get_basename())
            else:
                scene.free()
        if problem:
            printerr(path + " " + problem)
            quit(1)
            return
    print("Both Pinna arms played Guard with the baked game materials")
    quit(0)


func _initialize():
    run.call_deferred()
