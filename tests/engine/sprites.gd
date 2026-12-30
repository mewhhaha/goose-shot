extends SceneTree

const Sheet = preload("res://sprite_sheet.gd")

func _initialize():
    run.call_deferred()

func fail(reason: String):
    push_error(reason)
    quit(1)

func run():
    var sprite := Sheet.create("res://shard.json")
    if sprite == null:
        fail("atlas import failed")
        return
    for kind in ["size", "pivot", "ticks", "last", "fraction", "type"]:
        if Sheet.create("res://wrong-" + kind + ".json") != null:
            fail("accepted invalid " + kind)
            return
    root.add_child(sprite)
    sprite.position = Vector2(63, 110)
    sprite.scale = Vector2(1.75, 1.75)
    var sequence := sprite.sprite_frames
    if sequence.get_frame_count(&"default") != 7 or sequence.get_animation_speed(&"default") != 12:
        fail("wrong sample count or rate")
        return
    var ticks = [1, 2, 2, 2, 2, 2, 1]
    var starts = [0, 10, 30, 50, 70, 90, 110]
    var step := 0
    var previous := -1
    for sample in 245:
        var anchor := sprite.to_global(sprite.offset + Vector2(48, 68))
        if not anchor.is_equal_approx(sprite.position):
            fail("root anchor drift")
            return
        var i := sprite.frame
        var tex: AtlasTexture = sequence.get_frame_texture(&"default", i)
        if tex.get_size() != Vector2(96, 88) or not tex.filter_clip or sequence.get_frame_duration(&"default", i) != ticks[i]:
            fail("wrong cell, extrusion policy or frame duration")
            return
        if previous != i:
            if i != step % 7 or abs(sample - (starts[i] + (step / 7) * 120)) > 1:
                fail("wrong frame at " + str(sample) + " got " + str(i))
                return
            previous = i
            step += 1
        await process_frame
    if step != 15:
        fail("did not complete two loops")
        return
    print("Godot sprite playback passed, two one-second loops and fixed pivot")
    quit()
