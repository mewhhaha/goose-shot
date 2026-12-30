# Check framing and motion

Run `--qa` before rendering a sequence. It builds and validates the selected poses, projects the geometry and writes JSON Lines to standard output. It skips pixel sampling, shading and image output.

```sh
./goose-shot orbit --qa
./goose-shot orbit --qa --range 0:23 --size 640x360 --qa-object 0 --qa-margin 24 --qa-jump 15 --qa-strict
./goose-shot orbit --qa --at f12 --size 640x360 --qa-object 1 --qa-margin 128
```

The second command checks the hoop for one second. The last checks the pearl at frame 12. Its nearest edge is about 123 pixels from the frame boundary, so the 128-pixel margin produces an `edge` finding.

## Choose a subject and tolerance

| Control | Effect |
| --- | --- |
| `--range A:B` or `--at fN` | Check an inclusive range or one pose. The default covers the whole film. The first selected pose starts a new motion history. |
| `--size WxH` | Measure at the intended output resolution and aspect ratio. |
| `--qa-object ID` | Follow one zero-based instance slot, including backgrounds. An absent slot produces an `offscreen` finding with reason `missing` on every affected frame. Find IDs with `--scout` or `--pick X,Y` in a separate run. |
| `--qa-name NAME` | Resolve one named object or absolute path on every pose, even when its slot changes. |
| `--qa-all` | Include floors and backdrops. Choose at most one of `--qa-all`, `--qa-name` and `--qa-object`. |
| `--qa-margin PX` | Set a safe inset on all four sides. Zero allows framing up to the image boundary. The inset must leave a nonempty image. |
| `--qa-jump PX` | Set the maximum center displacement in pixels per frame. The default is 15% of the shorter image dimension. Zero disables jump checks. |
| `--qa-strict` | Return exit code 3 after writing the summary if any issues occurred. Otherwise findings are advisory. |

By default, QA skips likely backgrounds. When a slot first appears, the object must reach at least the camera's aim depth and span both opposite edges along one axis by more than 1.5 times the image dimension. This classification stays fixed while the slot exists. A camera push toward a previously framed subject can still trigger a warning. Use `--qa-object` for a close-up that fills the opening frame.

For slot-based checks, keep instance order stable across poses. A slot identifies the same subject even when you rebuild its mesh. For particles, crowds or deliberate entrances, focus on one stable subject. Check each side of an intentional cut in its own range.

## Follow a named subject

```sh
./goose-shot rig/postmark --draft --at f30 --scout --json
./goose-shot rig/postmark --draft --at f30 --pick 141,187 --json
./goose-shot rig/postmark --draft --at f30 --qa --qa-name Paper --qa-strict
```

With the letter present, slot 51 in this example is Paper. Add `--set mail=0` and that slot becomes a finger. The named QA command reports `missing` and exits 3 in strict mode. Use the same subject across poses to catch motion even when an insertion changes its slot.

JSON scout records, pick hits and QA findings on present objects include `object_name`, `object_path` and `material_name` alongside the numeric IDs. An anonymous label is null. Scout also reports the instance's `world_origin` in scene units. A QA frame with an explicit selector includes `selection`, with the resolved slot and labels even on a clean pose.

Names are case-sensitive. Use the full path for a name that looks like a command-line option. Like [object mattes](layers.md), an unnamed primitive inherits its nearest named ancestor. A name starting with `/` selects an absolute path of named nodes. Copy the path from scout. A slash inside a node name becomes `~1` and a tilde becomes `~0`. Use a path to disambiguate identical names under different parents. If several instances still share the path, QA reports `ambiguous` instead of silently choosing one. Missing or ambiguous named matches have a null object number. Use unique names for individually tracked parts.

## Read the report

Each `qa_frame` record contains the frame number, `previous_frame` (initially `null`), image dimensions, `near_plane` in scene units, `margin_px`, `jump_px`, counts and a `findings` array. Each finding names the `object` and `kind`.

| Kind | Measurements and interpretation |
| --- | --- |
| `near` | The minimum axial vertex depth `min_depth` is below `near_plane`. Both values use scene units. Negative depth is behind the camera. |
| `offscreen` | The reason is `outside` for geometry missing the frame, `behind` for geometry entirely behind the near plane, `missing` for an absent subject, `ambiguous` for multiple name or path matches, `hidden` for a selected camera-invisible object or `nonfinite` for projection overflow. |
| `edge` | The nearest signed distance `clearance_px` to an image edge falls below the requested inset. A negative value means part of the subject lies outside the image. |
| `jump` | The center of the projected vertex bounds moved `distance_px` pixels since the previous pose. Its average speed `px_per_frame` exceeded the limit. Camera motion and deformation can also move this center. |
| `visibility` | The projected subject entered or left the frame. The Boolean `visible` gives the new state. This includes adding or removing a visible slot. |

Bounds and visibility use only vertices referenced by the object's faces. Other points in a shared vertex buffer have no effect.

A fully clipped object can produce both `near` and `offscreen`. Edge checks require a visible subject clear of the near plane. Jump checks require both poses to satisfy that condition. QA uses pinhole projection at the nominal frame time. If bounds overlap the viewport but every vertex is outside, it checks triangle intersections after near clipping. Other objects can still occlude the subject. Subpixel coverage, lens blur and shutter motion require a rendered preview.

The final `qa_summary` adds the per-frame counts. `checked` counts object checks, including visible slots that disappear. `ignored` counts skipped backgrounds and [camera-invisible objects](films.md#shape-light-with-a-hidden-card). Use `--qa-object` or `--qa-name` to inspect a hidden card. `issues` counts individual findings, so one object can contribute several. The category counts are `near`, `offscreen`, `edge`, `jumps` and `visibility`.

```json
{"type":"qa_summary","frames":24,"checked":24,"ignored":0,"issues":0,"near":0,"offscreen":0,"edge":0,"jumps":0,"visibility":0}
```

## From Goose

Keep one `qa::State` per shot. Inside a loop over validated scenes, call the following with the current scene `s` and frame number `number`.

```goose
let cam = view(s.camera,640,360);
qa::check(state,s,cam,number,qa::Settings { object: 0, margin_px: 24, jump_px: 15 });
qa::print_frame(state);
```

Initialize with `var state = qa::State {};` before the loop and call `qa::print_summary(state);` afterward. The latest findings are in `state.findings`. Inspect `state.current` for this pose or `state.total.issues` for the whole run. Skipping forward divides displacement by the actual frame gap. Changing dimensions or subject selection, repeating a frame or seeking backward clears motion history and preserves totals.
