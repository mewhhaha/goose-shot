// Four-influence linear blend skinning for real-time previews. Palette
// entries already include the inverse bind. Each entry is either three
// affine rows, or Trace's compact in-plane [cos, sin, x, y] transform.
function weightScale(weights) {
  if (weights instanceof Uint16Array) return 65535
  if (weights instanceof Uint8Array) return 255
  if (weights instanceof Float32Array || weights instanceof Float64Array || Array.isArray(weights)) return 1
  throw Error('Expected floating or unsigned normalized weights')
}

// Combining weights on a clamped endpoint can leave two positive
// entries for one joint. glTF forbids this, even though the two entries
// apply the same matrix. Keep the first positive slot, retain the input
// precision, and do not disturb other attributes sharing either buffer.
export function combineInfluences({joints,weights}, jointCount) {
  const scale=weightScale(weights)
  if (!(joints instanceof Uint8Array || joints instanceof Uint16Array) ||
      Array.isArray(weights) || !joints.length || joints.length%4 ||
      weights.length!==joints.length || !Number.isInteger(jointCount) ||
      jointCount<1 || jointCount>65536) throw Error('Invalid four-influence skin')
  const Id=joints instanceof Uint8Array ? Uint8Array : Uint16Array
  const Value=scale===255 ? Uint8Array : scale===65535 ? Uint16Array :
    weights instanceof Float32Array ? Float32Array : Float64Array
  const ids=new Id(joints), values=new Value(weights)
  let merged=0, cleared=0, adjusted=0
  for (let first=0;first<ids.length;first+=4) {
    let sum=0
    for (let i=first;i<first+4;i++) {
      const w=weights[i]
      if (!(w>=0 && w<=scale) || (w && joints[i]>=jointCount)) throw Error('Invalid skin influence')
      if (!w && ids[i]) {
        ids[i]=0
        cleared++
      }
      sum+=w
    }
    if (Math.abs(sum/scale-1)>1e-6) throw Error('Skin weights must sum to one')
    let stored=0, packed=0, active=0, largest=first
    for (let i=first;i<first+4;i++) {
      if (!values[i]) continue
      let total=values[i]
      for (let j=i+1;j<first+4;j++) if (ids[j]===ids[i] && values[j]) {
        total+=values[j]
        values[j]=ids[j]=0
        merged++
      }
      // Two rounded fractions can sum to just above one. Bound that
      // roundoff only after checking the original total for this row.
      values[i]=Math.min(total,scale)
      stored+=values[i]
      if (values[i]>values[largest]) largest=i
      const lane=Math.fround(values[i])
      packed=Math.fround(packed+lane)
      if (lane>0) active++
    }
    // glTF checks a float32 sum with a tolerance per active slot.
    // A row accepted with two weights can miss the tighter bound after
    // they become one. Correct only this residual on the strongest slot.
    if (scale===1 && (Math.abs(packed-1)>2e-7*active || Math.abs(stored-1)>1e-6)) {
      values[largest]+=1-stored
      adjusted++
    }
  }
  return {joints:ids, weights:values, merged, cleared, adjusted}
}

export function blendTransform(out, palette, joints, weights, vertex) {
  const first = vertex * 4
  if (out.length !== 12 || !(out instanceof Float64Array || out instanceof Float32Array || Array.isArray(out)) ||
      !Number.isInteger(vertex) || first < 0 || first + 4 > joints.length || first + 4 > weights.length)
    throw Error('Invalid skin range')
  const planar = palette[0]?.length === 4
  if (planar) out.fill(0)
  blend(out, palette, joints, weights, first, weightScale(weights), planar)
  for (let i = 0; i < 12; i++)
    if (!Number.isFinite(out[i])) throw Error('Invalid skin transform')
  return out
}

// The pose loop knows the ranges, row width and weight storage for the
// whole mesh. Keep its temporary 3x4 matrix and reuse the planar zeros.
function blend(out, palette, joints, weights, first, scale, planar) {
  if (!planar) out.fill(0)
  let sum = 0, c = 0, s = 0, x = 0, y = 0
  for (let k = first; k < first + 4; k++) {
    const id = joints[k], weight = weights[k] / scale
    if (!Number.isInteger(id) || id < 0 || id >= palette.length || !(weight >= 0 && weight <= 1))
      throw Error('Invalid skin influence')
    if (!weight) continue
    for (let j = first; j < k; j++)
      if (joints[j] === id && weights[j]) throw Error('Repeated skin influence')
    sum += weight
    const m = palette[id]
    if (m?.length !== (planar ? 4 : 12)) throw Error('Inconsistent palette')
    if (planar) {
      c += weight*m[0]
      s += weight*m[1]
      x += weight*m[2]
      y += weight*m[3]
    } else {
      for (let i = 0; i < 12; i++) out[i] += weight*m[i]
    }
  }
  if (Math.abs(sum-1) > 1e-6) throw Error('Skin weights must sum to one')
  if (planar) {
    out[0] = out[5] = c
    out[1] = -s
    out[4] = s
    out[3] = x
    out[7] = y
    out[10] = 1
  }
}

function rigidPalette(rows) {
  const planar = rows[0]?.length === 4
  const near = (a,b) => Math.abs(a-b) < 1e-5
  for (const m of rows) {
    if (!m.every(Number.isFinite)) throw Error('Invalid skin transform')
    if (planar && m.length === 4 && near(m[0]*m[0]+m[1]*m[1],1)) continue
    if (!planar && m.length === 12) {
      const [a,b,c,,d,e,f,,g,h,i] = m
      if (near(a*a+b*b+c*c,1) && near(d*d+e*e+f*f,1) && near(a*d+b*e+c*f,0) &&
          near(b*f-c*e,g) && near(c*d-a*f,h) && near(a*e-b*d,i)) continue
    }
    throw Error('Expected rotation and translation joints')
  }
  return planar
}

// Use Trace's joint-blended directions for a rigid palette.
// This is the linear blend used in Trace, not inverse-transpose skinning
// with arbitrary joint scale. Report collapsed directions to the caller.
export function poseRigid({positions:p, normals:n, tangents:t}, palette, {joints, weights},
                          origin = [0,0,0]) {
  const vertices = p.length / 3
  if (!Number.isInteger(vertices) || !vertices || vertices*4 !== joints.length ||
      joints.length !== weights.length || n.length !== p.length ||
      (t && t.length !== 4*vertices) || !palette.length ||
      origin.length !== 3 || !origin.every(Number.isFinite)) throw Error('Invalid skin streams')
  const planar = rigidPalette(palette), scale = weightScale(weights)
  const positions = new Float32Array(p.length), normals = new Float32Array(p.length)
  const tangents = t && new Float32Array(t.length)
  const m = new Float64Array(12), [ox,oy,oz] = origin
  let collapsed = 0
  for (let k = 0, i = 0, j = 0; k < vertices; k++, i += 3, j += 4) {
    blend(m,palette,joints,weights,j,scale,planar)
    const x = p[i]+ox, y = p[i+1]+oy, z = p[i+2]+oz
    positions[i] = m[0]*x + m[1]*y + m[2]*z + m[3] - ox
    positions[i+1] = m[4]*x + m[5]*y + m[6]*z + m[7] - oy
    positions[i+2] = planar ? p[i+2] : m[8]*x + m[9]*y + m[10]*z + m[11] - oz
    const a = n[i], b = n[i+1], c = n[i+2]
    let u = m[0]*a + m[1]*b + m[2]*c + 0
    let v = m[4]*a + m[5]*b + m[6]*c + 0
    let w = m[8]*a + m[9]*b + m[10]*c + 0
    const length = planar ? Math.hypot(u,v,w) : Math.sqrt(u*u+v*v+w*w)
    if (!Number.isFinite(positions[i]) || !Number.isFinite(positions[i+1]) ||
        !Number.isFinite(positions[i+2]) || !Number.isFinite(length)) throw Error('Non-finite skinned vertex')
    // Opposite rotations can leave roundoff even for a perfect half turn.
    // Test relative to the source before normalizing that residual.
    const lost = length*length <= 1e-20*(a*a + b*b + c*c)
    if (lost) {
      collapsed++
      u = v = w = 0
    }
    const inv = lost ? 1 : 1/length
    normals[i] = u *= inv
    normals[i+1] = v *= inv
    normals[i+2] = w *= inv
    if (t) {
      const r = t[j], s = t[j+1], q = t[j+2]
      let tx = m[0]*r + m[1]*s + m[2]*q + 0
      let ty = m[4]*r + m[5]*s + m[6]*q + 0
      let tz = m[8]*r + m[9]*s + m[10]*q + 0
      const dot = u*tx + v*ty + w*tz
      tx -= u*dot
      ty -= v*dot
      tz -= w*dot
      const len = Math.sqrt(tx*tx+ty*ty+tz*tz)
      if (!Number.isFinite(len)) throw Error('Non-finite skinned tangent')
      const parallel = len*len <= 1e-20*(r*r + s*s + q*q)
      if (parallel) {
        collapsed++
        tx = ty = tz = 0
      }
      const f = parallel ? 1 : 1/len
      if (Math.abs(t[j+3]) !== 1) throw Error('Invalid tangent sign')
      tangents[j] = tx*f
      tangents[j+1] = ty*f
      tangents[j+2] = tz*f
      tangents[j+3] = t[j+3]
    }
  }
  return {positions, normals, tangents, collapsed}
}

// Snapshot four influences per vertex for repeated point queries. An
// optional index list selects a compact stream in the requested order.
// Evaluate each joint before weighting. Blending matrices first changes
// rounding in residuals and can lose small displacements at large pivots.
export function preparePointSkin({joints, weights}, vertices) {
  const scale = weightScale(weights), source = weights.length / 4
  const n = vertices === undefined ? source : vertices?.length
  if (!Number.isSafeInteger(source) || joints.length !== weights.length ||
      !Number.isSafeInteger(n) || n < 1 || n > 0x3fffffff)
    throw Error('Invalid skin streams')
  let used = 0, top = 0
  for (let i = 0; i < n; i++) {
    const v = vertices === undefined ? i : vertices[i]
    if (!Number.isInteger(v) || v < 0 || v >= source) throw Error('Invalid skin range')
    let sum = 0
    for (let k = v*4; k < v*4 + 4; k++) {
      const id = joints[k], w = weights[k]
      if (!Number.isInteger(id) || id < 0 || id >= 0xffffffff ||
          !Number.isFinite(w) || w < 0 || w > scale) throw Error('Invalid skin influence')
      top = Math.max(top,id)
      if (!w) continue
      for (let j = v*4; j < k; j++)
        if (joints[j] === id && weights[j]) throw Error('Repeated skin influence')
      sum += w / scale
      used++
    }
    if (Math.abs(sum-1) > 1e-6) throw Error('Skin weights must sum to one')
  }
  const ends = new Uint32Array(n)
  const joint = top <= 65535 ? new Uint16Array(used) : new Uint32Array(used)
  const factor = new Float64Array(used)
  for (let i = 0, end = 0; i < n; i++) {
    const base = (vertices === undefined ? i : vertices[i])*4
    for (let k = base; k < base + 4; k++) if (weights[k]) {
      joint[end] = joints[k]
      factor[end++] = weights[k] / scale
    }
    ends[i] = end
  }

  return function pose(p, palette, out = new Float64Array(n*3), origin = [0,0,0]) {
    if (p.length !== n*3 || out.length !== n*3 ||
        !(out instanceof Float32Array || out instanceof Float64Array) ||
        origin.length !== 3 || !Number.isFinite(origin[0]) ||
        !Number.isFinite(origin[1]) || !Number.isFinite(origin[2])) throw Error('Invalid skin range')
    if (palette.length <= top) throw Error('Invalid skin influence')
    const overlaps = a => a.buffer === out.buffer && a.byteOffset < out.byteOffset + out.byteLength &&
                          out.byteOffset < a.byteOffset + a.byteLength
    if (p !== out && overlaps(p)) throw Error('Overlapping skin streams')
    const planar = palette[0]?.length === 4, stride = planar ? 4 : 12
    for (const m of palette) {
      if (m?.length !== stride) throw Error('Inconsistent palette')
      if (overlaps(m)) throw Error('Overlapping skin streams')
      for (let j = 0; j < stride; j++)
        if (!Number.isFinite(m[j])) throw Error('Invalid skin transform')
    }
    const ox = origin[0], oy = origin[1], oz = origin[2]
    for (let i = 0, k = 0, j = 0; i < n; i++, k += 3) {
      const px = p[k], py = p[k+1], pz = p[k+2]
      if (!Number.isFinite(px) || !Number.isFinite(py) || !Number.isFinite(pz))
        throw Error('Non-finite skin point')
      const x = px + ox, y = py + oy, z = pz + oz
      let a = 0, b = 0, c = 0
      const last = ends[i]
      for (; j < last; j++) {
        const m = palette[joint[j]], w = factor[j]
        if (planar) {
          a += w * (m[0]*x - m[1]*y + m[2])
          b += w * (m[1]*x + m[0]*y + m[3])
        } else {
          a += w * (m[0]*x + m[1]*y + m[2]*z + m[3])
          b += w * (m[4]*x + m[5]*y + m[6]*z + m[7])
          c += w * (m[8]*x + m[9]*y + m[10]*z + m[11])
        }
      }
      out[k] = a - ox
      out[k+1] = b - oy
      out[k+2] = planar ? pz : c - oz
      if (!Number.isFinite(out[k]) || !Number.isFinite(out[k+1]) || !Number.isFinite(out[k+2]))
        throw Error('Non-finite skinned point')
    }
    return out
  }
}
