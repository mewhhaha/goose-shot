# Goose Shot 0.3.0 for agents

[Read the skill](../skills/goose-shot/SKILL.md) · [Connect an MCP client](mcp.md) · [Try the interactive check](https://mewhhaha.github.io/goose-shot/agents.html) · [Browse game features](game_features.md)

The launcher includes 58 films and 19 searchable recipes. For a character
brief, use `./goose-shot recipes pose-biped --json` to compare two sets
of leg lengths and reload a walk. Run `./goose-shot catalog weights::biped`
to [fit starter skin weights](body_weights.md) to a rest mesh.
Try `./goose-shot recipes catch-impact --json`
to verify muscle effort, a dip after contact and recovery.
[Adjust the Postmark rig](https://mewhhaha.github.io/goose-shot/postmark.html)
in a browser or [read about the character tools](game_features.md#character-animation-in-030).

For four legs, use `./goose-shot recipes animate-quadruped --json`.
The [Footfall workflow](footfall.md) frames the cat, exports the horse
and checks a dog's response to an impulse. Apply
[`weights::quadruped`](quad_weights.md) to a fitted rest mesh.

To choreograph a character, write [key poses in JSON](poses.md) and check
the result with [`motion`](motion.md). Both work with bipeds and
quadrupeds.

To start from a concept picture, ask an image maker for eight views and
[carve them into a textured model](carve.md) with `carve` or `shot_carve`.
Then [`bind`](bind.md) finds a skeleton inside the model and exports a walk.
It works on any standing person or four-legged animal. A cat also
[runs and leaps onto a shelf](feline.md).

To copy how an animal moves, cut one stride out of a video with
[`footage`](footage.md), mark the joints you see in its frames and pass the
stride to `bind`. `beside` then measures how far each leg bone is from the
film. Dogs and horses already walk, trot and gallop [as measured on real
ones](gaits.md).

For a scene, the [Headland library](library.md) shows how to build
reusable props from seedable Goose functions.

[![An enamel storm lantern, a stone cairn and three succulents in the Headland scene](library/headland.png)](../examples/library/headland.goose)

## Try a check with a known failure

Run [setup](../README.md#first-frame) in a trusted checkout, or unpack the
offline authoring kit. Use the launcher from that directory.

```sh
./goose-shot --version
./goose-shot probe --strict --json
./goose-shot recipes raise hand --json
./goose-shot rig/postmark --params --json
./goose-shot visibility rig/postmark --draft --object PalmR --at f0,f60 --min-rise-px 100
```

Postmark's right palm rises about 136 pixels in this draft. Repeat with
the wave explicitly disabled.

```sh
./goose-shot visibility rig/postmark --draft --object PalmR --at f0,f60 --min-rise-px 100 --set wave=0
```

The second check deliberately exits 3. Look at `motion`, the frame
findings and the saved review images under `out`. A change in the camera
can also shift a visible centroid. For a boot planted on the floor, use
the world-space [contact plan](../examples/rig/plant.contacts.json).

## Changes since 0.1.0

The [character tools](game_features.md#character-animation-in-030)
cover the new body, skinning, action and impact workflows in 0.3.0.
Version 0.3.0 also adds these agent tools:

- [`sandbox`](sandbox.md) and `shot_sandbox` compile and run untrusted
  films as WebAssembly without access to the project or network.
- [Pose sheets](poses.md) animate a skeleton from JSON key poses that a
  film reads at run time.
- [`motion`](motion.md) and `shot_motion` find snaps, sliding feet and
  loop seams in a film or GLB.

The table below lists the workflows introduced in 0.2.0.

| Workflow | Issue | Pull request |
| --- | ---: | ---: |
| [Check the host, compilers and missing inputs](probe.md) | [#204](https://github.com/mewhhaha/goose-shot/issues/204) | [#214](https://github.com/mewhhaha/goose-shot/pull/214) |
| [Validate the entire command before reporting settings](films.md#check-settings-before-rendering) | [#200](https://github.com/mewhhaha/goose-shot/issues/200) | [#215](https://github.com/mewhhaha/goose-shot/pull/215) |
| [Read control schemas and repair JSON diagnostics](diagnostics.md) | [#203](https://github.com/mewhhaha/goose-shot/issues/203) | [#223](https://github.com/mewhhaha/goose-shot/pull/223) |
| [Isolate simultaneous builds and copy runtime inputs](films.md#isolate-concurrent-builds) | [#205](https://github.com/mewhhaha/goose-shot/issues/205) | [#220](https://github.com/mewhhaha/goose-shot/pull/220) |
| [Find a task, its commands and expected results](recipes.md) | [#212](https://github.com/mewhhaha/goose-shot/issues/212) | [#231](https://github.com/mewhhaha/goose-shot/pull/231) |
| [Combine seeded cairns, lanterns and succulents](library.md) | [#211](https://github.com/mewhhaha/goose-shot/issues/211) | [#229](https://github.com/mewhhaha/goose-shot/pull/229) |
| [Track names and paths through instance reordering](qa.md#follow-a-named-subject) | [#201](https://github.com/mewhhaha/goose-shot/issues/201) | [#218](https://github.com/mewhhaha/goose-shot/pull/218) |
| [Check rendered coverage, blockers and movement](visibility.md) | [#202](https://github.com/mewhhaha/goose-shot/issues/202) | [#224](https://github.com/mewhhaha/goose-shot/pull/224) |
| [Check gaps, penetration and sliding across contact windows](qa.md#check-a-planted-pose-in-world-space) | [#210](https://github.com/mewhhaha/goose-shot/issues/210) | [#222](https://github.com/mewhhaha/goose-shot/pull/222) |
| [Compare frames and try bounded reference matches](compare.md) | [#208](https://github.com/mewhhaha/goose-shot/issues/208) | [#217](https://github.com/mewhhaha/goose-shot/pull/217) |
| [Measure selected area, color and lighting](direction.md) | [#209](https://github.com/mewhhaha/goose-shot/issues/209) | [#219](https://github.com/mewhhaha/goose-shot/pull/219) |
| [Reject changed reader inputs before caching a build](assets.md#incremental-builds-and-recovery) | [#199](https://github.com/mewhhaha/goose-shot/issues/199) | [#216](https://github.com/mewhhaha/goose-shot/pull/216) |
| [Plan asset dependencies and inspect cache decisions](assets.md#plan-and-select-assets) | [#206](https://github.com/mewhhaha/goose-shot/issues/206) | [#221](https://github.com/mewhhaha/goose-shot/pull/221) |
| [Package outputs and verify them after relocation](assets.md#package-and-verify-a-handoff) | [#207](https://github.com/mewhhaha/goose-shot/issues/207) | [#228](https://github.com/mewhhaha/goose-shot/pull/228) |
| [Connect a local MCP client and revise a scene](mcp.md) | [#213](https://github.com/mewhhaha/goose-shot/issues/213) | [#226](https://github.com/mewhhaha/goose-shot/pull/226) |
| [Hand off live shaders to Godot over MCP](mcp.md#deliver-live-shaders-from-the-client) | [#230](https://github.com/mewhhaha/goose-shot/issues/230) | [#233](https://github.com/mewhhaha/goose-shot/pull/233) |
| [Inspect a rendered visibility check in the browser](https://mewhhaha.github.io/goose-shot/agents.html) | [#227](https://github.com/mewhhaha/goose-shot/issues/227) | [#232](https://github.com/mewhhaha/goose-shot/pull/232) |

The [mirrored GLB round-trip test](https://github.com/mewhhaha/goose-shot/pull/225)
also exercises UV seam splits, packed material maps and embedded images.

## Upgrade notes

- Postmark keeps the original walk and wave controls. The new 28-joint
  rig adds clothing and tail joints, and the face now has a `LipPlane`
  parent. Update cached joint indices and paths, use the [current contact
  thresholds](postmark.md#measure-foot-slide) and regenerate previews
  and game exports together.
- The CLI still compiles Goose to Wasm64 and uses wtime for native code.
  Set up a fresh copy or use the matching authoring kit. The prebuilt
  film archive runs the included examples without a compiler.
  Use the authoring kit for recipes, MCP, custom source and manifests.
- The launcher now validates options after `--info`. Repair previously
  ignored options. Text output remains available. Programs can use
  [versioned diagnostics](diagnostics.md) and named checks alongside
  numeric instance IDs.
- The project-relative runtime inputs listed by `list --json` can be
  copied with `new --with-assets`. Imports still reference the checkout.
  Use a separate `SHOT_WORKER` for each concurrent client and avoid
  sharing explicit destinations.
- Manifests in the same project register output ownership. To move
  responsibility between manifests, release the existing claim as
  described in [asset planning](assets.md#plan-and-select-assets).
- Use only trusted source and projects, or run a film in the
  [sandbox](sandbox.md). MCP source edits require
  `--allow-source-edits`. Check bundle hashes after moving files. Verify
  engine behavior separately, including any items logged as `file_only`.
  Headless Godot does not test the final appearance on a physical GPU.
