import {texturePNG} from './trace-colors.mjs'
import {checkRig, checkKeys, keys, rotations, skeleton} from './trace-motion.mjs'

const widths = {SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4, MAT4: 16}
const aligned = n => Math.ceil(n / 4) * 4
function glb(doc, parts, size) {
  doc.buffers = [{byteLength: size}]
  const json = new TextEncoder().encode(JSON.stringify(doc))
  const header = aligned(json.length)
  const out = new Uint8Array(28 + header + size)
  const view = new DataView(out.buffer)
  for (const [i, v] of [0x46546c67, 2, out.length, header, 0x4e4f534a].entries())
    view.setUint32(i * 4, v, true)
  out.fill(32, 20, header + 20)
  out.set(json, 20)
  view.setUint32(header + 20, size, true)
  view.setUint32(header + 24, 0x004e4942, true)
  for (const [offset, bytes] of parts) out.set(bytes, 28 + header + offset)
  return out
}

export function exportGLB(model, p) {
  checkRig(p); checkKeys(p)
  const doc = {
    asset: {version: '2.0', generator: 'Goose Shot / Trace'},
    scene: 0, scenes: [{nodes: [0]}], nodes: [{name: 'Silhouette', mesh: 0}],
    materials: [{name: 'Clay', pbrMetallicRoughness: {metallicFactor: 0, roughnessFactor: .72}}],
    accessors: [], bufferViews: []
  }
  const parts = []
  let size = 0
  function add(data, type, target, bounds = false) {
    const componentType = data instanceof Float32Array ? 5126 : data instanceof Uint16Array ? 5123 : 5125
    const width = widths[type], count = data.length / width
    const bufferView = doc.bufferViews.push({buffer: 0, byteOffset: size, byteLength: data.byteLength, target}) - 1
    const accessor = {type, count, componentType, bufferView}
    if (bounds) {
      const min = Array(width).fill(Infinity), max = Array(width).fill(-Infinity)
      for (let i = 0; i < data.length; i++) {
        min[i % width] = Math.min(min[i % width], data[i])
        max[i % width] = Math.max(max[i % width], data[i])
      }
      Object.assign(accessor, {min, max})
    }
    parts.push([size, new Uint8Array(data.buffer, data.byteOffset, data.byteLength)])
    size += aligned(data.byteLength)
    return doc.accessors.push(accessor) - 1
  }
  const attributes = {
    POSITION: add(model.positions, 'VEC3', 34962, true),
    NORMAL: add(model.normals, 'VEC3', 34962)
  }
  if (model.texture) {
    attributes.TEXCOORD_0 = add(model.uvs, 'VEC2', 34962)
    const png = texturePNG(model.texture)
    const bufferView = doc.bufferViews.push({buffer: 0, byteOffset: size, byteLength: png.length}) - 1
    parts.push([size, png])
    size += aligned(png.length)
    doc.images = [{mimeType: 'image/png', bufferView}]
    doc.samplers = [{wrapS: 33071, wrapT: 33071}]
    doc.textures = [{source: 0, sampler: 0}]
    doc.materials[0].name = 'Side projection'
    doc.materials[0].pbrMetallicRoughness.baseColorTexture = {index: 0}
  } else doc.materials[0].pbrMetallicRoughness.baseColorFactor = [...model.colors.slice(0, 3), 1]
  const indices = add(model.indices, 'SCALAR', 34963)
  doc.meshes = [{name: 'Trace', primitives: [{attributes, indices, material: 0}]}]
  if (!p.joints.length) return glb(doc, parts, size)
  if (!model.weights || !model.jointIds) throw Error('Rebuild the mesh to bind the new skeleton')
  attributes.JOINTS_0 = add(model.jointIds, 'VEC4', 34962)
  attributes.WEIGHTS_0 = add(model.weights, 'VEC4', 34962)

  // Each segment pivots about the landmark at its base. Store the end as a
  // child node as well so tips are visible to downstream armature editors.
  const armature = doc.nodes.push({name: 'Armature'}) - 1
  doc.scenes[0].nodes.push(armature)
  doc.nodes[0].skin = 0
  const rest = p.joints.map(j => [
    (j.x - .5) * p.heightM * p.width / p.height, (.5 - j.y) * p.heightM, (j.z || 0) * p.heightM
  ])
  const base = p.joints.map(({parent}, i) => parent < 0 ? rest[i] : rest[parent])
  const inverse = new Float32Array(16 * base.length)
  const jointNodes = []
  function child(parent, node) {
    const id = doc.nodes.push(node) - 1
    const children = doc.nodes[parent].children ??= []
    children.push(id)
    return id
  }
  const delta = (a, b) => a.map((v, i) => v - b[i])
  for (const [i, {name, parent}] of p.joints.entries()) {
    const [x, y, z] = base[i]
    inverse.set([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -x, -y, -z, 1], 16 * i)
    const translation = parent < 0 ? base[i] : delta(base[i], base[parent])
    jointNodes.push(child(parent < 0 ? armature : jointNodes[parent],
      {name, translation, extras: {traceLandmark: i, tip: delta(rest[i], base[i])}}))
  }
  for (const [i, {name, parent}] of p.joints.entries()) {
    if (parent >= 0 && !p.joints.some(j => j.parent === i))
      child(jointNodes[i], {name: name + ' tip', translation: delta(rest[i], base[i])})
  }
  doc.skins = [{name: 'Trace skin', skeleton: armature, joints: jointNodes,
                inverseBindMatrices: add(inverse, 'MAT4')}]
  if (p.poses.length) {
    const samples = keys(p), offset = samples[0].time
    const times = Float32Array.from(samples, k => k.time - offset)
    if (times.some((t, i) => i && t <= times[i - 1])) throw Error('Keys are too close together for GLB time precision')
    const input = add(times, 'SCALAR', undefined, true)
    const channels = [], samplers = []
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
      const output = add(values, root ? 'VEC3' : 'VEC4')
      const sampler = samplers.push({input, output, interpolation: 'LINEAR'}) - 1
      channels.push({sampler, target: {node: jointNodes[j], path}})
    }
    doc.animations = [{name: 'Trace', channels, samplers, extras: {sourceStartSeconds: offset, fps: p.fps}}]
  }
  return glb(doc, parts, size)
}
