#!/usr/bin/env node
// Run the same offline silhouette, skeleton and tracking code as the Pages editor.
import {spawnSync} from 'node:child_process'
import {randomUUID} from 'node:crypto'
import {existsSync, linkSync, lstatSync, mkdirSync, readFileSync, realpathSync, renameSync,
        statSync, unlinkSync, writeFileSync} from 'node:fs'
import {basename, dirname, extname, resolve} from 'node:path'
import {parseArgs} from 'node:util'
import {buildModel, createProject, exportGLB, initTrace, parseProject, serializeProject,
        suggestRig, trackClip} from '../docs/site/trace-core.mjs'

const help = `Usage: ./goose-shot trace INPUT [options]
  INPUT                 Local image, video or editable Trace project.json
  --out FILE.glb        Write a mesh, skin and any motion
  --project-out FILE.json  Save an editable mask, rig and keys without source media
  --media FILE          Attach original video to an existing project for tracking
  --project-colors      Copy masked rest colours to both sides of the exported mesh
  --mask FILE           White-on-black mask, matching the source aspect ratio
  --threshold N         Background tolerance for new projects, 0–255 (36)
  --rig TYPE            auto, quadruped or none (new projects default to auto)
  --joints FILE.json    Use a hand-drawn joint array instead of a suggestion
  --height N            Full image height in metres, .001–1000 (1)
  --depth N             Thickness multiplier, .25–2 (1)
  --resolution N        Mesh grid on the long side, integer 48–192 (128)
  --color '#RRGGBB'     Surface colour in sRGB
  --rest SECONDS        Rest frame for a new project (0)
  --start SECONDS       Start tracking at this key (default rest)
  --end SECONDS         Track up to this time, forward or backward (up to 600 steps)
  --fps N               Sample rate, 1–60 (12)
  --force               Replace existing output files
  --json                Print a machine-readable report

Use --out, --project-out or both. Local media decoding requires ffmpeg and
ffprobe. Exporting an existing project needs only Node.js 18.3+.
  ./goose-shot trace side.png --rig quadruped --project-out build/edit.json
  ./goose-shot trace build/edit.json --media walk.mp4 --end 2 --out build/walk.glb`

function inputFile(path) {
  const full = realpathSync(path)
  if (!statSync(full).isFile()) throw Error('Expected a local file at ' + path)
  return full
}
function readText(path) {
  if (statSync(path).size > 24 * 1024 * 1024) throw Error('JSON input exceeds 24 MiB')
  return readFileSync(path, 'utf8')
}
function run(tool, args, maxBuffer) {
  const result = spawnSync(tool, ['-v', 'error', '-protocol_whitelist', 'file', ...args],
    {maxBuffer, timeout: 60000, windowsHide: true})
  if (result.error?.code === 'ENOENT') throw Error('Install FFmpeg for local image and video input')
  if (result.error) throw result.error
  if (result.status !== 0) throw Error(tool + ' could not decode the file. ' + result.stderr.toString().trim().slice(0, 400))
  return result.stdout
}

function openMedia(path, dimensions) {
  const info = JSON.parse(run('ffprobe', [
    '-select_streams', 'v:0', '-show_entries',
    'stream=width,height,duration,avg_frame_rate:stream_side_data=rotation:format=duration',
    '-of', 'json', '-i', path
  ], 1024 * 1024))
  const stream = info.streams?.[0]
  if (!stream?.width || !stream.height) throw Error('Expected a still image or video in ' + path)
  const {width: w, height: h} = stream
  const rotate = stream.side_data_list?.some(item => Math.abs(item.rotation) % 180 === 90)
  const scale = Math.min(1, 1152 / Math.max(w, h))
  const width = dimensions?.width ?? Math.round((rotate ? h : w) * scale)
  const height = dimensions?.height ?? Math.round((rotate ? w : h) * scale)
  if (dimensions && Math.abs((rotate ? h / w : w / h) * height - width) > 2)
    throw Error('The mask and source must have the same aspect ratio')
  if (width < 2 || height < 2) throw Error('Media is too narrow to trace')
  const duration = Number(stream.duration || info.format?.duration) || 0
  const [num, den] = stream.avg_frame_rate.split('/').map(Number)
  const rate = num / den
  // Decode a bounded chunk at a time in either direction. Retain the preceding
  // frame on the source clock when the requested rate is between video frames.
  const stride = 4 * width * height, capacity = Math.max(1, Math.floor(32 * 1024 * 1024 / stride))
  let cache, first, count, cacheFps
  function frameAt(time, fps = 1, start = time, end = time) {
    if (!Number.isFinite(time) || time < 0 || time > 86400 || (time && (!duration || time > duration + 1e-6)))
      throw Error('Time outside the media at ' + time + ' seconds')
    const index = (time - start) * fps
    const regular = Math.abs(index - Math.round(index)) < 1e-6
    let at = cache ? Math.round((time - first) * fps) : -1
    if (cacheFps !== fps || !regular || at < 0 || at >= count || Math.abs(first + at / fps - time) > 1e-6) {
      cacheFps = fps
      count = regular ? Math.min(capacity, Math.floor(Math.abs(end - time) * fps + 1e-6) + 1) : 1
      at = time > end ? count - 1 : 0
      first = Math.max(0, time - at / fps)
      const seek = duration && rate > 0 ? Math.max(0, (Math.floor(Math.min(first, duration - .000001) * rate + 1e-7) - 1) / rate) : 0
      const filter = duration ? 'setpts=PTS-' + (first - seek).toFixed(9) + '/TB,' +
        'tpad=stop_mode=clone:stop_duration=1,fps=' + fps + ':round=up:start_time=0,' : ''
      cache = run('ffmpeg', [
        '-nostdin', '-filter_threads', '1', '-threads', '1', ...(seek ? ['-ss', String(seek)] : []),
        '-i', path, '-map', '0:v:0', '-an', '-sn', '-dn', '-vf', filter + 'scale=' + width + ':' + height,
        '-frames:v', String(count), '-threads', '1', '-pix_fmt', 'rgba', '-f', 'rawvideo', 'pipe:1'
      ], stride * count + 65536)
      if (cache.length !== count * stride) throw Error('Could not decode all requested frames at ' + first + ' seconds')
    }
    return {width, height, data: cache.subarray(at * stride, (at + 1) * stride)}
  }
  return {width, height, duration, frameAt}
}

function output(path, suffix, force, reserved) {
  if (!path || extname(path).toLowerCase() !== suffix) throw Error('Expected a ' + suffix + ' output file')
  const full = resolve(path)
  mkdirSync(dirname(full), {recursive: true})
  const absolute = resolve(realpathSync(dirname(full)), basename(full))
  if (reserved.has(absolute)) throw Error('Choose an output path distinct from all inputs and outputs')
  reserved.add(absolute)
  if (existsSync(full) && (!force || !lstatSync(full).isFile()))
    throw Error('Refusing to overwrite ' + path + ' (use --force for existing output files)')
  return data => {
    const temp = absolute + '.' + randomUUID() + '.tmp'
    writeFileSync(temp, data, {flag: 'wx'})
    try {
      if (force) renameSync(temp, absolute)
      else linkSync(temp, absolute)
    } finally { if (existsSync(temp)) unlinkSync(temp) }
  }
}

async function main() {
  const flags = ['out', 'project-out', 'media', 'mask', 'rig', 'joints', 'height', 'depth', 'resolution',
                 'color', 'threshold', 'rest', 'start', 'end', 'fps']
  const options = Object.fromEntries(flags.map(k => [k, {type: 'string'}]))
  for (const k of ['force', 'json', 'help', 'project-colors']) options[k] = {type: 'boolean'}
  const {values: v, positionals} = parseArgs({options, allowPositionals: true})
  if (v.help) return console.log(help)
  if (positionals.length !== 1 || !(v.out || v['project-out'])) throw Error('Supply one input and --out or --project-out. See trace --help')
  const source = inputFile(positionals[0]), saved = /\.json$/i.test(source)
  if (!saved && v.media) throw Error('Use --media with an existing Trace JSON project')
  if (saved && (v.rig || v.joints || v.threshold != null || v.rest != null))
    throw Error('Edit the saved skeleton or rest frame in Trace, or start with a new image or video')
  if (v.rig && v.joints) throw Error('Choose either --rig or --joints')
  if (v.start != null && v.end == null) throw Error('Specify --end to track from --start')
  if (v['project-colors'] && !v.out) throw Error('Use --out to keep projected colours in a GLB')
  const paths = new Set([source])
  for (const k of ['media', 'mask', 'joints']) if (v[k] != null) paths.add(v[k] = inputFile(v[k]))
  const saveMesh = v.out && output(v.out, '.glb', v.force, paths)
  const saveProject = v['project-out'] && output(v['project-out'], '.json', v.force, paths)
  function number(key, fallback) {
    if (v[key] == null) return fallback
    if (!v[key].trim() || !Number.isFinite(Number(v[key]))) throw Error('Expected a number for --' + key)
    return Number(v[key])
  }
  const media = saved ? (v.media && openMedia(v.media)) : openMedia(source)
  const restTime = number('rest', 0)
  const p = saved ? parseProject(readText(source)) : createProject(media.frameAt(restTime),
    {restTime, threshold: number('threshold', 36)})
  if (media && (media.width !== p.width || media.height !== p.height)) throw Error('Media dimensions differ from project')
  if (v.mask) {
    const {data} = openMedia(v.mask, p).frameAt(0)
    for (let i = 0; i < p.mask.length; i++)
      p.mask[i] = +(data[4 * i + 3] >= 128 && data[4 * i] + data[4 * i + 1] + data[4 * i + 2] >= 384)
  }
  if (!saved) {
    if (v.joints) p.joints = JSON.parse(readText(v.joints))
    else if (v.rig !== 'none') p.joints = suggestRig(p, v.rig)
  }
  p.fps = number('fps', p.fps)
  p.heightM = number('height', p.heightM)
  p.depth = number('depth', p.depth)
  p.resolution = number('resolution', p.resolution)
  p.color = v.color ?? p.color
  let project = serializeProject(p)
  if (v.end != null) {
    if (!media?.duration) throw Error('Tracking requires a video. Attach one with --media to a saved project')
    const start = number('start', p.restTime), end = number('end')
    if (Math.max(start, end) > media.duration + .000001) throw Error('Tracking range exceeds the clip duration')
    await trackClip(p, t => media.frameAt(t, p.fps, start, end), {start, end})
    project = serializeProject(p)
  }
  let model, bytes
  if (saveMesh) {
    await initTrace(readFileSync(new URL('../docs/site/trace.wasm', import.meta.url)))
    if (v['project-colors'] && !media) throw Error('Attach the original with --media for projected colours')
    model = buildModel(p, v['project-colors'] ? media.frameAt(media.duration ? p.restTime : 0) : undefined)
    bytes = exportGLB(model, p)
    saveMesh(bytes)
  }
  if (saveProject) saveProject(project)
  const review = p.poses.flatMap(k => {
    const joints = k.confidence.flatMap((c, i) => c < .5 ? [i] : [])
    return joints.length ? [{time: k.time, joints}] : []
  })
  const report = {
    version: 1, width: p.width, height: p.height, foreground: p.mask.reduce((n, bit) => n + bit, 0),
    joints: p.joints.length, keys: p.poses.length, manual: p.poses.filter(k => k.manual).length,
    fps: p.fps, restTime: p.restTime, review,
    vertices: model?.positions.length / 3 || 0, triangles: model?.indices.length / 3 || 0,
    projectedColors: !!model?.texture, bytes: bytes?.length || 0, glb: v.out, project: v['project-out']
  }
  if (v.json) console.log(JSON.stringify(report))
  else {
    console.log(report.joints + ' joints, ' + report.keys + ' keys, ' + review.length + ' frames flagged for review')
    if (saveMesh) console.log(v.out + ' (' + report.triangles + ' triangles)')
    if (saveProject) console.log(v['project-out'])
  }
}
main().catch(e => {
  if (process.argv.includes('--json')) console.error(JSON.stringify({error: e.message}))
  else console.error('trace: ' + e.message)
  process.exitCode = 2
})
