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

Pass the exact bytes you read to `importer::dependency` before decoding
or reusing a buffer. Resolve model-relative URIs first and use the same
project-relative path in both calls. For example, the
[PLY reader](../readers/ply.goose) calls
`importer::dependency(log,paint,bytes[..])` immediately after
`read_file(paint,bytes)` succeeds.

With a quiet file export, `--input-deps` emits a version 1 JSON object.
The `files` array lists paths in read order. The corresponding entries
in `observed` give the byte count, CRC-32 and Adler-32 of each buffer.
These checksums detect edits during a build. The builder checks them
against the same data it hashes with SHA-256 for the receipt. Keep
diagnostics on stderr in this mode.

The earlier `importer::dependency(log,path)` reports a path with a
`null` observation. For a newly discovered path, a manifest build
discards the first export, takes a snapshot and repeats that output.
Use the three-argument form to avoid the extra run and verify the
actual contents read. The two-argument form can only check the file
before and after the repeated command.

A custom input in an [asset manifest](assets.md) accepts
`"reader_options": {"units":"cm","color-file":"palette/red.txt"}` and
`"require_input": ["positions","triangles"]` on the asset. The builder
collects the reported paths automatically, verifies their contents on
subsequent runs and retries a changed source even if it dropped a former
dependency. The [external project test](../tests/importers.py) changes a
color file, checks that the GLB changes and verifies that a failed read
preserves the last good export.
