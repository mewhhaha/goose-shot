extends CanvasLayer

const INK := Color("153438")
const TEAL := Color("26494b")
const CREAM := Color("fff7e2")
const GOLD := Color("ffc85d")
const VIEWS := ["Trail view", "Side view", "Front view"]
const RATES := ["1×", "½×", "¼×"]

var tabs: Array[Button] = []
var gaits: Array[Button] = []
var toggle := Button.new()
var restart := Button.new()
var slider := HSlider.new()
var frame := Label.new()
var view := Button.new()
var speed := Button.new()
var contacts := Button.new()


class Paw extends Control:
    func _draw() -> void:
        draw_circle(Vector2(24, 24), 24, GOLD, true, -1, true)
        for toe in [Vector2(12, 21), Vector2(20, 15), Vector2(29, 15), Vector2(36, 21)]:
            draw_circle(toe, 3.8, INK, true, -1, true)
        for pad in [Vector2(19, 31), Vector2(29, 31), Vector2(24, 27)]:
            draw_circle(pad, 6, INK, true, -1, true)


func box(color: Color, radius: int) -> StyleBoxFlat:
    var style := StyleBoxFlat.new()
    style.bg_color = color
    style.set_corner_radius_all(radius)
    return style


func row(pad: int) -> HBoxContainer:
    var base := Panel.new()
    base.add_theme_stylebox_override("panel", box(INK, 19))
    add_child(base)
    var bar := HBoxContainer.new()
    bar.position = Vector2(pad, pad)
    bar.add_theme_constant_override("separation", pad)
    base.add_child(bar)
    return bar


func button(bar: HBoxContainer, item: Button, caption: String, hint: String, primary := false) -> void:
    item.text = caption
    item.focus_mode = Control.FOCUS_NONE
    item.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    item.tooltip_text = hint
    for state in ["normal", "hover", "pressed", "hover_pressed"]:
        var selected: bool = primary or state.ends_with("pressed")
        var bg := GOLD if selected else TEAL
        if state.begins_with("hover"):
            bg = bg.lightened(0.13)
        var key := "font_color" if state == "normal" else "font_%s_color" % state
        item.add_theme_color_override(key, INK if selected else CREAM)
        item.add_theme_stylebox_override(state, box(bg, 12))
    bar.add_child(item)


func _ready() -> void:
    var icon := Paw.new()
    icon.position = Vector2(28, 26)
    add_child(icon)
    var title := Label.new()
    title.text = "Footfall"
    title.add_theme_font_size_override("font_size", 35)
    title.add_theme_color_override("font_color", CREAM)
    title.add_theme_color_override("font_shadow_color", Color("102326aa"))
    title.add_theme_constant_override("shadow_offset_y", 2)
    title.position = Vector2(88, 23)
    add_child(title)
    var motion := row(7)
    for caption in ["Walk + trot", "Gallop"]:
        var option := Button.new()
        button(motion, option, caption, "Change gait  [G]")
        option.toggle_mode = true
        option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        gaits.append(option)
    var animals := row(7)
    for caption in ["Dog", "Cat", "Horse"]:
        var choice := Button.new()
        button(animals, choice, caption, "Choose %s  [%d]" % [caption, tabs.size() + 1])
        choice.toggle_mode = true
        choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        tabs.append(choice)
    var bar := row(12)
    button(bar, toggle, "Pause", "Play or pause  [Space]", true)
    button(bar, restart, "Replay", "Restart the clip  [R]")
    slider.focus_mode = Control.FOCUS_NONE
    slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    slider.tooltip_text = "Seek a frame or use the arrow keys"
    slider.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    for state in ["slider", "grabber_area", "grabber_area_highlight"]:
        var track := box(Color("537679") if state == "slider" else GOLD, 5)
        track.content_margin_top = 4
        track.content_margin_bottom = 4
        slider.add_theme_stylebox_override(state, track)
    bar.add_child(slider)
    frame.add_theme_color_override("font_color", CREAM)
    frame.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    frame.tooltip_text = "Current frame / final frame"
    bar.add_child(frame)
    button(bar, speed, RATES[0], "Change playback speed  [S]")
    button(bar, view, VIEWS[0], "Change camera  [V]")
    button(bar, contacts, "Contacts", "Highlight feet at the ground  [C]")
    contacts.toggle_mode = true
    get_window().size_changed.connect(resize)
    resize()


func place(bar: HBoxContainer, bounds: Rect2, font_size: int, widths: Array) -> void:
    var base := bar.get_parent() as Panel
    base.position = bounds.position
    base.size = bounds.size
    for i in bar.get_child_count():
        var item := bar.get_child(i) as Control
        item.add_theme_font_size_override("font_size", font_size)
        item.custom_minimum_size.x = widths[i]
    bar.size = base.size - 2 * bar.position


func resize() -> void:
    # Keep controls readable as the window shrinks. The flexible part is
    # the timeline, leaving the animal and the three tabs unobstructed.
    var size := get_window().size
    if size.x < 900 or size.y < 560:
        place(gaits[0].get_parent(), Rect2(326, 14, 356, 78), 23, [166, 124])
        place(tabs[0].get_parent(), Rect2(726, 14, 410, 78), 23, [120, 120, 120])
        place(toggle.get_parent(), Rect2(16, 614, 1120, 92), 22, [116, 100, 0, 132, 72, 144, 128])
    else:
        place(gaits[0].get_parent(), Rect2(446, 22, 260, 58), 17, [122, 102])
        place(tabs[0].get_parent(), Rect2(828, 22, 300, 58), 17, [90, 90, 90])
        place(toggle.get_parent(), Rect2(24, 624, 1104, 72), 17, [96, 84, 0, 100, 60, 118, 108])


func update_state(index: int, gallop: bool, tick: int, last: int, running: bool,
                  camera: int, rate: int, markers: bool) -> void:
    for i in tabs.size():
        tabs[i].set_pressed_no_signal(i == index)
    gaits[0].set_pressed_no_signal(not gallop)
    gaits[1].set_pressed_no_signal(gallop)
    toggle.text = "Pause" if running else "Play"
    frame.text = "%03d / %03d" % [tick, last]
    # Switching to a shorter clip must not emit a scrub through max_value.
    if slider.max_value != last:
        slider.set_value_no_signal(0)
        slider.max_value = last
    slider.set_value_no_signal(tick)
    view.text = VIEWS[camera]
    speed.text = RATES[rate]
    contacts.set_pressed_no_signal(markers)
