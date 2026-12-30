# Read film settings and diagnostics as JSON

Use the same film executable for schema discovery, parameter edits and
validation. `--json` can appear anywhere in the command. These queries
write one JSON object to stdout on success. A Goose compiler diagnostic
or film validation failure goes to stderr and preserves the exit status.

## Discover the controls

```sh
./goose-shot celadon --params --json --set glaze=0.16
```

The version 1 response has `type: "params"`, the film's `title` and a
`params` array in declaration order. An empty array means the film has
no controls. Each control has inclusive numeric bounds. The authored
`default` stays fixed when `--set` changes the effective `value`.
For example, the glaze entry in this response is

```json
{"name":"glaze","min":0.05,"max":0.8,"default":0.215,"value":0.16}
```

`--info` already returns JSON. Use `--info --json` to request the same
effective settings with structured errors. Neither query draws a pose.
Run lint to check that the film can build its scene.

## Validate selected poses

```sh
./goose-shot orbit --lint --json --at f0,0.5s,40 --shutter 180
```

```json
{"version":1,"type":"lint","ok":true,"frames":3,"first":0,"last":40,"samples_per_frame":4,"selection":[0,12,40]}
```

`frames` counts the checked poses. `first` and `last` are inclusive frame
numbers. Only `--at` adds `selection`, with times resolved to frame numbers.
Without `--at` or `--range`, lint checks the entire film. It checks every
shutter sample and prints the report only after the final check succeeds.
`--quiet` keeps the JSON report. Run rendering, export, picking and scouting
as separate commands.

## Repair an error

```sh
./goose-shot celadon --params --json --set glaze=4
```

This command exits 2 and writes the following record to stderr.

```json
{"version":1,"type":"error","code":"out_of_range","message":"expected a finite number in the supported range","option":"--set","value":"glaze=4","parameter":"glaze","min":0.05,"max":0.8}
```

Read `code` to decide what to fix. Use `message` for display. Other fields
depend on the failure.

| Code | Fields and recovery |
| --- | --- |
| `invalid_number`, `invalid_integer`, `out_of_range` | Read `option`, the supplied argument string in `value`, and the inclusive `min` and `max`. A `--set` assignment also provides `parameter`. |
| `invalid_time` | Seconds must be at least `min` and less than `max_exclusive`. |
| `unknown_parameter`, `malformed_parameter` | Check the name against `--params --json`. A lookup in the film itself reports `parameter` and `frame` where available. |
| `invalid_parameter`, `duplicate_parameter` | Fix the film declaration. Names must be unique and nonempty. Bounds and defaults must be finite, and the default must lie within the bounds. |
| `input_error` | Check the supplied path or map assignment in `value`. |
| `invalid_pose` | Inspect the zero-based `frame`. When several shutter samples are used, `sample` is one-based and `samples` is the count. |
| `compile` | Inspect `diagnostics` for Goose's own records, including severity, file, line, column, message, byte offsets and notes when available. |

For other errors, use the supplied `option` and `value` when present.
Additional fields and codes may appear. CLI and scene validation errors
exit 2. Goose compilation failures and missing parameter lookups in
the authored draw function normally exit 1. Omit `--json` for text errors.

The launcher asks the pinned Goose compiler for its native JSON diagnostics.
The standalone executable handles parameter, option and pose reports itself.
Setup failures, external tools, explicit user prints and arbitrary Goose
runtime traps can still produce plain text.
