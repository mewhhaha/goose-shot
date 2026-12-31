extends Node3D
# Author the path in shoulder heights. Scale the entire environment once
# per animal so the animated models keep their original, metre-scale rigs.

var rng := RandomNumberGenerator.new()
var surface := SurfaceTool.new()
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
    var strips := [-25.0, -3.2, -0.83, -0.69, -0.58, 0.58, 0.69, 0.83, 3.2, 6, 12, 38]
    var tints := ["759658", "8ba95c", "a6b765", "d2ae6c", "e6c286", "d2ae6c",
                  "a6b765", "8ba95c", "799e66", "70957a", "719782"]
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
    # Distant overlapping ridges and a belt of conifers.
    for j in range(-8, 26):
        var z := 4.7 * j
        spire(Vector3(29, -1, z), 10, rng.randf_range(3.9, 6.4), Color("86abad"))
        spire(Vector3(16, -1, z), 7, rng.randf_range(2.4, 3.1), Color("659291"))
        spire(Vector3(z, -1, -24), 9, rng.randf_range(3.5, 6), Color("86abad"))
    for j in 120:
        var base := Vector3(rng.randf_range(5.3, 13), 0, rng.randf_range(-18, 96))
        var h := rng.randf_range(0.65, 1.94)
        var shade := Color("336c60").lerp(Color("71a18a"), base.x / 16)
        spire(base, h * 0.065, h * 0.56, Color("714f38"), 6)
        for tier in 3:
            spire(base + Vector3.UP * h * (0.2 + 0.16 * tier),
                  h * (0.24 - 0.034 * tier), h * 0.48, shade.lightened(0.04 * tier))


func wildflowers() -> void:
    for i in 3000:
        var z := rng.randf_range(-7, 81)
        var sign_x := -1.0 if i % 2 == 0 else 1.0
        var x := sign_x * rng.randf_range(0.72, 3.5)
        var base := edge(x, z)
        var blade := Color("669143").lerp(Color("b4c85a"), rng.randf())
        var size := rng.randf_range(0.045, 0.16)
        for j in range(-1, 2):
            var tip := base + Vector3(0, size, j * 0.065)
            triangle(base - Vector3(0, 0.02, 0.016), base + Vector3(0, -0.02, 0.016), tip, blade)
        if i % 4 == 0:
            var hue := Color(["ffcc38", "fff0ba", "e89268", "af91df"][(i >> 2) % 4])
            var flower := base + Vector3.UP * size * 0.9
            spire(flower, 0.039, 0.025, hue, 5)
            spire(flower, 0.038, -0.022, hue, 5)
    for i in 1120:
        var width := rng.randf_range(0.012, 0.044)
        var x := rng.randf_range(0.4, 0.65) * (-1 if i % 2 == 0 else 1)
        var pebble := Color("bc8d57").lerp(Color("ffe4a8"), rng.randf())
        spire(Vector3(x, 0.0004, rng.randf_range(-6, 81)), width, 0.009, pebble, 5)


func lighting() -> void:
    var sky := ProceduralSkyMaterial.new()
    sky.sky_top_color = Color("379dbd")
    sky.sky_horizon_color = Color("ffe6be")
    sky.sky_curve = 0.084
    var environment := WorldEnvironment.new()
    var env := Environment.new()
    env.background_mode = Environment.BG_SKY
    env.sky = Sky.new()
    env.sky.sky_material = sky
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


func mark(feet: Array[Vector3], sole: float, show_support: bool) -> void:
    var center := Vector3.ZERO
    for i in feet.size():
        var height := (feet[i].y - sole) / scale.y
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
