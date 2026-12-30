extends Node3D

# Attach to the scene and call stream() with a camera in local coordinates.
# Keep the world offset out of single-precision scene nodes.
const Wind := preload("goose_wind.gd")
var tiles: Dictionary = {}
var loaded: Dictionary = {}
var missing: Dictionary = {}
var prototypes: Dictionary = {}
var assets: Dictionary = {}
var world_origin_mm := PackedInt64Array()
var folder: String
var grid_size: Vector2i
var start: Vector2
var step: Vector2
var wind_time := 0.0
var problem := ""


static func vector(a: Array) -> Vector3:
    return Vector3(a[0], a[1], a[2])


static func coordinates(a: Array) -> Vector2i:
    return Vector2i(int(a[0]), int(a[1]))


static func read(path: String) -> Dictionary:
    if FileAccess.file_exists(path):
        var value = JSON.parse_string(FileAccess.get_file_as_string(path))
        if value is Dictionary and value.get("version") == 1:
            return value
    return {}


static func model(path: String) -> Node3D:
    if not FileAccess.file_exists(path):
        return null
    var state := GLTFState.new()
    var doc := GLTFDocument.new()
    var flags := GLTFDocument.IMPORT_FLAG_FORCE_DISABLE_MESH_COMPRESSION
    if doc.append_from_file(path, state, flags) != OK:
        return null
    return doc.generate_scene(state) as Node3D


func open(path: String) -> Error:
    clear()
    folder = path
    var data := read(path.path_join("chunks.json"))
    if data.is_empty() or data.get("up") != "+Y":
        return ERR_INVALID_DATA
    grid_size = Vector2i(int(data.columns), int(data.rows))
    if grid_size.x <= 0 or grid_size.y <= 0 or data.tiles.size() != grid_size.x * grid_size.y:
        return ERR_INVALID_DATA
    world_origin_mm.clear()
    for part in data.world_origin_mm:
        world_origin_mm.append(int(part))
    for p in data.prototypes:
        if prototypes.has(p.id):
            return ERR_INVALID_DATA
        prototypes[p.id] = p
    for t in data.tiles:
        var key := coordinates(t.coord)
        if tiles.has(key) or t.lod.size() != 2 or t.collision.file != t.lod[0].file:
            return ERR_INVALID_DATA
        tiles[key] = t
    if not tiles.has(Vector2i.ZERO) or world_origin_mm.size() != 3:
        return ERR_INVALID_DATA
    var first: Dictionary = tiles[Vector2i.ZERO]
    start = Vector2(first.min[0], first.min[2])
    step = Vector2(first.max[0], first.max[2]) - start
    return OK if step.x > 0 and step.y > 0 else ERR_INVALID_DATA


func world_position(local: Vector3) -> PackedFloat64Array:
    var result := PackedFloat64Array()
    for i in 3:
        result.append(float(world_origin_mm[i]) / 1000.0 + local[i])
    return result


func seek(seconds: float) -> void:
    wind_time = seconds
    for entry in assets.values():
        if entry.wind:
            entry.wind.seek(seconds)


func _prune() -> void:
    var used := {}
    for tile in loaded.values():
        for key in tile.used:
            used[key] = true
    for key in assets.keys():
        if not used.has(key):
            var entry: Dictionary = assets[key]
            if entry.model:
                entry.model.free()
            assets.erase(key)


func clear() -> void:
    for t in loaded.values():
        t.node.free()
    loaded.clear()
    _prune()
    missing.clear()
    prototypes.clear()
    tiles.clear()
    world_origin_mm.clear()
    grid_size = Vector2i.ZERO


func _exit_tree() -> void:
    clear()


func _card(p: Dictionary) -> Mesh:
    var info: Dictionary = p.card
    var image := Image.new()
    problem = folder.path_join(info.image)
    if not FileAccess.file_exists(problem):
        return null
    if image.load_png_from_buffer(FileAccess.get_file_as_bytes(problem)) != OK:
        return null
    image.generate_mipmaps()
    var material := StandardMaterial3D.new()
    material.albedo_texture = ImageTexture.create_from_image(image)
    material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
    material.alpha_scissor_threshold = 0.35
    material.cull_mode = BaseMaterial3D.CULL_DISABLED
    material.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
    material.billboard_keep_scale = true
    var mesh := QuadMesh.new()
    mesh.size = Vector2.ONE * float(info.size)
    mesh.center_offset = Vector3.UP * float(info.center_y)
    mesh.material = material
    return mesh


func _prototype(p: Dictionary, card: bool) -> String:
    var key: String = p.id + ("/card" if card else "/model")
    if assets.has(key):
        return key
    var source: Node3D
    var wind: RefCounted
    var parts := []
    if card:
        var mesh := _card(p)
        if not mesh:
            return ""
        parts.append([mesh, Transform3D.IDENTITY, null, 2, 0.0])
    else:
        problem = folder.path_join(p.model)
        if p.wind:
            wind = Wind.new()
            var error: String = wind.load_bundle(problem.get_basename())
            if not error.is_empty():
                problem += " " + error
                return ""
            wind.seek(wind_time)
            source = wind.model
        else:
            source = model(problem)
        if not source:
            return ""
        # Retain one prototype scene off-tree. Every resident tile shares
        # its meshes, materials and (when present) wind vertex attributes.
        var nodes := source.find_children("*", "MeshInstance3D", true, false)
        if source is MeshInstance3D:
            nodes.append(source)
        for node in nodes:
            var xf: Transform3D = node.transform
            var parent := node.get_parent() as Node3D
            while parent:
                xf = parent.transform * xf
                parent = parent.get_parent() as Node3D
            parts.append([node.mesh, xf, node.material_override, node.mesh.get_faces().size() / 3,
                          node.extra_cull_margin])
        if parts.is_empty():
            source.free()
            return ""
    assets[key] = {"model": source, "parts": parts, "wind": wind}
    return key


func _group(tile: Dictionary, key: String, transforms: Array) -> void:
    tile.used.append(key)
    for part in assets[key].parts:
        var batch := MultiMesh.new()
        batch.transform_format = MultiMesh.TRANSFORM_3D
        batch.mesh = part[0]
        batch.instance_count = transforms.size()
        var max_scale := 0.0
        for i in transforms.size():
            var xf: Transform3D = transforms[i] * part[1]
            batch.set_instance_transform(i, xf)
            # Wind displacement is mesh-local. The batch bakes in both the
            # prototype's node hierarchy and each placement's uniform scale.
            if part[4] > 0.0:
                var size := xf.basis.get_scale().abs()
                max_scale = maxf(max_scale, size[size.max_axis_index()])
        var node := MultiMeshInstance3D.new()
        node.multimesh = batch
        node.material_override = part[2]
        node.extra_cull_margin = part[4] * max_scale
        tile.node.add_child(node)
        tile.triangles += part[3] * transforms.size()


static func _placement_scale(raw: Variant) -> Vector3:
    if not raw is Array or raw.size() != 3:
        return Vector3.ZERO
    for axis in raw:
        if not (axis is float or axis is int):
            return Vector3.ZERO
    var size := vector(raw)
    if not size.is_finite() or size[size.min_axis_index()] <= 0.0:
        return Vector3.ZERO
    return size


func _populate(tile: Dictionary, records: Array) -> bool:
    var groups := {}
    var obstacles := StaticBody3D.new()
    obstacles.collision_layer = 2
    tile.node.add_child(obstacles)
    var far: bool = tile.lod == 1
    for item in records:
        if not prototypes.has(item.prototype) or tile.positions.has(item.id):
            return false
        var p: Dictionary = prototypes[item.prototype]
        var size := _placement_scale(item.get("scale"))
        if size == Vector3.ZERO:
            problem = "placement %s requires three positive scale values" % item.id
            return false
        if p.wind and (size.x != size.y or size.x != size.z):
            problem = "wind placement %s requires positive uniform scale" % item.id
            return false
        if far and p.layer == "grass":
            continue
        var card: bool = far and p.has("card")
        var key := _prototype(p, card)
        if key.is_empty():
            return false
        var point := vector(item.translation)
        if far:
            point.y = item.coarse_y
        var q: Array = item.rotation
        var basis := Basis(Quaternion(q[0], q[1], q[2], q[3]).normalized())
        var xf := Transform3D(basis.scaled_local(size), point)
        if not groups.has(key):
            groups[key] = []
        groups[key].append(xf)
        tile.positions[item.id] = tile.node.position + point
        if card:
            tile.cards += 1
        if not far and p.collider != null:
            var shape := BoxShape3D.new()
            shape.size = vector(p.collider.size) * size
            var hit := CollisionShape3D.new()
            hit.shape = shape
            hit.transform = Transform3D(basis, xf * vector(p.collider.center))
            obstacles.add_child(hit)
            tile.colliders += 1
    if obstacles.get_child_count() == 0:
        obstacles.free()
    for key in groups:
        _group(tile, key, groups[key])
    return true


func _load(info: Dictionary, lod: int) -> Dictionary:
    problem = folder.path_join(info.instances)
    var data := read(problem)
    if not data.get("instances") is Array or data.instances.size() != int(info.count):
        return {}
    problem = folder.path_join(info.lod[lod].file)
    var ground := model(problem)
    if not ground:
        return {}
    var node := Node3D.new()
    node.position = vector(info.origin)
    node.add_child(ground)
    if lod == 0:
        var body := StaticBody3D.new()
        body.collision_layer = 1
        var targets := ground.find_children("*", "MeshInstance3D", true, false)
        if ground is MeshInstance3D:
            targets.append(ground)
        if targets.size() != 1:
            body.free()
            node.free()
            return {}
        var shape := CollisionShape3D.new()
        shape.shape = targets[0].mesh.create_trimesh_shape()
        body.add_child(shape)
        node.add_child(body)
    var tile := {"node": node, "lod": lod, "positions": {}, "cards": 0, "used": [],
                 "colliders": 1 if lod == 0 else 0, "triangles": int(info.lod[lod].triangles)}
    if not _populate(tile, data.instances):
        node.free()
        return {}
    return tile


# Choose by distance to tile bounds. Retry failed coordinates on the next
# call and keep any previous level resident until replacement succeeds.
func stream(camera: Vector3, near_radius: float, far_radius: float) -> Error:
    if tiles.is_empty() or not camera.is_finite() or not is_finite(near_radius) or not is_finite(far_radius) \
            or near_radius < 0 or far_radius < near_radius:
        return ERR_INVALID_PARAMETER
    var point := Vector2(camera.x, camera.z)
    # Limit the search in float space before conversion to 32-bit tile indices.
    var low := (point - start - Vector2.ONE * far_radius) / step
    var high := (point - start + Vector2.ONE * far_radius) / step
    var first := Vector2i(low.clamp(Vector2.ZERO, Vector2(grid_size)).floor()) - Vector2i.ONE
    var last := Vector2i(high.clamp(Vector2.ZERO, Vector2(grid_size)).floor()) + Vector2i.ONE
    var keep := {}
    var failures := {}
    for z in range(maxi(first.y, 0), mini(last.y + 1, grid_size.y)):
        for x in range(maxi(first.x, 0), mini(last.x + 1, grid_size.x)):
            var key := Vector2i(x, z)
            var info: Dictionary = tiles[key]
            var lo := Vector2(info.min[0], info.min[2])
            var hi := Vector2(info.max[0], info.max[2])
            var distance := point.distance_to(point.clamp(lo, hi))
            if distance > far_radius:
                continue
            keep[key] = true
            var lod := 0 if distance <= near_radius else 1
            if loaded.has(key) and loaded[key].lod == lod:
                continue
            var next := _load(info, lod)
            if next.is_empty():
                failures[key] = problem
                if missing.get(key) != problem:
                    push_warning("Unavailable terrain tile %s at %s" % [key, problem])
                continue
            if loaded.has(key):
                loaded[key].node.free()
            loaded[key] = next
            add_child(next.node)
    for key in loaded.keys():
        if not keep.has(key):
            loaded[key].node.free()
            loaded.erase(key)
    _prune()
    missing = failures
    return OK if missing.is_empty() else ERR_FILE_NOT_FOUND


func stats() -> Dictionary:
    var out := {"tiles": loaded.size(), "assets": assets.size(), "instances": 0,
                "triangles": 0, "cards": 0, "colliders": 0, "missing": missing.size()}
    for tile in loaded.values():
        for key in ["triangles", "cards", "colliders"]:
            out[key] += tile[key]
        out.instances += tile.positions.size()
    return out
