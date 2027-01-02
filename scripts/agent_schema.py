"""MCP tool declarations and validation for the JSON Schema subset used here."""


def string(description, size=384, minimum=1):
    return {"type": "string", "minLength": minimum, "maxLength": size, "description": description}


def number(lo, hi, integer=False):
    return {"type": "integer" if integer else "number", "minimum": lo, "maximum": hi}


def array(item, size, minimum=1):
    return {"type": "array", "items": item, "minItems": minimum, "maxItems": size}


def validate(schema, value, path="arguments"):
    kind = schema["type"]
    types = {"number": (int, float), "integer": (int,), "string": (str,), "array": (list,),
             "object": (dict,), "boolean": (bool,)}
    if type(value) not in types[kind]:
        raise ValueError(f"{path}: expected {kind}")
    if "enum" in schema and value not in schema["enum"]:
        raise ValueError(f"{path}: choose one of {schema['enum']}")
    if kind == "object":
        props = schema.get("properties", {})
        missing = [key for key in schema.get("required", []) if key not in value]
        if missing:
            raise ValueError(f"{path}: missing {', '.join(missing)}")
        if len(value) > schema.get("maxProperties", 64):
            raise ValueError(f"{path}: too many properties")
        for key, item in value.items():
            rule = props.get(key, schema.get("additionalProperties", False))
            if not rule:
                raise ValueError(f"{path}: unknown field {key!r}")
            validate(rule, item, path + "." + key)
    elif kind == "string":
        if "\0" in value or not schema["minLength"] <= len(value) <= schema["maxLength"]:
            raise ValueError(f"{path}: expected {schema['minLength']} to {schema['maxLength']} characters without NUL")
        value.encode("utf-8")
    elif kind in ("integer", "number"):
        if "exclusiveMinimum" in schema:
            if not schema["exclusiveMinimum"] < value <= schema["maximum"]:
                raise ValueError(f"{path}: expected a value in ({schema['exclusiveMinimum']}, {schema['maximum']}]")
        elif not schema["minimum"] <= value <= schema["maximum"]:
            raise ValueError(f"{path}: expected a value in [{schema['minimum']}, {schema['maximum']}]")
    elif kind == "array":
        if not schema["minItems"] <= len(value) <= schema["maxItems"]:
            raise ValueError(f"{path}: expected {schema['minItems']} to {schema['maxItems']} entries")
        for i, item in enumerate(value):
            validate(schema["items"], item, f"{path}[{i}]")


def tools(allow_edits, searches):
    result = {}

    def add(name, description, properties=None, required=()):
        name = "shot_" + name
        result[name] = {"name": name, "description": description,
                        "inputSchema": {"type": "object", "properties": properties or {},
                                        "required": list(required), "additionalProperties": False}}

    film = string("Example ID or project-relative .goose path")
    path = string("Project-relative path to a .goose file")
    output = string("New output path inside this project")
    subject = string("Unique object name or absolute named node path")
    settings = {"type": "object", "additionalProperties": number(-3.4e38, 3.4e38),
                "maxProperties": 64, "description": "Numeric film parameters from shot_describe"}
    scene = {"film": film, "settings": settings, "variant": string("Named material variant")}
    index = number(0, 2147483647, True)
    frame = {**scene, "frame": index}
    selection = {**scene, "frames": array(index, 64)}
    pagination = {"offset": index, "limit": number(1, 100, True)}
    unit = number(0, 1)
    pixels = number(0, 1e8)
    add("probe", "Inspect host, Goose and wtime compilers, optional programs and missing inputs.")
    add("examples", "List templates and any missing runtime files.", {"query": string("Name contains")})
    add("catalog", "Search Goose API signatures and examples.",
        {"query": string("Search words"), "limit": number(1, 20, True)}, ["query"])
    for key, description in searches.items():
        add(key, description, {"query": string("Search words")})
    add("new", "Create a film from a bundled example with its runtime inputs. Existing files are protected.",
        {"path": path, "example": string("Example ID, defaults to orbit")}, ["path"])
    add("source", "Read a numbered source slice and the SHA-256 of the entire film. Lines start at 1.",
        {"path": path, "first": number(1, 1000000, True), "count": number(1, 300, True)}, ["path"])
    if allow_edits:
        add("edit", "Replace one exact substring in a trusted film. Compile and lint all poses before committing.",
            {"path": path, "sha256": string("Current hash from shot_source", 64, 64),
             "before": string("Unique original text", 32768), "after": string("Revised text", 32768, 0)},
            ["path", "sha256", "before", "after"])
    add("describe", "Get effective settings and parameter ranges, defaults and values.", scene, ["film"])
    add("lint", "Validate the whole film or selected frame numbers.", selection, ["film"])
    add("inspect", "Inspect frame geometry and named subjects. Optionally pick a pixel at native resolution.",
        {**frame, "subject": subject, "pixel": array(number(0, 32767, True), 2, 2), **pagination}, ["film"])
    add("qa", "Check framing and movement across selected frames. Findings give status fail.",
        {**selection, "subject": subject, "margin": number(0, 16384), "jump": pixels}, ["film", "frames"])
    add("visibility", "Measure rendered coverage or movement of one object or material. Save review images.",
        {**selection, "object": subject, "material": string("Material label"), "output": output,
         "min_pixels": {"type": "number", "exclusiveMinimum": 0, "maximum": 100000000}, "min_visible": unit,
         "min_rise_px": pixels, "min_move_px": pixels}, ["film", "frames", "output"])
    add("contacts", "Measure gaps, penetration and sliding using a world-space contact plan.",
        {**scene, "plan": string("Project-relative plan JSON")}, ["film", "plan"])
    add("motion", "Review animation from its joints: single-frame jumps, sliding feet, animal legs that fold shut or lock straight, loop seams, holds and key poses. "
        "Findings give status fail. Give a film or an animated GLB. Joint positions are in metres.",
        {"film": film, "settings": settings, "clip": string("Project-relative animated GLB"),
         "animation": {**index, "description": "Which animation of the GLB, from 0"}, "frame": index, "end": index,
         "planted": array(string("JOINT or JOINT:FIRST-LAST that must stay in place"), 16),
         "loop": {"type": "boolean", "description": "The last frame must lead into the first"},
         "max_jump": number(0.1, 180), "bend": {**array(number(0, 180), 2, 2), "description": "Least and most degrees inside an animal's elbow or stifle, 30 and 170 by default"}, "max_slide": number(0, 1000), "output": output})
    renderer = {**string("Prefer hardware with CPU fallback, require hardware, or skip the GPU"),
                "enum": ["auto", "gpu", "cpu"]}
    add("preview", "Render one draft to a new PNG and return the image. A custom size is [width, height].",
        {**frame, "output": output, "renderer": renderer, "size": array(number(1, 1024, True), 2, 2)}, ["film", "output"])
    add("compare", "Compare two project PNGs or P6 PPMs. Report changed regions and tolerance failures.",
        {"reference": string("Reference file"), "candidate": string("Candidate file"),
         "tolerance": number(0, 255, True), "max_fraction": unit, "output": output}, ["reference", "candidate"])
    add("direction", "Check composition and color. Bounds are inclusive [low, high] pairs from 0 to 1.",
        {"image": string("PNG or P6 PPM"), "mask": string("Grayscale mask file"),
         "color": string("RRGGBB:TOLERANCE, e.g. 884400:10"), "output": output,
         **{k: array(unit, 2, 2) for k in ("area", "center_x", "center_y", "luminance", "shadows", "highlights")}},
        ["image"])
    add("carve", "Carve a textured GLB from drawings of one subject seen from several sides, or get a prompt that asks an "
        "image maker for them. Give either prompt, or drawings and output. Findings give status fail.",
        {"prompt": string("Subject to describe to an image maker"),
         "drawings": array(string("One sheet, or one PNG or JPEG per view"), 16),
         "normals": string("Matching linear RGB PNG of camera-space normals. Omit when using depth"),
         "depth": string("Matching greyscale depth PNG, lighter nearer. Omit when using normals"),
         "views": array(number(-360, 360), 16, 2), "columns": number(1, 16, True), "height": number(0.001, 1000),
         "roundness": unit, "triangles": number(200, 200000, True), "output": output, "proof": output})
    add("bind", "Find a skeleton inside a standing GLB of a person or four-legged animal, skin the model to it and export "
        "looping walk, trot and gallop clips. A cat also leaps onto a shelf. Feet on the floor, +Y up, facing +Z.",
        {"model": string("Project-relative GLB"),
         "like": {**string("Whose joints and gaits an animal gets. Name a horse"), "enum": ["auto", "dog", "cat", "horse"]},
         "turn": {**number(-360, 360), "description": "Degrees that make the model face +Z"},
         "clips": array({**string("Clip"), "enum": ["walk", "trot", "run", "gallop", "leap"]}, 4),
         "stride": string("stride.json from shot_footage. Adds a clip with the steps of that film"),
         "shelf": {**number(0.01, 10), "description": "Metres a cat leaps up. The report gives the edge of that shelf"},
         "in_place": {"type": "boolean", "description": "Keep the hips over one spot, for games that move the actor"},
         "output": output, "proof": output}, ["model", "output"])
    pixel = array(number(-100000, 100000), 2, 2)
    limb = {**array(pixel, 3, 3), "description": "Elbow, wrist and last joint, or knee, hock and last joint. Omit a hidden leg"}
    pose = {"type": "object", "additionalProperties": False, "properties": {
        **{key: pixel for key in ("hip", "shoulder", "far_hip", "far_shoulder", "back")}, "ground": number(-100000, 100000),
        **{leg: limb for leg in ("near_fore", "far_fore", "near_hind", "far_hind")},
        "down": {**array({**string("Leg"), "enum": ["near_fore", "far_fore", "near_hind", "far_hind"]}, 4, 0),
                 "description": "Legs on the ground"}}}
    add("footage", "Turn a video or photos of a walking or running animal into steps. First give source and output to save the frames of one "
        "stride. Look at them, then give folder and the joints you see as poses. That writes stride.json for shot_bind and bones.png to check.",
        {"source": string("Project-relative video, or a sheet of photos with grid"), "output": output,
         "from": number(0, 1000000), "to": {**number(0, 1000000), "description": "Second when the pose at from comes back, one stride later"},
         "count": number(4, 48, True), "grid": {**array(number(1, 48, True), 2, 2), "description": "Columns and rows of photos on a sheet"},
         "cells": string("Photos that make one stride, such as 1-12"), "crop": array(number(0, 100000, True), 4, 4),
         "seconds": {**number(0.02, 20), "description": "Length of the stride, when the source doesn't tell"},
         "half": {"type": "boolean", "description": "The frames show half a stride of a walk or trot"},
         "facing": {**string("Where the animal is heading"), "enum": ["left", "right"]}, "name": string("Name of the clip", 32),
         "folder": string("Directory a first call made"),
         "poses": {**array(pose, 48, 4), "description": "One per frame, in pixels from the upper left. Omit it when marks.json is filled in"}})
    add("beside", "Compare an animal's animation with the marked frames from shot_footage. Reports how many degrees each leg bone is off. "
        "Give a film or an animated GLB. Findings give status fail.",
        {"film": film, "settings": settings, "clip": string("Project-relative animated GLB"),
         "animation": {**string("Name or number of the animation in the GLB", 64)}, "reference": string("Directory made by shot_footage"),
         "max_degrees": number(0, 180), "shift": {**number(0, 0.9999), "description": "Share of a stride before the first photo, found by default"},
         "bones": {"type": "boolean", "description": "Draw the bones over both"},
         "output": {**output, "description": "New PNG with the photos above the animation"}}, ["reference"])
    add("match", "Try up to 32 draft parameter settings against a reference image without changing the source.",
        {"film": film, "settings": settings, "reference": string("PNG or P6 PPM"), "frame": index,
         "vary": array(string("NAME=LOW:HIGH:COUNT"), 5), "max_mae": number(0, 255), "output": output},
        ["film", "reference", "vary"])
    add("export", "Export one pose to a new GLB, or a transform animation from frame to end inclusive.",
        {**frame, "end": index, "output": output}, ["film", "output"])
    add("sandbox", "Compile and run untrusted Goose code as WebAssembly without project, network or worker access. "
        "Give source text that imports shot from \"../src\", or a project film. Save its files in a new directory.",
        {"source": string("Complete Goose film source", 200000), "film": path, "settings": settings,
         "mode": {**string("still returns the PNG"), "enum": ["still", "model", "animation", "lint", "params"]},
         "frame": index, "end": index, "size": array(number(1, 1024, True), 2, 2),
         "inputs": array(string("Project-relative path the film may read"), 32), "output": output}, ["output"])
    manifest = string("Project-relative manifest JSON")
    selection = {"manifest": manifest, "only": array(string("Asset ID"), 128), "renderer": renderer}
    asset = {"type": "object", "additionalProperties": False, "required": ["id", "film", "kind", "output"],
             "properties": {**frame, "film": path, "id": string("Stable asset identifier", 96),
                            "inputs": array(string("Runtime input path"), 64),
                            "kind": {**string("Use godot for live shaders"),
                                     "enum": ["model", "godot", "decals", "animation", "still"]},
                            "output": output, "end": index}}
    add("manifest", "Create a version 1 manifest of project films. Put all files under its directory.",
        {"manifest": manifest, "assets": array(asset, 64)}, ["manifest", "assets"])
    add("plan", "Inspect dependencies, outputs, rebuild reasons and the manifest SHA-256 without a build.",
        selection, ["manifest"])
    add("package", "Build assets and prerequisites from a trusted manifest into a new portable directory.",
        {**selection, "output": output, "manifest_sha256": string("Hash from shot_plan", 64, 64),
         "update": {"type": "boolean", "description": "Allow rebuilding existing declared outputs, default false"}},
        ["manifest", "output"])
    add("verify", "Verify bundle integrity. Request godot only for trusted bundles to run headless engine checks.",
        {"bundle": string("Project-relative bundle directory"), "godot": {"type": "boolean"}}, ["bundle"])
    return result
