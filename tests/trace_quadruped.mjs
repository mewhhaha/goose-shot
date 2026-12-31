import assert from 'node:assert/strict'
import {spawnSync} from 'node:child_process'
import {readFileSync} from 'node:fs'
import {parseProject, segment, serializeProject, suggestRig} from '../docs/site/trace-core.mjs'
import {checkRig} from '../docs/site/trace-motion.mjs'

function reflected({width, height, mask}) {
  const flipped = mask.slice()
  for (let y = 0; y < height; y++) flipped.subarray(y * width, (y + 1) * width).reverse()
  return {width, height, mask: flipped}
}

function estimate(p, flip) {
  const {width, height, mask} = flip ? reflected(p) : p
  const joints = suggestRig({width, height, mask}, 'quadruped')
  checkRig({joints})
  const lookup = Object.fromEntries(joints.map(j => [j.name, j]))
  assert.equal(lookup.Pelvis.parent, -1)
  assert.equal(Object.keys(lookup).length, joints.length)
  for (const joint of joints) {
    const {x, y, name} = joint
    assert(mask[Math.floor(y * height) * width + Math.floor(x * width)], name + ' off mask')
    if (name !== 'Pelvis') assert(joint.parent >= 0)
  }
  assert((flip ? -1 : 1) * (lookup.Head.x - lookup.Chest.x) > 0)
  return lookup
}

// The 23 hand-placed landmarks are comparison targets only. Supply just the
// binary raster to the suggestion code, then check in source image pixels.
const reference = parseProject(readFileSync('docs/site/trace-cat.json', 'utf8'))
const {width, height} = reference
function cat(mask) {
  const p = {width, height, mask}
  const direct = estimate(p, false)
  const mirror = estimate(p, true)
  for (const [name, a] of Object.entries(direct)) {
    const b = mirror[name]
    assert(Math.hypot((a.x + b.x - 1) * width, (a.y - b.y) * height) < 5, name + ' mirrored')
  }
  for (const stem of ['Hip', 'Shoulder']) {
    const a = direct[stem + ' 1'], b = direct[stem + ' 2']
    assert(a.z > 0 && b.z < 0 && Math.abs(a.x - b.x) * width > 15)
  }
  for (const {name, x, y} of reference.joints) {
    const key = name === 'Skull' ? 'Head' : name.replace(/^(Near|Far) (\w)(.+)$/,
      (_, side, first, rest) => first.toUpperCase() + rest + (side === 'Near' ? ' 1' : ' 2'))
    const guess = direct[key]
    assert(guess, name + ' missing')
    const error = Math.hypot((guess.x - x) * width, (guess.y - y) * height)
    assert(error < (/paw|tip/.test(name) ? 16 : 28), name + ' missed by ' + error + ' pixels')
  }
  const changed = {...reference, mask, joints: Object.values(direct), poses: []}
  assert.deepEqual(parseProject(serializeProject(changed)).joints, changed.joints)
}
cat(reference.mask)
// Also exercise the unretouched segmentation, with gaps at the white paws.
const photo = spawnSync('ffmpeg', ['-v', 'error', '-threads', '1', '-i', 'docs/gallery/trace-cat.png',
  '-threads', '1', '-pix_fmt', 'rgba', '-f', 'rawvideo', '-'], {maxBuffer: 4 * width * height + 4096})
if (photo.error?.code !== 'ENOENT') {
  assert.equal(photo.status, 0, String(photo.stderr))
  cat(segment({width, height, data: photo.stdout}))
}

// A generated profile, independent of the sample cat. Capsules make the
// stance, leg count and tail shape explicit without another image fixture.
function profile(scale, count, tail, high) {
  const width = Math.round(216 * scale), height = Math.round(144 * scale)
  const mask = new Uint8Array(width * height)
  function limb(x, y, u, v, r) {
    for (let j = 0; j < height; j++) for (let i = 0; i < width; i++) {
      const dx = (i + .5) / scale - x, dy = (j + .5) / scale - y
      const t = Math.max(0, Math.min(1, (dx * (u - x) + dy * (v - y)) / ((u - x)**2 + (v - y)**2)))
      if ((dx - t * (u - x))**2 + (dy - t * (v - y))**2 <= r**2) mask[j * width + i] = 1
    }
  }
  limb(62, 64, 139, 62, 19)
  const face = high ? 23 : 46
  limb(137, 61, 172, face, 12)
  limb(172, face, 180, face, high ? 10 : 16)
  limb(172, face, 193, face + 5, 6)
  if (tail === 'up') {
    limb(60, 61, 22, 46, 5)
    limb(22, 46, 19, 17, 4)
    limb(19, 17, 35, 9, 3)
  } else if (tail === 'down') {
    limb(60, 57, 32, 63, 7)
    limb(32, 63, 24, 105, 5)
  }
  const legs = [[64, 71, 48], [139, 125, 135], [64, 86, 97], [143, 146, 178]]
  for (const [x, knee, paw] of legs.slice(0, count)) {
    limb(x, 58, knee, 89, 8)
    limb(knee, 89, paw, 127, 4)
    limb(paw, 127, paw + 5, 127, 4)
  }
  return {width, height, mask}
}

for (const scale of [.5, 1, 2, 3.25]) {
  for (const [count, tail, high] of [[4, 'up', false], [4, 'down', true], [2, '', true]]) {
    const p = profile(scale, count, tail, high)
    for (const flip of [false, true]) {
      const points = estimate(p, flip)
      assert.equal(Object.keys(points).filter(name => name.includes('paw')).length, count)
      const tip = points['Tail tip']
      assert.equal(!!tip, !!tail)
      if (tip) assert(tail === 'up' ? tip.y < .16 : tip.y > .6)
    }
  }
}
for (const n of [0, 1]) {
  assert.throws(() => suggestRig(profile(1, n, 'up', false), 'quadruped'), /separate legs/)
}
// Two detached props should not count as legs on a legless silhouette.
const detached = profile(1, 0, 'up', false)
for (let y = 90; y < 130; y++) for (const x of [70, 145]) {
  const offset = y * detached.width + x
  detached.mask.fill(1, offset, offset + 8)
}
assert.throws(() => suggestRig(detached, 'quadruped'), /separate legs/)
console.log('Trace quadruped landmarks, mirrored silhouettes and leg visibility passed')
