// The portable counterpart of asset::bake. Matrices are three affine
// rows (four numbers each). Keep intermediate precision until storage.
export function normalFrame(m) {
  if (m.length !== 12 || !m.every(Number.isFinite)) throw Error('Expected three finite affine rows')
  const [a,b,c,,d,e,f,,g,h,i] = m
  const x = e*i-f*h, y = f*g-d*i, z = d*h-e*g
  const det = a*x + b*y + c*z
  if (!Number.isFinite(det) || !det) throw Error('Singular mesh transform')
  // Only the direction matters. Scale the inverse transpose by |det|.
  const matrix = [x,y,z,0, h*c-i*b,i*a-g*c,g*b-h*a,0, b*f-c*e,c*d-a*f,a*e-b*d,0]
  if (det < 0) for (let k = 0; k < matrix.length; k++) matrix[k] = -matrix[k]
  return {matrix, reversed: det < 0}
}

// Append a triangle list into preallocated streams. Unit scales both
// the source coordinates and the translation. Origin is in source units.
// Callers can share a source between instances. Destination spans are
// scratch until the call succeeds and must be disjoint from the source.
export function bakeMesh(source, m, destination, {
  vertex = 0, index = 0, unit = 1, origin = [0,0,0], back = false
} = {}) {
  const {positions:p, normals:n, tangents:t, indices:f} = source
  const {positions, normals, tangents, indices} = destination
  const count = p.length / 3, end = vertex + count
  if (![vertex,index,count].every(Number.isSafeInteger) || vertex < 0 || index < 0 ||
      count < 1 || f.length % 3 || index % 3 || typeof back !== 'boolean' || !(unit > 0) || !Number.isFinite(unit) ||
      origin.length !== 3 || !origin.every(Number.isFinite) ||
      !(positions instanceof Float32Array) || end*3 > positions.length ||
      (n && (n.length !== p.length || !(normals instanceof Float32Array) || end*3 > normals.length)) ||
      (t && (!n || t.length !== 4*count || !(tangents instanceof Float32Array) || end*4 > tangents.length)) ||
      !(indices instanceof Uint16Array || indices instanceof Uint32Array) ||
      index + f.length > indices.length || end > 2 ** (8 * indices.BYTES_PER_ELEMENT))
    throw Error('Invalid mesh streams or destination range')
  const {matrix:r, reversed} = normalFrame(m)
  const dx = (m[3]-origin[0])*unit, dy = (m[7]-origin[1])*unit, dz = (m[11]-origin[2])*unit
  const min = [Infinity,Infinity,Infinity], max = [-Infinity,-Infinity,-Infinity]
  for (let j = 0, k = vertex*3; j < p.length; j += 3, k += 3) {
    const x = p[j]*unit, y = p[j+1]*unit, z = p[j+2]*unit
    positions[k] = m[0]*x + m[1]*y + m[2]*z + dx
    positions[k+1] = m[4]*x + m[5]*y + m[6]*z + dy
    positions[k+2] = m[8]*x + m[9]*y + m[10]*z + dz
    for (let axis = 0; axis < 3; axis++) {
      const value = positions[k+axis]
      if (!Number.isFinite(value)) throw Error('Non-finite transformed vertex')
      min[axis] = Math.min(min[axis], value)
      max[axis] = Math.max(max[axis], value)
    }
    if (!n) continue
    const a = n[j], b = n[j+1], c = n[j+2]
    const u = r[0]*a + r[1]*b + r[2]*c
    const v = r[4]*a + r[5]*b + r[6]*c
    const w = r[8]*a + r[9]*b + r[10]*c
    const factor = (back ? -1 : 1) / Math.sqrt(u*u + v*v + w*w)
    if (!factor || !Number.isFinite(factor)) throw Error('Invalid transformed normal')
    normals[k] = u*factor
    normals[k+1] = v*factor
    normals[k+2] = w*factor
    if (t) {
      const src = j/3*4, out = k/3*4
      const tx = t[src], ty = t[src+1], tz = t[src+2]
      // Reproject against the Float32 normal that a separate consumer
      // reads from this stream. Normalize the direction before projection
      // so its units cannot affect the degeneracy check.
      const nx = normals[k], ny = normals[k+1], nz = normals[k+2]
      let i = m[0]*tx + m[1]*ty + m[2]*tz
      let l = m[4]*tx + m[5]*ty + m[6]*tz
      let q = m[8]*tx + m[9]*ty + m[10]*tz
      let squared = i*i + l*l + q*q
      // Subnormal sums lose precision before sqrt. Large finite
      // components can also have a length outside the Number range.
      if (squared < 2**-1022 || !Number.isFinite(squared)) {
        const scale = Math.max(Math.abs(i),Math.abs(l),Math.abs(q))
        if (!(scale > 0) || !Number.isFinite(scale)) throw Error('Invalid transformed tangent')
        i /= scale
        l /= scale
        q /= scale
        squared = i*i + l*l + q*q
      }
      const inv = 1/Math.sqrt(squared)
      i *= inv
      l *= inv
      q *= inv
      const dot = nx*i + ny*l + nz*q
      // A direction closer to the normal than to its tangent plane can
      // amplify a rounding residual. Use the unrounded axis to repair it
      // and reject a parallel direction even on oblique surfaces.
      if (Math.abs(dot) > Math.SQRT1_2) {
        const x = u*factor, y = v*factor, z = w*factor
        const a = y*q-z*l, b = z*i-x*q, c = x*l-y*i
        i = b*z-c*y
        l = c*x-a*z
        q = a*y-b*x
      } else {
        i -= dot*nx
        l -= dot*ny
        q -= dot*nz
      }
      const length = Math.hypot(i,l,q)
      if (!Number.isFinite(length) || length <= 1e-12 || Math.abs(t[src+3]) !== 1)
        throw Error('Invalid transformed tangent')
      tangents[out] = i / length
      tangents[out+1] = l / length
      tangents[out+2] = q / length
      tangents[out+3] = reversed !== back ? -t[src+3] : t[src+3]
    }
  }
  for (let j = 0; j < f.length; j += 3) {
    const a = f[j], b = f[j+1], c = f[j+2]
    if (!(Number.isInteger(a) && Number.isInteger(b) && Number.isInteger(c) &&
          a >= 0 && b >= 0 && c >= 0 && a < count && b < count && c < count))
      throw Error('Index outside mesh')
    indices[index++] = vertex + a
    indices[index++] = vertex + (reversed !== back ? c : b)
    indices[index++] = vertex + (reversed !== back ? b : c)
  }
  return {min, max}
}
