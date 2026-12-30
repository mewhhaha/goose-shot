extends RefCounted

# Load a Goose Shot v1 spritesheet from disk at runtime. Use with
# add_child(preload("res://sprite_sheet.gd").create("res://shard.json")).
static func create(path: String) -> AnimatedSprite2D:
    var doc = JSON.parse_string(FileAccess.get_file_as_string(path))
    if typeof(doc) != TYPE_DICTIONARY or doc.get("version") != 1 or doc.get("origin") != "top-left":
        return null
    if doc.get("alpha") != "straight" or doc.get("color_space") != "srgb":
        return null
    var filename: String = doc.get("image", "")
    if filename.is_empty() or filename != filename.get_file() or filename.get_extension().to_lower() != "png":
        return null
    var image := Image.load_from_file(path.get_base_dir().path_join(filename))
    if image == null or image.is_empty() or image.get_format() != Image.FORMAT_RGBA8:
        return null
    for key in ["size", "source_size", "pivot"]:
        if not doc.get(key) is Array or doc[key].size() != 2:
            return null
    if image.get_size() != Vector2i(doc.size[0], doc.size[1]):
        return null
    var source_size := Vector2i(doc.source_size[0], doc.source_size[1])
    var pivot := Vector2(doc.pivot[0], doc.pivot[1])
    var fps := float(doc.get("fps", 0))
    if fps <= 0 or not doc.get("frames") is Array or doc.frames.is_empty():
        return null
    var atlas := ImageTexture.create_from_image(image)
    var sequence := SpriteFrames.new()
    sequence.set_animation_speed(&"default", fps)
    sequence.set_animation_loop(&"default", true)
    var previous := -1
    for record in doc.frames:
        if not record is Dictionary or not record.get("rect") is Array or record.rect.size() != 4:
            return null
        var bounds := Rect2i(record.rect[0], record.rect[1], record.rect[2], record.rect[3])
        if bounds.size != source_size or not bounds.has_area() or not Rect2i(Vector2i.ZERO, image.get_size()).encloses(bounds):
            return null
        var ticks := int(record.get("ticks", 0))
        var source := int(record.get("source", -1))
        if source <= previous or ticks <= 0 or not is_equal_approx(ticks / fps, float(record.get("seconds", 0))):
            return null
        previous = source
        var cell := AtlasTexture.new()
        cell.atlas = atlas
        cell.region = bounds
        cell.filter_clip = true
        sequence.add_frame(&"default", cell, ticks)
    var sprite := AnimatedSprite2D.new()
    sprite.sprite_frames = sequence
    sprite.centered = false
    sprite.offset = -pivot
    sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
    sprite.play(&"default")
    return sprite
