# Add a Goose model reader

The [ASCII PLY example](../readers/ply.goose) is a standalone module. Its
[film](../examples/game/ply.goose) imports it at build time. Copy the
module into your own project and adjust the two package paths to use
your checkout. The renderer and its built-in GLB, glTF and OBJ readers
need no edits.

```sh
./goose-shot examples/game/ply.goose --readers
./goose-shot examples/game/ply.goose --input readers/triangle.ply --fit --qa --qa-strict
./goose-shot examples/game/ply.goose --input readers/triangle.ply --fit \
  --require-input triangles --reader-option units=m --export build/triangle.glb
```

The [sample](../readers/triangle.ply) has three XYZ vertices and one
counterclockwise triangle. This deliberately small reader accepts ASCII
PLY 1.0, float x, y and z, then a face list of unsigned-byte length and
integer vertex indices. A face must contain three valid indices. It
generates smooth normals. It rejects binary PLY, other properties,
degenerate triangles and extra records. `units` accepts `m` (the default)
and `cm`. The optional `color-file` names a file containing three linear
RGB values in [0,1] separated by spaces. The mesh-only API skips color.

## Load a scene or mesh

```goose
import shot from "../src";
import ply from "../readers";

fn main() {
    var scene = Scene {};
    var mesh = Mesh {};
    var log = importer::Result {};
    let path = "readers/triangle.ply";
    let settings = importer::Settings { require:["positions"],options:["units=m"] };
    if !importer::load_scene(scene,path,ply::readers,log,settings,ply::read) {
        print(log.error); return;
    }
    if !importer::load_mesh(mesh,path,ply::readers,log,ply::read) {
        print(log.error); return;
    }
    print(scene.instances.len," instance, ",mesh.faces.len," face");
}
```

Both functions return a boolean. On failure `log.error` contains the
source path, reader and diagnostic, with a record number when available.
The previous model stays in place. A successful scene load replaces the
model while keeping the film's camera and lighting. The mesh API applies
all instance transforms, including the inverse transpose for normals.
Both functions also dispatch the standard model extensions.

## Register a format

1. Declare an array of `importer::Reader` values. Each specifies a
   `name`, one to eight lowercase `suffixes` including the dot, and
   optional lists of supported `features` and `options` (up to 16 each).
   Use letters, digits, hyphens and underscores for tags. The registry
   rejects duplicate names and suffixes, including reserved built-ins.
   File matching ignores ASCII case.
2. Implement a callback with the signature
   `fn read(model: Scene&, file: const importer::File&, log: importer::Result&) -> const u8[:]`.
   Return an empty string on success or a diagnostic on failure. For
   several formats, dispatch by `file.reader` to individual functions.
   Use `file.path`, the borrowed `file.bytes` and
   `importer::option(file,key,fallback)`. Update `log.line` while parsing.
   Construct the model in the supplied scratch scene. The loader
   validates geometry, material references, textures and hierarchy
   before committing to the destination. For a hierarchy built with
   `add_node`, the loader composes the local poses into world transforms
   once, before fitting, rendering or flattening. A new shear that cannot
   fit an instance transform fails the import. `file.geometry_only` allows a
   reader to skip external material files on mesh-only requests.
3. Register the table and callback in the film's entry point with
   `film(spec,readers,draw,read)`. The callback is specialized by the
   Goose compiler. `--readers` prints the declared formats as JSON.
   `--require-input TAG` rejects a missing capability before parsing.
   `--reader-option KEY=VALUE` accepts a single value per declared key.
   A custom input supplies one static model. The film decodes it once
   before the frame and shutter loops. Animation clip selection remains
   available for the built-in glTF reader.

## Track related files

For each external image, buffer or other data file that the reader uses,
call `importer::dependency(log,path)` with its path relative to the project
working directory. Resolve any model-relative URIs first. The reader
should report the actual path passed to `read_file`. With a quiet file
export, `--input-deps` emits a version 1 JSON object with a `files` list.
Keep diagnostic output on stderr in this mode.

A custom input in an [asset manifest](assets.md) accepts
`"reader_options": {"units":"cm","color-file":"palette/red.txt"}` and
`"require_input": ["positions","triangles"]` on the asset. The builder
collects the reported paths automatically, verifies their contents on
subsequent runs and retries a changed source even if it dropped a former
dependency. The [external project test](../tests/importers.py) changes a
color file, checks that the GLB changes and verifies that a failed read
preserves the last good export.
