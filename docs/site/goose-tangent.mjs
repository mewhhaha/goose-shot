// Twice the signed area of a triangle. A far first vertex can erase
// the difference between the other two when subtracting coordinates.
// Keep the usual two products unless cancellation threatens the result.
export function signedArea2(ax,ay,bx,by,cx,cy) {
  const x=(bx-ax)*(cy-ay), y=(cx-ax)*(by-ay), det=x-y
  if ((ax===bx || ay===cy) && (ax===cx || ay===by) && det===0) return 0
  if (Math.abs(det)>1e-8*(Math.abs(x)+Math.abs(y)) && Math.abs(det)>1e-290) return det
  return preciseArea(ax,ay,bx,by,cx,cy)
}

const lane = new DataView(new ArrayBuffer(8))
function preciseArea(...values) {
  if (!values.every(Number.isFinite)) return NaN
  // Put all six binary values on one exact integer grid. The signed
  // determinant now uses the square of the grid spacing.
  let unit=1024
  const parts=values.map(value=>{
    lane.setFloat64(0,Math.abs(value))
    const bits=lane.getBigUint64(0), expo=Number(bits>>52n)
    const whole=(bits & ((1n<<52n)-1n)) | (expo ? 1n<<52n : 0n)
    const power=(expo || 1)-1075
    if (whole) unit=Math.min(unit,power)
    return [value<0 ? -whole : whole,power]
  })
  const [a,b,c,d,e,f]=parts.map(([n,power])=>n ? n<<BigInt(power-unit) : 0n)
  const result=(c-a)*(f-b)-(e-a)*(d-b)
  if (!result) return 0
  // Round once, including when a subnormal has fewer than 53
  // significant bits. Converting to Number first can round twice.
  let magnitude=result<0n ? -result : result
  const shift=Math.max(0,magnitude.toString(2).length-53,-1074-2*unit)
  if (shift) {
    const bits=BigInt(shift), whole=magnitude>>bits
    const rest=magnitude-(whole<<bits), half=1n<<(bits-1n)
    const up=rest>half || (rest===half && (whole&1n)===1n)
    magnitude=whole+(up ? 1n : 0n)
  }
  return (result<0n ? -1 : 1)*Number(magnitude)*2**(2*unit+shift)
}

// Re-evaluate the whole direction only if the two scaled edges
// almost cancel. These paths are cold on ordinary animated surfaces.
function derivative(p,a,b,c,s,t,u) {
  return [signedArea2(p[a],s,p[b],t,p[c],u),
    signedArea2(p[a+1],s,p[b+1],t,p[c+1],u),
    signedArea2(p[a+2],s,p[b+2],t,p[c+2],u)]
}

function faceNormal(p,a,b,c) {
  return [signedArea2(p[a+1],p[a+2],p[b+1],p[b+2],p[c+1],p[c+2]),
    signedArea2(p[a+2],p[a],p[b+2],p[b],p[c+2],p[c]),
    signedArea2(p[a],p[a+1],p[b],p[b+1],p[c],p[c+1])]
}

// Normal mapping on indexed triangle meshes. Geometry uses the same
// packed float32 streams as glTF. Intermediate sums are double precision.
function vertexCount({positions:p, normals:n, uv, indices:f}) {
  const count = p?.length / 3
  if (!(p instanceof Float32Array && n instanceof Float32Array && uv instanceof Float32Array) ||
      !Number.isInteger(count) || count < 1 || n.length !== p.length || uv.length !== 2*count ||
      !(f instanceof Uint8Array || f instanceof Uint16Array || f instanceof Uint32Array || Array.isArray(f)) ||
      !Number.isSafeInteger(f.length / 3))
    throw Error('Invalid tangent streams')
  for (let i=0; i<count; i++) {
    const j = 3*i
    if (!Number.isFinite(p[j]+p[j+1]+p[j+2]+uv[i*2]+uv[i*2+1]))
      throw Error('Invalid tangent position or UV')
    const length2 = n[j]*n[j] + n[j+1]*n[j+1] + n[j+2]*n[j+2]
    if (!(Math.abs(length2-1) <= 1e-4)) throw Error('Expected unit tangent-space normal')
  }
  for (let i=0; i<f.length; i++)
    if (!Number.isInteger(f[i]) || f[i]<0 || f[i]>=count) throw Error('Invalid tangent index')
  return count
}

// The default weighting follows asset::tangent_sums. A live mesh using
// unsmoothed UV derivatives can instead keep their original magnitudes.
// Both modes assume that the caller has already split mirrored charts.
export function updateTangents(mesh, out, {weight='area', scratch, invertV=false}={}) {
  const count = vertexCount(mesh)
  const {positions:p, normals:n, uv, indices:f} = mesh
  if (typeof invertV !== 'boolean') throw Error('Invalid tangent convention')
  const sums = scratch ?? new Float64Array(6*count)
  const area = weight === 'area'
  if ((!area && weight !== 'derivative') || !(out instanceof Float32Array) || out.length !== count*4 ||
      !(sums instanceof Float64Array) || sums.length < 6*count)
    throw Error('Invalid tangent target or weighting')
  function overlaps(a,b) {
    return a.buffer === b.buffer && a.byteOffset < b.byteOffset+b.byteLength && b.byteOffset < a.byteOffset+a.byteLength
  }
  if ([p,n,uv,f].some(a=>overlaps(out,a) || overlaps(sums,a)) || overlaps(sums,out))
    throw Error('Overlapping tangent buffers')
  sums.fill(0,0,count*6)
  // Use the output sign lanes as temporary masks for the two UV
  // orientations. Their union is independent of the order of the faces.
  for (let k=3; k<out.length; k+=4) out[k] = 0
  let skipped = 0
  for (let k=0; k<f.length; k+=3) {
    const i=f[k], j=f[k+1], l=f[k+2], a=3*i, b=3*j, c=3*l
    const du=uv[2*j]-uv[2*i], dv=uv[2*j+1]-uv[2*i+1]
    const eu=uv[2*l]-uv[2*i], ev=uv[2*l+1]-uv[2*i+1]
    let det = du*ev-eu*dv
    if (Math.abs(det)<1e-8*(Math.abs(du*ev)+Math.abs(eu*dv)))
      det=signedArea2(uv[2*i],uv[2*i+1],uv[2*j],uv[2*j+1],uv[2*l],uv[2*l+1])
    if (!det || (area && Math.abs(det)<1e-20)) { skipped++; continue }
    const u=p[b]-p[a], v=p[b+1]-p[a+1], w=p[b+2]-p[a+2]
    const r=p[c]-p[a], s=p[c+1]-p[a+1], t=p[c+2]-p[a+2]
    let x=u*ev-r*dv, y=v*ev-s*dv, z=w*ev-t*dv
    let h=r*du-u*eu, m=s*du-v*eu, q=t*du-w*eu
    let ax=v*t-w*s, ay=w*r-u*t, az=u*s-v*r
    const ab=u*u+v*v+w*w, ac=r*r+s*s+t*t
    if (x*x+y*y+z*z<1e-16*(ab*ev*ev+ac*dv*dv))
      [x,y,z]=derivative(p,a,b,c,uv[2*i+1],uv[2*j+1],uv[2*l+1])
    if (h*h+m*m+q*q<1e-16*(ab*eu*eu+ac*du*du))
      [h,m,q]=derivative(p,a,b,c,-uv[2*i],-uv[2*j],-uv[2*l])
    if (ax*ax+ay*ay+az*az<1e-16*ab*ac) [ax,ay,az]=faceNormal(p,a,b,c)
    let along = 1/det, across = along
    if (area) {
      const lu=x*x+y*y+z*z, lv=h*h+m*m+q*q
      const signed = Math.sign(det)*Math.hypot(ax,ay,az)
      if (!signed || lu<=1e-30 || lv<=1e-30) { skipped++; continue }
      along = signed/Math.sqrt(lu)
      across = signed/Math.sqrt(lv)
    }
    for (let j=k; j<k+3; j++) {
      const id = f[j], k3 = id*3, at = id*6
      const facing = ax*n[k3]+ay*n[k3+1]+az*n[k3+2]
      if (facing) out[4*id+3] |= (facing<0) === (det<0) ? 1 : 2
      sums[at] += x*along
      sums[at+1] += y*along
      sums[at+2] += z*along
      sums[at+3] += h*across
      sums[at+4] += m*across
      sums[at+5] += q*across
    }
  }
  const fallback = finish(out,n,sums,area ? 1e-30 : 0)
  if (invertV)
    for (let k=3; k<out.length; k+=4) out[k] = -out[k]
  return {skipped,fallback}
}

function finish(out,n,sums,threshold,orientation,duplicates,angles) {
  let fallback = 0
  const original = n.length/3, width = orientation ? 3 : 6
  for (let i=0; i<out.length/4; i++) {
    const id = i<original ? i : duplicates[i-original]
    const a=3*id, k=width*i
    const nx=n[a], ny=n[a+1], nz=n[a+2]
    let u=sums[k], v=sums[k+1], w=sums[k+2]
    // The corner angle at a very distant vertex can be much smaller
    // than its two edges. Divide before squaring into subnormal range.
    let relative=angles ? Math.min(1,angles[i]) : 1
    if (relative && relative<1e-140) {
      u/=relative; v/=relative; w/=relative
      relative=1
    }
    // Both positions and UVs can be finite float32 values while the
    // square of a UV derivative exceeds the double precision range.
    const largest = Math.max(Math.abs(u),Math.abs(v),Math.abs(w))
    if (largest>1e150 || (largest && largest<1e-150 && !threshold)) {
      u /= largest; v /= largest; w /= largest
    }
    const d = u*nx+v*ny+w*nz
    let x = u-d*nx, y = v-d*ny, z = w-d*nz
    let size = x*x+y*y+z*z
    // Normal quantization can swamp a nearly parallel direction.
    // Reproject with the true squared length when the error is visible.
    if (Math.abs(nx*x+ny*y+nz*z) > 1e-5*Math.sqrt(size)) {
      const scale = d/(nx*nx+ny*ny+nz*nz)
      x = u-scale*nx; y = v-scale*ny; z = w-scale*nz
      size = x*x+y*y+z*z
    }
    const floor = threshold*relative*relative
    if (size <= Math.max(floor,1e-24*d*d) || Math.abs(nx*x+ny*y+nz*z)>1e-5*Math.sqrt(size)) {
      const first = Math.abs(nx) < (orientation ? .8 : .9)
      const scale = (first ? nx : ny)/(nx*nx+ny*ny+nz*nz)
      x = Number(first)-scale*nx; y = Number(!first)-scale*ny; z = -scale*nz
      size = x*x+y*y+z*z
      fallback++
    }
    const inv = 1/Math.sqrt(size)
    out[4*i] = x*inv
    out[4*i+1] = y*inv
    out[4*i+2] = z*inv
    if (orientation) out[4*i+3] = i<original ? orientation[id] : -orientation[id]
    // Strongly skewed charts can reverse cross(sumU,sumV) even
    // though every incident triangle agrees on a single orientation.
    else if (out[4*i+3] === 1 || out[4*i+3] === 2) out[4*i+3] = out[4*i+3] === 1 ? 1 : -1
    else {
      const handed = (ny*z-nz*y)*sums[k+3]+(nz*x-nx*z)*sums[k+4]+(nx*y-ny*x)*sums[k+5]
      out[4*i+3] = handed<0 ? -1 : 1
    }
  }
  return fallback
}

// Split changes of UV orientation while keeping every original vertex
// number. New vertices are appended in corner order. Use copy() on every
// other attribute, including skin weights and morph deltas.
export function tangentCharts(mesh, {invertV=false}={}) {
  const count = vertexCount(mesh)
  const {positions:p, normals:n, uv, indices:f} = mesh
  if (typeof invertV !== 'boolean') throw Error('Invalid tangent convention')
  const face = new Int8Array(f.length/3), orientation = new Int8Array(count)
  const indices = new Uint32Array(f.length), other = new Uint32Array(count)
  const duplicates = []
  let skipped = 0
  for (let k=0; k<f.length; k+=3) {
    const a=2*f[k], b=2*f[k+1], c=2*f[k+2]
    const det = signedArea2(uv[a],uv[a+1],uv[b],uv[b+1],uv[c],uv[c+1])
    if (!det) { skipped++; continue }
    const sign = Math.sign(det)*(invertV ? -1 : 1)
    face[k/3] = sign
    for (let j=k; j<k+3; j++) orientation[f[j]] ||= sign
  }
  // Prefer an adjacent non-collapsed face for singular UVs. Otherwise
  // choose V down on an upright XY panel. Invert this fallback too
  // so a convention change alone never changes topology.
  const defaultSign = invertV ? 1 : -1
  for (let k=0; k<f.length; k+=3) {
    const sign = face[k/3] || orientation[f[k]] || orientation[f[k+1]] || orientation[f[k+2]] || defaultSign
    for (let j=k; j<k+3; j++) {
      const id = f[j]
      orientation[id] ||= sign
      if (orientation[id] === sign) indices[j] = id
      else {
        if (!other[id]) {
          other[id] = count + duplicates.length
          duplicates.push(id)
        }
        indices[j] = other[id]
      }
    }
  }
  for (let i=0;i<count;i++) orientation[i] ||= defaultSign

  // Project unit +U onto each corner's tangent plane and weight
  // its contribution by the geometric angle there.
  const total = count + duplicates.length, sums = new Float64Array(3*total)
  const angles = new Float64Array(total)
  for (let k=0; k<f.length; k+=3) {
    if (!face[k/3]) continue
    const a=3*f[k], b=3*f[k+1], c=3*f[k+2]
    const v0=uv[2*f[k]+1], v1=uv[2*f[k+1]+1], v2=uv[2*f[k+2]+1]
    const orientationU = face[k/3]*(invertV ? -1 : 1)
    const x=signedArea2(p[a],v0,p[b],v1,p[c],v2)*orientationU
    const y=signedArea2(p[a+1],v0,p[b+1],v1,p[c+1],v2)*orientationU
    const z=signedArea2(p[a+2],v0,p[b+2],v1,p[c+2],v2)*orientationU
    const len = Math.sqrt(x*x+y*y+z*z)
    if (!len) continue
    const inv = 1/len, tx=x*inv, ty=y*inv, tz=z*inv
    for (let j=0; j<3; j++) {
      const i=3*f[k+j], next=3*f[k+(j+1)%3], last=3*f[k+(j+2)%3]
      const u=p[next]-p[i], v=p[next+1]-p[i+1], w=p[next+2]-p[i+2]
      const h=p[last]-p[i], m=p[last+1]-p[i+1], q=p[last+2]-p[i+2]
      const den = Math.sqrt((u*u+v*v+w*w)*(h*h+m*m+q*q))
      if (!den) continue
      const projection=u*h+v*m+w*q
      let angle = Math.acos(Math.max(-1,Math.min(1,projection/den)))
      if (angle<1e-6) {
        // A narrow triangle can have an angle whose cosine rounds to 1.
        angle=Math.atan2(Math.hypot(...faceNormal(p,a,b,c)),projection)
      }
      const nx=n[i], ny=n[i+1], nz=n[i+2]
      let dot=tx*nx+ty*ny+tz*nz
      if (Math.abs(dot)>.9999) dot /= nx*nx+ny*ny+nz*nz
      const dx=tx-dot*nx, dy=ty-dot*ny, dz=tz-dot*nz
      const size = dx*dx+dy*dy+dz*dz
      if (size <= 1e-24) continue
      const r = 1/Math.sqrt(size)
      const at = indices[k+j]*3
      angles[indices[k+j]] += angle
      sums[at] += dx*r*angle
      sums[at+1] += dy*r*angle
      sums[at+2] += dz*r*angle
    }
  }
  const tangents = new Float32Array(total*4)
  const fallback = finish(tangents,n,sums,1e-14,orientation,duplicates,angles)
  function copy(data, components) {
    if (!ArrayBuffer.isView(data) || !Number.isSafeInteger(components) || components <= 0 ||
        data.length !== components*count) throw Error('Invalid tangent attribute')
    const result = new data.constructor(total*components)
    result.set(data)
    for (let j=0; j<duplicates.length; j++) {
      const at = duplicates[j]*components
      result.set(data.subarray(at,at+components),(count+j)*components)
    }
    return result
  }
  return {indices,tangents,copy,splits:duplicates.length,skipped,fallback}
}
