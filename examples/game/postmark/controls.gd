extends CanvasLayer

const NAVY = Color("103743")
const INK = Color("082531")
const CREAM = Color("fff3dc")
const GOLD = Color("ffc756")

var toggle := Button.new()
var restart := Button.new()
var view := Button.new()
var slider := HSlider.new()
var frame := Label.new()


func panel(tint: Color) -> StyleBoxFlat:
    var box := StyleBoxFlat.new()
    box.bg_color = tint
    box.set_corner_radius_all(10)
    box.content_margin_left = 14
    box.content_margin_right = 14
    box.content_margin_top = 9
    box.content_margin_bottom = 9
    return box


func button(row: HBoxContainer, item: Button, caption: String, primary := false) -> void:
    item.text = caption
    item.focus_mode = Control.FOCUS_NONE
    item.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    item.add_theme_font_size_override("font_size", 17)
    for state in ["normal", "hover", "pressed"]:
        var bg := GOLD if primary else NAVY
        if state == "hover":
            bg = bg.lightened(0.13)
        elif state == "pressed":
            bg = bg.darkened(0.13)
        var key := "font_color" if state == "normal" else "font_%s_color" % state
        item.add_theme_color_override(key, INK if primary else CREAM)
        item.add_theme_stylebox_override(state, panel(bg))
    row.add_child(item)


func label(row: HBoxContainer, item: Label, caption: String, size: int, color: Color) -> void:
    item.text = caption
    item.add_theme_font_size_override("font_size", size)
    item.add_theme_color_override("font_color", color)
    row.add_child(item)


func bar(top: int) -> HBoxContainer:
    var row := HBoxContainer.new()
    add_child(row)
    row.position = Vector2(30, top)
    row.size = Vector2(900, 49)
    row.add_theme_constant_override("separation", 13)
    return row


func _ready() -> void:
    var header := bar(14)
    label(header, Label.new(), "Postmark", 32, CREAM)
    var gap := Control.new()
    gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    header.add_child(gap)
    label(header, Label.new(), "FRAME", 15, CREAM)
    label(header, frame, "000 / 180", 23, GOLD)
    frame.custom_minimum_size.x = 120
    var base := Panel.new()
    base.position = Vector2(18, 514)
    base.size = Vector2(924, 69)
    base.add_theme_stylebox_override("panel", panel(INK))
    add_child(base)
    var playback := bar(524)
    toggle.custom_minimum_size.x = 160
    button(playback, toggle, "Pause   [Space]", true)
    button(playback, restart, "Replay   [R]")
    slider.focus_mode = Control.FOCUS_NONE
    slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    slider.max_value = 180
    slider.tooltip_text = "Scrub the clip, or use the arrow keys to step"
    for state in ["slider", "grabber_area", "grabber_area_highlight"]:
        var line := StyleBoxFlat.new()
        line.set_corner_radius_all(4)
        line.content_margin_top = 4
        line.content_margin_bottom = 4
        line.bg_color = Color("316071") if state == "slider" else GOLD
        slider.add_theme_stylebox_override(state, line)
    playback.add_child(slider)
    view.custom_minimum_size.x = 175
    button(playback, view, "Compare   [V]")


func update_state(tick: int, running: bool, mode: int) -> void:
    toggle.text = "Pause   [Space]" if running else "Play   [Space]"
    frame.text = "%03d / 180" % tick
    slider.set_value_no_signal(tick)
    view.text = ["Both rigs", "Compact", "Tall"][mode] + "   [V]"
