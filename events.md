# Gameplay events on an animation

Use one clock for the exported pose keys and the matching gameplay cues.
An integer tick can represent a frame, a millisecond or a smaller unit.
The clock rate is in ticks per second. Keep an unwrapped tick counter for
gameplay, even if the engine wraps the visible animation time each cycle.

```goose
import shot from "../src";

fn main() {
    // Source frames 60 through 120 form a one-second loop at 60 fps.
    let markers = [events::Marker { 60,"left" },
                   events::Marker { 90,"right" },
                   events::Marker { 74,"hit",75,"steel" }];
    let range = events::Range { 60,120,60,true };
    var walk = events::Clip {};
    assert(events::bake(walk,"walk",markers,range).len == 0);
    assert(events::seconds(walk,90) == 0.5);
    assert(events::save(walk,"build/walk.events.json").len == 0);

    // Advance past an entire one-frame window. Both edges are delivered.
    var changes: events::Signal[>..] = [];
    assert(events::poll(changes,walk,13,16).len == 0);
    var hitbox = false;
    for change in changes {
        let marker .= walk.markers[change.marker];
        if marker.name == "hit" { hitbox = change.kind == events::Kind.Begin; }
    }
    assert(changes.len == 2 && !hitbox);
    assert(events::active(walk,2,14));
}
```

## Match the animation clock

Use `Range { first, last, ticks_per_second, looping }` with the same first
and last source ticks as the exported pose samples. The animation lasts
`(last - first) / ticks_per_second` seconds. Pass each source tick through
`events::seconds` to build the time array for `save_animation`. Gaps between
samples are preserved. To double the speed, double the tick rate for both
the poses and events. Use a finer time unit for fractional frame rates.
At 24000/1001 fps use 1001 ticks per frame and 24000 ticks per second.

A marker uses an absolute source tick and a nonempty UTF-8 name up to 96
bytes. Optional arguments are an exclusive end tick and a UTF-8 payload
up to 256 bytes. Omit the end or set it to `-1` for a point. Intervals
must have positive length. The bake copies retained markers in author
order, clips intersecting intervals and rebases ticks to zero. A failed
bake leaves the previous clip intact.

For a looping clip the first and last pose should match. Put a seam event
on the first tick. Points on the last tick are omitted to avoid duplicates.
A one-shot clip keeps points at both ends. An interval can close at the
last tick in either mode. Split an interval spanning the seam into two.

## Advance or scrub

- Call `poll(changes,clip,previous,through)` once per forward update. It
  replaces the output with crossings in `(previous, through]`. Start with
  `previous = -1` to include events at zero. Use absolute elapsed time and
  round down once, so rounding individual update deltas cannot accumulate.
- At a shared tick, ends precede points and points precede starts. Events
  of the same kind preserve author order. At a loop seam the prior cycle's
  endings arrive first. Signals include the unwrapped tick, zero-based
  cycle, marker index and kind. Multiple cycles can cross in one update.
- The default budget allows 65,536 crossings per call. The optional last
  argument can raise this to 1,048,576. On overflow the result is empty.
  Retry in smaller ranges before advancing the game clock.
- For preview or seeking, `active(clip,marker_index,tick)` examines an
  interval or exact point without dispatching effects. To resume, set
  the game clock to the scrub position. Reverse playback uses inspection.

## Companion format and engine check

`events::save` writes a version 1 JSON file atomically. `events::encode`
builds the same bytes in memory. Associate one file with each named clip.
Pass `clip.name[..]` as the fifth argument to `save_animation` to store the
same name on the glTF animation. Select that animation by name in the
engine and check the duration before polling.
The top level has `version`, `clip`, `ticks_per_second`, `source_start`,
`duration` in ticks, `loop`, `markers` and `edges`. Marker entries contain
`tick`, `end`, `name` and `payload`. Edges are already in playback order,
with local `tick`, zero-based `marker` and `kind` of `end`, `point` or
`begin`. Tick counters are limited to 2^53 − 1 for JSON interoperability.

The [Goose fixture](../tests/events.goose) builds an animated pair of shoes
and its companion file. The [Godot example](../tests/engine/events.gd)
plays five cycles at 15 and 144 updates per second. It seeks the actual GLB
to each footstep to check ground contact and counts hitbox transitions.

```sh
scripts/build tests/events.goose
build/events --allow-files . --
godot --headless --script tests/engine/events.gd -- "$PWD/build/walk.glb" "$PWD/build/walk.events.json"
```
