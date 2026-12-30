extends SceneTree

# The game keeps an unwrapped tick counter. A scrub can skip this function.
func crossings(meta: Dictionary, previous: int, through: int) -> Array:
    var duration := int(meta.duration)
    var first := maxi(previous, 0) / duration if meta.loop else 0
    var last := through / duration if meta.loop else 0
    var hits := []
    for cycle in range(first, last + 1):
        for edge in meta.edges:
            var tick := cycle * duration + int(edge.tick)
            if previous < tick and tick <= through:
                hits.append(edge)
    return hits

func verify() -> String:
    var args := OS.get_cmdline_user_args()
    if args.size() != 2:
        return "expected walk.glb and walk.events.json"
    var data = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
    if not data is Dictionary or data.get("version") != 1 or data.get("clip") != "walk":
        return "expected version 1 walk event metadata"
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file(args[0], state) != OK:
        return "failed to load walk.glb"
    var scene := doc.generate_scene(state)
    root.add_child(scene)
    var players := scene.find_children("*", "AnimationPlayer", true, false)
    var shoes := scene.find_children("*", "MeshInstance3D", true, false)
    if shoes.is_empty():
        shoes = scene.find_children("*", "ImporterMeshInstance3D", true, false)
    if players.size() != 1 or shoes.size() != 2:
        return "expected one player and two shoes"
    var playback: AnimationPlayer = players[0]
    var name := String(data.clip)
    if not playback.has_animation(name):
        return "event file names an animation absent from the GLB"
    var rate := int(data.ticks_per_second)
    var duration := int(data.duration)
    if absf(playback.get_animation(name).length * rate - duration) > 0.0001:
        return "animation and sidecar durations differ"
    playback.play(name)
    for fps in [15, 144]:
        var previous := -1
        var feet := {"left":0, "right":0}
        var active := false
        var windows := 0
        for step in range(5 * fps + 1):
            var through := mini(5 * duration - 1, (step * rate) / fps)
            for edge in crossings(data, previous, through):
                var marker: Dictionary = data.markers[int(edge.marker)]
                if edge.kind == "point":
                    # Seek the exact edge time even if the game skipped the key.
                    playback.seek(edge.tick / rate, true)
                    var shoe: Node3D = shoes[0] if marker.name == "left" else shoes[1]
                    if absf(shoe.position.y) > 0.00001:
                        return "footfall out of sync at " + marker.name
                    feet[marker.name] += 1
                elif edge.kind == "begin":
                    if active or marker.payload != "steel \"edge\"\n":
                        return "unexpected hit window or payload"
                    active = true
                    windows += 1
                elif edge.kind == "end":
                    if not active:
                        return "unpaired hit end"
                    active = false
                else:
                    return "invalid edge type"
            previous = through
        if active or windows != 5 or feet != {"left":5, "right":5}:
            return "lost or duplicated an event at %d Hz" % fps
    return ""

func run():
    var error := verify()
    if error:
        push_error(error)
        quit(1)
    else:
        print("Godot confirmed foot contact and hit windows at 15 and 144 Hz")
        quit(0)

func _initialize():
    run.call_deferred()
