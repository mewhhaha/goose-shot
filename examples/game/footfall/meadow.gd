extends Node3D
# Author the path in shoulder heights. Scale the entire environment once
# per animal so the animated models keep their original, metre-scale rigs.

var rng := RandomNumberGenerator.new()
var surface := SurfaceTool.new()
var woods := MeshInstance3D.new()
var markers: Array[MeshInstance3D] = []


func triangle(a: Vector3, b: Vector3, c: Vector3, tint: Color) -> void:
    surface.set_color(tint)
    surface.set_normal((c - a).cross(b - a).normalized())
    surface.add_vertex(a)
    surface.add_vertex(b)
    surface.add_vertex(c)


func spire(base: Vector3, width: float, height: float, color: Color, sides := 7) -> void:
    var tip := base + Vector3.UP * height
    for i in sides:
        var a := TAU * i / sides
        var b := TAU * (i + 1) / sides
        triangle(base + Vector3(cos(a), 0, sin(a)) * width,
                 base + Vector3(cos(b), 0, sin(b)) * width, tip, color)


func edge(x: float, z: float) -> Vector3:
    var height := maxf(0, absf(x) - 0.9) * (0.018 + 0.016 * cos(z * 0.8 + x))
    if absf(x) < 0.9:
        x += 0.044 * sin(1.63 * z + x) + 0.023 * cos(4.5 * z)
    return Vector3(x, height, z)


func landscape() -> void:
    var strips := [-25.0, -2.0, -0.75, -0.56, -0.42, 0.42, 0.56, 0.75, 2.0, 38.0]
    var tints := ["8d9551", "9ea051", "b6ac58", "bb9359", "e0b782", "bb9359",
                  "b6ac58", "9ea051", "959847"]
    for i in tints.size():
        var x0: float = strips[i]
        var x1: float = strips[i + 1]
        for j in range(-48, 224):
            var z := j * 0.5
            var a := edge(x0, z)
            var b := edge(x1, z)
            var c := edge(x1, z + 0.5)
            var d := edge(x0, z + 0.5)
            var color := Color(tints[i]).lightened(rng.randf_range(0, 0.035))
            triangle(a, b, c, color)
            triangle(a, c, d, color)


func backdrop() -> void:
    var image := Image.new()
    # Read the same JPEG on first launch, before editor import, and in the ZIP.
    if image.load_jpg_from_buffer(FileAccess.get_file_as_bytes("res://meadow.jpg")) != OK:
        push_error("Could not read the meadow")
        return
    var paint := ShaderMaterial.new()
    paint.shader = Shader.new()
    paint.shader.code = """
        shader_type spatial;
        render_mode unshaded, cull_disabled, shadows_disabled;
        uniform sampler2D field : source_color, filter_linear;
        uniform float travel;
        void fragment() {
            float u = (UV.x - 0.5) * 3.0 + 0.53 + travel * 0.017;
            float x = 1.0 - abs(mod(u, 2.0) - 1.0);
            ALBEDO = texture(field, vec2(x, UV.y)).rgb;
        }
    """
    paint.set_shader_parameter("field", ImageTexture.create_from_image(image))
    var quad := QuadMesh.new()
    quad.size = Vector2(30, 4)
    woods.mesh = quad
    woods.material_override = paint
    woods.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    add_child(woods)


func follow(center: float, yaw: float) -> void:
    var travel := center / scale.y
    woods.position = Vector3(2.62 * cos(yaw), 1.92, travel - 2.62 * sin(yaw))
    woods.rotation.y = yaw - PI / 2
    var paint := woods.material_override as ShaderMaterial
    paint.set_shader_parameter("travel", travel * cos(yaw))


func wildflowers() -> void:
    for i in 7700:
        var z := rng.randf_range(-7, 81)
        var sign_x := -1.0 if i % 2 == 0 else 1.0
        var x := sign_x * rng.randf_range(0.55, 2.72)
        var base := edge(x, z)
        var blade := Color("5e7133").lerp(Color("bba34c"), rng.randf())
        var size := rng.randf_range(0.025, 0.12)
        for j in range(-1, 2):
            var tip := base + Vector3(0, size, j * 0.065)
            triangle(base - Vector3(0, 0.02, 0.016), base + Vector3(0, -0.02, 0.016), tip, blade)
        if i % 13 == 0:
            var hue := Color(["ffcc38", "fff0ba", "e89268", "af91df"][(i >> 2) % 4])
            var flower := base + Vector3.UP * size * 0.9
            spire(flower, 0.017, 0.010, hue, 5)
            spire(flower, 0.016, -0.008, hue, 5)
    for i in 1120:
        var width := rng.randf_range(0.008, 0.024)
        var x := rng.randf_range(0.4, 0.65) * (-1 if i % 2 == 0 else 1)
        var pebble := Color("bc8d57").lerp(Color("ffe4a8"), rng.randf())
        spire(Vector3(x, 0.0004, rng.randf_range(-6, 81)), width, 0.009, pebble, 5)


func lighting() -> void:
    var environment := WorldEnvironment.new()
    var env := Environment.new()
    env.background_mode = Environment.BG_COLOR
    env.background_color = Color("616534")
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color("dee8fe")
    env.ambient_light_energy = 0.44
    environment.environment = env
    add_child(environment)
    var sun := DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(-47, -38, 0)
    sun.light_color = Color("fff1d2")
    sun.light_energy = 0.52
    sun.shadow_enabled = true
    sun.directional_shadow_max_distance = 15
    add_child(sun)
    var rim := DirectionalLight3D.new()
    rim.rotation_degrees = Vector3(-23, 112, 0)
    rim.light_color = Color("c5e1fc")
    rim.light_energy = 0.24
    add_child(rim)


func shadow(size: Vector2) -> MeshInstance3D:
    var spot := MeshInstance3D.new()
    var flat := PlaneMesh.new()
    flat.size = size
    spot.mesh = flat
    spot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    var paint := ShaderMaterial.new()
    paint.shader = Shader.new()
    paint.shader.code = """
        shader_type spatial;
        render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;
        uniform float shade = 0.3;
        uniform bool planted = false;
        void fragment() {
            float r = length(UV - 0.5) * 2.0;
            float edge = planted ? smoothstep(0.61, 0.66, r) * (1.0 - smoothstep(0.81, 0.86, r)) : 0.;
            ALBEDO = mix(vec3(0.17, 0.13, 0.06),vec3(0.0, 0.87, 0.84),edge);
            ALPHA = max(edge,shade * (1.0-smoothstep(0.,1.,r)));
        }
    """
    spot.material_override = paint
    add_child(spot)
    return spot


func mark(feet: Array[Vector3], show_support: bool) -> void:
    var center := Vector3.ZERO
    for i in feet.size():
        var height := feet[i].y / scale.y
        var point := feet[i] / scale.y
        point.y = 0.003
        center += point
        markers[i].position = point
        var paint := markers[i].material_override as ShaderMaterial
        paint.set_shader_parameter("shade", 0.41 * (1.0 - smoothstep(0.0, 0.16, height)))
        paint.set_shader_parameter("planted", show_support and absf(height) < 0.001)
    markers[4].position = center * 0.25


func _ready() -> void:
    rng.seed = 52327
    lighting()
    backdrop()
    surface.begin(Mesh.PRIMITIVE_TRIANGLES)
    landscape()
    wildflowers()
    var field := MeshInstance3D.new()
    var mat := StandardMaterial3D.new()
    mat.vertex_color_use_as_albedo = true
    mat.albedo_color = Color("d9d9d9")
    mat.cull_mode = BaseMaterial3D.CULL_DISABLED
    mat.roughness = 1
    field.mesh = surface.commit()
    field.material_override = mat
    add_child(field)
    for i in 4:
        markers.append(shadow(Vector2(0.42, 0.48)))
    markers.append(shadow(Vector2(0.85, 2.15)))
