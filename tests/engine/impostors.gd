extends SceneTree

const Impostor = preload("res://goose_impostor.gd")
var viewport := SubViewport.new()
var camera := Camera3D.new()
var sun := DirectionalLight3D.new()
var prop := Node3D.new()
var mesh: Node3D
var atlases := {}
var failed := false

func _initialize():
    run.call_deferred()

func check(ok: bool, message: String):
    if not ok:
        push_error(message)
        failed = true

func probe_atlas(name: String):
    var bake := Impostor.new()
    var err := bake.load_atlas("res://"+name+".json")
    if err:
        check(false, err)
        return
    atlases[name] = bake
    var description = bake.meta
    print(name, " texture bytes ", bake.texture_bytes)
    check(bake.pivot.is_equal_approx(Vector3(0.23,0.12,-0.17)), "wrong root")
    check(bake.select(Vector3.ZERO).is_empty(), "zero direction accepted")
    for sample in description.views:
        var d = sample.direction
        var unit := Vector3(d[0],d[1],d[2])
        var sum := 0.0
        for pair in bake.select(unit):
            sum += pair.y
            var picked = description.views[int(pair.x)].direction
            if pair.y > 0.00001:
                check(Vector3(picked[0],picked[1],picked[2]).dot(unit) > 0.99999, "wrong sample at view center")
        check(is_equal_approx(sum,1.0), "invalid weights")
    if name == "ring":
        var at_wrap := bake.select(Vector3.BACK.rotated(Vector3.UP,deg_to_rad(-15.0)))
        check(at_wrap[0].is_equal_approx(Vector2(11,0.5)) and at_wrap[1].is_equal_approx(Vector2(0,0.5)), "ring wrap")
    if name == "full":
        check(bake.load_atlas("res://full.json",bake.texture_bytes-1) != "", "byte budget ignored")
        for change in [{"depth_encoding":"linear"},{"normal_encoding":"tangent"},{"size":[128,128],"texture_bytes":196608},
                       {"pivot_px":[63,63]},{"pivot":[0,0,0]},{"up":[0,0,1]},
                       {"depth":"ring.png"},{"depth":"full.png"},{"bounds":[1,2,-1]},{"image":"../full.png"},{"span":"bad"},{"pivot":[0,0]},{"grid":4},{"views":[1]}]:
            var bad: Dictionary = description.duplicate(true)
            bad.merge(change,true)
            var file := FileAccess.open("res://broken.json", FileAccess.WRITE)
            file.store_string(JSON.stringify(bad))
            file.close()
            check(bake.load_atlas("res://broken.json") != "", "invalid input accepted "+str(change))
        check(bake.meta == description, "failed reload changed valid atlas")
    var card := bake.make_card()
    prop.add_child(card)
    prop.transform = Transform3D(Basis(Vector3(0.5,1.0,-0.15).normalized(),0.82).scaled(Vector3(1.3,1.15,0.73)),Vector3(-2,1.5,3))
    var direction := Vector3(0.72,0.2,0.5).normalized()
    var origin := prop.global_transform*bake.pivot
    camera.projection = Camera3D.PROJECTION_PERSPECTIVE
    camera.look_at_from_position(origin+prop.global_basis*direction*13,origin)
    check(bake.update(card,camera,mesh,4) == "", "far update")
    check(card.visible and not mesh.visible and card.global_position.distance_to(origin) < 0.00001, "world pivot or far switch")
    check(card.basis.z.dot(direction) > 0.99999, "misaligned object space camera")
    check(bake.update(card,camera,mesh,50) == "" and not card.visible and mesh.visible, "near switch")
    check(bake.update(card,camera,mesh,NAN) != "" and not card.visible and mesh.visible, "bad distance changed visibility")
    if name == "upper":
        camera.look_at_from_position(origin+prop.global_basis*Vector3.DOWN*13,origin)
        check(bake.update(card,camera,mesh,4) == "" and not card.visible and mesh.visible, "missing hemisphere fallback")
        camera.look_at_from_position(origin+prop.global_basis*direction*13,origin)
        check(bake.update(card,camera,mesh,4) == "" and card.visible and not mesh.visible, "missed hemisphere return")
    prop.transform = Transform3D.IDENTITY
    card.free()

func capture() -> Image:
    await RenderingServer.frame_post_draw
    return viewport.get_texture().get_image()

func compare(reference: Image, card: Image) -> Vector4:
    var counts := Vector2i.ZERO
    var centroid_a := Vector2.ZERO
    var centroid_b := Vector2.ZERO
    var area_a := 0
    var area_b := 0
    var energy := 0.0
    for y in reference.get_height():
        for x in reference.get_width():
            var a := reference.get_pixel(x,y).a > 0.5
            var pixel := card.get_pixel(x,y)
            var b := pixel.a > 0.5
            if a or b:
                counts.x += 1
            if a and b:
                counts.y += 1
            if a:
                centroid_a += Vector2(x,y)
                area_a += 1
            if b:
                centroid_b += Vector2(x,y)
                area_b += 1
                energy += pixel.get_luminance()
    if area_a == 0 or area_b == 0:
        return Vector4(1,INF,0,0)
    return Vector4(1.0-float(counts.y)/counts.x, (centroid_a/area_a).distance_to(centroid_b/area_b), energy/area_b, area_b)

func orbit(name: String, directions: Array):
    var bake = atlases[name]
    var card: MeshInstance3D = bake.make_card()
    prop.add_child(card)
    var center: Vector3 = bake.pivot+Vector3.UP*1.25
    var worst := Vector2.ZERO
    var max_drift := 0.0
    for i in directions.size():
        var aim: Vector3 = directions[i].normalized()
        var up := Vector3.FORWARD if abs(aim.y) > 0.99 else Vector3.UP
        camera.look_at_from_position(center+aim*9,center,up)
        var pivot_screen := camera.unproject_position(prop.global_transform*bake.pivot)
        sun.rotation_degrees = Vector3(-35,-25,0)
        check(bake.update(card,camera,mesh,11) == "" and not card.visible and mesh.visible, "near switch failed")
        var reference := await capture()
        camera.look_at_from_position(center+aim*13,center,up)
        check(bake.update(card,camera,mesh,11) == "" and card.visible and not mesh.visible, "far switch failed")
        var result := await capture()
        var drift := camera.unproject_position(card.global_position).distance_to(pivot_screen)
        max_drift = maxf(drift, max_drift)
        var m := compare(reference,result)
        worst = worst.max(Vector2(m.x,m.y))
        print(name, " ", i, " error ", snapped(m.x,0.0001), " centroid ", snapped(m.y,0.01))
        if i == 0:
            if name in ["full","upper"]:
                check(reference.get_pixel(177,166).a == 0 and result.get_pixel(177,166).a == 0,
                      "filled the gap between trunk and fruit")
            reference.save_png("res://"+name+"-mesh.png")
            result.save_png("res://"+name+"-card.png")
            sun.rotation_degrees = Vector3(35,148,0)
            var moved := await capture()
            var change := absf(compare(reference,moved).z-m.z)
            if bake.meta.lighting == "fixed":
                check(change < 0.001, "prelit card was relit")
            else:
                check(change > 0.04, "moving light had no effect on normals")
            print("  lighting delta ", snapped(change,0.001))
    print(name, " worst silhouette error ", worst.x, " centroid displacement ", worst.y, " pivot drift ", max_drift, " px")
    check(max_drift < 0.01 and worst.x < 0.08 and worst.y < 3.5, "failed orbit for "+name)
    card.free()

func transformed():
    var bake = atlases.full
    var card: MeshInstance3D = bake.make_card()
    prop.add_child(card)
    prop.transform = Transform3D(Basis(Vector3(0.5,1.0,-0.15).normalized(),0.82).scaled(Vector3(1.3,1.15,0.73)),Vector3(-2,1.5,3))
    var center: Vector3 = prop.transform*(bake.pivot+Vector3.UP*1.25)
    camera.look_at_from_position(center+Vector3(0.35,0.12,1.0)*9,center,Vector3.UP)
    sun.rotation_degrees = Vector3(-35,-25,0)
    check(bake.update(card,camera,mesh,20) == "", "scaled mesh")
    var reference := await capture()
    check(bake.update(card,camera,mesh,5) == "", "scaled card")
    var result := await capture()
    var m := compare(reference,result)
    var expected := compare(reference,reference)
    print("scaled prop silhouette error ",m.x," brightness error ",absf(m.z-expected.z))
    check(m.x < 0.08 and absf(m.z-expected.z) < 0.1, "incorrect scaled silhouette or normals")
    card.free()
    prop.transform = Transform3D.IDENTITY

func depth_occlusion():
    # Viewed along +Z, the trunk lies in front of the pivot plane by
    # 0.14 scene units. An unlit marker should cross its restored depth.
    var bake = atlases.full
    var card: MeshInstance3D = bake.make_card()
    prop.add_child(card)
    var trunk: Vector3 = bake.pivot + Vector3.UP*0.5
    camera.look_at_from_position(trunk + Vector3.BACK*13, trunk)
    check(bake.update(card,camera,mesh,4) == "" and card.visible, "depth card update failed")
    var marker := MeshInstance3D.new()
    marker.mesh = QuadMesh.new()
    marker.scale = Vector3.ONE*0.12
    var mat := StandardMaterial3D.new()
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.albedo_color = Color.MAGENTA
    marker.material_override = mat
    prop.add_child(marker)
    for z in [0.07,0.21]:
        marker.position = trunk + Vector3.BACK*z
        var image := await capture()
        var pixel := image.get_pixel(160,160)
        var seen := pixel.r > 0.8 and pixel.b > 0.8 and pixel.g < 0.1
        check(pixel.a > 0.9 and seen == (z > 0.14), "incorrect card depth at "+str(z)+" projected "+str(pixel))
    marker.free()
    card.free()

func bench():
    var bake = atlases.full
    var entries := []
    for i in 25:
        var parent := Node3D.new()
        viewport.add_child(parent)
        parent.position = Vector3((i%5-2)*2.65,(i/5-2)*2.88-1.25,0)
        parent.rotate_y(i*0.68)
        var copy: Node3D = mesh.duplicate()
        var card: MeshInstance3D = bake.make_card()
        parent.add_child(copy)
        parent.add_child(card)
        entries.append([card,copy])
    mesh.visible = false
    viewport.size = Vector2i(640,640)
    camera.size = 15.0
    for kind in ["mesh","card"]:
        var timings := []
        for i in 15:
            var start := Time.get_ticks_usec()
            camera.look_at_from_position(Vector3(1.5+0.12*i,2,24),Vector3.ZERO)
            for pair in entries:
                if kind == "card":
                    bake.update(pair[0],camera,pair[1])
                else:
                    pair[0].visible = false
                    pair[1].visible = true
            var frame := await capture()
            if i >= 4:
                timings.append(Time.get_ticks_usec()-start)
            if i == 9:
                frame.save_png("res://grove-"+kind+".png")
        timings.sort()
        print(kind, " 25 trees at 640x640, median frame including readback ", timings[5]*0.001, " ms")

func run():
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file("res://orchard.glb",state) != OK:
        quit(1)
        return
    mesh = doc.generate_scene(state)
    viewport.size = Vector2i(320,320)
    viewport.transparent_bg = true
    viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    root.add_child(viewport)
    var sky := Environment.new()
    sky.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    sky.ambient_light_color = Color.WHITE
    sky.ambient_light_energy = 0.12
    camera.environment = sky
    viewport.add_child(camera)
    camera.current = true
    viewport.add_child(sun)
    viewport.add_child(prop)
    prop.add_child(mesh)
    for name in ["single","ring","full","upper"]:
        probe_atlas(name)
    if not failed and "--render" in OS.get_cmdline_user_args():
        camera.projection = Camera3D.PROJECTION_ORTHOGONAL
        camera.size = 3.2
        await orbit("single",[Vector3.BACK])
        await orbit("ring",[Vector3(0.17,0,1),Vector3(-0.02,0,1),Vector3.BACK,Vector3(0.02,0,1)])
        var overhead := [Vector3(0.35,0.12,1),Vector3(0.92,0.2,0.7),Vector3(0.27,0.81,-0.45),
                         Vector3(0.02,1,0),Vector3.UP,Vector3(-0.02,1,0)]
        await orbit("full",overhead+[Vector3(0.3,-0.02,-0.9),Vector3(0.3,0.02,-0.9),
            Vector3(0.65,-0.83,0.41),Vector3.DOWN,Vector3(0.01,-1,-0.02)])
        await orbit("upper",overhead)
        await transformed()
        await depth_occlusion()
        await bench()
    if not failed:
        print("Godot impostors passed")
    quit(1 if failed else 0)
