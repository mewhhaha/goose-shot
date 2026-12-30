extends RefCounted

# Convert a Goose daylight EXR and JSON pair into Godot environment settings.
# The scene owns the returned camera, sun and WorldEnvironment after install.
var camera := Camera3D.new()
var sun := DirectionalLight3D.new()
var world := WorldEnvironment.new()


static func vector(a: Array) -> Vector3:
    return Vector3(a[0], a[1], a[2])


static func srgb(v: Vector3) -> Color:
    return Color(v.x, v.y, v.z).linear_to_srgb()


func install(parent: Node) -> void:
    parent.add_child(world)
    parent.add_child(sun)
    parent.add_child(camera)
    camera.make_current()


func configure(prefix: String) -> Error:
    var settings = JSON.parse_string(FileAccess.get_file_as_string(prefix + ".sky.json"))
    if typeof(settings) != TYPE_DICTIONARY or settings.get("version") != 1 \
            or settings.get("disk_in_map") != false or settings.get("center") != "-Z":
        return ERR_INVALID_DATA
    var image := Image.new()
    var err := image.load_exr_from_buffer(FileAccess.get_file_as_bytes(prefix + ".exr"))
    if err != OK or image.get_width() != 2 * image.get_height():
        return ERR_INVALID_DATA
    var direction := vector(settings.direction).normalized()
    var up := Vector3.RIGHT if absf(direction.y) > 0.999 else Vector3.UP
    sun.basis = Basis.looking_at(direction, up)
    var energy := vector(settings.irradiance)
    var strength := maxf(energy.x, maxf(energy.y, energy.z))
    # Godot scales directional lights by PI before the diffuse BRDF.
    sun.light_energy = strength / PI
    sun.light_color = srgb(energy / strength) if strength > 0 else Color.WHITE
    sun.light_angular_distance = settings.radius_deg * 2.0
    sun.shadow_enabled = true
    sun.directional_shadow_max_distance = 120.0

    var material := ShaderMaterial.new()
    material.shader = preload("goose_daylight.gdshader")
    material.set_shader_parameter("panorama", ImageTexture.create_from_image(image))
    material.set_shader_parameter("to_sun", -direction)
    material.set_shader_parameter("edge_cos", cos(deg_to_rad(settings.radius_deg)))
    material.set_shader_parameter("disk_radiance", vector(settings.disk_radiance))
    var sky := Sky.new()
    sky.sky_material = material
    var env := Environment.new()
    env.background_mode = Environment.BG_SKY
    env.sky = sky
    env.tonemap_mode = Environment.TONE_MAPPER_ACES
    env.tonemap_exposure = 0.75
    env.fog_enabled = settings.fog.half_distance > 0
    if env.fog_enabled:
        env.fog_density = log(2.0) / settings.fog.half_distance
        env.fog_height = settings.fog.base
        env.fog_height_density = log(2.0) / settings.fog.half_height
        env.fog_light_color = srgb(vector(settings.horizon))
        env.fog_sky_affect = 0
    world.environment = env

    var c: Dictionary = settings.camera
    camera.position = vector(c.eye)
    var forward := (vector(c.aim) - camera.position).normalized()
    var above := vector(c.up).normalized()
    if forward.cross(above).length_squared() <= 1.0e-12:
        # Match Goose's view() at the pole. +X stays to the right.
        above = Vector3.RIGHT.cross(forward).normalized() if absf(forward.y) > 0.9 else Vector3.UP
    camera.basis = Basis.looking_at(forward, above)
    camera.near = c.get("near", 0.01)
    camera.keep_aspect = Camera3D.KEEP_HEIGHT
    if c.ortho_height > 0:
        camera.projection = Camera3D.PROJECTION_ORTHOGONAL
        camera.size = c.ortho_height
    else:
        camera.projection = Camera3D.PROJECTION_PERSPECTIVE
        camera.fov = c.fov
    return OK
