extends SceneTree


func screenshot(label: String) -> void:
    if "--render" not in OS.get_cmdline_user_args():
        return
    await RenderingServer.frame_post_draw
    await RenderingServer.frame_post_draw
    var image := root.get_texture().get_image()
    var red := 0
    var green := 0
    for y in range(80, mini(image.get_height(), 460), 4):
        for x in range(0, image.get_width(), 4):
            var c := image.get_pixel(x, y)
            if c.r > 0.6 and c.r > c.g + 0.3:
                red += 1
            if c.g > c.r + 0.07 and c.g > c.b:
                green += 1
    if (label == "alder-ford-game" and green < 600) or (label.begins_with("postmark") and red < 350):
        push_error("Missing painted geometry in " + label)
    if image.save_png("res://" + label + ".png") != OK:
        push_error("Could not save " + label)


func press(key: Key) -> void:
    var event := InputEventKey.new()
    event.keycode = key
    event.pressed = true
    root.push_input(event)
    event.pressed = false
    root.push_input(event)


func courier(scene: Node) -> String:
    if scene.players.size() != 2 or not scene.playing:
        return "Postmark failed to start both clips"
    var initial: float = scene.time
    await process_frame
    await process_frame
    if scene.time <= initial:
        return "Postmark clock did not advance"
    press(KEY_SPACE)
    if scene.playing:
        return "Space did not pause playback"
    scene.controls.slider.value = 76
    if absf(scene.time - 76.0 / 60) > 0.00001:
        return "Scrubbing did not set the requested frame"
    for i in 2:
        if not scene.lanes[i].visible or absf(scene.roots[i].position.z - (-0.81 + scene.time * 0.54)) > 0.00001:
            return "The couriers lost synchronization"
    await screenshot("postmark-game")
    press(KEY_RIGHT)
    if scene.playing or scene.controls.slider.value != 77:
        return "Forward step failed"
    press(KEY_LEFT)
    if scene.controls.slider.value != 76:
        return "Backward step failed"
    press(KEY_V)
    if not scene.lanes[0].visible or scene.lanes[1].visible:
        return "Missing compact view"
    await screenshot("postmark-compact")
    scene.controls.view.pressed.emit()
    if scene.lanes[0].visible or not scene.lanes[1].visible:
        return "Missing tall view"
    await screenshot("postmark-tall")
    scene.controls.slider.value = 180
    press(KEY_RIGHT)
    if scene.time != 3.0:
        return "Stepped beyond the end pose"
    scene.controls.toggle.pressed.emit()
    await process_frame
    await process_frame
    if not scene.playing or scene.time >= 1:
        return "The clip failed to loop"
    press(KEY_R)
    if scene.time != 0.0 or not scene.playing:
        return "Replay did not return to the start"
    return ""


func animals(scene: Node) -> String:
    if scene.players.size() != 6 or not scene.playing or scene.animal != 0:
        return "Footfall did not start in the dog view"
    press(KEY_SPACE)
    scene.controls.slider.value = 96
    press(KEY_RIGHT)
    if scene.playing or scene.controls.slider.value != 97:
        return "Footfall frame step failed"
    press(KEY_LEFT)
    press(KEY_2)
    if scene.animal != 1 or scene.models[0].visible or not scene.models[1].visible:
        return "Footfall did not switch to the cat"
    press(KEY_3)
    if scene.animal != 2 or not scene.models[2].visible or absf(scene.time - 1.6) > 0.00001:
        return "Footfall lost the requested pose during a switch"
    press(KEY_V)
    press(KEY_S)
    press(KEY_C)
    if scene.view != 1 or scene.speed != 1 or not scene.contacts:
        return "Footfall review shortcuts failed"
    press(KEY_G)
    if scene.clip != 5 or scene.models[2].visible or not scene.models[5].visible:
        return "Footfall did not switch the horse to a gallop"
    scene.controls.tabs[0].pressed.emit()
    if scene.clip != 3 or not scene.controls.tabs[0].button_pressed or not scene.controls.gaits[1].button_pressed:
        return "Footfall lost the gallop when switching animals"
    scene.controls.gaits[0].pressed.emit()
    if scene.clip != 0 or scene.playing or scene.time != 1.6:
        return "Footfall lost the paused pose when returning to walk and trot"
    scene.controls.gaits[1].pressed.emit()
    if scene.clip != 3 or scene.speed != 1 or scene.view != 1 or not scene.contacts:
        return "Footfall lost review settings when switching gaits"
    if "--render" in OS.get_cmdline_user_args():
        var tab: Button = scene.controls.tabs[2]
        var gait: Button = scene.controls.gaits[1]
        var slider: HSlider = scene.controls.slider
        if (tab.size.y < 60 or gait.size.y < 60 or slider.size.x < 260 or tab.get_global_rect().end.x > 1152
            or gait.get_global_rect().end.x >= scene.controls.tabs[0].get_global_rect().position.x):
            return "Footfall compact controls do not fit"
    await screenshot("footfall-game")
    scene.controls.slider.value = 240
    press(KEY_RIGHT)
    if scene.time != 4.0:
        return "Footfall exceeded the last frame"
    scene.controls.toggle.pressed.emit()
    await process_frame
    await process_frame
    if not scene.playing or scene.time >= 1:
        return "Footfall did not loop"
    press(KEY_R)
    if scene.time != 0 or not scene.playing:
        return "Footfall failed to replay"
    return ""


func run():
    var main := str(ProjectSettings.get_setting("application/run/main_scene"))
    var packed := load(main) as PackedScene
    if not packed:
        quit(1)
        return
    var scene := packed.instantiate()
    root.add_child(scene)
    await physics_frame
    var problem := ""
    if main == "res://postmark.tscn":
        problem = await courier(scene)
    elif main == "res://main.tscn":
        problem = await animals(scene)
    elif main == "res://valley.tscn":
        for i in 18:
            await physics_frame
        if not scene.ready_to_walk or not scene.valley.player.is_on_floor():
            problem = "Alder Ford did not reach the trailhead"
        await screenshot("alder-ford-game")
    else:
        problem = "Unknown main scene"
    if problem:
        printerr(problem)
        quit(1)
        return
    print("Played ", main)
    quit(0)


func _initialize():
    run.call_deferred()
