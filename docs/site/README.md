# Goose Shot on GitHub Pages

[The homepage](https://mewhhaha.github.io/goose-shot/) lives in
[docs/index.html](../index.html). Asset paths are relative to the project,
so it also works under a local server. For a quick layout check, run this
from the repository root and visit <http://127.0.0.1:4173/>.

```sh
python3 -m http.server 4173 --directory docs --bind 127.0.0.1
```

For video testing, use a server that supports HTTP byte ranges like
GitHub Pages does. WebKit requests ranges when seeking or looping and
can stop playback if the server responds with the entire file. If you
have Node.js, the following command serves the site at the same address.

```sh
npx --yes http-server@14.1.1 docs -a 127.0.0.1 -p 4173 -c-1
```

The page uses plain HTML, CSS and JavaScript. It loads the silent MP4 files
on request. The film cards link directly to the clips when JavaScript is
disabled. The locally hosted typeface comes from the Latin variable weight
file in `@fontsource-variable/dm-sans` 6.0.1 under the
[SIL Open Font License](dm-sans-LICENSE.txt).

Run `python3 tests/site.py` from the repository root to check the page
links and assets. With ffprobe installed it also checks the clips' frame
counts, aspect ratios and playback rates. `./goose-shot test --full`
validates every pose of both homepage models and compares the film cards
with the metadata from the compiled Goose examples.

For an optional browser check, install Python Playwright and a build of
Chromium or Chrome with H.264 playback. Set `CHROME_PATH` if the browser
is outside your PATH. With the local server running, use
`python3 tests/site_browser.py` or pass the deployed URL as an argument
to test GitHub Pages directly.

## Reproduce the agent walkthrough

[Agent workflows](../agents.html) uses 13 poses rendered with the
[visibility command](../visibility.md). Run `python3 scripts/site_agents.py`
from the repository root to regenerate its color, occlusion and mask
images and [pixel counts](agents/samples.json). Add `--check` to compare
a fresh render with the committed files. The rotation steps are 15 degrees,
rounded to two decimal places in radians to match the editable film control.

The static site test checks the masks against the measurements. The browser
test changes the pass threshold, views every angle, checks the command
on the clipboard and exercises the fallback without JavaScript.

## Update the CPU comparisons

The [performance chart](https://mewhhaha.github.io/goose-shot/#performance)
reads medians embedded in the page, so it works without fetching benchmark
files. The static Skyline example shows the same measurements with
JavaScript disabled. Use the [chart generator](../../bench/README.md#update-the-performance-chart-on-github-pages)
to update both from one measured revision.

`python3 tests/site.py` compares the chart with the raw reports. The
browser check selects each of the 16 direct-light and eight film cases.
It checks both times, their ratio and the relative bar length. When
testing a deployment, use the checkout that supplied its reports and
game downloads.

## Rebuild the media

The site includes the rendered assets. To change one, set up the
[film tools](../../README.md#first-frame) and install FFmpeg with libwebp
and libx264.

- [Paper](../flight.goose) and [Porcelain](../glide.goose) are Goose scenes.
  Run `./scripts/site-stills --covers` to re-render frame zero at 1440 × 960
  with 64 samples per pixel, encode both cover sizes and refresh the film posters.
  The same command renders the wider [link preview](goose-shot.png) at 1200 × 630.
- `./scripts/site-stills` alone converts the full-size [gallery stills](../gallery/README.md)
  into 640 × 360 WebP posters in [posters/](posters/).
- `./scripts/gallery-clips` renders ten complete films into `build/clips/`
  at their original frame rates. It skips existing files. Review each new
  clip before copying it into [clips/](clips/). The page reuses the gallery
  versions of [Kinetic](../gallery/kinetic.mp4), [Celadon](../gallery/celadon-preview.mp4)
  and the [reel](../gallery/reel.mp4).
- The [quickstart result](orbit.png) comes from
  `./goose-shot orbit --at f12 --still build/orbit.png` with the film defaults.

The play button beside the model switcher loads the selected loop. The
[paper goose](clips/flight.mp4) takes four seconds at 24 fps and the
[porcelain goose](clips/glide.mp4) takes three at 30 fps. To reproduce them,
run the following from the repository root and review the results in
`build/` before copying them into `docs/site/clips/`.

```sh
for model in flight glide; do
    ./goose-shot movie "docs/$model.goose" "build/$model.mp4" \
        --size 960x640 --spp 16 --jobs 4 --denoise 0.97
done
```

## Publish an update

Preview the page on a phone-sized screen and a desktop. Play the reel,
switch models, open a film and check its source link. Commit and push the
changes to `main`, then run this command from the repository root.

```sh
./scripts/publish-pages
```

The command fetches `origin/main` and publishes its exact `docs/` tree to
the root of `gh-pages` with a fast-forward push. It leaves local edits and
the current branch alone. It exits without creating a commit if the trees
already match. Keep edits on `main` because each publication replaces the
entire site. Follow the [Pages deployment](https://github.com/mewhhaha/goose-shot/actions)
to see when GitHub has finished serving the new version.

## Game assets

[The game section](https://mewhhaha.github.io/goose-shot/#game-assets)
loads [Wayfinder](../wayfinder.md) when it approaches the viewport.
[The viewer](wayfinder.js) draws the downloadable GLB in WebGL 2. Drag
the shield or focus it and use the arrow keys to inspect both sides.
Home resets the view. Switch teams, move the key light or select an
individual material channel. The light control only affects the lit
view. The viewer draws on demand and has no external dependencies.

The preview uses a studio lighting approximation with a GGX highlight.
The base colors decode from sRGB. Roughness, metallic and tangent normals
use linear data. The loader handles this asset's three rigid meshes,
local rotations, vertex attributes, embedded PNGs and variant mappings.
Run the static check if you change the GLB. With WebGL unavailable the
team selector switches between Godot captures. Without JavaScript the
Goose render, links and downloads still work.

Each example below the viewer links to a guide and a standalone Godot
4.7.2 project. The [pipeline guide](../game_pipeline.md) explains how
to rebuild each project. Run the [engine checks](../engine_checks.md)
with `--only cascade downloads` to test the ZIPs, including editor import
for Postmark and Alder Ford. The browser check downloads each ZIP from
the site and compares the bytes with the local copy.
