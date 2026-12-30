# Images and textures

The image codecs are written in Goose. Still frames and textures use tightly
packed rows in top-to-bottom order, starting at the upper left. The extension
selects the format. Paths are relative to the process working directory.

## Save a frame

`src/image.goose` exposes three writers. Supply final sRGB values for
`save_rgb` and `save_rgba` and scene-linear samples for `save_linear`. The writers apply
no exposure, tone curve or transfer function. An empty error string means
success. Saves replace the destination atomically.

For numeric data, use `save_rgb(path, w, h, bytes, false)` to omit the PNG
sRGB tag. The film CLI does this for linear output and diagnostic maps.
It tags display images and the albedo pass as sRGB. For signed values or
full precision, use EXR or PFM.

```goose
import image from "../src";

fn main() {
    let rgb: u8[6] = [255, 0, 0, 0, 128, 255];
    let err = save_rgb("pair.png", 2, 1, rgb);
    if err != "" { print(err); return; }

    let linear = [float3 { 2,0,0 }, float3 { 0,0.25,1 }];
    let hdr = save_linear("pair.exr", 2, 1, linear);
    if hdr != "" { print(hdr); }
}
```

| Function | Extension | Encoding |
| --- | --- | --- |
| `save_rgb(path, w, h, bytes)` | `.png` | RGB8 with the sRGB chunk, per-row filtering and lossless DEFLATE |
| `save_rgb(path, w, h, bytes)` | `.ppm` | Binary P6 RGB8 |
| `save_rgba(path, w, h, bytes)` | `.png` | Straight RGBA8 with linear alpha, four bytes per pixel |
| `save_linear(path, w, h, colors)` | `.exr` | OpenEXR v2, one part, uncompressed scanlines, full float32 B, G and R channels |
| `save_linear(path, w, h, colors)` | `.pfm` | Little-endian RGB float32, stored bottom row first |

Use `w * h * 3` bytes for RGB8 or `w * h` values of type `float3` for
linear images. EXR and PFM preserve negative values and highlights above one.

## Transparent sprites

Use `--transparent` with `--still` or `--stills` for straight-alpha PNGs.
The default remains RGB. The flag also applies to the default `still.png`.
[Multilayer EXR](layers.md) also supports transparency with premultiplied linear RGB. PPM pipes, movies, PFM and single-pass EXR do not accept this option.

```sh
./goose-shot examples/game/isometric.goose --at f0 --spp 16 --transparent --still build/crossing.png
./goose-shot examples/game/isometric.goose --at f1,f2 --transparent --stills build/cells --resume
```

A camera miss contributes zero color and zero coverage. Masked holes behave
like misses, so another object can show through. A surviving hit contributes
one unit of coverage, including glass. Reflections, refracted views and
indirect lighting still use the environment. Transparent output records the
glass as shaded in the scene. It cannot refract a background added later.

The renderer averages premultiplied linear color and hit coverage over
spatial and shutter samples. The depth pass has one spatial sample per
shutter time. Denoising normalizes each filter by covered area. Bloom uses
covered light and leaves coverage unchanged, so it stays inside the silhouette.
RGB is divided by coverage before tone mapping and saved with straight
alpha. Uncovered pixels are transparent black. For compositing, decode sRGB
to linear light first, then use `foreground * alpha + background * (1 - alpha)`.
Alpha already represents a linear fraction. Select a new sequence directory
when changing between RGB and RGBA with `--resume`.

In Goose, `render_covered(s, cfg, pixels, alpha)` fills a premultiplied
`float3[>..]` array and a separate `f32[>..]` coverage array. Call
`save_frame(path, cfg, grade, pixels, false, alpha)` for a full-frame PNG.
Supply one finite coverage value from 0 to 1 per pixel.
For already graded straight RGBA8 data, call `save_rgba` directly.

## Load a texture

Both readers in `src/texture_io.goose` return width, height and an error
string. A failed read returns zero dimensions and leaves the caller's pixel
buffer untouched. A successful read replaces its contents.

```goose
import texture_io from "../src";

fn main() {
    var rgb: u8[>..] = [];
    let w, h, err = load_rgb("albedo.png", rgb);
    if err != "" { print(err); return; }
    print(w, " by ", h, " RGB texture");

    var env: float3[>..] = [];
    let ew, eh, issue = load_hdr("studio.hdr", env);
    if issue != "" { print(issue); return; }
    print(ew, " by ", eh, " linear environment");
}
```

- **PNG** accepts grayscale, RGB, palette, gray-alpha and RGBA with their
  standard bit depths, including Adam7 interlacing. `load_rgb` drops
  alpha. `load_texture` retains linear alpha and PNG transparency keys
  for [cutout materials](textures.md#cutout-materials).
  Grayscale becomes RGB. For 16-bit samples the reader keeps the high byte.
  Returned values remain in the file's encoding. Profiles are ignored.
- **JPEG** accepts `.jpg` and `.jpeg` files with 8-bit Huffman-coded
  sequential or progressive scans. Grayscale, RGB and YCbCr become RGB8.
  The decoder handles integral subsampling ratios including 4:4:4, 4:2:2
  and 4:2:0, separate or interleaved components, and restart markers.
  It ignores EXIF orientation and ICC profiles. CMYK, YCCK, 12-bit samples,
  arithmetic coding and lossless JPEG return errors. JPEG is input only.
- **PPM** accepts binary P6 with a maximum from 1 to 65535. Samples are
  converted to 8 bits per channel.
- **Radiance HDR** accepts `.hdr` and `.rgbe` with RGBE pixels, including
  flat, legacy repeat and channel RLE storage. Both scanline orientations
  and all axis directions work. The reader returns linear RGB without
  applying exposure metadata.
- **PFM** accepts `PF` and `Pf` with either byte order and a nonzero scale.
  Rows are flipped to top-first order and grayscale is replicated into RGB.

Input dimensions are limited to 65,535 per axis and 67,108,864 pixels in
total. Budget memory for input bytes, temporary storage and decoded pixels.
PNG decoding checks chunk CRCs, the zlib checksum and the exact filtered
scanline size before handing pixels to the caller. Progressive JPEG needs
extra memory for the coefficients retained between scans.

## Verification

Run the test programs from the repository root.

```sh
./scripts/build tests/image.goose
./scripts/build tests/texture_io.goose
./scripts/build tests/texture_jpeg.goose
build/image --allow-files . --
build/texture_io --allow-files . --
build/texture_jpeg --allow-files . --
```

The tests leave small samples in `build/`. With FFmpeg installed, compare
the decoded RGB frames and linear frames independently.

```sh
for ext in png ppm; do
    ffmpeg -v error -i "build/sample.$ext" -pix_fmt rgb24 -f rawvideo - > "build/$ext.rgb"
done
cmp build/png.rgb build/ppm.rgb

for ext in exr pfm; do
    ffmpeg -v error -i "build/sample.$ext" -pix_fmt gbrpf32le -f rawvideo - > "build/$ext.float"
done
cmp build/exr.float build/pfm.float
```

The PNG reader was also checked against the
[2017 PngSuite collection](https://github.com/lunapaint/pngsuite/tree/8cd768dd0d0063195174d0d01cacbd5a7d1e5605).
All 161 valid files matched the reference RGB bytes after dropping alpha and
taking the high byte of 16-bit samples. All 14 malformed files returned errors.

The JPEG tests include generated grayscale and color images, split scans,
progressive refinement, restart boundaries, malformed streams and glTF
imports. In a separate comparison the decoded RGB bytes matched Pillow's
libjpeg output for 507 generated images and eight JPEGs from the Khronos
`DamagedHelmet` and `AlphaBlendModeTest` samples.
