extends SceneTree
# Drive the actual game UI, reloading the same GLB in both modes.
const Game = preload("res://cascade.tscn")

func _initialize():
    run.call_deferred()

func key(code: Key):
    for pressed in [true, false]:
        var event := InputEventKey.new()
        event.keycode = code
        event.pressed = pressed
        root.push_input(event)

func check_start(game, live: bool) -> String:
    if game.live != live or game.started or game.controls.count.text != "00":
        return "incorrect reset or score"
    if game.tiles.size() != 11:
        return "row is incomplete"
    for pair in [["RigidBody3D", 11], ["StaticBody3D", 1], ["CollisionShape3D", 12], ["AnimationPlayer", 0]]:
        var count := root.find_children("*", pair[0], true, false).size()
        var want: int = pair[1] if live else int(pair[0] == "AnimationPlayer")
        if count != want:
            return "%s has %d nodes, wanted %d" % [pair[0], count, want]
    for i in 11:
        var tile: Node3D = game.tiles[i]
        var x := (i - 5) * 0.368
        var home := Vector3(x, 0.54, 0.06*x*x + 0.18*x)
        if tile.position.distance_to(home) > 0.001 or tile.basis.y.y < 0.99999:
            return "tile %d did not stay upright on the floor" % i
        if live and (tile.freeze or tile.gravity_scale != 1.0 or not tile.sleeping):
            return "tile %d is not resting freely under gravity" % i
    return ""

func play(game, live: bool, render: bool) -> String:
    for tick in 240:
        await physics_frame
    var error := check_start(game, live)
    if error:
        return error
    key(KEY_SPACE)
    if not game.started or not game.controls.start.disabled:
        return "space did not start a run"
    var previous := 0
    var last_tick := -1
    var sample := 0.0
    for tick in 420:
        await physics_frame
        var fallen := 0
        for tile in game.tiles:
            if tile.basis.y.y < cos(PI / 4):
                if tile != game.tiles[fallen]:
                    return "a domino fell out of turn"
                fallen += 1
            if tile.position.y < 0.06 or tile.position.y > 0.6:
                return "tile left the stage"
            var parts: Array = tile.find_children("*", "MeshInstance3D", false, false)
            if parts.size() != 2:
                return "missing porcelain or brass"
            for mesh in parts:
                if not mesh.global_transform.is_equal_approx(tile.global_transform):
                    return "tile or inlay separated"
                var bounds := (mesh as MeshInstance3D).get_aabb()
                for corner in 8:
                    var point: Vector3 = mesh.to_global(bounds.get_endpoint(corner))
                    if not game.get_node("Camera").is_position_in_frustum(point):
                        return "tile or inlay left the camera frame"
        if fallen < previous or fallen > previous + 1:
            return "row did not fall in sequence"
        if fallen != previous:
            last_tick = tick
            previous = fallen
        if tick == 50:
            sample = game.tiles[0].basis.y.x
            # Repeated input must not restart the clip or push a second time.
            key(KEY_SPACE)
        if render and tick == 175:
            RenderingServer.render_loop_enabled = true
            await RenderingServer.frame_post_draw
            var image := root.get_texture().get_image()
            if image.save_png("res://cascade-game.png") != OK:
                return "could not save the game capture"
            RenderingServer.render_loop_enabled = false
    if previous != 11 or game.controls.count.text != "11":
        return "chain stopped short"
    if game.player and game.player.is_playing():
        return "clip did not finish"
    print("live=" + str(live) + " count=11 last_tick=" + str(last_tick) + " sample=" + str(sample))
    return ""

func run():
    RenderingServer.render_loop_enabled = false
    var game = Game.instantiate()
    root.add_child(game)
    for live in [true, false]:
        var error := await play(game, live, live and "--render" in OS.get_cmdline_user_args())
        if error:
            push_error(error)
            quit(1)
            return
        key(KEY_R)
        if game.started or game.live != live or game.controls.count.text != "00":
            push_error("reset failed")
            quit(1)
            return
        game.controls.start.pressed.emit()
        for tick in 30:
            await physics_frame
        if not game.started or game.tiles[0].basis.y.y >= 0.9999:
            push_error("button did not restart")
            quit(1)
            return
        # Change modes while the previous writer is still running.
        key(KEY_M)
    for tick in 240:
        await physics_frame
    var problem := check_start(game, true)
    if problem:
        push_error(problem)
    quit(int(not problem.is_empty()))
