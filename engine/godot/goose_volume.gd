extends RefCounted

# Directly seekable .gsvol RGBAF frames. Preserve the previous clip when
# opening a new file fails and reuse one GPU texture between seeks.
const VOLUME_SHADER = preload("goose_volume.gdshader")
const HEADER := 24

var size := Vector2i.ZERO
var count := 0
var fps := 0
var frame := -1
var image: Image
var texture: ImageTexture
var material: ShaderMaterial
var _bytes: PackedByteArray


func load_clip(path: String, max_bytes := 268435456) -> String:
    if max_bytes < HEADER or max_bytes > 536870912:
        return "Invalid volume byte limit"
    var stream := FileAccess.open(path, FileAccess.READ)
    if not stream or stream.get_length() < HEADER or stream.get_length() > max_bytes:
        return "Missing or oversized volume clip"
    var data := stream.get_buffer(stream.get_length())
    if data.size() < HEADER or data.slice(0, 4).get_string_from_ascii() != "GSVL" or data.decode_u32(4) != 1:
        return "Unknown volume header"
    var width := data.decode_u32(8)
    var height := data.decode_u32(12)
    var frames := data.decode_u32(16)
    var rate := data.decode_u32(20)
    if width < 1 or width > 8192 or height < 1 or height > 8192:
        return "Invalid volume dimensions"
    if frames < 1 or frames > 65536 or rate < 1 or rate > 4096:
        return "Invalid volume timing"
    var stride := width * height * 16
    if data.size() != HEADER + stride * frames:
        return "Unexpected volume payload length"
    # Bound scratch space during validation independently of the clip size.
    for offset in range(HEADER, data.size(), 65536):
        var values := data.slice(offset, mini(offset + 65536, data.size())).to_float32_array()
        for i in values.size():
            var value := values[i]
            if not is_finite(value) or value < 0 or (i % 4 == 3 and value > 1):
                return "Invalid volume radiance or transmittance"
    var first := Image.create_from_data(width, height, false, Image.FORMAT_RGBAF, data.slice(HEADER, HEADER + stride))
    if not first:
        return "Could not decode volume frame"
    var layer := ImageTexture.create_from_image(first)
    if not layer:
        return "Could not create volume texture"
    var shader := ShaderMaterial.new()
    shader.shader = VOLUME_SHADER
    shader.set_shader_parameter("volume_layer", layer)
    _bytes = data
    size = Vector2i(width, height)
    count = frames
    fps = rate
    frame = 0
    image = first
    texture = layer
    material = shader
    return ""


func seek(seconds: float) -> bool:
    if not is_finite(seconds) or count == 0:
        return false
    var t := clampf(seconds, 0.0, float(count - 1) / fps)
    var nearest := roundi(t * fps)
    # Multiplication can round a time just below a boundary up to an
    # integer. Compare the original time to the nearest frame's start.
    var target := nearest if t >= float(nearest) / fps else nearest - 1
    if target == frame:
        return true
    var stride := size.x * size.y * 16
    var start := HEADER + target * stride
    var pixels := _bytes.slice(start, start + stride)
    var next := Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBAF, pixels)
    if not next:
        return false
    texture.update(next)
    image = next
    frame = target
    return true
