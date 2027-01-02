import {signedArea2} from './goose-tangent.mjs'

// Recompute a smooth frame on a moving, indexed triangle surface. Coincident
// chart vertices share a normal via weld, but keep their own UV derivatives.
// Topology is copied and the double precision accumulators are reused.
// Reject cancellation that loses half the mantissa. Compare to the
// incident angles so a single thin corner is still well conditioned.
const relativeFloor = 2 ** -26

function floats(a) {
  return a instanceof Float32Array || a instanceof Float64Array
}

function ids(a) {
  return a instanceof Uint8Array || a instanceof Uint16Array ||
    a instanceof Uint32Array || a instanceof Int32Array || Array.isArray(a)
}

function overlaps(a,b) {
  return a.buffer === b.buffer && a.byteOffset < b.byteOffset+b.byteLength && b.byteOffset < a.byteOffset+a.byteLength
}

function length(x,y,z,fast) {
  if (fast) {
    const d = x*x+y*y+z*z
    if (d>=1e-280 && d<Infinity) return Math.sqrt(d)
  }
  return Math.hypot(x,y,z)
}

function add(s,i,x,y,z,w) {
  s[i] += x*w
  s[i+1] += y*w
  s[i+2] += z*w
}

function corner(p,a,b,c,area) {
  const x=p[b]-p[a], y=p[b+1]-p[a+1], z=p[b+2]-p[a+2]
  const u=p[c]-p[a], v=p[c+1]-p[a+1], w=p[c+2]-p[a+2]
  const dot=x*u+y*v+z*w
  const local=Math.hypot(y*w-z*v,z*u-x*w,x*v-y*u)
  return Math.atan2(local<1e-8*Math.abs(dot) ? area : local,dot)
}

export function prepareSurface({indices, weld, uv}, {
  positions='vertices', fast=false, minDoubleArea=0, minUVDet=0, invertV=false
}={}) {
  if (!ids(indices) || !indices.length || indices.length%3 || !ids(weld) ||
      !weld.length || weld.length>0xffffffff ||
      (uv!=null && (!floats(uv) || uv.length!==2*weld.length)))
    throw Error('Invalid surface topology')
  if ((positions!=='vertices' && positions!=='controls') ||
      typeof fast!=='boolean' || typeof invertV!=='boolean' ||
      !Number.isFinite(minDoubleArea) || minDoubleArea<0 || !Number.isFinite(minUVDet) || minUVDet<0)
    throw Error('Invalid surface options')
  const count=weld.length, width=3*count
  const Index = count<=65536 ? Uint16Array : Uint32Array
  const refs = new Index(count), faces = new Index(indices.length)
  let controls = 0
  for (let i=0; i<count; i++) {
    const g=weld[i]
    if (!Number.isInteger(g) || g<0 || g>=count) throw Error('Invalid surface weld')
    controls = Math.max(controls,g+1)
    refs[i] = g
  }
  for (let i=0; i<faces.length; i++) {
    const id=indices[i]
    if (!Number.isInteger(id) || id<0 || id>=count) throw Error('Invalid surface index')
    faces[i]=id
  }
  const compact = positions==='controls'
  const input = compact ? 3*controls : width
  const sums = new Float64Array(3*controls)
  const normalWeight = new Float64Array(controls)
  const along = uv && new Float64Array(width)
  const tangentWeight = uv && new Float64Array(count)
  const signs = uv && new Int8Array(count)
  const Lane = uv instanceof Float32Array ? Float32Array : Float64Array
  const vCoord = uv && Lane.from(refs,(_,i)=>uv[2*i+1])
  const coeff = uv && new Float64Array(2*(faces.length/3))
  if (uv) for (let f=0,h=0; f<faces.length; f+=3,h+=2) {
    const a=2*faces[f], b=2*faces[f+1], c=2*faces[f+2]
    const dv=uv[b+1]-uv[a+1], ev=uv[c+1]-uv[a+1]
    const det=signedArea2(uv[a],uv[a+1],uv[b],uv[b+1],uv[c],uv[c+1])
    if (!(Math.abs(det)>minUVDet) || !Number.isFinite(det))
      throw Error('Degenerate UV face')
    coeff[h]=ev/det
    coeff[h+1]=-dv/det
    if (!Number.isFinite(coeff[h]) || !Number.isFinite(coeff[h+1])) throw Error('Invalid UV derivative')
    const sign=(det<0)===invertV ? 1 : -1
    for (let k=f;k<f+3;k++) {
      const id=faces[k]
      if (signs[id] && signs[id]!==sign) throw Error('Split mirrored UV charts before preparing the surface')
      signs[id]=sign
    }
  }

  return function update(p,n,t) {
    if (!floats(p) || p.length!==input || !floats(n) || n.length!==width ||
        (along ? !floats(t) || (t.length!==width && t.length!==4*count) : t!=null))
      throw Error('Invalid surface streams')
    if (overlaps(p,n) || (t && (overlaps(t,n) || overlaps(t,p)))) throw Error('Overlapping surface streams')
    sums.fill(0)
    normalWeight.fill(0)
    if (along) {
      along.fill(0)
      tangentWeight.fill(0)
    }
    for (let f=0,h=0; f<faces.length; f+=3,h+=2) {
      const a=faces[f], b=faces[f+1], c=faces[f+2]
      const ga=refs[a], gb=refs[b], gc=refs[c]
      const i=3*(compact ? ga:a), j=3*(compact ? gb:b), k=3*(compact ? gc:c)
      const x=p[j]-p[i], y=p[j+1]-p[i+1], z=p[j+2]-p[i+2]
      const u=p[k]-p[i], v=p[k+1]-p[i+1], w=p[k+2]-p[i+2]
      const dot=x*u+y*v+z*w
      let nx=y*w-z*v, ny=z*u-x*w, nz=x*v-y*u
      let area=length(nx,ny,nz,fast)
      if (area<1e-8*Math.abs(dot)) {
        // Two long edges can round to the same vector at a distant
        // corner. Recover the cross product from the original points.
        nx=signedArea2(p[i+1],p[i+2],p[j+1],p[j+2],p[k+1],p[k+2])
        ny=signedArea2(p[i+2],p[i],p[j+2],p[j],p[k+2],p[k])
        nz=signedArea2(p[i],p[i+1],p[j],p[j+1],p[k],p[k+1])
        area=length(nx,ny,nz,fast)
      }
      if (!(area>minDoubleArea) || !Number.isFinite(area)) throw Error('Collapsed or invalid surface face')
      const A=Math.atan2(area,dot)
      // Moving surfaces can save one atan2 per triangle. At a small
      // angle the subtraction loses precision, so use local edges again.
      let B=0, C=0
      if (fast) {
        B=Math.atan2(area,x*x+y*y+z*z-dot)
        C=Math.PI-A-B
      }
      if (!fast || !(A>1e-6 && B>1e-6 && C>1e-6)) {
        B=corner(p,j,k,i,area)
        C=corner(p,k,i,j,area)
      }
      normalWeight[ga]+=A
      normalWeight[gb]+=B
      normalWeight[gc]+=C
      if (fast) {
        add(sums,3*ga,nx,ny,nz,A/area)
        add(sums,3*gb,nx,ny,nz,B/area)
        add(sums,3*gc,nx,ny,nz,C/area)
      } else {
        const d=1/area, dx=nx*d, dy=ny*d, dz=nz*d
        add(sums,3*ga,dx,dy,dz,A)
        add(sums,3*gb,dx,dy,dz,B)
        add(sums,3*gc,dx,dy,dz,C)
      }
      if (along) {
        const l=coeff[h], r=coeff[h+1]
        let tx=l*x+r*u, ty=l*y+r*v, tz=l*z+r*w
        let size=length(tx,ty,tz,fast)
        if (size<1e-8*(Math.abs(l*x)+Math.abs(l*y)+Math.abs(l*z)) || !Number.isFinite(size)) {
          // Use signed UV minors when the two scaled edges cancel.
          // Normalization removes the common absolute determinant.
          const sign=invertV ? -signs[a] : signs[a]
          tx=sign*signedArea2(p[i],vCoord[a],p[j],vCoord[b],p[k],vCoord[c])
          ty=sign*signedArea2(p[i+1],vCoord[a],p[j+1],vCoord[b],p[k+1],vCoord[c])
          tz=sign*signedArea2(p[i+2],vCoord[a],p[j+2],vCoord[b],p[k+2],vCoord[c])
          size=length(tx,ty,tz,fast)
        }
        const d=1/size
        if (!(d>0 && d<Infinity)) throw Error('Undefined surface derivative')
        tangentWeight[a]+=A
        tangentWeight[b]+=B
        tangentWeight[c]+=C
        add(along,3*a,tx,ty,tz,A*d)
        add(along,3*b,tx,ty,tz,B*d)
        add(along,3*c,tx,ty,tz,C*d)
      }
    }
    const signed = t && t.length===4*count
    for (let id=0; id<count; id++) {
      const i=3*id, k=3*refs[id]
      const norm=length(sums[k],sums[k+1],sums[k+2],fast), scale=1/norm
      if (!(norm>relativeFloor*normalWeight[refs[id]] && scale>0 && scale<Infinity))
        throw Error('Undefined surface normal')
      const x=sums[k]*scale, y=sums[k+1]*scale, z=sums[k+2]*scale
      n[i]=x; n[i+1]=y; n[i+2]=z
      if (along) {
        const dot=x*along[i]+y*along[i+1]+z*along[i+2]
        const tx=along[i]-dot*x, ty=along[i+1]-dot*y, tz=along[i+2]-dot*z
        const size=length(tx,ty,tz,fast)
        if (!(size>relativeFloor*tangentWeight[id] && size<Infinity) || Math.abs(tx*x+ty*y+tz*z)>size*1e-5)
          throw Error('Undefined surface tangent')
        const d=1/size, j=signed ? id*4 : i
        if (!Number.isFinite(d)) throw Error('Undefined surface tangent')
        t[j]=tx*d; t[j+1]=ty*d; t[j+2]=tz*d
        if (signed) t[j+3]=signs[id]
      }
    }
  }
}
