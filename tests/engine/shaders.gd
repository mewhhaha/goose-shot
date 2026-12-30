extends SceneTree

const Bundle = preload("res://goose_shader.gd")
var failed := false
var view := SubViewport.new()
var camera := Camera3D.new()
var sun := DirectionalLight3D.new()
var plant := Bundle.new()
var shield := Bundle.new()

func check(ok: bool, message: String) -> void:
    if not ok:
        push_error(message)
        failed = true

func vector(a: Array) -> Vector3:
    return Vector3(a[0], a[1], a[2])

func fallback(target: MeshInstance3D, expected: Vector3) -> void:
    # The adapter sets a per-instance override. The mesh must still
    # carry the portable material imported directly from the GLB.
    var plain := target.mesh.surface_get_material(0) as StandardMaterial3D
    check(plain != null, "portable material missing")
    if plain:
        var c := plain.albedo_color.srgb_to_linear()
        check(Vector3(c.r, c.g, c.b).distance_to(expected) < 0.0001, "wrong fallback albedo")

func frame() -> Image:
    await RenderingServer.frame_post_draw
    await RenderingServer.frame_post_draw
    return view.get_texture().get_image()

func orientation() -> void:
    # A two-sided card with an oblique authored normal. Nonuniform
    # scaling requires inverse-transpose handling before interpolation.
    shield.visible = false
    plant.visible = false
    sun.visible = false
    var card := MeshInstance3D.new()
    var arrays := []
    arrays.resize(Mesh.ARRAY_MAX)
    var n := Vector3(0.6, 0, 0.8)
    arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-1, -1, 0), Vector3(0, 1, 0), Vector3(1, -1, 0)])
    arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([n, n, n])
    var mesh := ArrayMesh.new()
    mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
    card.mesh = mesh
    card.scale = Vector3(1.5, 1, 1)
    card.material_override = shield.materials[0]
    shield.materials[0].set_shader_parameter("gs_preview", 3)
    view.add_child(card)
    view.size = Vector2i(128, 128)
    var expected := (n / card.scale).normalized() * 0.5 + Vector3.ONE * 0.5
    for z in [1, -1]:
        camera.position = Vector3(0, 0, z)
        camera.look_at(Vector3.ZERO)
        var image := await frame()
        var c := image.get_pixel(64, 64).srgb_to_linear()
        check(Vector3(c.r, c.g, c.b).distance_to(expected) < 0.015, "world normal changed across card sides")
    card.free()
    shield.materials[0].set_shader_parameter("gs_preview", 0)

func surface(samples: Array) -> void:
    plant.visible = false
    shield.visible = true
    view.size = Vector2i(512, 288)
    camera.fov = 22
    sun.visible = false
    var maxima := Vector3.ZERO
    var count := 0
    for shot in samples:
        var angle: float = (shot.frame/24.0 - 0.5) * 1.14
        camera.position = Vector3(6.6 * sin(angle), 0.51, 6.6 * cos(angle))
        camera.look_at(Vector3.ZERO)
        for mode in [1, 2, 3]:
            for mat in shield.materials.values():
                mat.set_shader_parameter("gs_preview", mode)
            var img := await frame()
            for sample in shot.samples:
                var c := img.get_pixel(sample.x, sample.y).srgb_to_linear()
                var observed := Vector3(c.r, c.g, c.b)
                var expected := vector(sample.color)
                if mode == 2:
                    expected = vector(sample.glow).min(Vector3.ONE)
                if mode == 3:
                    expected = vector(sample.normal) * 0.5 + Vector3.ONE * 0.5
                var dist := observed.distance_to(expected)
                maxima[mode-1] = maxf(maxima[mode-1], dist)
                if dist > 0.03:
                    print("sample ",shot.frame, " ", mode, " ", sample.x,",",sample.y," ",observed," expected ",expected)
                count += 1
    print("GPU color/glow/normal samples ", count, " peak linear errors ", maxima)
    check(maxima.x < 0.03 and maxima.y < 0.025 and maxima.z < 0.015, "shader probe mismatch")
    for mat in shield.materials.values():
        mat.set_shader_parameter("gs_preview", 0)
    sun.visible = true
    var before := await frame()
    before.save_png("res://guard-before.png")
    check(shield.set_input(0, "surface_p_rim", Vector3(2.6, 0.01, 0.2)), "runtime tint")
    var after := await frame()
    after.save_png("res://guard-after.png")
    check(before.get_data() != after.get_data(), "runtime rim did not change the rendered shield")

# Run the generated vertex stage over exact GLB positions. Replace only
# raster placement with a grid. Three base-127 digits in the upper
# midtones avoid the Compatibility renderer's near-black transfer error.
func read_vertices(probes: Dictionary) -> void:
    plant.visible = false
    var points := MeshInstance3D.new()
    var arrays := []
    arrays.resize(Mesh.ARRAY_MAX)
    var positions := PackedVector3Array()
    var normals := PackedVector3Array()
    var grid := PackedVector2Array()
    var count: int = probes.rest.size()
    for i in count:
        for v in [Vector2(0,0), Vector2(1,0), Vector2(1,1), Vector2(1,1), Vector2(0,1), Vector2(0,0)]:
            positions.append(vector(probes.rest[i][0]))
            normals.append(vector(probes.rest[i][1]))
            grid.append(Vector2((i+v.x)/count, v.y))
    arrays[Mesh.ARRAY_VERTEX] = positions
    arrays[Mesh.ARRAY_NORMAL] = normals
    arrays[Mesh.ARRAY_TEX_UV2] = grid
    var mesh := ArrayMesh.new()
    mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
    points.mesh = mesh
    var mat := ShaderMaterial.new()
    var source: String = plant.materials[0].shader.code
    source = source.replace("void vertex() {", "uniform int byte_index;\nvoid vertex() {")
    source = source.replace("gs_direction = NORMAL;", "gs_direction = NORMAL; POSITION = vec4(UV2*2.0-1.0,0.0,1.0);")
    source = source.replace("EMISSION = OUTPUT_IS_SRGB ? gs_encode(debug_color) : debug_color;",
                            "vec3 digit = debug_color*127.0; if (byte_index > 0) { digit = fract(digit)*127.0; } if (byte_index > 1) { digit = fract(digit)*127.0; } EMISSION = (vec3(112.0)+floor(digit))/255.0;")
    mat.shader = Shader.new()
    mat.shader.code = source
    points.material_override = mat
    view.add_child(points)
    sun.visible = false
    view.size = Vector2i(count*8, 8)
    var maxima := Vector2.ZERO
    for pose in probes.poses:
        mat.set_shader_parameter("vertex_seconds", pose.seconds)
        mat.set_shader_parameter("vertex_p_strength", pose.strength)
        for mode in [4, 5]:
            mat.set_shader_parameter("gs_preview", mode)
            mat.set_shader_parameter("byte_index", 0)
            var hi := await frame()
            mat.set_shader_parameter("byte_index", 1)
            var mid := await frame()
            mat.set_shader_parameter("byte_index", 2)
            var lo := await frame()
            for i in count:
                var c := Color(0.5, 0.5, 0.5)
                for img in [lo, mid, hi]:
                    c = (img.get_pixel(i*8+4, 4)*255.0 - Color(112,112,112) + c)/127.0
                var q := (Vector3(c.r,c.g,c.b) - Vector3.ONE*0.5) * (4 if mode == 4 else 2)
                var err := q.distance_to(vector(pose.samples[i][mode-4]))
                maxima[mode-4] = maxf(maxima[mode-4], err)
    points.free()
    print("GPU local positions and normals ", count*probes.poses.size(), " peak errors ", maxima)
    check(maxima.x < 0.00015 and maxima.y < 0.001, "vertex shader mismatch")

func wind(probes: Dictionary) -> void:
    shield.visible = false
    plant.visible = true
    view.size = Vector2i(316,336)
    camera.projection = Camera3D.PROJECTION_ORTHOGONAL
    camera.size = 2.43
    camera.position = Vector3(0.96,1.27,5)
    camera.look_at(Vector3(0,0.55,0))
    plant.seek(0.25)
    var gust := await frame()
    gust.save_png("res://fern-gust.png")
    check(plant.set_input(0, "vertex_p_strength", 0.0), "runtime wind")
    var still := await frame()
    still.save_png("res://fern-still.png")
    check(gust.get_data() != still.get_data(), "wind did not change the plant")
    await read_vertices(probes)

func run() -> void:
    root.add_child(view)
    view.size = Vector2i(512,288)
    view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    view.add_child(plant)
    view.add_child(shield)
    check(plant.load_bundle("res://fern") == "", "load plant")
    check(shield.load_bundle("res://guard") == "", "load shields")
    if failed:
        quit(1)
        return
    check(plant.materials.size() == 1 and shield.materials.size() == 2, "wrong binding counts")
    fallback(plant.targets[0], Vector3(0.14, 0.46, 0.09))
    fallback(shield.targets[0], Vector3(0.007, 0.45, 0.49))
    fallback(shield.targets[1], Vector3(0.77, 0.042, 0.016))
    check(is_equal_approx(plant.materials[0].get_shader_parameter("vertex_p_strength"), 0.47), "overridden strength")
    check(is_equal_approx(plant.targets[0].extra_cull_margin, 0.95), "branch margin")
    check(not plant.set_input(0, "vertex_p_strength", Vector3.ONE), "accepted wrong input type")
    check(not plant.set_input(0, "vertex_p_strength", 1e100), "accepted overflowing input")
    var before: ShaderMaterial = plant.materials[0]
    for bad in ["fractional", "invalid-vector", "overflow"]:
        check(plant.load_bundle("res://" + bad) != "", "accepted malformed binding " + bad)
        check(plant.materials[0] == before, "invalid manifest replaced existing plant")
    check(not shield.set_input(0, "unknown", 0.2), "accepted unknown input")
    check(shield.materials[0].get_shader_parameter("gs_map_0") == shield.materials[1].get_shader_parameter("gs_map_0"), "duplicated shared texture")
    if "--render" in OS.get_cmdline_user_args():
        var probes = JSON.parse_string(FileAccess.get_file_as_string("res://probes.json"))
        var environment := Environment.new()
        environment.background_mode = Environment.BG_COLOR
        environment.background_color = Color("192941")
        environment.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
        camera.environment = environment
        view.add_child(camera)
        camera.current = true
        sun.rotation_degrees = Vector3(-35,-29,0)
        sun.light_energy = 1.35
        view.add_child(sun)
        await orientation()
        await surface(probes.surfaces)
        await wind(probes)
    else:
        camera.free()
        sun.free()
    view.free()
    if not failed:
        print("Godot shader bundles passed")
    quit(1 if failed else 0)

func _initialize() -> void:
    run.call_deferred()
