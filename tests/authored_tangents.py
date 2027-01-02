"""An authored tangent and its sign are independent of triangle UV derivatives."""
from copy import deepcopy
import json
import math
from pathlib import Path
import struct
import subprocess
import sys
import zlib

from export_animation import unpack

root = Path("build/frames")
root.mkdir(parents=True, exist_ok=True)
source = root / "input.gltf"
export = root / "pose.glb"
directions = [(1, 0, 0, 1), (0, 1, 0, 1), (1, 0, 0, -1)]


def normal_chart():
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag+data))
    # A common tilted centre with a ridged rim, in linear tangent space.
    pixels = bytearray()
    for y in range(64):
        pixels.append(0)
        for x in range(64):
            u, v = (x-31.5)/32, (y-31.5)/32
            r = math.hypot(u, v)
            if r < .44:
                pixels.extend([213, 184, 211])
            else:
                h = .83*math.sin(26*(r-.44)) if r < .92 else 0
                pixels.extend(round(127.5*(1+n)) for n in (u*h/r, v*h/r, math.sqrt(1-h*h)))
    (root / "ridges.png").write_bytes(b"\x89PNG\r\n\x1a\n" +
        chunk(b"IHDR", struct.pack(">IIBBBBB", 64, 64, 8, 2, 0, 0, 0)) +
        chunk(b"IDAT", zlib.compress(bytes(pixels))) + chunk(b"IEND", b""))


def fixture():
    doc = {
        "asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0, 1, 2, 3]}],
        "nodes": [{"mesh": i, "translation": [2*i-2, 0, 0]} for i in range(3)] +
                 [{"camera": 0, "translation": [0, 0, 2]}],
        "cameras": [{"type":"orthographic", "orthographic":dict(xmag=3,ymag=1,znear=.1,zfar=5)}],
        "images": [{"uri":"ridges.png"}], "textures":[{"source":0}],
        "materials": [{"normalTexture":{"index":0}}],
        "meshes": [], "bufferViews": [], "accessors": [], "buffers": [{"uri":"source.bin"}],
    }
    data = bytearray()

    def add(rows, fmt="f", **extra):
        length = len(data)
        for row in rows:
            data.extend(struct.pack("<" + fmt*len(row), *row))
        view = len(doc["bufferViews"])
        doc["bufferViews"].append({"buffer":0, "byteOffset":length, "byteLength":len(data)-length})
        doc["accessors"].append({"bufferView":view, "count":len(rows), "componentType":5126 if fmt=="f" else 5121,
                                 "type":"VEC"+str(len(rows[0])), **extra})
        return view
    corners = [(0, 0), (1, 0), (1, 1), (0, 0), (1, 1), (0, 1)]
    add([(.95*(2*x-1), .95*(2*y-1), 0) for x,y in corners], min=[-.95,-.95,0], max=[.95,.95,0])
    add([(0,0,1)]*6)
    add(corners)
    for tangent in directions:
        attrs = {"POSITION":0, "NORMAL":1, "TEXCOORD_0":2, "TANGENT":add([tangent]*6)}
        doc["meshes"].append({"primitives":[{"attributes":attrs, "material":0}]})
    add([(-1,1,0)]*6)
    add([(0,0,0,0)]*6, "B")
    add([(1,0,0,0)]*6)
    doc["buffers"][0]["byteLength"] = len(data)
    (root / "source.bin").write_bytes(data)
    return doc


def run(*flags, model=source, invalid=False, exe="build/tests/orbit"):
    task = subprocess.run([exe,"--allow-files",".","--allow-fork","--","--at","f0","--input",model,*flags],
                          capture_output=True, text=True)
    assert task.returncode == (2 if invalid else 0), task.stderr+task.stdout
    return task.stderr+task.stdout


def frame(path, *flags, **options):
    run("--input-camera","0","--size","600x200","--pass","normal","--spp","1",
        "--still",root/path,*flags,**options)


def vectors(path, key="TANGENT"):
    doc, data = unpack(path)
    for mesh in doc["meshes"]:
        p = mesh["primitives"][0]
        acc = doc["accessors"][p["attributes"][key]]
        view = doc["bufferViews"][acc["bufferView"]]
        start = view.get("byteOffset",0)+acc.get("byteOffset",0)
        width = int(acc["type"][-1])
        yield [struct.unpack_from("<"+"f"*width,data,start+i*view.get("byteStride",4*width))
               for i in range(acc["count"])]


def check_frame(name, expected):
    data = (root/name).read_bytes()
    header = b"PF\n600 200\n-1.0\n"
    assert data.startswith(header)
    for i, t in enumerate(expected):
        x,y,_,sign = t
        ref = (171*x-113*y*sign,171*y+113*x*sign,167)
        n = math.hypot(*ref)
        actual = struct.unpack_from("<fff",data,len(header)+12*(100*600+200*i+(300 if len(expected)==1 else 100)))
        assert max(abs((v*2-1)-a/n) for v,a in zip(actual,ref)) < 1e-5, (i,actual,ref)


def map_override(base):
    # A CLI override can add a normal map after the importer chose a
    # frame. Share the diagonal vertices of a skewed UV chart so the
    # smooth and triangle-gradient solutions are visibly different.
    doc = deepcopy(base)
    doc["nodes"] = [{"mesh": 0}, {"camera": 0, "translation": [0,0,2]}]
    doc["scenes"][0]["nodes"] = [0,1]
    doc["cameras"][0]["orthographic"].update(xmag=.75, ymag=.75)
    doc["meshes"] = doc["meshes"][:1]
    doc["materials"] = [{}]
    primitive = doc["meshes"][0]["primitives"][0]
    attributes = primitive["attributes"]
    data = bytearray((root/"source.bin").read_bytes())
    struct.pack_into("<f",data,doc["bufferViews"][2]["byteOffset"]+2*8+4,.4)
    primitive["indices"] = len(doc["accessors"])
    doc["accessors"].append(dict(bufferView=len(doc["bufferViews"]),count=6,componentType=5123,type="SCALAR"))
    doc["bufferViews"].append(dict(buffer=0,byteOffset=len(data),byteLength=12))
    data.extend(struct.pack("<6H",0,1,2,0,2,5))
    attributes["TEXCOORD_1"] = len(doc["accessors"])
    doc["accessors"].append(dict(bufferView=len(doc["bufferViews"]),count=6,componentType=5126,type="VEC2"))
    doc["bufferViews"].append(dict(buffer=0,byteOffset=len(data),byteLength=48))
    data.extend(struct.pack("<12f",0,1,0,0,1,0,0,1,1,0,1,1))
    (root/"skew.bin").write_bytes(data)
    doc["buffers"] = [dict(uri="skew.bin",byteLength=len(data))]
    for mixed in [False, True]:
        if mixed:
            ext = "KHR_materials_variants"
            doc["materials"].append({"normalTexture":{"index":0,"texCoord":1}})
            doc["extensionsUsed"] = [ext]
            doc["extensions"] = {ext:{"variants":[{"name":"Change"}]}}
            primitive["extensions"] = {ext:{"mappings":[{"material":1,"variants":[0]}]}}
        for authored in [False, True]:
            if authored:
                attributes["TANGENT"] = 4
            else:
                attributes.pop("TANGENT",None)
            name = f"map-{mixed}-{authored}"
            model, output = root/(name+".gltf"), root/(name+".glb")
            model.write_text(json.dumps(doc))
            flags = ["--map","0.normal=build/frames/ridges.png"]
            run("--export",output,*flags,model=model)
            result,_ = unpack(output)
            bound = result["meshes"][0]["primitives"][0]["attributes"]
            assert ("TANGENT" in bound) == (authored or not mixed)
            pixels = []
            for path, opts in [(model,flags),(output,[])]:
                image = root/(path.name+".pfm")
                run("--input-camera","0","--size","64x64","--pass","normal","--spp","1",
                    "--still",image,*opts,model=path)
                pixels.append(image.read_bytes())
            assert pixels[0] == pixels[1], name
    assert (root/"map-False-False.gltf.pfm").read_bytes() != (root/"map-True-False.gltf.pfm").read_bytes()


def editable_frames(doc):
    # The second and third meshes share the same position, normal, UV
    # and binding accessors. Only their authored frames differ.
    edit = deepcopy(doc)
    q = math.sqrt(.5)
    edit["nodes"][0:3] = [{"mesh":i, "skin":i} for i in range(3)]
    edit["nodes"].extend([
        {"translation":[-2,0,0], "scale":[-.5,1,1], "rotation":[0,0,q,q]},
        {}, {"translation":[2,0,0]},
    ])
    edit["skins"] = [{"joints":[i]} for i in [4,5,6]]
    edit["scenes"][0]["nodes"].extend([4,5,6])
    for mesh in edit["meshes"]:
        mesh["primitives"][0]["attributes"].update(JOINTS_0=7, WEIGHTS_0=8)
    data = (root/"source.bin").read_bytes()
    view = len(edit["bufferViews"])
    edit["bufferViews"].append(dict(buffer=0,byteOffset=len(data),byteLength=5))
    data += bytes(range(5))
    (root/"edit.bin").write_bytes(data)
    edit["buffers"] = [dict(uri="edit.bin",byteLength=len(data))]
    edit["accessors"][6].pop("bufferView")
    edit["accessors"][6]["sparse"] = dict(count=5,indices=dict(bufferView=view,componentType=5121),
                                          values=dict(bufferView=6))
    # A separate expression changes only normals at the same five corners.
    edit["meshes"][0]["primitives"][0]["targets"].append({"NORMAL":6})
    edit["meshes"][0]["weights"].append(0)
    original = root/"edit.gltf"
    original.write_text(json.dumps(edit))
    del edit["meshes"][2]["primitives"][0]["attributes"]["TANGENT"]
    del edit["meshes"][2]["primitives"][0]["material"]
    (root/"unframed.gltf").write_text(json.dumps(edit))
    exe = root/"editable"
    subprocess.run(["scripts/build","tests/fixtures/editable_frames.goose",exe],check=True)
    subprocess.run([exe,"--allow-files",".","--allow-fork","--"],check=True)
    for model in [original,root/"derived.glb",root/"edited.glb"]:
        run("--fit","--pass","normal","--size","600x200","--spp","1",
            "--still",model.with_suffix(".png"),model=model)
    expected = original.with_suffix(".png").read_bytes()
    assert (root/"edited.png").read_bytes() == expected
    assert (root/"derived.png").read_bytes() != expected


def verify():
    normal_chart()
    doc = fixture()
    map_override(doc)
    source.write_text(json.dumps(doc))
    if "--before" in sys.argv:
        frame("before.png",exe=sys.argv[sys.argv.index("--before")+1])
    frame("after.png")
    for mode, flags in [("native",[]), ("filtered",["--filter-gloss"])]:
        frame(mode+".pfm",*flags)
        check_frame(mode+".pfm",directions)
    run("--export",export)
    assert list(vectors(export)) == [[v]*6 for v in directions]
    for model in [source,export]:
        run("--fit","--pass","normal","--still",root/("fit-"+model.suffix[1:]+".png"),
            "--size","480x240","--spp","1",model=model)
    assert (root/"fit-gltf.png").read_bytes() == (root/"fit-glb.png").read_bytes()

    # Interleaved XYZ/W with a nonzero offset and one sparse override.
    # All three primitives still refer to the same position and UV ranges.
    packed = deepcopy(doc)
    binary = root / "source.bin"
    original = binary.read_bytes()
    extra = b"".join(struct.pack("<5f", 27, *directions[0]) for _ in range(6))
    first = len(packed["bufferViews"])
    packed["bufferViews"].extend([
        {"buffer":0, "byteOffset":len(original), "byteStride":20, "byteLength":len(extra)},
        {"buffer":0, "byteOffset":len(original)+len(extra), "byteLength":1},
        {"buffer":0, "byteOffset":len(original)+len(extra)+4, "byteLength":16},
    ])
    packed["accessors"][3].update(bufferView=first, byteOffset=4, sparse={
        "count":1, "indices":{"bufferView":first+1,"componentType":5121},
        "values":{"bufferView":first+2},
    })
    data = original + extra + struct.pack("<B3x4f",2,*directions[1])
    binary.write_bytes(data)
    packed["buffers"][0]["byteLength"] = len(data)
    source.write_text(json.dumps(packed))
    run("--export",export)
    rows = [[v]*6 for v in directions]
    rows[0][2] = directions[1]
    assert list(vectors(export)) == rows
    binary.write_bytes(original)

    # No authored stream. Shared vertices on a skewed UV chart need the
    # same area-weighted frame before and after the writer supplies one.
    smooth = deepcopy(doc)
    smooth["meshes"] = smooth["meshes"][:1]
    primitive = smooth["meshes"][0]["primitives"][0]
    del primitive["attributes"]["TANGENT"]
    primitive["indices"] = len(smooth["accessors"])
    smooth["accessors"].append({"bufferView":len(smooth["bufferViews"]), "componentType":5123,
                                "count":6, "type":"SCALAR"})
    smooth["bufferViews"].append({"buffer":0, "byteOffset":len(original), "byteLength":12})
    values = bytearray(original)
    struct.pack_into("<6f", values, smooth["bufferViews"][2]["byteOffset"], 0,0,1,.58,.25,1)
    values.extend(struct.pack("<6H",0,1,2,0,2,5))
    binary.write_bytes(values)
    smooth["buffers"][0]["byteLength"] = len(values)
    smooth["scenes"] = [{"nodes":[0]}]
    smooth["nodes"] = [{"mesh":0}]
    for mode in ["local", "shear", "flat"]:
        if mode == "shear":
            smooth["nodes"] = [{"scale":[1.25,1,1], "children":[1]},
                               {"mesh":0, "rotation":[0,0,math.sin(.2),math.cos(.2)]}]
        if mode == "flat":
            # A planar pair may split differently after float32 placement.
            # Split the local chart once before baking the composed shear.
            del primitive["attributes"]["NORMAL"]
            q = [.14,.11,.48,.77]
            smooth["nodes"] = [{"scale":[2.4,.57,1.3], "translation":[1.35,-.3,1.71], "children":[1]},
                               {"mesh":0, "rotation":[x/math.hypot(*q) for x in q]}]
        source.write_text(json.dumps(smooth))
        run("--export", export)
        assert len(list(vectors(export))) == 1
        for model in [source,export]:
            run("--fit","--pass","normal","--still",root/("smooth-"+model.suffix[1:]+".png"),
                "--size","200x200","--spp","1",model=model)
        assert (root/"smooth-gltf.png").read_bytes() == (root/"smooth-glb.png").read_bytes()
    binary.write_bytes(original)

    # A morph moves XYZ in the original frame without changing W.
    morph = deepcopy(doc)
    prim = morph["meshes"][0]["primitives"][0]
    prim["targets"] = [{"TANGENT":6}]
    morph["meshes"][0]["weights"] = [.5]
    source.write_text(json.dumps(morph))
    run("--export", export)
    q = math.sqrt(.5)
    diagonal = (q,q,0,1)
    assert any(all(math.dist(t,diagonal) < 1e-6 for t in values) for values in vectors(export))
    frame("morph.pfm")
    check_frame("morph.pfm", [diagonal,*directions[1:]])

    editable_frames(morph)

    # Two distinct skins share a morphed mesh with an unskinned instance.
    # Joint A reflects and stretches, then rotates. Joint B is a half turn.
    skin = deepcopy(morph)
    skin["nodes"][1]["mesh"] = skin["nodes"][2]["mesh"] = 0
    skin["nodes"][1]["skin"] = 0
    skin["nodes"][2]["skin"] = 1
    skin["nodes"].extend([{"scale":[-1,2,1], "rotation":[0,0,q,q]}, {"rotation":[0,0,1,0]}])
    skin["skins"] = [{"joints":[4]}, {"joints":[5]}]
    skin["scenes"][0]["nodes"].extend([4,5])
    skin["meshes"][0]["primitives"][0]["attributes"].update(JOINTS_0=7, WEIGHTS_0=8)
    source.write_text(json.dumps(skin))
    run("--export",export)
    saved = list(vectors(export))
    expected = [diagonal,(-2/math.sqrt(5),-1/math.sqrt(5),0,-1),(-q,-q,0,1)]
    for direction in expected:
        assert any(all(math.dist(t,direction) < 1e-6 for t in values) for values in saved), (direction,saved)

    # A joint must not deform the original mesh of another instance
    # whose hierarchy needed a private, flattened render mesh.
    shared = deepcopy(doc)
    shared["scenes"][0]["nodes"] = [0,2,3]
    shared["nodes"] = [
        {"children":[1], "scale":[1.5,1,1], "translation":[-1.6,0,0]},
        {"name":"Static", "mesh":1, "rotation":[0,0,math.sin(math.pi/8),math.cos(math.pi/8)]},
        {"name":"Skin", "mesh":0, "skin":0},
        {"translation":[1.2,0,0], "rotation":[math.sin(math.pi/12),0,0,math.cos(math.pi/12)]},
    ]
    shared["skins"] = [{"joints":[3]}]
    shared["meshes"][0]["primitives"][0]["attributes"].update(JOINTS_0=7, WEIGHTS_0=8)
    source.write_text(json.dumps(shared))
    run("--export", export)
    result,_ = unpack(export)
    index = next(node["mesh"] for node in result["nodes"] if node.get("name") == "Static")
    assert list(vectors(export,"NORMAL"))[index] == [(0,0,1)]*6
    assert list(vectors(export))[index] == [directions[1]]*6
    for model in [source,export]:
        run("--fit","--pass","normal","--still",root/("mix-"+model.suffix[1:]+".png"),
            "--size","320x160","--spp","1",model=model)
    assert (root/"mix-gltf.png").read_bytes() == (root/"mix-glb.png").read_bytes()

    # In a reflected instance keep mesh-local tangents unchanged on disk.
    # A nonuniform parent times a rotated child also exercises baked shear.
    for scale, angle in [([-1,1,1],0), ([2,1,1],math.pi/4), ([-2,1,1],math.pi/4)]:
        moved = deepcopy(doc)
        moved["nodes"][0] = {"mesh":0, "rotation":[0,0,math.sin(angle/2),math.cos(angle/2)]}
        moved["nodes"].append({"children":[0],"scale":scale})
        moved["scenes"][0]["nodes"] = [4,3]
        source.write_text(json.dumps(moved))
        frame("placement.pfm")
        x, y = scale[0]*math.cos(angle), math.sin(angle)
        d = math.hypot(x,y)
        check_frame("placement.pfm", [(x/d,y/d,0,-1 if scale[0]<0 else 1)])
        run("--export",export)
        assert any(row == [directions[0]]*6 for row in vectors(export))

    # Missing NORMAL means flat normals and no supplied tangent. A valid
    # tangent still round-trips if the user later removes the normal map.
    simple = deepcopy(doc)
    simple["materials"] = [{}]
    del simple["meshes"][1]["primitives"][0]["attributes"]["NORMAL"]
    source.write_text(json.dumps(simple))
    run("--export",export)
    result, _ = unpack(export)
    assert ["TANGENT" in m["primitives"][0]["attributes"] for m in result["meshes"]] == [True,False,True]

    for key, value in [("count",5),("type","VEC3"),("componentType",5123),("normalized",True)]:
        bad = deepcopy(doc)
        bad["accessors"][3][key] = value
        source.write_text(json.dumps(bad))
        assert "tangent" in run("--lint",invalid=True).lower()
    source.write_text(json.dumps(doc))
    for data in [(1,0,0,0),(0,0,0,1),(math.nan,0,0,1),(1,0,0,math.inf)]:
        altered = bytearray(original)
        struct.pack_into("<4f",altered,doc["bufferViews"][3]["byteOffset"],*data)
        binary.write_bytes(altered)
        assert "tangent" in run("--lint",invalid=True).lower()
    binary.write_bytes(original)
    run("--export",export)
    print("Authored frames, normal passes, morphs, shared skins, reflections and shear passed")


if __name__ == "__main__":
    verify()
