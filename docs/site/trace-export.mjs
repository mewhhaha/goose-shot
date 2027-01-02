import {createGLB} from './goose-glb.mjs'
import {texturePNG} from './trace-colors.mjs'
import {checkRig, checkKeys, keys, rotations, skeleton} from './trace-motion.mjs'

export function exportGLB(model, p) {
  checkRig(p); checkKeys(p)
  const doc = {
    asset: {version: '2.0', generator: 'Goose Shot / Trace'},
    scene: 0, scenes: [{nodes: [0]}], nodes: [{name: 'Silhouette', mesh: 0}],
    materials: [{name: 'Clay', pbrMetallicRoughness: {metallicFactor: 0, roughnessFactor: .72}}],
    accessors: [], bufferViews: []
  }
  const glb = createGLB(doc)
  const streams = {POSITION: model.positions, NORMAL: model.normals}
  if (model.texture) {
    streams.TEXCOORD_0 = model.uvs
    glb.image(texturePNG(model.texture))
    doc.samplers = [{wrapS: 33071, wrapT: 33071}]
    doc.textures = [{source: 0, sampler: 0}]
    doc.materials[0].name = 'Side projection'
    doc.materials[0].pbrMetallicRoughness.baseColorTexture = {index: 0}
  } else doc.materials[0].pbrMetallicRoughness.baseColorFactor = [...model.colors.slice(0, 3), 1]
  if (p.joints.length) {
    if (!model.weights || !model.jointIds) throw Error('Rebuild the mesh to bind the new skeleton')
    streams.JOINTS_0 = model.jointIds
    streams.WEIGHTS_0 = model.weights
  }
  doc.meshes = [{name: 'Trace', primitives: [glb.primitive(streams, model.indices, 0)]}]
  if (!p.joints.length) return glb.finish()

  // Each segment pivots about the landmark at its base. Store the end as a
  // child node as well so tips are visible to downstream armature editors.
  const armature = glb.node(null, {name: 'Armature'})
  const rest = p.joints.map(j => [
    (j.x - .5) * p.heightM * p.width / p.height, (.5 - j.y) * p.heightM, (j.z || 0) * p.heightM
  ])
  const base = p.joints.map(({parent}, i) => parent < 0 ? rest[i] : rest[parent])
  const inverse = new Float32Array(16 * base.length)
  const jointNodes = []
  const delta = (a, b) => a.map((v, i) => v - b[i])
  for (const [i, {name, parent}] of p.joints.entries()) {
    const [x, y, z] = base[i]
    inverse.set([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -x, -y, -z, 1], 16 * i)
    const translation = parent < 0 ? base[i] : delta(base[i], base[parent])
    jointNodes.push(glb.node(parent < 0 ? armature : jointNodes[parent],
      {name, translation, extras: {traceLandmark: i, tip: delta(rest[i], base[i])}}))
  }
  for (const [i, {name, parent}] of p.joints.entries()) {
    if (parent >= 0 && !p.joints.some(j => j.parent === i))
      glb.node(jointNodes[i], {name: name + ' tip', translation: delta(rest[i], base[i])})
  }
  doc.nodes[0].skin = glb.skin(jointNodes, inverse, {name: 'Trace skin', skeleton: armature})
  if (p.poses.length) {
    const samples = keys(p), offset = samples[0].time
    const times = Float32Array.from(samples, k => k.time - offset)
    if (times.some((t, i) => i && t <= times[i - 1])) throw Error('Keys are too close together for GLB time precision')
    const input = glb.times(times)
    const clip = {name: 'Trace', channels: [], samplers: [], extras: {sourceStartSeconds: offset, fps: p.fps}}
    const bones = skeleton(p)
    const angles = samples.map(k => rotations(p, k.points, bones).local)
    for (const [j, {parent}] of p.joints.entries()) {
      const root = parent < 0, path = root ? 'translation' : 'rotation'
      const values = new Float32Array((root ? 3 : 4) * samples.length)
      for (const [i, key] of samples.entries()) {
        if (root) {
          const [u, v] = key.points[j]
          values.set([(u - .5) * p.width / p.height * p.heightM, (.5 - v) * p.heightM, base[j][2]], 3 * i)
        } else {
          const a = angles[i][j] * .5
          const z = Math.sin(a), w = Math.cos(a)
          const flip = i && z * values[4 * i - 2] + w * values[4 * i - 1] < 0 ? -1 : 1
          values.set([0, 0, z * flip, w * flip], 4 * i)
        }
      }
      const output = glb.accessor(values, root ? 'VEC3' : 'VEC4')
      glb.channel(clip, jointNodes[j], path, input, output)
    }
    doc.animations = [clip]
  }
  return glb.finish()
}
