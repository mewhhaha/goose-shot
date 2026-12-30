extends SceneTree

const Valley := preload("valley.gd")
const Chunks := preload("goose_chunks.gd")


func _initialize() -> void:
    run.call_deferred()


func fail(message: String) -> void:
    push_error(message)
    quit(1)


func run() -> void:
    var world := Valley.new()
    root.add_child(world)
    if world.build() != OK:
        return fail("Cannot load valley")
    world.spawn()
    var trail: Array = world.route.trail
    var level := world.level
    var target := 0
    var max_height_error := 0.0
    var snapshots := {}
    var cards := {}
    var grounded := 0
    var visited_bridge := false
    var seam := false
    for frame in 900:
        await physics_frame
        var position := world.player.position
        var next := Chunks.vector(trail[target])
        var delta := next - position
        delta.y = 0
        if world.step(1.0 / 60.0, delta.normalized() * 5.0) != OK:
            return fail("Unavailable tile on route")
        if world.player.is_on_floor():
            grounded += 1
        world.animate(frame / 60.0)
        if delta.length() > 0.12:
            continue
        # Probe each station directly against the physics surface in
        # addition to walking the player's capsule over it.
        var query := PhysicsRayQueryParameters3D.create(next + Vector3.UP, next - Vector3.UP, 1)
        var hit := world.get_world_3d().direct_space_state.intersect_ray(query)
        if hit.is_empty():
            return fail("Missing ground at %s" % next)
        max_height_error = maxf(max_height_error, hit.position.distance_to(next))
        if not seam and absf(next.x) < 0.3:
            for probe in world.route.seam:
                var pos := Chunks.vector(probe)
                var low := PhysicsRayQueryParameters3D.create(pos + Vector3.UP, pos - Vector3.UP, 1)
                var contact := world.get_world_3d().direct_space_state.intersect_ray(low)
                if contact.is_empty() or contact.position.distance_to(pos) > 0.0001:
                    return fail("Terrain gap at %s" % pos)
            seam = true
        if next.x > 2 and next.x < 8:
            visited_bridge = true
            if world.player.position.y < 1.17:
                return fail("Fell through the bridge")
        var stats := level.stats()
        if stats.cards <= 0 or not level.assets.has("1/model") or stats.missing != 0:
            return fail("Missing near or distant trees")
        for key in level.loaded:
            var tile: Dictionary = level.loaded[key]
            if tile.lod == 0:
                if snapshots.has(key) and snapshots[key] != tile.positions:
                    return fail("Placement drift in %s" % key)
                snapshots[key] = tile.positions
            else:
                cards[key] = tile.cards
        target += 1
        if target == trail.size():
            break
    if target != trail.size() or not visited_bridge or not seam or grounded < 420 or max_height_error > 0.018:
        return fail("Incomplete walk %s / %s, grounded %s, ground error %s" %
                    [target, trail.size(), grounded, max_height_error])
    for key in [Vector2i(0, 1), Vector2i(1, 1)]:
        if not snapshots.has(key) or cards.get(key, 0) <= 0:
            return fail("Missing mesh to card transition")
    if world.load_at(Chunks.vector(trail[0])) != OK:
        return fail("Cannot revisit trailhead")
    if snapshots[Vector2i(0, 1)] != level.loaded[Vector2i(0, 1)].positions:
        return fail("Vegetation changed on revisit")
    var wind = level.assets["4/model"].wind
    var material: ShaderMaterial = wind.materials[0]
    var before = material.get_shader_parameter("wind_time")
    world.animate(12.125)
    if before == material.get_shader_parameter("wind_time"):
        return fail("Wind time did not advance")
    # Exercise the recovery path used when walking off the playable edge,
    # followed by a jump on the newly reloaded trailhead collider.
    var start := Chunks.vector(trail[0])
    world.player.position = Vector3(30, -4, 30)
    await physics_frame
    if world.step(1.0 / 60.0, Vector3.ZERO) != OK or world.player.position.distance_to(start) > 0.02:
        return fail("Player did not respawn at the trailhead")
    var height := 0.0
    for frame in 90:
        await physics_frame
        if world.step(1.0 / 60.0, Vector3.ZERO, frame == 10) != OK:
            return fail("Tile streaming failed after respawn")
        height = maxf(height, world.player.position.y - start.y)
    if height < 0.8 or not world.player.is_on_floor() or world.player.position.distance_to(start) > 0.03:
        return fail("Jump or landing failed after respawn")
    print("Walked ", target, " stations, grounded ", grounded, " frames, max ground error ", max_height_error)
    quit()
