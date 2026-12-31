import assert from 'node:assert/strict'
import {spawnSync} from 'node:child_process'
import {readFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {parseProject} from '../docs/site/trace-core.mjs'

const root = process.cwd()
mkdirSync(resolve(root, 'build'), {recursive: true})
const dir = mkdtempSync(resolve(root, 'build/trace-cli-'))
const guide = resolve('docs/site/trace-cat.json')
const photo = resolve('docs/gallery/trace-cat.png')
const clip = resolve('docs/gallery/trace-cat.mp4')
function run(args, ok = true) {
  const cmd = spawnSync(resolve(root, 'goose-shot'), ['trace', ...args, '--json'], {cwd: dir, encoding: 'utf8'})
  assert.equal(cmd.status, ok ? 0 : 2, cmd.stderr + cmd.stdout)
  const report = JSON.parse(ok ? cmd.stdout : cmd.stderr)
  if (!ok) assert(report.error)
  return report
}
const get = path => readFileSync(resolve(dir, path))
const project = path => parseProject(get(path).toString())
const gltf = path => {
  const b = get(path)
  return JSON.parse(b.subarray(20, 20 + b.readUInt32LE(12)))
}

try {
  const args = [guide, '--out', 'custom dir/model.glb', '--project-out', 'saved.json']
  const result = run(args)
  assert.equal(result.joints, 23)
  assert.equal(result.keys, 36)
  assert.equal(result.manual, 5)
  assert(result.triangles > 16000 && result.bytes > 0)
  assert.deepEqual(get('saved.json'), get(guide))
  assert.equal(gltf('custom dir/model.glb').animations.length, 1)
  assert(!gltf('custom dir/model.glb').images)
  run(args, false)
  run([...args, '--force'])
  run(['saved.json', '--project-out', 'saved.json', '--force'], false)
  run(['saved.json', '--out', 'bad.glb', '--end', '1'], false)
  run([guide, '--out', 'bad.glb', '--depth', '2.1'], false)
  run([guide, '--out', 'bad.glb', '--start', '1'], false)
  run([guide, '--out', 'bad.glb', '--project-colors'], false)
  run([guide, '--out', 'bad.json'], false)
  run([guide, '--project-out', 'bad.json', '--resolution', '48.5'], false)
  run([guide, '--project-out', 'bad.json', '--rig', 'auto'], false)
  if (['ffmpeg', 'ffprobe'].every(tool => spawnSync(tool, ['-version']).status === 0)) {
    const rigid = run([photo, '--out', 'plain.glb', '--rig', 'none', '--color', '#00ff00'])
    assert.equal(rigid.joints, 0)
    assert.deepEqual(gltf('plain.glb').materials[0].pbrMetallicRoughness.baseColorFactor, [0, 1, 0, 1])
    const projected = run([guide, '--out', 'colored.glb', '--media', photo, '--project-colors'])
    assert(projected.projectedColors && projected.bytes > result.bytes)
    assert.equal(gltf('colored.glb').images[0].mimeType, 'image/png')
    const auto = run([photo, '--project-out', 'auto.json'])
    assert(auto.joints >= 3 && auto.foreground > 60000)
    const guessed = run([photo, '--rig', 'quadruped', '--project-out', 'animal.json'])
    assert(guessed.joints >= 12)
    writeFileSync(resolve(dir, 'bones.json'), JSON.stringify(project(guide).joints.slice(0, 2)))
    const manual = run([clip, '--joints', 'bones.json', '--rest', '1', '--end', '0',
                        '--project-out', 'reverse.json', '--fps', '8'])
    assert.equal(manual.keys, 8)
    assert.equal(manual.joints, 2)
    assert.equal(project('reverse.json').poses[0].time, 0)
    const tracked = run([guide, '--media', clip, '--end', String(35/12),
                         '--project-out', 'tracked.json', '--out', 'tracked.glb'])
    assert.equal(tracked.manual, 5)
    assert.equal(tracked.keys, 36)
    const original = project(guide), replay = project('tracked.json')
    assert.deepEqual(replay.poses.filter(k => k.manual), original.poses.filter(k => k.manual))
    for (const [k, key] of replay.poses.entries()) {
      // Decoders can differ slightly across ffmpeg versions.
      const error = key.points.map(([x, y], i) => Math.hypot(
        (x - original.poses[k].points[i][0]) * 768, (y - original.poses[k].points[i][1]) * 512))
      assert(Math.max(...error) < 12)
    }
    run([photo, '--end', '.5', '--out', 'no-video.glb'], false)
    run([photo, '--mask', photo, '--project-out', 'mask.json', '--rig', 'none'])
    assert.notEqual(project('mask.json').mask.reduce((a, b) => a+b, 0), auto.foreground)
    run([clip, '--end', '3.2', '--out', 'outside.glb'], false)
    console.log('Trace local still, rig, mask, texture and video CLI checks OK')
  } else console.log('Skipping Trace media decoding checks (FFmpeg unavailable)')
  console.log('Trace project CLI checks OK')
} finally {
  rmSync(dir, {recursive: true, force: true})
}
