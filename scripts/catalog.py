"""Browse film authoring declarations from this checkout, without building Goose."""

import argparse
import json
from pathlib import Path
import re
import textwrap

ROOT = Path(__file__).resolve().parents[1]

# Goose modules also contain renderer internals. Select the author-facing names
# here and read every overload, field and default from the actual source.
MODULES = {
    "shot": ("films", "film film_with_passes save_frame append_pose"),
    "frame_render": ("films", "render render_covered"),
    "gpu_preview": ("gpu_preview", "compatible"),
    "gpu_wgpu": ("gpu_preview", "wgpu_limits"),
    "layers_types": ("layers", "Passes Frame"),
    "layers_names": ("layers", "id"),
    "layers": ("layers", "render"),
    "layers_exr": ("layers", "save"),
    "impostor": ("impostors", "Ring ViewData RingBake bake_ring save_ring ring_index"),
    "octahedral": ("impostors", "Octahedral OctBake oct_encode oct_decode oct_plan reconstruct bake_oct save_oct"),
    "sprites": ("sprites", "Settings Layout Sheet plan rect begin push metadata sidecar save"),
    "costs": ("budgets", "Check save"),
    "options": ("films", "Film fail"),
    "events": ("events", "Marker Range Kind Signal Clip bake seconds active poll encode save"),
    "marks_binding": ("marks", "Binding"),
    "marks": ("marks", "Fade Brush Knot Touch Event Sample Track Key Active Layer Report weight stamp pin stroke contact touch seek clear"),
    "animation": ("films", "Param Frame param progress ramp cubic bezier Ease ease Key track "
                  "blend photograph orbit CameraMove move_camera pin_subject"),
    "screen_types": ("screen", "Kind Input Effect Stage"),
    "screen": ("screen", "Pixel Plan scalar tint toggle color normal depth apply bind"),
    "volume_grid": ("volume", "Grid Medium Lighting Limits Settings Status Report Voxel Source Variation "
                    "ParticleStyle Field reason estimate density"),
    "volume_field": ("volume", "uniform load splat particles"),
    "volume": ("volume", "Sample Layer phase trace pixel screen_budget render over composite"),
    "volume_export": ("volume", "Clip begin record save"),
    "shader_types": ("shader", "Kind Op Parameter Node Outputs Graph Program Binding"),
    "shader": ("shader", "add op scalar color vector input image ramp compile bind set time vertex validate"),
    "shader_bake": ("shader", "bake fallback"),
    "shader_vertex": ("shader_godot", "deform"),
    "shader_godot": ("shader_godot", "Vertex save"),
    "variants": ("variants", "material_name name_material variant_name add_variant bind_variant select_variant"),
    "types": ("films", "Mesh MeshRange Transform ActionRange PatternKind Pattern Texture UVSets Material Instance "
              "Camera Light Sun Scene SceneNode ScalarChannel wear::Mask v at paint_vertex add_mesh add_material instance clear_scene"),
    "world": ("films", "unit rgb peak luminance spin point_light directional area_light View view camera_origin camera_ray project"),
    "cutscene_types": ("cutscene", "Label Lens Kind Lamp Beam"),
    "cutscene": ("cutscene", "camera light camera_node text orientation activate capture"),
    "cage": ("cage", "Model Face Corner Half Edge Pair RenderMap Section point face quad tube copy seal find triangulate from_obj"),
    "cage_loops": ("cage", "Selection Remap select_loop select_ring cut slide dissolve bridge"),
    "subdivision": ("subdivision", "Boundary Crease Settings Cost Result estimate fits evaluate"),
    "multires": ("multires", "Detail Layer Stack Brush matches begin evaluate capture gain stroke bake"),
    "multires_io": ("multires", "save load"),
    "trace": ("trace", "inflate"),
    "carve_image": ("carve", "Drawings Key add"),
    "carve": ("carve", "Settings"),
    "carve_paint": ("carve", "Paint Report build place"),
    "carve_relief": ("carve", "Relief relief"),
    "stance": ("bind", "Kind Like Fit"),
    "stance_bind": ("bind", "Gait bind Act Moment perform plan quiet"),
    "feline": ("feline", "Paw Trunk Stance set carry stand angles"),
    "feline_flesh": ("feline", "build share flesh Vitals live lungs pulse Soft settle"),
    "feline_moves": ("feline", "Take seconds play walk trot traced paced stroll"),
    "feline_track": ("feline", "Bones Walk even PawRoll paw_rolls"),
    "feline_film": ("footage", "read_stride"),
    "canine": ("gaits", "walk trot gallop"),
    "equine": ("gaits", "walk trot gallop"),
    "feline_run": ("feline", "run"),
    "feline_leap": ("feline", "Leap Flight spring"),
    "body_walk": ("bind", "Sole Walk Step Stride walk pose"),
    "mesh_convert": ("mesh_convert", "Axis Space Corner Builder begin point normal uv color polygon build"),
    "mesh": ("modeling", "rectangle panel plane cyclorama lathe_profile lathe ring uv_sphere sphere "
             "torus cylinder box rounded_box LoftOptions loft SweepPoint sweep spline subdivide "
             "recompute_normals twist"),
    "bevel_edges": ("bevel", "Settings Kind Face Report"),
    "bevel": ("bevel", "apply part"),
    "lod_quadric": ("lod", "Settings Target Features Rejections Status Level Chain"),
    "lod": ("lod", "build extract reason"),
    "lod_export": ("lod", "Source draw save"),
    "mesh_parts": ("modeling", "append_transformed extract_mesh"),
    "unwrap_chart": ("unwrap", "Settings Seam Chart Layout"),
    "unwrap": ("unwrap", "pack"),
    "solidify": ("modeling", "solidify"),
    "cage_shape": ("cage_shape", "region Pull Extrusion extrude Falloff Brush influence proportional Mirror mirror"),
    "retopo_guides": ("retopo", "Limits Anchor Pin Guide Band reference snap draw strip"),
    "retopo": ("retopo", "Report Relax Move measure relax pose"),
    "clay": ("clay", "Grid Plan Tool Plane Brush Stroke Session Checkpoint plan field sphere sample stroke undo redo checkpoint restore"),
    "clay_io": ("clay", "save load replace resample"),
    "clay_mesh": ("clay", "from_mesh remesh"),
    "sdf": ("modeling", "sphere box cylinder torus capsule union intersect subtract shell "
            "smooth_union smooth_intersect smooth_subtract Grid Stats surface"),
    "daylight": ("daylight", "Cycle Haze Sky Rig evaluate radiance setup transmission composite render save"),
    "roughness": ("roughness", "roughness_map"),
    "textures": ("textures", "pattern_texture texture_linear texture_rgb texture_rgba load_texture load_environment "
                 "environment_color material_color material_thickness Pigment sample_material"),
    "wear": ("wear", "bind bake"),
    "normal_bake": ("normal_bake", "Settings Stats Result project bake"),
    "bake_texture": ("bake_texture", "bake_texture"),
    "triplanar_types": ("triplanar", "Space Mapping"),
    "triplanar": ("triplanar", "bake"),
    "baker": ("channel_bake", "Settings Channels Point Maps bake bake_with save"),
    "vat": ("vat", "Limits Status Report Plan Clip reason estimate plan record sample encode save"),
    "fit": ("interchange", "fit_camera"),
    "bone": ("bones", "Bone Landmark Model Frame Capsule add find attach point local_frame frame capsule closest clearance surface draw inspect"),
    "arm": ("bones", "Shape Rig build pose"),
    "muscle_path": ("muscle", "Profile Wrap Command Status Report Binding Section Sample activation inspect_clearance"),
    "muscle": ("muscle", "bind upper sample animate surface draw inspect"),
    "fat": ("fat", "Region Paint Settings Status Report Motion State bind strap reset step seek surface inspect bytes"),
    "arm_envelope": ("fat", "envelope"),
    "character_model": ("characters", "Diagnostic Text Node Span Part Change TangentChange Property Track Sample Clip Model label names target_names find instantiate rest_scales"),
    "character": ("characters", "load load_affine"),
    "character_tracks": ("characters", "sample"),
    "character_skin": ("characters", "bind_mesh bind_tangents native deform world_matrices"),
    "joint_path": ("retarget", "find write"),
    "retarget": ("retarget", "Rule Settings Diagnostic Mapping build apply Contact Status Result plant"),
    "ik": ("rigging", "Limit Status Result solve"),
    "body_guard": ("body", "Ball Clearance avoid"),
    "poses": ("poses", "Blend Sheet Diagnostic Report read load open apply apply_quad"),
    "body": ("body", "Shape adult Ids names labels build Flex Reach reach Motor Impact hit Sample sample drive"),
    "body_cone": ("body", "Cone ConeResult constrain"),
    "quad": ("quad", "Leg PawProfile Shape feline cat dog horse Limb Ids labels neutral Result build plant plant_coupled"),
    "action": ("actions", "Channel Track Clip Pose add sample crossfade overlay additive apply"),
    "bvh": ("bvh", "Channel Joint Space Take Diagnostic parse load"),
    "importers": ("readers", "Reader Settings File Result check option dependency load_scene load_mesh"),
    "interchange": ("interchange", "load_scene load_scene_at load_mesh save_scene save_animation save_mesh evaluate_nodes save_actions action_index load_action save_tracks capture_morph save_morphs"),
    "asset_morph_write": ("interchange", "MorphTarget MorphOverride"),
    "asset_curves": ("interchange", "Interpolation CurveTrack"),
    "material_keys": ("material_keys", "MaterialTarget MaterialProperty MaterialKeys material_value append_material_pose"),
    "scene_nodes": ("interchange", "add_node node_name node_extras find_node"),
    "weights": ("rigging", "Correction Settings Status Report Binding transfer"),
    "body_weights": ("body_weights", "biped"),
    "quad_weights": ("quad_weights", "StrideFit quadruped"),
    "skin_bind": ("skin", "Paint Settings Status Report Basis Pin Binding bind bytes"),
    "skin": ("skin", "Driver Change Target response sculpt deform"),
    "gait": ("gait", "Motion Foot Report walk trot pose transition fit_coupling swing_leg"),
    "gait_run": ("gallop", "Run gallop run toe_edge"),
    "gait_impact": ("gait", "Effort Reaction absorb"),
    "arm_limb": ("skin", "Layout elbow_v limb crease padding cover"),
    "viseme": ("dialogue", "Diagnostic Cue Track Rule Timing Performance parse load bind sample drive"),
    "rig_types": ("rigging", "Influence Weights"),
    "scene_skin": ("rigging", "attach"),
    "rig_export": ("interchange", "save_rig save_rig_sets"),
    "rig": ("rigging", "Pose Joint Skeleton combine joint evaluate reset place orient interpolate "
            "sample swing reach Delta Morph capture morph pair skin SurfacePin sample_pin"),
    "sim": ("simulation", "Sphere Physics Emitter Particle particles Cloth ClothState cloth"),
    "garment_grain": ("weave", "Weave woven denim knit GrainSpace Grain Strain"),
    "garment_weave": ("weave", "weave add_load strain"),
    "garment_bind": ("garment", "Fabric Settings Weld Seam Status Report Particle Edge Bend Stitch State reset bind"),
    "garment": ("garment", "step solve surface bytes"),
    "garment_sleeve": ("garment", "Sleeve Pattern sleeve sew"),
    "garment_motion": ("garment-motion", "Motion key pose seek"),
    "garment_driver": ("garment-motion", "Driver Attachment attach pin drive intrusion driver_bytes"),
    "garment_contact": ("garment-motion", "Collider"),
    "garment_layers": ("garment-layers", "Filter ContactSettings Statistics Contacts configure resolve step drive contact_bytes"),
    "garment_detail": ("garment", "Space DetailPin Detail bind_detail restore drape unpose"),
    "body_binding": ("rigid", "bind_body"),
    "rigid": ("rigid", "Shape Body Plane Impact Config Pose State reset solve pose transform measure broken drain"),
    "rigid_links": ("joints", "Kind Anchor Joint Error"),
    "rigid_bonds": ("bonds", "Bond Load Break"),
    "ragdoll": ("joints", "Binding connect launch puppet"),
    "joint_export": ("joints", "save_joints"),
    "groom": ("groom", "Brush Stroke Style Dynamics Guide Knot State clear reset guide scatter solve point fibres"),
    "groom_motion": ("locks", "Root Motion attach pin key"),
    "groom_volume": ("locks", "Volume Status Report Driver"),
    "groom_drive": ("locks", "seek"),
    "groom_fibres": ("locks", "fibres bytes"),
    "scatter": ("scatter", "Prototype Plan Report place"),
    "ecology": ("ecology", "Layer Prototype Rule Zone Edit Placement Counts Patch Binding counts generate instantiate"),
    "chunks": ("chunks", "Layout Prototype origin build height capture save"),
    "species": ("species", "Form Stage Detail Profile Branch Leaf Counts Tree oak pine willow estimate socket grow season"),
    "foliage": ("foliage", "Tree grow"),
    "grass": ("grass", "Patch Blade Vertex Clump triangles grow material bloom"),
    "wind": ("wind", "Field Motion Vertex Binding Bundle sample motion point normal deform bind_bark bind_leaves bind_grass register save"),
    "fracture": ("fracture", "Piece Surface Block voronoi mesh"),
    "fracture_bonds": ("bonds", "bonds"),
    "rock": ("rock", "Profile Mask Info triangles build seat collider"),
    "soft": ("soft", "Config State bind solve center volume surface"),
    "solid_bind": ("solid", "Cell Cage Region Settings Status Report Element Particle Edge Binding State grid reset bind"),
    "solid": ("solid", "Target MotionKey Drive Strain strain step solve surface bytes"),
    "water": ("water", "Drop Barrier Pool State frequency solve height surface"),
    "water_spray": ("splash", "Splash SplashStatus SplashReport Droplet Whitewater clear"),
    "water_foam": ("splash", "splash coat splash_surface"),
    "liquid_setup": ("liquid", "Cup Limits Settings Key Seed Inlet Plan Parcel Status Report Layout State volume layout bytes clearance"),
    "liquid": ("liquid", "reset solve"),
    "liquid_surface": ("liquid", "Surface MeshReport surface"),
    "corridor": ("corridor", "Kind Knot Station Route Sample build query carve ribbon"),
    "biome": ("biome", "Band Layer Input Paint Atlas Tile Surface build name density sample save material local_uv"),
    "terrain": ("terrain", "Grid Relief Field Ground field_bytes tile_bytes build height_range sample tile"),
    "erosion": ("erosion", "Boundary Model Sample Report bytes solve"),
    "granular_setup": ("granular", "Material sand snow Limits Settings Pour Pad Key Plan Status Layout Report Cell State yield_grade layout pose packing"),
    "granular": ("granular", "reset solve field surface save"),
    "render": ("films", "Pass Render Shading"),
    "decal_types": ("decals", "Projector Paint Hit"),
    "decals": ("decals", "place picked project find remove"),
    "decal_bake": ("decal_delivery", "bake"),
    "decal_export": ("decal_delivery", "save"),
    "gloss_mips": ("gloss", "Report prepare"),
    "window": ("films", "Window valid_window"),
    "grade": ("grade", "Curve Grade develop"),
    "image": ("images", "save_rgb save_rgba save_linear"),
    "texture_io": ("images", "load_rgb load_hdr"),
    "inspect": ("films", "validate scout pick"),
    "qa": ("qa", "Settings Counts Reason Issue Finding State check format_frame format_summary "
           "print_frame print_summary"),
    "measure": ("films", "Timings measure median_ms pass_name print_timings"),
    "trig": ("films", "sin cos tan atan2 exp2 log2 pow"),
}

# Mention common search terms that don't occur in a function signature.
HINTS = {
    "film": "Call film(spec, draw) with a draw(s: Scene&, f: Frame) callback.",
    "sdf::surface": "Pass a distance function, e.g. sdf::surface(m, lo, hi, 96) { p => sdf::sphere(p, 0.5) }.",
    "directional": "Sunlight. Pass a direction toward the scene, angular radius in degrees and beam-normal irradiance.",
    "save_scene": "Export a scene to GLB, glTF or OBJ.",
    "save_animation": "Write sampled translation, rotation and scale tracks to a GLB or embedded glTF file.",
    "save_mesh": "Export a mesh to GLB, glTF or OBJ.",
    "load_scene": "Import a scene from GLB, glTF or OBJ.",
    "load_scene_at": "Sample glTF or GLB transforms, morph weights and skinned meshes by clip and time in seconds.",
    "load_mesh": "Import GLB, glTF or OBJ geometry as a single mesh in world coordinates.",
    "load_rgb": "Read PNG, JPG, JPEG or PPM into RGB bytes.",
    "load_hdr": "Read an HDR, RGBE or PFM file into linear RGB.",
    "save_rgba": "Write straight RGBA bytes to a PNG.",
    "save_rgb": "Write RGB bytes to PNG or PPM.",
    "save_linear": "Write linear RGB to OpenEXR or PFM.",
    "quad::build": "Build a 25-joint quadruped skeleton in its standing bind pose. "
                   "Start from a measured cat, dog or horse with planted paws or hooves.",
    "quad::PawProfile": "Choose feline or canine motion for a pawed rig. Auto infers the profile "
                         "from relative forefoot length. Hooves always use horse motion.",
    "quad::feline": "Check whether a shape uses feline gait and impact settings.",
    "quad::plant": "Place one quadruped foot at a world-space target and orientation. "
                   "Solve three fixed links with coupled elbow/carpus or stifle/hock limits.",
    "quad::plant_coupled": "Override the ankle coupling ratio for a single IK solve. "
                           "Ratios range from -2 to 2. Negative ratios require a negative min_ankle.",
    "gait::fit_coupling": "Fit a requested wrist or hock ratio to the limb's flexion and extension limits.",
    "gait::toe_edge": "Measure one rigid hoof in the bind pose to set the toe pivot for gallop breakover.",
    "gait::swing_leg": "Read the carpus or hock coupling for a foot during gallop recovery. "
                       "Pass its ratio to quad::plant_coupled after moving the body.",
    "poses::open": "Load a JSON pose sheet for a skeleton by joint name, or stop the film with the reason.",
    "poses::read": "Read a pose sheet from JSON text. The diagnostic names the pose and field.",
    "poses::apply": "Animate a biped from keyed poses at a time in seconds. Feet stay planted, hands reach points and "
                    "poses add to the current motion. Check residual for a goal out of reach.",
    "poses::apply_quad": "Animate a quadruped from keyed poses. Planted forelegs bow on straight wrists. Pass the gait's ankle ratios to layer over a walk or gallop.",
    "body::adult": "Start a humanoid biped from standing height in metres. The origin lies on the floor between the heels.",
    "character::load_affine": "Edit a skinned GLB or glTF with nonuniform, reflected or animated joint scales. "
                              "Pass character::rest_scales to sample and deform.",
    "character::world_matrices": "Compute joint transforms for attachments, including parent scale and shear, before inverse binds.",
    "character::bind_tangents": "Borrow a skin part's signed tangent frames before morphs and joint transforms.",
    "character::deform": "Pose an editable skin. Pass a final output slice for the authored tangents of a normal map.",
    "body::build": "Create a named biped skeleton from measurements. Replace the existing character rig only on success.",
    "body::walk": "Pick the steps of an adult walk for a biped's leg length. Edit any value before posing.",
    "body::pose": "Pose a walking biped at any second. The feet land on the heel and leave from the ball.",
    "stance::bind": "Find a skeleton inside a standing person or four-legged animal and skin every surface of the scene to it.",
    "stance::plan": "Choose a walk, trot or gallop that a bound model's legs can reach.",
    "feline::build": "Add muscles, ribs and a belly to the 25 bones of a cat, dog or horse. Call it before any move.",
    "feline::paw_rolls": "Measure the outline of each bound paw so it rolls from ball to toes at push-off. Assign to Walk.paws or Leap.paws.",
    "feline::stroll": "Work out a looping walk, trot or run for a cat, dog or horse from steps such as feline::walk, canine::trot or equine::gallop.",
    "feline::read_stride": "Steps of a real animal from a stride.json that ./goose-shot footage traced from a film. Pass them to feline::stroll.",
    "feline::paced": "Steps for a shape from measured bone angles, with stride and height fitted to its legs.",
    "canine::gallop": "Steps of a galloping dog, measured on six retrievers. Pass them to feline::stroll.",
    "equine::gallop": "Steps of a galloping horse, traced from photographs. Pass them to feline::stroll.",
    "feline::run": "Steps of a run for this cat's size, with legs and a back traced from photographs. Pass them to feline::stroll.",
    "feline::spring": "Work out a cat's leap onto a shelf from a height in metres. It returns the shelf's edge and the times of take-off and landing.",
    "feline::play": "Pose a cat at any second of a finished move, in any order.",
    "body::reach": "Two-bone inverse kinematics (IK) with a pole and bend limits. Lock a foot or reach with a hand. "
                   "Pin the world orientation and check residual distance for unreachable goals.",
    "body::sample": "Seek a joint motor from rest at the first key. See rig/catch for muscle effort, velocity and torque "
                    "after an impact under load. The 240 Hz solve splits steps at keys, impulses and the requested time.",
    "weights::StrideFit": "Set bend widths, rigid foot height and trunk support. For flat forepaws, tune fore_ankle and fore_ball separately.",
    "weights::quadruped": "Generate automatic skin weights for a cat, dog, horse or custom quadruped. "
                          "Keep paws or hooves planted, smooth the torso, select joints and correct seam copies.",
    "weights::biped": "Generate automatic skin weights for a measured biped from rest positions. "
                      "Limit a garment to selected joints, correct seam copies together and inspect distant vertices.",
    "rig::attach": "Add a skinned mesh to existing logical joint nodes. Supply the rest mesh in model space, skin weights "
                   "and nodes in skeleton order starting at first_joint, with bind * delta locals. Failure preserves the scene.",
    "marks::stamp": "Record a timed footprint or wet patch on a receiver.",
    "marks::stroke": "Space a skid mark along a sliding contact path.",
    "foliage::grow": "Generate wind-blown branches and leaves as two reusable meshes.",
    "fracture::voronoi": "Split a block of material into convex shards with matching cut faces.",
    "soft::bind": "Prepare a closed mesh for soft body simulation.",
    "groom::fibres": "Build a triangle mesh for hair or fur from styled guides.",
}

DECL = re.compile(r"^(?:root |inline )?(fn|enum|struct) ([\w:]+)", re.M)
DELIMITER = re.compile(r"[(){}]")


def signature(code, decl):
    # A default argument may itself contain a struct literal. Only an outer
    # brace starts the function body. Keep entire structs and enum payloads.
    depth = 0
    for token in DELIMITER.finditer(code, decl.end()):
        if token[0] == "{" and depth == 0 and decl[1] == "fn":
            return " ".join(code[decl.start():token.start()].split())
        depth += 1 if token[0] in "({" else -1
        if depth == 0 and token[0] == "}":
            lines = code[decl.start():token.end()].splitlines()
            return "\n".join(line.rstrip() for line in lines if line.strip())
    raise ValueError(f"Unfinished declaration for {decl[2]}")


# Match calls, generic calls, struct literals and enum selections. A usage
# illustrates a name, not necessarily this overload. Keep one per source kind.
USE = re.compile(r"\b(?:\w+::)*\w+(?=(?:<[\w:]+>)?\s*(?:[({]|\.[A-Z]))")
NON_CODE = re.compile(r'"(?:\\.|[^"\\])*"|//.*')


def usages():
    found = {}
    for kind, folder in (("example", "examples"), ("study", "studies"),
                         ("guide", "docs"), ("test", "tests")):
        files = sorted((ROOT / folder).rglob("*.goose"))
        if kind == "guide":
            files += [ROOT / "README.md", *sorted((ROOT / folder).rglob("*.md"))]
        for path in files:
            markdown = path.suffix == ".md"
            active = not markdown
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                if markdown and line.startswith("```"):
                    active = line.strip() == "```goose"
                    continue
                if not active:
                    continue
                code = NON_CODE.sub("", line)
                for token in USE.finditer(code):
                    name = token[0]
                    if re.search(r"\b(?:fn|enum|struct)\s+$", code[:token.start()]):
                        continue
                    refs = found.setdefault(name, {})
                    if kind in refs or (kind == "test" and refs):
                        continue
                    refs[kind] = dict(kind=kind, path=str(path.relative_to(ROOT)), line=number,
                                      code=line.strip())
    return found


def catalog():
    references = usages()
    for module, (guide, names) in MODULES.items():
        source = f"src/{module}.goose"
        raw = (ROOT / source).read_text(encoding="utf-8")
        lines = raw.splitlines()
        code = re.sub(r"//[^\n]*", "", raw)
        namespace = re.search(r"^namespace (\w+);", code, re.M)
        prefix = namespace[1] if namespace else ""
        wanted = set(names.split())
        found = set()
        for decl in DECL.finditer(code):
            if decl[2] not in wanted:
                continue
            found.add(decl[2])
            name = f"{prefix}::{decl[2]}" if prefix else decl[2]
            row = code.count("\n", 0, decl.start())
            start = row
            while start and lines[start - 1].startswith("//"):
                start -= 1
            notes = " ".join(line[2:].strip() for line in lines[start:row])
            page = "textures" if name in ("PatternKind", "Pattern", "Texture") else guide
            if name in ("add_mesh", "add_material", "instance"):
                page = "modeling"
            refs = references.get(name, {})
            first = refs.get("example")
            example = f"{first['path']}:{first['line']}" if first else None
            yield dict(name=name, kind=decl[1], module=module, namespace=prefix,
                       signature=signature(code, decl), source=source,
                       line=row + 1, guide=f"docs/{page}.md", example=example,
                       usages=list(refs.values()),
                       description=HINTS.get(name, notes))
        if wanted - found:
            raise ValueError(f"Missing declarations in {source}: {', '.join(sorted(wanted - found))}")


def words(text):
    return re.findall(r"[a-z0-9]+", text.lower())


def search(entries, query):
    if not query:
        return entries
    terms = words(query)
    scope = re.match(r"(\w+)::", query.lower())
    matches = []
    for item in entries:
        if scope and scope[1] != item["namespace"]:
            continue
        name = item["name"]
        text = " ".join((name, item["signature"], item["module"], item["description"])).lower()
        if all(term in text or term == Path(item["guide"]).stem for term in terms):
            matches.append(item)

    # Exact spellings distinguish e.g. sim::Cloth (type) and sim::cloth (builder).
    def rank(item):
        name = item["name"]
        short = name.split("::")[-1]
        return (name != query, short != query, words(name) != terms, words(short) != terms,
                not all(term in name.lower() for term in terms), words(item["module"]) != terms)

    return sorted(matches, key=rank)


def main():
    parser = argparse.ArgumentParser(prog="goose-shot catalog", description=__doc__)
    parser.add_argument("query", nargs="*", help="words in a name, module, declaration or description")
    parser.add_argument("--kind", choices=["fn", "struct", "enum"], help="filter by declaration kind")
    parser.add_argument("--json", action="store_true", help="print all matching declarations as JSON")
    parser.add_argument("--limit", type=int, help="limit results (default 10 for text searches)")
    args = parser.parse_args()
    if args.limit is not None and args.limit < 1:
        parser.error("--limit must be positive")
    query = " ".join(args.query).strip()
    if query and not words(query):
        parser.error("search for a name or keyword")
    try:
        entries = [e for e in catalog() if not args.kind or e["kind"] == args.kind]
    except (OSError, ValueError) as error:
        parser.error(str(error))

    if not query and not args.json and not args.limit:
        print("Goose Shot film API    Try ./goose-shot catalog area_light\n")
        for module in MODULES:
            names = dict.fromkeys(e["name"] for e in entries if e["module"] == module)
            if names:
                print(textwrap.fill("  ".join(names), width=96, initial_indent=f"{module:<15}",
                                    subsequent_indent=" " * 15))
        return
    results = search(entries, query)
    if args.json:
        print(json.dumps(results[:args.limit], indent=2))
        return
    if not results:
        print("No matching declarations. Run ./goose-shot catalog to browse the modules.")
        return
    limit = args.limit or 10
    for item in results[:limit]:
        print(f"{item['name']}    {item['source']}:{item['line']}    {item['guide']}")
        print(textwrap.indent(item["signature"], "  "))
        if item["description"]:
            print(textwrap.fill(item["description"], width=96, initial_indent="  ", subsequent_indent="  "))
        for ref in item["usages"]:
            print(f"  {ref['kind'].capitalize()} in {ref['path']}:{ref['line']}")
        print()
    if len(results) > limit:
        print(f"Showing {limit} of {len(results)} matches. Use --limit {len(results)} to see all.")


if __name__ == "__main__":
    main()
