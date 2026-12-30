extends SceneTree


func _initialize() -> void:
    var folder := OS.get_cmdline_user_args()[0]
    var views := ["near", "far"]
    var modes := ["full", "stream"]
    var stats := {}
    var sheet := Image.create_empty(1280, 720, false, Image.FORMAT_RGB8)
    for row in 2:
        var bytes := []
        for column in 2:
            var view := Image.new()
            var path := folder.path_join(views[row] + "-" + modes[column] + ".png")
            if view.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) != OK \
                    or view.get_size() != Vector2i(640, 360):
                push_error("Could not load comparison frame " + path)
                return quit(1)
            view.convert(Image.FORMAT_RGB8)
            bytes.append(view.get_data())
            sheet.blit_rect(view, Rect2i(0, 0, 640, 360), Vector2i(640 * column, 360 * row))
        var reference: PackedByteArray = bytes[0]
        var streamed: PackedByteArray = bytes[1]
        var sum := 0
        var changed := 0
        var maximum := 0
        for i in reference.size():
            var difference := absi(reference[i] - streamed[i])
            maximum = maxi(maximum, difference)
            sum += difference
            if i % 3 == 2:
                if maximum >= 16:
                    changed += 1
                maximum = 0
        stats[views[row]] = {"mean_abs_rgb8": float(sum) / reference.size(),
                             "changed_ratio": changed / (640.0 * 360.0)}
    if sheet.save_jpg(folder.path_join("valley.jpg"), 0.94) != OK:
        return quit(1)
    var out := FileAccess.open(folder.path_join("differences.json"), FileAccess.WRITE)
    out.store_string(JSON.stringify(stats, "  "))
    out.close()
    quit()
