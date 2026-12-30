## Godot 4.7.2 imports KHR_animation_pointer colors as linear Color keys
## on sRGB material properties. Attach to one unblended GLTFDocument clip.
extends RefCounted

static func attach(player: AnimationPlayer) -> void:
    var callback := apply.bind(player)
    if not player.mixer_applied.is_connected(callback):
        player.mixer_applied.connect(callback)

static func apply(player: AnimationPlayer) -> int:
    if player.assigned_animation.is_empty():
        return 0
    var clip := player.get_animation(player.assigned_animation)
    var base := player.get_node(player.root_node)
    var count := 0
    for i in clip.get_track_count():
        if clip.track_get_type(i) != Animation.TYPE_VALUE or not clip.track_is_enabled(i):
            continue
        var path := clip.track_get_path(i)
        if path.get_subname_count() == 0:
            continue
        var property := path.get_subname(path.get_subname_count() - 1)
        if property != &"albedo_color" and property != &"emission":
            continue
        var target := base.get_node_and_resource(path)
        if not (target[1] is BaseMaterial3D) or target[2].get_subname_count() != 1:
            continue
        # Always sample the original track, including on repeated seeks.
        # Converting the keys in advance would interpolate in sRGB.
        var color = clip.value_track_interpolate(i, player.current_animation_position)
        if color is Color:
            target[1].set(property, color.linear_to_srgb())
            count += 1
    return count
