# Push the first domino

[Download Cascade for Godot](gallery/cascade-godot.zip) · [Get just the animated GLB](gallery/cascade.glb) · [Edit the row in Goose](../examples/cascade.goose)

![Godot running Cascade with four porcelain dominoes tipped past 45 degrees](gallery/cascade-game.png)

Unzip the project, import `project.godot` in **Godot 4.7.2 stable** and press
**F5**. The project includes the GLB and all scripts. You can also launch
it from the extracted directory with `godot --path .`.

| Control | Live physics | Baked clip |
| --- | --- | --- |
| Space | Push the first tile once | Play the Goose animation once |
| R | Stand the row back up | Return to the first pose |
| M | Load the clip | Load the bodies |

The buttons work with a mouse, too. The counter shows how many tiles
have tipped past 45 degrees. Try changing modes halfway through a fall.

## How one GLB serves two modes

The [scene](../examples/game/cascade/cascade.gd) reads the original
`cascade.glb` with [the Godot helper](../engine/godot/goose_bodies.gd).
Each of the 11 domino nodes owns a rounded porcelain tile and its brass
inlay. The animation tracks drive the parent. Its
[body metadata](rigid.md#collision-shapes-in-game-engines) also defines
a single box for that pair.

In live mode the helper discards the animation player before entering
the scene tree. It installs 11 rigid bodies. The game places a static
box under the visible floor with its top at y = 0. Jolt settles the
row under gravity at 120 ticks per second. A push applies a 0.61 N·s
impulse along +X, 0.39 m above the first tile's center. Contacts carry
the motion the rest of the way.

Clip mode keeps the animation player and creates no physics objects.
The 72 keys at 30 fps record Goose Shot's own simulation. The two
solvers can produce different timing and final poses. Every reset or
mode change frees the old scene before loading the new one.

## Rebuild and compare

From the repository root, build a fresh copy from Goose source and
run it with a local Godot installation.

```sh
python3 scripts/cascade_game.py
godot --path build/cascade-game
```

Quit the game. Change the impulse in the exported animation and play
again. Only the baked mode should speed up. The live push comes from
the game script.

```sh
python3 scripts/cascade_game.py --push 0.82
godot --path build/cascade-game
```

After [installing the engine test tools](interchange.md#test-cascade-in-a-game-engine),
run the integration check. It builds and unpacks both projects, validates
each GLB, sends player input and checks resting poses, sequential falls,
attached inlays, mode changes during playback and the final score.
It also checks that the default download contains the current sources
and GLB.

```sh
python3 tests/engine/cascade.py
```

To refresh the gallery, run the following commands with a display
available. The last two commands capture an actual Godot frame.

```sh
python3 scripts/cascade_game.py --zip docs/gallery/cascade-godot.zip
cp build/cascade-game/cascade.glb docs/gallery/cascade.glb
python3 tests/engine/cascade.py --render
cp build/cascade-game.png docs/gallery/cascade-game.png
```
