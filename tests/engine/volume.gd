extends SceneTree
const VOLUME = preload("goose_volume.gd")


func draw_check(v, label: String) -> String:
    var view := SubViewport.new()
    view.size = v.size
    view.transparent_bg = true
    view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    root.add_child(view)
    var background := ColorRect.new()
    background.size = Vector2(view.size)
    background.color = Color(0.13, 0.27, 0.43, 1)
    view.add_child(background)
    var layer := ColorRect.new()
    layer.size = background.size
    layer.material = v.material
    layer.visible = false
    view.add_child(layer)
    await RenderingServer.frame_post_draw
    await RenderingServer.frame_post_draw
    var back := view.get_texture().get_image().get_pixel(0, 0)
    layer.visible = true
    var maximum := 0.0
    var changed := 0
    for i in [0, 13, 22, 40, 13]:
        if not v.seek(float(i) / v.fps):
            return "Render seek failed"
        await RenderingServer.frame_post_draw
        await RenderingServer.frame_post_draw
        var output := view.get_texture().get_image()
        if i == 13:
            output.save_png("res://volume-%s.png" % label)
        for y in view.size.y:
            for x in view.size.x:
                var ct: Color = v.image.get_pixel(x, y)
                var got := output.get_pixel(x, y)
                if got != back:
                    changed += 1
                for c in 3:
                    var expected := minf(1, ct[c] + ct.a * back[c])
                    maximum = maxf(maximum, absf(got[c] - expected))
                if got.a < 0.99:
                    return "Lost alpha over an opaque backdrop"
    print("Godot canvas ", label, " max abs error ", maximum, " changed ", changed)
    view.free()
    if maximum > 0.009 or changed == 0:
        return "Shader differs from C + T * background"
    return ""


func verify() -> String:
    var v := VOLUME.new()
    if v.seek(0):
        return "Empty clip accepted a seek"
    for label in ["smoke", "dust", "flame", "add"]:
        var path := "res://%s.gsvol" % label
        var problem := v.load_clip(path)
        if problem:
            return problem
        if label != "add":
            if v.size != Vector2i(128, 128) or v.count != 41 or v.fps != 20:
                return "Volume header mismatch"
            var expected := FileAccess.get_file_as_bytes(path)
            var stride := v.size.x * v.size.y * 16
            var texture := v.texture
            var instant := PackedByteArray()
            instant.resize(8)
            for i in v.count:
                # The closest double below the boundary must still hold the
                # preceding frame, even when t * fps rounds to an integer.
                if i > 0:
                    instant.encode_double(0, float(i) / v.fps)
                    instant.encode_u64(0, instant.decode_u64(0) - 1)
                    if not v.seek(instant.decode_double(0)) or v.frame != i - 1:
                        return "Advanced too early before frame %d" % i
                if not v.seek(float(i) / v.fps) or v.frame != i:
                    return "Skipped a sample at its exact time"
                var begin := 24 + stride * i
                if v.texture != texture or v.image.get_data() != expected.slice(begin, begin + stride):
                    return "Frame payload mismatch or repeated texture allocation"
            if v.seek(NAN) or v.seek(INF) or not v.seek(-3) or v.frame != 0:
                return "Invalid seek domain"
            if not v.seek(1.149999) or v.frame != 22 or not v.seek(1e30) or v.frame != 40:
                return "Incorrect seek interval or end clamp"
            if not v.seek(0.65) or v.frame != 13:
                return "Incorrect rewind"
            if v.load_clip(path, expected.size() - 1).is_empty():
                return "File byte limit ignored"
            for bad in ["short", "magic", "version", "size", "count", "fps", "nan", "negative", "transmission"]:
                if v.load_clip("res://%s.gsvol" % bad).is_empty() or v.texture != texture or v.frame != 13:
                    return "Bad file accepted or replaced a valid clip"
            print("Godot ", label, " exact ", v.count, " frame uploads")
        if "--render" in OS.get_cmdline_user_args():
            problem = await draw_check(v, label)
            if problem:
                return problem
    return ""


func run():
    var error := await verify()
    if error:
        printerr(error)
    quit(0 if error.is_empty() else 1)


func _initialize():
    run.call_deferred()
