extends SceneTree

const VOLUME = preload("goose_volume.gd")
var players := []
var elapsed := 0.0
var length_s := 0.0
var playing := true
var once := false


func caption(text: String, x: int, y: int, width: int):
    var label := Label.new()
    label.text = text
    label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    label.position = Vector2(x, y)
    label.size = Vector2(width, 32)
    root.add_child(label)


func start():
    root.title = "Flare"
    root.size = Vector2i(960, 400)
    root.content_scale_size = root.size
    root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
    var back := ColorRect.new()
    back.size = Vector2(root.size)
    back.color = Color(0.055, 0.09, 0.14)
    root.add_child(back)
    var bar := ColorRect.new()
    bar.position.y = 236
    bar.size = Vector2(960, 25)
    bar.color = Color(0.29, 0.45, 0.52)
    root.add_child(bar)
    for name in ["smoke", "dust", "flame"]:
        var player := VOLUME.new()
        var error := player.load_clip("res://%s.gsvol" % name)
        if error:
            printerr(name, " ", error)
            quit(1)
            return
        var quad := ColorRect.new()
        var x := players.size() * 320
        quad.position.x = x
        quad.size = Vector2(320, 320)
        quad.material = player.material
        root.add_child(quad)
        caption(name.capitalize(), x, 307, 320)
        players.append(player)
        length_s = maxf(length_s, float(player.count) / player.fps)
    caption("Space to pause or play     ·     Left and right to step     ·     Esc to exit", 0, 355, 960)
    once = "--once" in OS.get_cmdline_user_args()


func _initialize():
    start.call_deferred()


func _process(delta: float) -> bool:
    if length_s == 0:
        return false
    if Input.is_action_just_pressed("ui_accept"):
        playing = not playing
    if Input.is_action_just_pressed("ui_left") or Input.is_action_just_pressed("ui_right"):
        playing = false
        var direction := -1 if Input.is_action_just_pressed("ui_left") else 1
        var next := posmod(players[0].frame + direction, players[0].count)
        elapsed = float(next) / players[0].fps
    if playing:
        elapsed += delta
    if once and elapsed >= length_s:
        return true
    elapsed = fposmod(elapsed, length_s)
    for player in players:
        player.seek(elapsed)
    return Input.is_action_just_pressed("ui_cancel")
