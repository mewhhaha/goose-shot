// Optional, offline browser replay. Run tests/texture_samplers.py first.
// Pass an old Orbit executable to include the former export.
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {readFileSync, writeFileSync} from 'node:fs'
import {createRequire} from 'node:module'
import {resolve} from 'node:path'

const require = createRequire(import.meta.url)
const {chromium} = require('playwright')
const {buildSync} = require('esbuild')
const base = 'build/samplers/'
const read = file => readFileSync(base + file)
const save = (file, bytes) => writeFileSync(base + file, bytes)

// The same panel, texture and UVs three times. Increase the repeat count
// to minify the texels. The middle and right panels are controls.
const doc = JSON.parse(read('panels.gltf'))
doc.samplers = [{minFilter: 9987}, {minFilter: 9729}]
doc.textures = [{source: 0}, {source: 0, sampler: 0}, {source: 0, sampler: 1}]
const vertices = read('vertices.bin')
for (let offset = 12; offset < vertices.length; offset += 20) {
  for (const i of [offset, offset + 4]) vertices.writeFloatLE(vertices.readFloatLE(i) * 57, i)
}
doc.buffers[0].uri = 'data:application/octet-stream;base64,' + vertices.toString('base64')
doc.images[0].uri = 'data:image/png;base64,' + read('corners.png').toString('base64')
save('filters.gltf', JSON.stringify(doc))

const bundle = buildSync({
  stdin: {contents: `
    import * as THREE from 'three'
    import {GLTFLoader} from 'three/examples/jsm/loaders/GLTFLoader.js'
    window.viewer = {THREE, GLTFLoader}`, resolveDir: process.cwd()},
  nodePaths: [resolve(require.resolve('three'), '../../..')],
  bundle: true, write: false, format: 'iife',
})
const browser = await chromium.launch({executablePath: process.env.CHROMIUM,
  args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader']})
try {
  const page = await browser.newPage()
  await page.context().setOffline(true)
  await page.addScriptTag({content: bundle.outputFiles[0].text})
  for (const [label, exe] of [['source'], ['after', 'build/tests/orbit'], ['before', process.argv[2]]]) {
    if (label === 'before' && !exe) continue
    const file = exe ? 'filters-' + label + '.glb' : 'filters.gltf'
    if (exe) execFileSync(exe, ['--allow-files', '.', '--allow-fork', '--', '--at', 'f0',
      '--input', base + 'filters.gltf', '--export', base + file])
    const result = await page.evaluate(async data => {
      const {THREE, GLTFLoader} = window.viewer
      const {scene} = await new GLTFLoader().parseAsync(Uint8Array.from(atob(data), c => c.charCodeAt(0)).buffer, '')
      const modes = []
      scene.traverse(mesh => {
        if (!mesh.isMesh) return
        const {map} = mesh.material
        modes.push([mesh.getWorldPosition(new THREE.Vector3()).x, map.generateMipmaps, map.minFilter])
        mesh.material = new THREE.MeshBasicMaterial({map})
      })
      const camera = new THREE.OrthographicCamera(-3, 3, 1, -1, 0.1, 5)
      camera.position.z = 2
      const renderer = new THREE.WebGLRenderer({antialias: false})
      renderer.setSize(600, 200)
      renderer.render(scene, camera)
      const png = renderer.domElement.toDataURL().split(',')[1]
      renderer.dispose()
      return {revision: THREE.REVISION, modes: modes.sort((a, b) => a[0] - b[0]), png}
    }, read(file).toString('base64'))
    save('filters-' + label + '.png', Buffer.from(result.png, 'base64'))
    console.log(label, result.revision, result.modes)
    assert.deepEqual(result.modes.map(row => row[1]), [label !== 'before', true, false])
  }
  assert(read('filters-source.png').equals(read('filters-after.png')), 'changed pixels after export')
  if (process.argv[2]) assert(!read('filters-source.png').equals(read('filters-before.png')))
} finally {
  await browser.close()
}
