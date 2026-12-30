extends RefCounted

# JSON numbers can arrive as floats. Reject fractional pixels and ticks
# before converting to integers. Only pivots and durations can be fractional.
static func number(value: Variant) -> bool:
    return (value is int or value is float) and is_finite(value)

static func whole(value: Variant, limit: int) -> bool:
    return number(value) and value >= 0 and value <= limit and value == floor(value)

# Load a Goose Shot v1 spritesheet from disk at runtime. Use with
# add_child(preload("res://sprite_sheet.gd").create("res://shard.json")).
static func create(path: String) -> AnimatedSprite2D:
    var doc = JSON.parse_string(FileAccess.get_file_as_string(path))
    if typeof(doc) != TYPE_DICTIONARY or doc.get("version") != 1 or doc.get("origin") != "top-left":
        return null
    if doc.get("alpha") != "straight" or doc.get("color_space") != "srgb":
        return null
    if not doc.get("image") is String:
        return null
    var filename: String = doc.image
    if filename.is_empty() or filename != filename.get_file() or filename.get_extension().to_lower() != "png":
        return null
    var image := Image.load_from_file(path.get_base_dir().path_join(filename))
    if image == null or image.is_empty() or image.get_format() != Image.FORMAT_RGBA8:
        return null
    for key in ["size", "source_size", "pivot"]:
        if not doc.get(key) is Array or doc[key].size() != 2:
            return null
        for value in doc[key]:
            if not number(value) or (key != "pivot" and not whole(value, 8192)):
                return null
    if image.get_size() != Vector2i(doc.size[0], doc.size[1]):
        return null
    var source_size := Vector2i(doc.source_size[0], doc.source_size[1])
    var pivot := Vector2(doc.pivot[0], doc.pivot[1])
    if pivot.x < 0 or pivot.x > source_size.x or pivot.y < 0 or pivot.y > source_size.y:
        return null
    if not whole(doc.get("fps"), 2147483647) or doc.fps == 0:
        return null
    var fps := float(doc.fps)
    if not doc.get("frames") is Array or doc.frames.is_empty() or doc.frames.size() > 65536:
        return null
    var atlas := ImageTexture.create_from_image(image)
    var sequence := SpriteFrames.new()
    sequence.set_animation_speed(&"default", fps)
    sequence.set_animation_loop(&"default", true)
    var next_source := -1
    var last_ticks := 0
    for record in doc.frames:
        if not record is Dictionary or not record.get("rect") is Array or record.rect.size() != 4:
            return null
        for value in record.rect:
            if not whole(value, 8192):
                return null
        var bounds := Rect2i(record.rect[0], record.rect[1], record.rect[2], record.rect[3])
        if bounds.size != source_size or not bounds.has_area() or not Rect2i(Vector2i.ZERO, image.get_size()).encloses(bounds):
            return null
        if not whole(record.get("ticks"), 2147483647) or not whole(record.get("source"), 2147483647):
            return null
        var ticks := int(record.ticks)
        var source := int(record.source)
        if ticks == 0 or (next_source >= 0 and source != next_source):
            return null
        if not number(record.get("seconds")) or not is_equal_approx(ticks, record.seconds * fps):
            return null
        next_source = source + ticks
        last_ticks = ticks
        var cell := AtlasTexture.new()
        cell.atlas = atlas
        cell.region = bounds
        cell.filter_clip = true
        sequence.add_frame(&"default", cell, ticks)
    if last_ticks != 1:
        return null
    var sprite := AnimatedSprite2D.new()
    sprite.sprite_frames = sequence
    sprite.centered = false
    sprite.offset = -pivot
    sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
    sprite.play(&"default")
    return sprite
