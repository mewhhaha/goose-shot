// Reference the editor's preview directly, including samples between keys.
import {readFileSync, writeFileSync} from 'node:fs'
import {join} from 'node:path'
import {buildModel, initTrace, parseProject, poseModel} from '../../docs/site/trace-core.mjs'
import {keys} from '../../docs/site/trace-motion.mjs'

const [project, folder] = process.argv.slice(2)
const p = parseProject(readFileSync(project, 'utf8'))
const {width, height} = p
const rgb = readFileSync(0), data = new Uint8Array(width * height * 4)
if (rgb.length !== width * height * 3) throw Error('Wrong sample image size')
for (let i = 0, j = 0; i < rgb.length; i += 3, j += 4) {
  data[j] = rgb[i]; data[j + 1] = rgb[i + 1]; data[j + 2] = rgb[i + 2]; data[j + 3] = 255
}
await initTrace(readFileSync('docs/site/trace.wasm'))
const model = buildModel(p, {width, height, data})
const frames = keys(p)
const times = [0]
for (let i = 1; i < frames.length; ++i) {
  const a = frames[i-1].time, b = frames[i].time
  for (let j = 1; j <= 4; ++j) times.push(a + (b-a)*j/4 - frames[0].time)
}
const poses = times.map(t => poseModel(model, p, frames[0].time + t).positions)
if (!poses.some(q => q.some((v, i) => Math.abs(v - poses[0][i]) > .01)))
  throw Error('Expected moving landmarks in the Trace cat sample')
const facts = {
  width, height, times, metres_per_pixel: p.heightM / height,
  vertices: model.positions.length / 3, triangles: model.indices.length / 3,
  parents: Object.fromEntries(p.joints.map(j => [j.name, p.joints[j.parent]?.name ?? ''])),
  clay: [...model.colors.slice(0, 3)]
}
writeFileSync(join(folder, 'preview.json'), JSON.stringify(facts))
writeFileSync(join(folder, 'texture.rgb'), model.texture.data)
writeFileSync(join(folder, 'uv.f32'), model.uvs)
writeFileSync(join(folder, 'bind.f32'), model.positions)
writeFileSync(join(folder, 'poses.f32'), Buffer.concat(poses.map(q => Buffer.from(q.buffer))))
console.log('Trace preview:', facts.vertices, 'vertices,', p.joints.length, 'joints,',
            frames.length, 'keys,', times.length, 'samples')
