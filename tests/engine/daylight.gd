extends SceneTree

const Daylight := preload("goose_daylight.gd")


func _initialize() -> void:
    run.call_deferred()


func fail(message: String) -> void:
    push_error(message)
    quit(1)


func run() -> void:
    var viewport := SubViewport.new()
    viewport.size = Vector2i(480, 270)
    viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    root.add_child(viewport)
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file("res://daylight.glb", state) != OK:
        return fail("GLB import failed")
    var model := doc.generate_scene(state)
    viewport.add_child(model)
    var adapter := Daylight.new()
    adapter.install(viewport)
    var render := OS.get_cmdline_user_args().has("--render")
    var sheet := Image.create_empty(960, 810, false, Image.FORMAT_RGB8)
    for i in 3:
        var prefix := "res://daylight-" + str(i)
        if adapter.configure(prefix) != OK:
            return fail("Sky import failed")
        var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(prefix + ".sky.json"))
        var direction := Daylight.vector(data.direction)
        var sun := adapter.sun
        if not (-sun.global_basis.z).is_equal_approx(direction):
            return fail("Directional light no longer points into the scene")
        var color := sun.light_color.srgb_to_linear()
        var energy := Vector3(color.r, color.g, color.b) * sun.light_energy * PI
        if energy.distance_to(Daylight.vector(data.irradiance)) > 0.0001:
            return fail("Changed solar energy")
        var camera := adapter.camera
        var center := camera.unproject_position(camera.position - direction * 50)
        if i != 1 and (absf(center.y - 67) > 2 or absf(center.x - (48 + i*192)) > 2):
            return fail("Shifted disk " + str(center))
        if i == 1 and center.y >= 0:
            return fail("Noon sun should be above frame")
        print(prefix, " Godot solar center ", center, ", irradiance ", energy)
        if render:
            for frame in 6:
                await RenderingServer.frame_post_draw
            var image := viewport.get_texture().get_image()
            image.convert(Image.FORMAT_RGB8)
            var goose := Image.new()
            if goose.load_png_from_buffer(FileAccess.get_file_as_bytes(prefix + ".png")) != OK:
                return fail("Missing Goose image")
            goose.convert(Image.FORMAT_RGB8)
            if i != 1:
                for view in [image, goose]:
                    var disk: Color = view.get_pixelv(Vector2i(center))
                    if minf(disk.r, minf(disk.g, disk.b)) < 0.9:
                        return fail("Expected solar disk at " + str(center) + " got " + str(disk))
            var area := Rect2i(0, 0, viewport.size.x, viewport.size.y)
            sheet.blit_rect(goose, area, Vector2i(0, i * area.size.y))
            sheet.blit_rect(image, area, Vector2i(area.size.x, i * area.size.y))
    if render and sheet.save_jpg("res://comparison.jpg", 0.91) != OK:
        return fail("Failed to save sky comparison")
    # Top-down orthographic views use a fallback axis when up and forward align.
    var file := FileAccess.open("res://daylight-1.sky.json", FileAccess.READ)
    var top: Dictionary = JSON.parse_string(file.get_as_text())
    file.close()
    top.camera.eye = [0, 5, 0]
    top.camera.aim = [0, 0, 0]
    top.camera.up = [0, 1, 0]
    top.camera.ortho_height = 6.0
    file = FileAccess.open("res://daylight-1.sky.json", FileAccess.WRITE)
    file.store_string(JSON.stringify(top))
    file.close()
    if adapter.configure("res://daylight-1") != OK or adapter.camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
        return fail("Overhead sky import failed")
    if not adapter.camera.basis.x.is_equal_approx(Vector3.RIGHT):
        return fail("Overhead daylight camera changed the right axis")
    quit()
