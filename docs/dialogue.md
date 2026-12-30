# Drive a face from dialogue cues

[Dialogue](../examples/rig/dialogue.goose) uses a short
[synthetic cue file](../examples/rig/dialogue.cues) to animate a toy's
mouth. A separate blink closes the eyes during a pause. Run the example
from the repository root.

```sh
./goose-shot examples/rig/dialogue.goose --at f10 --still build/vowel.png --size 480x400 --spp 24
./goose-shot examples/rig/dialogue.goose --at f21 --still build/pause.png --size 480x400 --spp 24
```

## Cue format

Each nonempty line gives the start and end in seconds, a cue name and an
optional strength in the range 0 to 1. The default strength is 1. Separate
fields with whitespace. A `#` starts a comment. Names are case sensitive
and can contain up to 96 bytes. Prefix an optional cue with `?` so a
character without a corresponding rule plays a rest shape.

```text
0.00  0.20  M
0.20  0.50  A    0.8
0.50  0.90  SIL
0.90  1.15  ?O
```

Supply cues in chronological order with nonnegative starts, positive
durations and no overlaps. Gaps are pauses. Smooth transitions can overlap.
Use `viseme::load(track,path)` for a file or `viseme::parse(track,text)`
for a string. Both return a diagnostic with an empty message on success.
Syntax errors and unmapped required cues identify the one-based line and
byte column. A file error or a rule unused by this take has no source
location. Failed loads and bindings preserve the previous result.

## Adapt one line to different characters

Each character binds the same cue track to its own ordered list of morph
target names. The sampled weight array follows that list. A rule contains
the cue, optional target name, gain and signed jaw angle in radians. A rule
with no target and zero angle, such as `SIL`, returns the face to rest.
For several targets per cue, add one rule per target. Specify at most one
nonzero jaw angle per cue.

```goose
import shot from "../src";

fn main() {
    var track = viseme::Track {};
    assert(viseme::parse(track,"0 0.2 M\n0.2 0.5 A 0.8").message.len == 0);
    var face = viseme::Performance {};
    let rules = [viseme::Rule { "M","press" },viseme::Rule { "A","open",1,0.3 }];
    let result = viseme::bind(face,track,rules,["press","open","blink"]);
    assert(result.message.len == 0);
    var weights: f32[3] = [0,0,0.5];
    let jaw,err = viseme::sample(weights,face,0.35);
    assert(err.len == 0 && abs(jaw-0.24) < 1e-5);
    assert(weights[1] == 0.8 && weights[2] == 0.5);

    var second = viseme::Performance {};
    let alternate = [viseme::Rule { "M","seal" },viseme::Rule { "A","wide",0.6 }];
    assert(viseme::bind(second,track,alternate,["wide","seal"]).message.len == 0);
    var other: f32[2] = [0,0];
    let angle,problem = viseme::sample(other,second,0.35);
    assert(problem.len == 0 && angle == 0 && abs(other[0]-0.48) < 1e-5);
}
```

Use the values in `rig::Morph` records with `rig::morph` or `rig::skin`.
Every sample replaces the mapped controls and leaves unrelated weights
alone. A new silent take clears all targets named in its rules. The
optional `viseme::drive(skeleton,joint,axis,weights,performance,time)`
also replaces the jaw's local rotation and evaluates the skeleton. Use
`sample` to compose the returned angle with another jaw pose yourself.

## Tune the performance

The optional final argument to `sample` and `drive` is a `viseme::Timing`.
All values are in seconds. A positive `lead` advances the mouth. Each cue
smoothly rises over `transition` seconds before its start and falls over
`release` seconds after its end. Overlapping envelopes share a maximum
combined influence of one, then each cue's strength and target gains apply.
For hard cuts use zero for both durations. Those intervals include the
start and exclude the end. Sampling searches the original timeline on
every call, so playing backwards or jumping into a line gives the same
weights as playing forward.

## Check game playback

The [export fixture](../tests/viseme.goose) builds a face with named
`press`, `open`, `purse` and `blink` morph targets. It samples the same
synthetic line at 60 Hz with default timing, appends the weights in target
order for each frame and calls `save_morphs`. The [Godot check](../tests/engine/viseme.gd)
plays the exported GLB and compares all four controls at nine times,
including cue transitions and the blink during silence. Run it in a small
Godot 4 project so the runtime creates editable mesh instances.

```sh
scripts/build tests/viseme.goose
build/viseme --allow-files . --
mkdir -p build/viseme-godot
printf 'config_version=5\n' > build/viseme-godot/project.godot
godot --headless --path build/viseme-godot --script "$PWD/tests/engine/viseme.gd" -- "$PWD/build/dialogue.glb"
```
