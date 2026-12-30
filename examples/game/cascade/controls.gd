extends CanvasLayer

const GOLD := Color("#ffd079")
const INK := Color("#0c1424")
const PAPER := Color("#f9f6ec")
const FOG := Color("#c1cfe3")
const PANEL := Color("#111a2eeb")

var mode := Button.new()
var start := Button.new()
var reset := Button.new()
var count: Label
var state: Label

func label(row: Container, title: String, size: int, tint: Color) -> Label:
    var text := Label.new()
    text.text = title
    text.add_theme_font_size_override("font_size", size)
    text.add_theme_color_override("font_color", tint)
    text.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
    row.add_child(text)
    return text

func panel(fill: Color) -> StyleBoxFlat:
    var box := StyleBoxFlat.new()
    box.bg_color = fill
    box.set_corner_radius_all(10)
    box.content_margin_left = 22
    box.content_margin_right = 22
    box.content_margin_top = 12
    box.content_margin_bottom = 12
    return box

func style(row: HBoxContainer, button: Button, primary := false) -> void:
    button.focus_mode = Control.FOCUS_NONE
    button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    button.add_theme_font_size_override("font_size", 19)
    for kind in ["normal", "hover", "pressed", "disabled"]:
        var bg := GOLD if primary else PANEL
        if kind == "hover":
            bg = bg.lightened(0.16)
        elif kind == "pressed":
            bg = bg.darkened(0.13)
        elif kind == "disabled":
            bg = PANEL
        var key := "font_color" if kind == "normal" else "font_%s_color" % kind
        button.add_theme_color_override(key, INK if primary and kind != "disabled" else PAPER)
        button.add_theme_stylebox_override(kind, panel(bg))
    row.add_child(button)

func row(preset: int, y: float) -> HBoxContainer:
    var line := HBoxContainer.new()
    add_child(line)
    line.set_anchors_and_offsets_preset(preset)
    line.offset_left = 48
    line.offset_right = -48
    line.offset_top = y
    line.offset_bottom = y + 56
    line.add_theme_constant_override("separation", 14)
    return line

func space(line: HBoxContainer) -> void:
    var gap := Control.new()
    gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    line.add_child(gap)

func _ready() -> void:
    var top := row(Control.PRESET_TOP_WIDE, 36)
    label(top, "Cascade", 38, PAPER)
    space(top)
    state = label(top, "", 18, FOG)
    count = label(top, "00", 38, GOLD)
    label(top, "/ 11", 23, PAPER)
    var bottom := row(Control.PRESET_BOTTOM_WIDE, -96)
    style(bottom, start, true)
    style(bottom, reset)
    reset.text = "Reset   [R]"
    space(bottom)
    style(bottom, mode)

func ready_row(live: bool) -> void:
    start.disabled = false
    start.text = "Push   [Space]" if live else "Play   [Space]"
    state.text = "LIVE PHYSICS" if live else "BAKED CLIP"
    mode.text = "Switch to clip   [M]" if live else "Switch to physics   [M]"
    score(0)

func error() -> void:
    start.disabled = true
    state.text = "Please regenerate cascade.glb"

func score(fallen: int) -> void:
    count.text = "%02d" % fallen
    if start.disabled:
        start.text = "All down" if fallen == 11 else "In motion"
