extends Node
const FPS := 24
const INK := Color("#071925ee")
const OAR := Color("#ffa767")

@onready var shot = $Shot
var play := Button.new()
var clock := Label.new()
var slider := HSlider.new()


func _ready() -> void:
    # Read the playhead after Shot advances it for this frame.
    process_priority = shot.process_priority + 1
    var issue: String = shot.load_clip()
    if not issue.is_empty():
        clock.text = issue
        $HUD.add_child(clock)
        push_error(issue)
        set_process(false)
        return
    var bar := PanelContainer.new()
    var panel := StyleBoxFlat.new()
    panel.bg_color = INK
    panel.set_corner_radius_all(8)
    panel.content_margin_left = 16
    panel.content_margin_right = 16
    panel.content_margin_top = 7
    panel.content_margin_bottom = 7
    bar.add_theme_stylebox_override("panel", panel)
    $HUD.add_child(bar)
    bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
    bar.offset_left = 24
    bar.offset_right = -24
    bar.offset_top = -66
    bar.offset_bottom = -18
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 20)
    bar.add_child(row)
    play.custom_minimum_size.x = 78
    play.flat = true
    play.focus_mode = Control.FOCUS_NONE
    play.add_theme_color_override("font_color", OAR)
    play.pressed.connect(toggle)
    row.add_child(play)
    slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    slider.focus_mode = Control.FOCUS_NONE
    slider.max_value = roundi(shot.duration * FPS)
    slider.step = 1
    slider.value_changed.connect(scrub)
    row.add_child(slider)
    clock.custom_minimum_size.x = 99
    clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    row.add_child(clock)
    shot.playing = true
    _process(0)


func toggle() -> void:
    if shot.seconds >= shot.duration:
        shot.seek(0)
    shot.playing = not shot.playing


func scrub(frame: float) -> void:
    shot.playing = false
    shot.seek(frame / FPS)


func _unhandled_key_input(event: InputEvent) -> void:
    if not shot.stage or not event.pressed:
        return
    match event.keycode:
        KEY_SPACE:
            if not event.echo:
                toggle()
        KEY_HOME: scrub(0)
        KEY_END: scrub(slider.max_value)
        KEY_LEFT: scrub(roundi(shot.seconds * FPS) - 1)
        KEY_RIGHT: scrub(roundi(shot.seconds * FPS) + 1)


func _process(_delta: float) -> void:
    var frame := roundi(shot.seconds * FPS)
    play.text = "Pause" if shot.playing else ("Replay" if shot.seconds >= shot.duration else "Play")
    slider.set_value_no_signal(frame)
    clock.text = "f%02d  /  %02d" % [frame, int(slider.max_value)]
