## Headless checks of the specific outputs supplied to assets --verify.
extends SceneTree

func _initialize() -> void:
    run.call_deferred()

func run() -> void:
    var jobs = JSON.parse_string(FileAccess.get_file_as_string("res://checks.json"))
    var results := []
    for job in jobs:
        var row := check_output(job, "res://" + job.path)
        if row.has("error"):
            printerr(job.asset, " ", job.path, ": ", row.error)
            quit(1)
            return
        row["path"] = job.path
        row["asset"] = job.asset
        row["kind"] = job.kind
        results.append(row)
    print("GOOSE_BUNDLE ", JSON.stringify(results))
    quit(0)

func check_output(job: Dictionary, path: String) -> Dictionary:
    match job.kind:
        "godot", "decals":
            var script := "goose_shader.gd" if job.kind == "godot" else "goose_decals.gd"
            var bundle = load("res://godot/" + script).new()
            root.add_child(bundle)
            var err: String = bundle.load_bundle(path.get_basename())
            if err.is_empty() and bundle.materials.is_empty():
                err = "No material bindings"
            if err.is_empty() and job.kind == "godot":
                bundle.seek(0.375)
            for id in bundle.materials:
                var mat: ShaderMaterial = bundle.materials[id]
                if not mat or not mat.shader or bundle.targets[id].material_override != mat:
                    err = "Missing material override"
                elif job.kind == "godot" and mat.get_shader_parameter("surface_seconds") != 0.375:
                    err = "Shader clock did not advance"
            var count: int = bundle.materials.size()
            bundle.free()
            return {"materials":count} if err.is_empty() else {"error":err}
        "atlas":
            var sheet = load("res://godot/sprite_sheet.gd").create(path.get_basename()+".json")
            if not sheet:
                return {"error":"Could not create sprite atlas"}
            var frames: int = sheet.sprite_frames.get_frame_count(&"default")
            sheet.free()
            return {"frames":frames}
        "vat":
            var player = load("res://godot/goose_vat.gd").new()
            var err: String = player.load_cache(path, 16384, 536870912)
            if not err.is_empty():
                return {"error":err}
            var valid: bool = player.seek((player.times[0] + player.times[-1]) * 0.5) and player.vertex(0)[0].is_finite()
            player.model.free()
            return {"frames":player.times.size(), "vertices":player.ids.size()} if valid else {"error":"VAT seek failed"}
        "still":
            var image := Image.load_from_file(path)
            if not image or image.is_empty():
                return {"error":"Unable to decode PNG"}
            return {"width":image.get_width(), "height":image.get_height()}
    return check_model(job, path)

func check_model(job: Dictionary, path: String) -> Dictionary:
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file(path, state) != OK:
        return {"error":"Unable to load glTF"}
    var scene := doc.generate_scene(state, 60, false, false)
    if not scene:
        return {"error":"Unable to instantiate glTF"}
    root.add_child(scene)
    var result := {"meshes":scene.find_children("*", "MeshInstance3D", true, false).size()}
    if job.kind == "animation":
        var players := scene.find_children("*", "AnimationPlayer", true, false)
        if players.size() != 1:
            scene.free()
            return {"error":"Expected one animation player"}
        var clip := check_clip(players[0], job.adapters.has("godot/goose_material_keys.gd"))
        result.merge(clip)
    scene.free()
    if job.adapters.has("godot/goose_bodies.gd"):
        var live = load("res://godot/goose_bodies.gd").load_scene(path)
        if not live:
            return {"error":"Unable to load live bodies"}
        result["bodies"] = live.find_children("*", "PhysicsBody3D", true, false).size()
        live.free()
        if result.bodies == 0:
            return {"error":"Missing live bodies"}
    if job.adapters.has("godot/goose_variants.gd"):
        var variants = load("res://godot/goose_variants.gd").new()
        var err: String = variants.load_glb(path)
        if not err.is_empty() or variants.variants.is_empty() or not variants.select(variants.variants[0]):
            variants.free()
            return {"error":"Unable to select material variant"}
        result["variants"] = variants.variants.size()
        variants.free()
    return result

func check_clip(player: AnimationPlayer, colors: bool) -> Dictionary:
    var names := player.get_animation_list()
    if names.is_empty():
        return {"error":"Missing animation"}
    var keys = load("res://godot/goose_material_keys.gd") if colors else null
    if keys:
        keys.attach(player)
    var tracks := 0
    var curves := 0
    for label in names:
        var clip := player.get_animation(label)
        if clip.get_track_count() == 0 or not is_finite(clip.length):
            return {"error":"Invalid clip " + label}
        tracks += clip.get_track_count()
        player.play(label)
        for t in [0.0, clip.length*0.5, clip.length]:
            player.seek(t, true)
            if not is_equal_approx(t, player.current_animation_position):
                return {"error":"Could not seek " + label}
            if keys:
                curves = maxi(curves, keys.apply(player))
    if keys and curves == 0:
        return {"error":"Material animation did not bind"}
    return {"clips":names.size(), "tracks":tracks, "material_tracks":curves}
