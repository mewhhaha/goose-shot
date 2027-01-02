// Browser WebGPU compute preview for Goose Shot GSP1 kind-4 payloads.
// Default mode tries hardware WebGPU and falls back to an optional CPU callback.
// Loads only ./preview.wgsl relative to this module; never accepts caller shaders or GPU objects.

const SHADER_URL = new URL('./preview.wgsl', import.meta.url)
const HEADER_BYTES = 28 // 7 little-endian u32 section byte lengths
const SETTINGS_BASE = 6368 // 64B header + 6272B GGX LUT + 32B sky/panorama
const MAX_GRAPH_OPS = 96
const MAX_GRAPH_REGS = 16
const ZERO_TEXEL = new Uint8Array(12)
const ERROR_SCOPES = ['out-of-memory', 'validation', 'internal']
const MODES = new Set(['auto', 'gpu', 'hardware', 'cpu', 'software'])

export const LIMITS = Object.freeze({
  headerBytes: HEADER_BYTES, settingsBaseBytes: SETTINGS_BASE,
  maxWidth: 8192, maxHeight: 8192, maxPixels: 8388608,
  minSamples: 1, maxSamples: 64, minBounces: 1, maxBounces: 12,
  maxLights: 256, maxPass: 11, maxMaterials: 65536, maxTextures: 65536,
  maxVertices: 2097152, maxTriangles: 2097152,
  maxPrimarySamples: 67108864, maxBounceSteps: 268435456,
  maxBufferBytes: 128 << 20, maxTotalBytes: 384 << 20,
  strides: Object.freeze([16, 64, 32, 32, 40, 16, 12]),
  outputStride: 16, workgroupSize: Object.freeze([8, 8, 1]),
})

const fail = msg => { throw new Error(`WebGPU preview: ${msg}`) }
const isBufferSource = x => x instanceof ArrayBuffer || ArrayBuffer.isView(x) ||
  (typeof SharedArrayBuffer !== 'undefined' && x instanceof SharedArrayBuffer)

function toBytes(data) {
  if (ArrayBuffer.isView(data)) return new Uint8Array(data.buffer, data.byteOffset, data.byteLength)
  if (isBufferSource(data)) return new Uint8Array(data)
  throw new TypeError('WebGPU preview: expected ArrayBuffer or TypedArray')
}

const exactInt = x => Number.isFinite(x) && Math.floor(x) === x && Math.abs(x) <= 16777216

function validateProjections(view, start, materials, size) {
  const counts = Array.from({ length: 6 }, (_, i) => view.getFloat32(start + 4*i, true))
  if (!counts.every(x => exactInt(x) && x >= 0)) fail('invalid projection counts')
  const [mats, triplanar, objects, instances, decals, total] = counts
  const words = 2 + Math.ceil(mats/4) + 2*triplanar + Math.ceil(objects/4) + 3*instances + 9*decals
  if (triplanar > mats || mats > materials || instances > objects || decals > 4096 ||
      total !== size || size !== Math.ceil(words/4)*4 || size > 4*65536) {
    fail('inconsistent projection table')
  }
}

function validateGraphs(view, mapsOff, mapVec4s, matCount, texCount, graphBase) {
  const tableLen = (matCount + 3) >> 2
  if (graphBase + tableLen + 2 > mapVec4s) fail('graph table exceeds maps buffer')
  const f32 = idx => view.getFloat32(mapsOff + idx * 4, true)
  const seen = new Set()
  for (let mi = 0; mi < matCount; mi++) {
    const entryF = f32(graphBase * 4 + mi)
    if (!exactInt(entryF)) fail('invalid graph table entry')
    const entry = entryF | 0
    if (entry === 0 || seen.has(entry)) continue
    seen.add(entry)
    if (entry > 0) {
      const at = graphBase + entry
      if (entry < tableLen || at + 2 > mapVec4s) fail('shader graph offset out of range')
      const countF = f32(at * 4)
      if (!exactInt(countF) || countF < 1 || countF > MAX_GRAPH_OPS) fail('invalid shader graph instruction count')
      const count = countF | 0
      if (at + 2 + count > mapVec4s) fail('shader graph exceeds maps buffer')
      for (let o = 0; o < 4; o++) {
        const reg = f32((at + 1) * 4 + o)
        if (!exactInt(reg) || reg < -1 || reg >= MAX_GRAPH_REGS) fail('invalid shader graph output register')
      }
      for (let k = 0; k < count; k++) {
        const base = (at + 2 + k) * 4
        const x = f32(base), y = f32(base + 1), z = f32(base + 2), w = f32(base + 3)
        if (!exactInt(w) || w < 0) fail('invalid shader graph opcode')
        const op = w & 31, dst = w >> 5
        if (op > 18 || dst >= MAX_GRAPH_REGS) fail('shader graph opcode or register out of range')
        if (op === 0) {
          if (!Number.isFinite(x) || !Number.isFinite(y) || !Number.isFinite(z)) fail('non-finite shader graph constant')
          continue
        }
        if (!exactInt(x) || !exactInt(y) || !exactInt(z) || x < 0 || y < 0 || z < 0) fail('invalid shader graph operands')
        if (op === 6) {
          if (x >= MAX_GRAPH_REGS || y >= texCount) fail('shader graph image operand out of range')
        } else if (op === 7 || op === 8 || op === 9 || op === 14) {
          if (x >= MAX_GRAPH_REGS || y >= MAX_GRAPH_REGS) fail('shader graph binary operand out of range')
        } else if (op === 13) {
          if (x >= MAX_GRAPH_REGS || y >= MAX_GRAPH_REGS || z >= MAX_GRAPH_REGS) fail('shader graph mix operand out of range')
        } else if (op >= 10 && x >= MAX_GRAPH_REGS) {
          fail('shader graph unary operand out of range')
        }
      }
    } else {
      const rel = -entry
      const at = graphBase + rel
      if (rel < tableLen || at + 2 > mapVec4s) fail('wear record offset out of range')
      const exposed = f32(at * 4), slotF = f32(at * 4 + 1), flagsF = f32(at * 4 + 2), amount = f32(at * 4 + 3)
      if (!exactInt(exposed) || exposed < 0 || exposed >= matCount ||
          !exactInt(flagsF) || flagsF < 0 || flagsF > 31 ||
          !Number.isFinite(amount) || amount < 0 || amount > 1 ||
          !Number.isFinite(f32((at + 1) * 4)) || !Number.isFinite(f32((at + 1) * 4 + 1)) || !Number.isFinite(f32((at + 1) * 4 + 2))) {
        fail('invalid wear record header')
      }
      const flags = flagsF | 0
      const vertex = (flags & 8) !== 0, local = (flags & 16) !== 0
      if (vertex) {
        if (slotF !== 0 || local) fail('invalid vertex wear mask')
      } else {
        if (!exactInt(slotF) || Math.abs(slotF) > texCount) fail('wear texture index out of range')
        if (local) {
          if (slotF === 0 || at + 5 > mapVec4s) fail('local wear transform exceeds maps buffer')
          for (let j = 0; j < 12; j++) {
            if (!Number.isFinite(f32((at + 2) * 4 + j))) fail('non-finite local wear transform')
          }
        }
      }
    }
  }
}

export function parsePacket(data) {
  const bytes = toBytes(data)
  const total = bytes.byteLength
  if (total >= 4 && bytes[0] === 0x47 && bytes[1] === 0x53 && bytes[2] === 0x50 && bytes[3] === 0x31) {
    fail('payload must exclude the 24-byte GSP1 header')
  }
  if (total < HEADER_BYTES) fail(`truncated header (${total} < ${HEADER_BYTES} bytes)`)
  if (total > LIMITS.maxTotalBytes) fail('payload exceeds 384 MiB limit')

  const view = new DataView(bytes.buffer, bytes.byteOffset, total)
  const sizes = new Array(7)
  const offsets = new Array(7)
  let offset = HEADER_BYTES
  for (let i = 0; i < 7; i++) {
    const size = view.getUint32(i * 4, true)
    if (size > LIMITS.maxBufferBytes) fail(`buffer ${i} exceeds 128 MiB limit`)
    sizes[i] = size
    offsets[i] = offset
    offset += size
  }
  if (offset !== total) {
    fail(offset > total ? `truncated payload (${total} < ${offset})` : `${total - offset} trailing bytes`)
  }
  if (sizes[0] < 64) fail(`invalid settings size ${sizes[0]}`)
  for (let i = 1; i <= 5; i++) {
    if (!sizes[i] || sizes[i] % LIMITS.strides[i]) fail(`invalid buffer ${i} size ${sizes[i]}`)
  }
  if (sizes[6] % 12) fail(`invalid texels size ${sizes[6]}`)

  const word = i => view.getUint32(HEADER_BYTES + i * 4, true)
  const width = word(0), height = word(1), samples = word(2), bounces = word(3)
  const cropX = word(4), fullWidth = word(6), passId = word(8), transparent = word(9)
  const lights = word(10), suns = word(11), texOff = word(12), nodes = word(13), triangles = word(14)

  const verts = sizes[1] / 64, facets = sizes[2] / 32, mapVec4s = sizes[5] / 16
  if (width < 1 || width > LIMITS.maxWidth || height < 1 || height > LIMITS.maxHeight || width * height > LIMITS.maxPixels) {
    fail(`invalid dimensions ${width}x${height}`)
  }
  if (samples < 1 || samples > LIMITS.maxSamples || bounces < 1 || bounces > LIMITS.maxBounces) {
    fail(`invalid samples (${samples}) or bounces (${bounces})`)
  }
  if (width * height * samples > LIMITS.maxPrimarySamples || width * height * samples * bounces > LIMITS.maxBounceSteps) {
    fail('frame exceeds capped shader work')
  }
  if (fullWidth < width || cropX + width > fullWidth) fail('invalid crop window')
  if (passId > LIMITS.maxPass || transparent > 1) fail('invalid pass or transparency flag')
  if (lights + suns > LIMITS.maxLights) fail(`light count (${lights + suns}) exceeds ${LIMITS.maxLights}`)
  const expectedSettings = SETTINGS_BASE + (5 * samples + 7 * lights + 4 * suns) * 16
  if (sizes[0] !== expectedSettings) fail(`settings size ${sizes[0]} != expected ${expectedSettings}`)
  if (verts > LIMITS.maxVertices || facets > LIMITS.maxTriangles) fail('mesh exceeds 2,097,152 vertices or faces')
  if (nodes !== sizes[3] / 32 || triangles !== facets || triangles !== sizes[4] / 40) {
    fail('header node/triangle counts mismatch buffers')
  }
  const graphBaseF = view.getFloat32(HEADER_BYTES + SETTINGS_BASE - 8, true)
  if (!exactInt(graphBaseF) || graphBaseF < 0) fail('invalid graph table offset')
  const graphBase = graphBaseF | 0
  let texEnd = graphBase || mapVec4s
  const matCount = texOff / 9
  const projection = view.getFloat32(HEADER_BYTES + SETTINGS_BASE - 4, true)
  if (projection !== 0) {
    if (!exactInt(projection) || projection < texOff || projection > texEnd - 4 || texEnd > mapVec4s) {
      fail('invalid projection table offset')
    }
    validateProjections(view, offsets[5] + projection * 16, matCount, texEnd - projection)
    texEnd = projection
  }
  const opticsBase = view.getFloat32(HEADER_BYTES + SETTINGS_BASE + 76, true)
  if (opticsBase !== 0) {
    if (!exactInt(opticsBase) || opticsBase + Math.ceil(matCount/4)*4 !== texEnd) fail('invalid optics table offset')
    texEnd = opticsBase
  }
  const finishBase = view.getFloat32(HEADER_BYTES + SETTINGS_BASE + 72, true)
  if (finishBase !== 0) {
    if (!exactInt(finishBase) || finishBase + 4 * matCount !== texEnd) fail('invalid finish table offset')
    texEnd = finishBase
  }
  const texCount = (texEnd - texOff) / 4
  if (texOff < 9 || texOff % 9 || texOff > texEnd || texEnd > mapVec4s || (texEnd - texOff) % 4 ||
      matCount > LIMITS.maxMaterials || texCount > LIMITS.maxTextures) {
    fail('invalid material/texture metadata layout')
  }
  if (graphBase > 0) validateGraphs(view, offsets[5], mapVec4s, matCount, texCount, graphBase)

  return {
    width, height, samples, bounces, sizes, offsets, bytes,
    constants: {
      projections: Number(projection > 0), graphs: Number(graphBase > 0),
      optics: Number(opticsBase > 0), finishing: Number(finishBase > 0),
      paletteImages: word(15) >>> 31,
    },
    uploadBytes: total - HEADER_BYTES,
    outputBytes: width * height * LIMITS.outputStride,
  }
}

async function popScopes(device) {
  const errs = await Promise.all(
    ERROR_SCOPES.map(() => device.popErrorScope().catch(err => ({ message: String(err) }))),
  )
  return errs.filter(Boolean)
}

function checkOptions(options, allowedKeys) {
  if (options === undefined) return {}
  if (!options || typeof options !== 'object' || Array.isArray(options)) {
    throw new TypeError('WebGPU preview: options must be an object')
  }
  for (const key of Object.keys(options)) {
    if (!allowedKeys.includes(key)) fail(`unsupported option "${key}"`)
  }
  if (options.signal !== undefined && !(options.signal instanceof AbortSignal)) {
    throw new TypeError('WebGPU preview: invalid AbortSignal')
  }
  if (options.fallback !== undefined && typeof options.fallback !== 'function') {
    throw new TypeError('WebGPU preview: fallback must be a function')
  }
  return options
}

function validateSamples(pixels, pkt) {
  if (!(pixels instanceof Float32Array) || pixels.length !== pkt.width * pkt.height * 4) {
    fail('invalid output sample buffer')
  }
  for (let i = 0; i < pixels.length; i += 4) {
    const hits = pixels[i + 3]
    if (!Number.isFinite(pixels[i]) || !Number.isFinite(pixels[i + 1]) || !Number.isFinite(pixels[i + 2]) ||
        !Number.isFinite(hits) || hits < 0 || hits > pkt.samples || Math.floor(hits) !== hits) {
      fail('device returned invalid samples')
    }
  }
  return pixels
}

async function selectAdapter(mode, powerPreference) {
  if (typeof navigator === 'undefined' || !navigator.gpu) {
    fail(typeof isSecureContext !== 'undefined' && !isSecureContext
      ? 'navigator.gpu requires https or localhost'
      : 'WebGPU is not supported in this browser')
  }
  const wantSoftware = mode === 'software'
  const opts = powerPreference ? { powerPreference } : {}
  if (wantSoftware) opts.forceFallbackAdapter = true
  const adapter = await navigator.gpu.requestAdapter(opts)
  if (!adapter) fail(wantSoftware ? 'no software WebGPU adapter available' : 'no hardware WebGPU adapter available')
  const info = adapter.info ?? (adapter.requestAdapterInfo ? await adapter.requestAdapterInfo() : {})
  const software = Boolean(info?.isFallbackAdapter ?? adapter.isFallbackAdapter)
  if (software !== wantSoftware) {
    fail(wantSoftware ? 'browser did not provide a software adapter' : 'no hardware WebGPU adapter available (only software adapter found)')
  }
  return { adapter, info, software }
}

function resolveUrl(source) {
  let url
  try { url = source instanceof URL ? source : new URL(source, globalThis.location?.href) }
  catch { fail('invalid .gsp URL') }
  if (url.protocol !== 'http:' && url.protocol !== 'https:') fail(`unsupported URL protocol "${url.protocol}"`)
  return url
}

async function initGpu(mode, powerPreference, signal) {
  const { adapter, info: rawInfo, software } = await selectAdapter(mode, powerPreference)
  const resp = await fetch(SHADER_URL, { signal })
  if (!resp.ok) fail(`failed to load preview.wgsl (${resp.status} ${resp.statusText})`)
  const code = await resp.text()
  if (!code.trim()) fail('preview.wgsl is empty')

  const dev = await adapter.requestDevice()
  const lim = dev.limits
  if (lim.maxStorageBuffersPerShaderStage < 8 || lim.maxComputeWorkgroupSizeX < 8 ||
      lim.maxComputeWorkgroupSizeY < 8 || lim.maxComputeWorkgroupSizeZ < 1 ||
      lim.maxComputeInvocationsPerWorkgroup < 64) {
    dev.destroy()
    fail('device limits below requirements')
  }

  let lostError = null, uncaptured = null, notifyLoss = null
  const lostSignal = new Promise((_, reject) => { notifyLoss = reject })
  lostSignal.catch(() => {})
  const state = {
    closed: false,
    get lostError() { return lostError },
    takeUncaptured() { const err = uncaptured; uncaptured = null; return err },
  }
  dev.lost.then(loss => {
    if (state.closed) return
    lostError = new Error(`WebGPU preview: device lost (${loss.reason || 'unknown'}${loss.message ? `: ${loss.message}` : ''})`)
    notifyLoss(lostError)
  })
  dev.addEventListener('uncapturederror', ev => {
    if (!state.closed) uncaptured = new Error(`WebGPU preview: GPU error (${ev.error?.message || ev.error || 'unknown'})`)
  })

  try {
    for (const f of ERROR_SCOPES) dev.pushErrorScope(f)
    const module = dev.createShaderModule({ label: 'goose-shot-preview', code })
    if (module.getCompilationInfo) {
      const errs = (await module.getCompilationInfo()).messages.filter(m => m.type === 'error')
      if (errs.length) {
        await popScopes(dev)
        fail(`preview.wgsl compilation failed: ${errs.map(m => `${m.lineNum}:${m.linePos} ${m.message}`).join('; ')}`)
      }
    }
    const entries = Array.from({ length: 8 }, (_, binding) => ({
      binding, visibility: GPUShaderStage.COMPUTE, buffer: { type: binding < 7 ? 'read-only-storage' : 'storage' },
    }))
    const bindGroupLayout = dev.createBindGroupLayout({ entries })
    const layout = dev.createPipelineLayout({ bindGroupLayouts: [bindGroupLayout] })
    const pipelines = new Map()
    const errs = await popScopes(dev)
    if (errs.length) fail(`pipeline setup failed: ${errs.map(e => e.message).join('; ')}`)
    if (lostError) throw lostError
    if (uncaptured) throw uncaptured
    return { dev, lim, bindGroupLayout, layout, module, pipelines, rawInfo, software, lostSignal, state }
  } catch (err) {
    state.closed = true
    try { dev.destroy() } catch {}
    throw err
  }
}

export async function openPreview(options) {
  const { device: rawMode = 'auto', fallback, powerPreference, signal } =
    checkOptions(options, ['device', 'fallback', 'powerPreference', 'signal'])
  if (!MODES.has(rawMode)) fail(`invalid device mode "${rawMode}"`)
  if (powerPreference !== undefined && powerPreference !== 'high-performance' && powerPreference !== 'low-power') {
    fail(`invalid powerPreference "${powerPreference}"`)
  }
  if (signal?.aborted) fail('aborted')

  const mode = rawMode === 'hardware' ? 'gpu' : rawMode
  const t0 = performance.now()
  let gpu = null
  let cpuReason = ''
  if (mode === 'cpu') {
    if (!fallback) throw new TypeError('WebGPU preview: cpu mode requires a fallback callback')
    cpuReason = 'CPU selected'
  } else {
    try {
      gpu = await initGpu(mode, powerPreference, signal)
    } catch (err) {
      if (mode === 'auto' && fallback && !signal?.aborted) cpuReason = err.message
      else throw err
    }
  }

  const info = Object.freeze({
    backend: gpu ? (gpu.software ? 'wgpu-software' : 'wgpu-hardware') : 'cpu',
    vendor: gpu?.rawInfo.vendor || '', architecture: gpu?.rawInfo.architecture || '',
    device: gpu?.rawInfo.device || '', description: gpu?.rawInfo.description || '',
    software: Boolean(gpu?.software), reason: cpuReason,
    limits: gpu ? Object.freeze({
      maxStorageBufferBindingSize: gpu.lim.maxStorageBufferBindingSize,
      maxBufferSize: gpu.lim.maxBufferSize,
      maxStorageBuffersPerShaderStage: gpu.lim.maxStorageBuffersPerShaderStage,
      maxComputeWorkgroupsPerDimension: gpu.lim.maxComputeWorkgroupsPerDimension,
    }) : null,
    setupMs: performance.now() - t0,
  })

  const inputs = new Array(7).fill(null)
  const boundBufs = new Array(8).fill(null)
  const boundSizes = new Array(8).fill(0)
  let outBuf = null, readBuf = null, bindGroup = null, peakBytes = 0
  let closed = false, active = 0, tail = Promise.resolve()

  function releaseGpu() {
    for (let i = 0; i < 7; i++) if (inputs[i]) { try { inputs[i].destroy() } catch {} inputs[i] = null }
    for (const buf of [outBuf, readBuf]) if (buf) { try { buf.destroy() } catch {} }
    outBuf = readBuf = bindGroup = null
    boundBufs.fill(null)
    boundSizes.fill(0)
    if (gpu) {
      gpu.state.closed = true
      try { gpu.dev.destroy() } catch {}
      gpu = null
    }
  }

  async function runCpu(pkt, reason) {
    const startMs = performance.now()
    const out = await fallback(pkt.bytes, {
      width: pkt.width, height: pkt.height, samples: pkt.samples, bounces: pkt.bounces, reason,
    })
    if (closed) fail('device is closed')
    const pixels = validateSamples(out instanceof Float32Array ? out : out?.pixels, pkt)
    return {
      width: pkt.width, height: pkt.height, samples: pkt.samples, bounces: pkt.bounces, pixels,
      stats: {
        backend: 'cpu', reason, totalMs: performance.now() - startMs,
        uploadBytes: pkt.uploadBytes, readbackBytes: pkt.outputBytes, reusedBuffers: false, reusedBindGroup: false,
      },
    }
  }

  async function runGpu(pkt) {
    const g = gpu, lim = g.lim, dev = g.dev
    const cap = Math.min(lim.maxStorageBufferBindingSize, lim.maxBufferSize)
    const activeSizes = [...pkt.sizes.slice(0, 6), pkt.sizes[6] || 12, pkt.outputBytes]
    for (let i = 0; i < 8; i++) {
      if (activeSizes[i] > cap) fail(`${i < 7 ? `buffer ${i}` : 'output'} exceeds device limit`)
    }
    if (Math.ceil(pkt.width / 8) > lim.maxComputeWorkgroupsPerDimension ||
        Math.ceil(pkt.height / 8) > lim.maxComputeWorkgroupsPerDimension) fail('dispatch exceeds workgroup limit')

    const checkAlive = () => {
      if (closed) fail('device closed during draw')
      if (g.state.lostError) throw g.state.lostError
    }
    checkAlive()
    const prior = g.state.takeUncaptured()
    if (prior) throw prior

    const startMs = performance.now()
    for (const f of ERROR_SCOPES) dev.pushErrorScope(f)
    let scopesOpen = true, mapped = false
    const finishScopes = async () => scopesOpen ? (scopesOpen = false, popScopes(dev)) : []

    try {
      let reusedBuffers = true
      for (let i = 0; i < 7; i++) {
        if (!inputs[i] || inputs[i].size < activeSizes[i]) {
          reusedBuffers = false
          const old = inputs[i]
          inputs[i] = null
          if (old) old.destroy()
          inputs[i] = dev.createBuffer({ size: activeSizes[i], usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST })
        }
        if (i === 6 && !pkt.sizes[6]) dev.queue.writeBuffer(inputs[i], 0, ZERO_TEXEL)
        else dev.queue.writeBuffer(inputs[i], 0, pkt.bytes, pkt.offsets[i], pkt.sizes[i])
      }
      if (!outBuf || outBuf.size < pkt.outputBytes) {
        reusedBuffers = false
        const oldOut = outBuf, oldRead = readBuf
        outBuf = readBuf = null
        if (oldOut) oldOut.destroy()
        if (oldRead) oldRead.destroy()
        outBuf = dev.createBuffer({ size: pkt.outputBytes, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_SRC | GPUBufferUsage.COPY_DST })
        readBuf = dev.createBuffer({ size: pkt.outputBytes, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ })
      }

      const current = [...inputs, outBuf]
      const reusedBindGroup =
        bindGroup !== null && current.every((b, i) => boundBufs[i] === b && boundSizes[i] === activeSizes[i])
      if (!reusedBindGroup) {
        bindGroup = dev.createBindGroup({
          layout: g.bindGroupLayout,
          entries: current.map((buffer, binding) => {
            boundBufs[binding] = buffer
            boundSizes[binding] = activeSizes[binding]
            return { binding, resource: { buffer, offset: 0, size: activeSizes[binding] } }
          }),
        })
      }

      // Upload all caller-owned bytes before the first await. Reuse up to
      // 32 pipelines, keyed by four table offsets and one packing bit.
      const key = Object.values(pkt.constants).join('')
      let pipeline = g.pipelines.get(key)
      let pipelineMs = 0
      if (!pipeline) {
        const t = performance.now()
        pipeline = await Promise.race([
          dev.createComputePipelineAsync({
            layout: g.layout, compute: { module: g.module, entryPoint: 'main', constants: pkt.constants },
          }),
          g.lostSignal,
        ])
        checkAlive()
        g.pipelines.set(key, pipeline)
        pipelineMs = performance.now() - t
      }
      const enc = dev.createCommandEncoder()
      enc.clearBuffer(outBuf, 0, pkt.outputBytes)
      const pass = enc.beginComputePass()
      pass.setPipeline(pipeline)
      pass.setBindGroup(0, bindGroup)
      pass.dispatchWorkgroups(Math.ceil(pkt.width / 8), Math.ceil(pkt.height / 8), 1)
      pass.end()
      enc.copyBufferToBuffer(outBuf, 0, readBuf, 0, pkt.outputBytes)
      dev.queue.submit([enc.finish()])
      const uploadMs = performance.now() - startMs - pipelineMs

      const gpuErrors = await finishScopes()
      checkAlive()
      if (gpuErrors.length) fail(`GPU draw failed: ${gpuErrors.map(e => e.message).join('; ')}`)

      const readStart = performance.now()
      await Promise.race([readBuf.mapAsync(GPUMapMode.READ, 0, pkt.outputBytes), g.lostSignal])
      mapped = true
      checkAlive()
      const pixels = validateSamples(new Float32Array(readBuf.getMappedRange(0, pkt.outputBytes).slice(0)), pkt)
      const readbackMs = performance.now() - readStart
      const unc = g.state.takeUncaptured()
      if (unc) throw unc

      let deviceBytes = outBuf.size + readBuf.size
      for (const buf of inputs) if (buf) deviceBytes += buf.size
      if (deviceBytes > peakBytes) peakBytes = deviceBytes
      return {
        width: pkt.width, height: pkt.height, samples: pkt.samples, bounces: pkt.bounces, pixels,
        stats: {
          backend: g.software ? 'wgpu-software' : 'wgpu-hardware',
          pipelineMs, uploadMs, readbackMs, totalMs: performance.now() - startMs,
          uploadBytes: pkt.uploadBytes, readbackBytes: pkt.outputBytes,
          deviceBytes, peakDeviceBytes: peakBytes, reusedBuffers, reusedBindGroup,
        },
      }
    } catch (err) {
      await finishScopes()
      checkAlive()
      throw err
    } finally {
      if (mapped && readBuf) { try { readBuf.unmap() } catch {} }
    }
  }

  async function execute(pkt) {
    if (closed) fail('device is closed')
    if (!gpu) return runCpu(pkt, cpuReason)
    try { return await runGpu(pkt) }
    catch (err) {
      if (!closed && mode === 'auto' && fallback) {
        cpuReason = err.message
        releaseGpu()
        return runCpu(pkt, cpuReason)
      }
      throw err
    }
  }

  function submit(data, owned) {
    if (closed) return Promise.reject(new Error('WebGPU preview: device is closed'))
    let pkt
    try { pkt = parsePacket(data) } catch (err) { return Promise.reject(err) }
    const queued = active > 0
    // Only an immediate GPU-only draw finishes reading the caller's
    // bytes synchronously. A CPU fallback can run after compilation,
    // upload or readback fails. A fetched replay already owns its bytes.
    if (!owned && (queued || !gpu || (mode === 'auto' && fallback))) pkt.bytes = pkt.bytes.slice()
    active++
    const step = async () => { try { return await execute(pkt) } finally { active-- } }
    const result = queued ? tail.then(step, step) : step()
    tail = result.then(() => {}, () => {})
    return result
  }

  function draw(data) { return submit(data, false) }

  async function replay(source, options) {
    if (closed) fail('device is closed')
    const { signal: replaySignal } = checkOptions(options, ['signal'])
    if (isBufferSource(source)) return draw(source)
    if (typeof Blob !== 'undefined' && source instanceof Blob) {
      if (source.size > LIMITS.maxTotalBytes) fail('payload exceeds 384 MiB limit')
      return submit(await source.arrayBuffer(), true)
    }
    let res = null
    if (typeof Response !== 'undefined' && source instanceof Response) res = source
    else if (typeof source === 'string' || source instanceof URL) res = await fetch(resolveUrl(source), { signal: replaySignal })
    if (!res) throw new TypeError('WebGPU preview: unsupported replay source')
    if (!res.ok) fail(`failed to fetch .gsp (${res.status} ${res.statusText})`)
    const length = res.headers?.get?.('content-length')
    if (length && Number(length) > LIMITS.maxTotalBytes) {
      await res.body?.cancel?.()
      fail('payload exceeds 384 MiB limit')
    }
    return submit(await res.arrayBuffer(), true)
  }

  function close() {
    if (closed) return
    closed = true
    releaseGpu()
  }

  const handle = { info, get closed() { return closed }, draw, replay, close, dispose: close }
  if (typeof Symbol.dispose === 'symbol') handle[Symbol.dispose] = close
  return handle
}
