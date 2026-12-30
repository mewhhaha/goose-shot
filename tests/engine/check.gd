extends SceneTree

# Compare playback against separate, static Goose evaluations. No dependence
# on generated mesh names, clip names, or animation accessor layout.
func _initialize():
    run.call_deferred()

func load_scene_file(file: String) -> Node:
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file("res://" + file, state) != OK:
        return null
    var scene := doc.generate_scene(state)
    if scene:
        root.add_child(scene)
    return scene

func difference(a: Transform3D, b: Transform3D) -> String:
    if not a.is_finite() or not b.is_finite():
        return "nonfinite transform"
    if a.basis.get_scale().distance_to(b.basis.get_scale()) > 0.0001:
        return "scale"
    if a.origin.distance_to(b.origin) > 0.0001:
        return "position"
    for axis in 3:
        if a.basis[axis].distance_to(b.basis[axis]) > 0.0001:
            return "orientation"
    return ""

func verify(scene: Node) -> String:
    if not scene:
        return "import failed"
    var meshes := scene.find_children("*", "MeshInstance3D", true, false)
    var players := scene.find_children("*", "AnimationPlayer", true, false)
    if meshes.size() != 23 or players.size() != 1:
        return "expected 22 moving parts, one backdrop and one animation player"
    var player: AnimationPlayer = players[0]
    var names = player.get_animation_list()
    if names.size() != 1:
        return "expected one clip"
    var clip: Animation = player.get_animation(names[0])
    if absf(clip.length - 71.0 / 30.0) > 0.00001:
        return "wrong duration " + str(clip.length)
    player.play(names[0])
    for frame in [0, 35, 71]:
        var reference := load_scene_file("pose-%d.glb" % frame)
        if not reference:
            return "reference import failed"
        var poses := reference.find_children("*", "MeshInstance3D", true, false)
        if poses.size() != meshes.size():
            return "wrong reference mesh count"
        player.seek(frame / 30.0, true)
        for i in 22:
            var reason := difference(meshes[i].global_transform, poses[i].global_transform)
            if reason:
                return "frame %d mesh %d %s" % [frame, i, reason]
            if i % 2 == 1 and difference(meshes[i].global_transform, meshes[i-1].global_transform):
                return "frame %d inlay %d detached" % [frame, i]
        reference.free()
    print("Cascade: 11 dominoes, ", clip.get_track_count(), " tracks, frames 0, 35 and 71 match.")
    return ""

func run():
    var scene := load_scene_file(OS.get_cmdline_user_args()[0])
    var error := verify(scene)
    if scene:
        scene.free()
    if error:
        printerr(error)
    quit(0 if error.is_empty() else 1)
