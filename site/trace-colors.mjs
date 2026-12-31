// Opt-in side projection. The visible side appears on both faces. Keep the
// source frame out of the saved project, and the background out of the GLB.
import {checkFrame} from './trace-outline.mjs'

export function projectColors(p, frame, positions) {
  checkFrame(frame)
  const {width: w, height: h, data: src} = frame
  if (p.width !== w || p.height !== h) throw Error('Colour frame must match the project dimensions')
  const uvs = new Float32Array(2 * positions.length / 3)
  for (let i = 0, j = 0; i < positions.length; i += 3, j += 2) {
    uvs[j] = .5 + positions[i] * h / w / p.heightM
    uvs[j + 1] = .5 - positions[i + 1] / p.heightM
  }
  // Extend interior colours past the UV boundary before mipmapping. Prefer
  // fully opaque, non-edge samples over antialiased background fringes.
  const data = new Uint8Array(3 * w * h), filled = new Uint8Array(w * h)
  const queue = new Uint32Array(w * h)
  let count = 0
  function seed(i) {
    data[i * 3] = src[i * 4]
    data[i * 3 + 1] = src[i * 4 + 1]
    data[i * 3 + 2] = src[i * 4 + 2]
    filled[i] = 1
    queue[count++] = i
  }
  const m = p.mask
  for (let y = 2; y < h - 2; y++) {
    for (let x = 2; x < w - 2; x++) {
      const i = y * w + x
      if (m[i] && m[i - 1] && m[i + 1] && m[i - w] && m[i + w] &&
          m[i - 2] && m[i + 2] && m[i - 2 * w] && m[i + 2 * w] &&
          m[i - 1 - w] && m[i + 1 - w] && m[i - 1 + w] && m[i + 1 + w] &&
          src[4 * i + 3] >= 128) seed(i)
    }
  }
  if (!count) for (let i = 0; i < m.length; i++) if (m[i] && src[4 * i + 3]) seed(i)
  if (!count) throw Error('No visible pixels inside the mask')
  function grow(i, j) {
    if (filled[j]) return
    filled[j] = 1
    data[3 * j] = data[3 * i]
    data[3 * j + 1] = data[3 * i + 1]
    data[3 * j + 2] = data[3 * i + 2]
    queue[count++] = j
  }
  for (let k = 0; k < count; k++) {
    const i = queue[k]
    if (i % w) grow(i, i - 1)
    if (i % w < w - 1) grow(i, i + 1)
    if (i >= w) grow(i, i - w)
    if (i + w < w * h) grow(i, i + w)
  }
  return {uvs, texture: {width: w, height: h, data}}
}

// Synchronous RGB PNG encoding for the dependency-free CLI and editor. Stored
// DEFLATE blocks avoid a browser-only canvas or a Node-only zlib dependency.
const crcTable = Uint32Array.from({length: 256}, (_, n) => {
  for (let i = 0; i < 8; i++) n = n & 1 ? 0xedb88320 ^ (n >>> 1) : n >>> 1
  return n
})

export function texturePNG({width: w, height: h, data}) {
  const size = (3 * w + 1) * h, blocks = Math.ceil(size / 65535)
  const bytes = new Uint8Array(8 + 3 * 12 + 13 + 6 + blocks * 5 + size)
  const view = new DataView(bytes.buffer)
  bytes.set([137, 80, 78, 71, 13, 10, 26, 10])
  let at = 8, start = 0
  function chunk(name) {
    start = at + 4
    at += 4
    for (const c of name) bytes[at++] = c.charCodeAt(0)
  }
  function finish() {
    view.setUint32(start - 4, at - start - 4)
    let crc = -1
    for (let i = start; i < at; i++) crc = (crc >>> 8) ^ crcTable[(crc ^ bytes[i]) & 255]
    view.setUint32(at, ~crc); at += 4
  }
  chunk('IHDR')
  view.setUint32(at, w); view.setUint32(at + 4, h); at += 8
  bytes.set([8, 2, 0, 0, 0], at); at += 5
  finish()
  chunk('IDAT')
  bytes.set([120, 1], at); at += 2
  let a = 1, b = 0, source = 0
  for (let i = 0; i < size; i++) {
    if (i % 65535 === 0) {
      const n = Math.min(65535, size - i)
      bytes[at++] = +(i + n === size)
      view.setUint16(at, n, true); view.setUint16(at + 2, 65535 - n, true)
      at += 4
    }
    const value = i % (3 * w + 1) === 0 ? 0 : data[source++]
    bytes[at++] = value
    a = (a + value) % 65521
    b = (b + a) % 65521
  }
  view.setUint32(at, b * 65536 + a); at += 4
  finish()
  chunk('IEND'); finish()
  return bytes
}
