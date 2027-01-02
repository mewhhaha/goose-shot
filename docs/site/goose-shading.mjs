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

// A subnormal length can lose precision or overflow on inversion.
// Expand all three components by the same power of two first.
function writeUnit(out,i,x,y,z,size) {
  if (size<2**-1022) {
    x*=2**1022; y*=2**1022; z*=2**1022
    size=Math.hypot(x,y,z)
  }
  const d=1/size
  out[i]=x*d; out[i+1]=y*d; out[i+2]=z*d
}

// A narrow triangle can have a finite cross product while its dot
// product overflows. Divide both arguments of atan2 by the same
// positive factor without forming the product of the edge scales.
function edgeAngle(area,dot,x,y,z,u,v,w) {
  if (!Number.isFinite(dot)) {
    const a=Math.max(Math.abs(x),Math.abs(y),Math.abs(z))
    const b=Math.max(Math.abs(u),Math.abs(v),Math.abs(w))
    if (!(a>0 && a<Infinity && b>0 && b<Infinity)) throw Error('Angle outside numeric range')
    dot=(x/a)*(u/b)+(y/a)*(v/b)+(z/a)*(w/b)
    area=area/a/b
  }
  const angle=Math.atan2(area,dot)
  if (!(angle>0)) throw Error('Angle outside numeric range')
  return angle
}

function corner(p,a,b,c,area) {
  const x=p[b]-p[a], y=p[b+1]-p[a+1], z=p[b+2]-p[a+2]
  const u=p[c]-p[a], v=p[c+1]-p[a+1], w=p[c+2]-p[a+2]
  const dot=x*u+y*v+z*w
  const local=Math.hypot(y*w-z*v,z*u-x*w,x*v-y*u)
  const size=local<1e-8*Math.abs(dot) || !Number.isFinite(local) ? area : local
  return edgeAngle(size,dot,x,y,z,u,v,w)
}

// Close to the smallest double, even the products in a cross or dot
// can lose most of their significant bits. Lift this triangle before
// forming them. Leave ordinary faces and the caller's positions alone.
const lift=2**128
function tinyFace(p,i,j,k,angles) {
  const q=new Float64Array(9)
  for (let h=0;h<3;h++) {
    // Drop a constant component before lifting. A large translation
    // normal to a very small planar face need not fit after scaling.
    if (p[i+h]===p[j+h] && p[i+h]===p[k+h]) continue
    q[h]=p[i+h]*lift
    q[h+3]=p[j+h]*lift
    q[h+6]=p[k+h]*lift
  }
  function minor(a,b) {
    return signedArea2(q[a],q[b],q[a+3],q[b+3],q[a+6],q[b+6])
  }
  const x=minor(1,2), y=minor(2,0), z=minor(0,1)
  const size=Math.hypot(x,y,z), area=size/(lift*lift)
  if (area===0) return {x:0,y:0,z:0,size:0,area}
  if (!Number.isFinite(size)) throw Error('Normal face outside numeric range')
  if (!angles) return {x,y,z,size,area}
  return {x,y,z,size,area,a:corner(q,0,3,6,size),b:corner(q,3,6,0,size),c:corner(q,6,0,3,size)}
}

function uvMinor(p,i,j,k,a,b,c,m) {
  if (p[i]===p[j] && p[i]===p[k]) return 0
  if (Math.max(Math.abs(p[i]),Math.abs(p[j]),Math.abs(p[k]))>=2**896)
    return signedArea2(p[i],a,p[j],b,p[k],c)*m
  return signedArea2(p[i]*m,a,p[j]*m,b,p[k]*m,c)
}

function liftedProduct(coeff,edge) {
  // A zero coefficient can suppress an edge too long to scale.
  return Math.abs(edge)<2**896 ? coeff*(edge*lift) : (coeff*edge)*lift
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
  const unit = new Float64Array(3)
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
      if (area===0 || area<1e-8*Math.abs(dot) || !Number.isFinite(area)) {
        // Two long edges can round to the same vector at a distant
        // corner. Recover the cross product from the original points.
        nx=signedArea2(p[i+1],p[i+2],p[j+1],p[j+2],p[k+1],p[k+2])
        ny=signedArea2(p[i+2],p[i],p[j+2],p[j],p[k+2],p[k])
        nz=signedArea2(p[i],p[i+1],p[j],p[j+1],p[k],p[k+1])
        area=length(nx,ny,nz,fast)
      }
      let A, B=0, C=0
      if (area>0 && area<2**-1022) {
        const tiny=tinyFace(p,i,j,k,true)
        if (!(tiny.area>minDoubleArea)) throw Error('Collapsed or invalid surface face')
        nx=tiny.x; ny=tiny.y; nz=tiny.z; area=tiny.size
        A=tiny.a; B=tiny.b; C=tiny.c
      } else {
        if (!(area>minDoubleArea) || !Number.isFinite(area)) throw Error('Collapsed or invalid surface face')
        A=Number.isFinite(dot) ? Math.atan2(area,dot) : edgeAngle(area,dot,x,y,z,u,v,w)
        if (!(A>0)) throw Error('Angle outside numeric range')
        // Moving surfaces can save one atan2 per triangle. At a small
        // angle the subtraction loses precision, so use local edges again.
        if (fast) {
          B=Math.atan2(area,x*x+y*y+z*z-dot)
          C=Math.PI-A-B
        }
        if (!fast || !(A>1e-6 && B>1e-6 && C>1e-6)) {
          B=corner(p,j,k,i,area)
          C=corner(p,k,i,j,area)
        }
      }
      normalWeight[ga]+=A
      normalWeight[gb]+=B
      normalWeight[gc]+=C
      // If the combined weight would overflow or underflow, normalize
      // the direction first and apply its incident angle afterwards.
      // Divide the smallest angle by the minimum normal double, 2^-1022,
      // to get the largest safe length for all three contributions.
      const limit=Math.min(A,B,C)*2**1022
      if (fast && area>=2**-1022 && area<=limit) {
        add(sums,3*ga,nx,ny,nz,A/area)
        add(sums,3*gb,nx,ny,nz,B/area)
        add(sums,3*gc,nx,ny,nz,C/area)
      } else {
        writeUnit(unit,0,nx,ny,nz,area)
        nx=unit[0]; ny=unit[1]; nz=unit[2]
        add(sums,3*ga,nx,ny,nz,A)
        add(sums,3*gb,nx,ny,nz,B)
        add(sums,3*gc,nx,ny,nz,C)
      }
      if (along) {
        const l=coeff[h], r=coeff[h+1]
        let tx=l*x+r*u, ty=l*y+r*v, tz=l*z+r*w
        let size=length(tx,ty,tz,fast)
        let m=1
        if (size<2**-1022) {
          // Keep the UV determinant in the calculation. An unscaled
          // minor can underflow when both length and determinant are tiny.
          m=lift
          tx=liftedProduct(l,x)+liftedProduct(r,u)
          ty=liftedProduct(l,y)+liftedProduct(r,v)
          tz=liftedProduct(l,z)+liftedProduct(r,w)
          size=length(tx,ty,tz,fast)
        }
        if (size<2**-1022 || size<1e-8*(Math.abs(l*x)+Math.abs(l*y)+Math.abs(l*z))*m || !Number.isFinite(size)) {
          // Use signed UV minors when the two scaled edges cancel.
          // Normalization removes the common absolute determinant.
          const sign=invertV ? -signs[a] : signs[a]
          tx=sign*uvMinor(p,i,j,k,vCoord[a],vCoord[b],vCoord[c],m)
          ty=sign*uvMinor(p,i+1,j+1,k+1,vCoord[a],vCoord[b],vCoord[c],m)
          tz=sign*uvMinor(p,i+2,j+2,k+2,vCoord[a],vCoord[b],vCoord[c],m)
          size=length(tx,ty,tz,fast)
        }
        if (!(size>0 && size<Infinity)) throw Error('Undefined surface derivative')
        tangentWeight[a]+=A
        tangentWeight[b]+=B
        tangentWeight[c]+=C
        if (size>=2**-1022 && size<=limit) {
          const d=1/size
          add(along,3*a,tx,ty,tz,A*d)
          add(along,3*b,tx,ty,tz,B*d)
          add(along,3*c,tx,ty,tz,C*d)
        } else {
          writeUnit(unit,0,tx,ty,tz,size)
          tx=unit[0]; ty=unit[1]; tz=unit[2]
          add(along,3*a,tx,ty,tz,A)
          add(along,3*b,tx,ty,tz,B)
          add(along,3*c,tx,ty,tz,C)
        }
      }
    }
    const signed = t && t.length===4*count
    for (let id=0; id<count; id++) {
      const i=3*id, k=3*refs[id]
      const norm=length(sums[k],sums[k+1],sums[k+2],fast)
      if (!(norm>relativeFloor*normalWeight[refs[id]] && norm<Infinity))
        throw Error('Undefined surface normal')
      let x=sums[k], y=sums[k+1], z=sums[k+2]
      if (norm<2**-1022) {
        writeUnit(unit,0,x,y,z,norm)
        x=unit[0]; y=unit[1]; z=unit[2]
      } else {
        const d=1/norm
        x*=d; y*=d; z*=d
      }
      n[i]=x; n[i+1]=y; n[i+2]=z
      if (along) {
        const dot=x*along[i]+y*along[i+1]+z*along[i+2]
        const tx=along[i]-dot*x, ty=along[i+1]-dot*y, tz=along[i+2]-dot*z
        const size=length(tx,ty,tz,fast)
        if (!(size>relativeFloor*tangentWeight[id] && size<Infinity) || Math.abs(tx*x+ty*y+tz*z)>size*1e-5)
          throw Error('Undefined surface tangent')
        const j=signed ? id*4 : i
        writeUnit(t,j,tx,ty,tz,size)
        if (signed) t[j+3]=signs[id]
      }
    }
  }
}

// Refresh normals in triangle order. For this one-shot path the
// destination precision also determines the precision of the running
// sum. A shared weld ID joins copies along a chart edge. Keep hard
// edges separate even if their positions happen to coincide.
export function updateNormals({positions:p, indices:f, weld}, out, {
  weight='area', faces, scratch, fast=false
}={}) {
  const count=p?.length/3, corners=f == null ? count : f.length
  const areaWeight=weight==='area', angles=weight==='angle'
  if (!floats(p) || !Number.isInteger(count) || !floats(out) || out.length!==p.length ||
      (f!=null && !ids(f)) || corners%3 || (weld!=null && (!ids(weld) || weld.length!==count)) ||
      (faces!=null && (!floats(faces) || faces.length<corners)) ||
      (scratch!=null && (!(scratch instanceof Float64Array) || scratch.length<count)) ||
      typeof fast!=='boolean' || (fast && !angles) || (!areaWeight && !angles && weight!=='uniform'))
    throw Error('Invalid normal streams or weighting')
  const inputs=[p,f,weld].filter(Boolean)
  for (const target of [out,faces,scratch]) if (target) {
    if (inputs.some(input=>overlaps(input,target))) throw Error('Overlapping normal streams')
    inputs.push(target)
  }
  for (let i=0;i<p.length;i++)
    if (!Number.isFinite(p[i])) throw Error('Invalid normal position')
  for (const ids of [f,weld]) if (ids) for (let i=0;i<ids.length;i++)
    if (!Number.isInteger(ids[i]) || ids[i]<0 || ids[i]>=count) throw Error('Invalid normal index')

  const sums=weld ? new out.constructor(out.length) : out
  const mass=scratch ?? new Float64Array(count)
  sums.fill(0)
  mass.fill(0,0,count)
  let skipped=0, zero=0
  for (let h=0;h<corners;h+=3) {
    // At B the oriented edges are C-B and A-B. Area and uniform
    // weighting share the same face direction at all three vertices.
    const A=f ? f[h] : h, B=f ? f[h+1] : h+1, C=f ? f[h+2] : h+2
    // Strips converted to triangle lists can contain many restarts.
    // A repeated vertex cannot have a direction at any precision.
    if (A===B || B===C || A===C) {
      if (faces) faces.fill(0,h,h+3)
      skipped++
      continue
    }
    const a=weld ? weld[A] : A, b=weld ? weld[B] : B, c=weld ? weld[C] : C
    let i=3*B, j=3*C, k=3*A
    for (let side=0;side<(angles && !fast ? 3 : 1);side++) {
      const x=p[j]-p[i], y=p[j+1]-p[i+1], z=p[j+2]-p[i+2]
      const u=p[k]-p[i], v=p[k+1]-p[i+1], w=p[k+2]-p[i+2]
      let nx=y*w-z*v, ny=z*u-x*w, nz=x*v-y*u
      const dot=x*u+y*v+z*w
      let area=length(nx,ny,nz,true)
      if (area===0 || area<1e-8*Math.abs(dot) || !Number.isFinite(area)) {
        nx=signedArea2(p[i+1],p[i+2],p[j+1],p[j+2],p[k+1],p[k+2])
        ny=signedArea2(p[i+2],p[i],p[j+2],p[j],p[k+2],p[k])
        nz=signedArea2(p[i],p[i+1],p[j],p[j+1],p[k],p[k+1])
        area=length(nx,ny,nz,true)
      }
      const tiny=area>0 && area<2**-1022 ? tinyFace(p,i,j,k,angles) : null
      if (tiny) {
        area=tiny.size
        nx=tiny.x; ny=tiny.y; nz=tiny.z
      }
      if (area===0) {
        if (faces) faces.fill(0,h,h+3)
        skipped++
        break
      }
      if (!Number.isFinite(area)) throw Error('Normal face outside numeric range')
      if (!areaWeight || faces && side===0) {
        const d=1/area
        const dx=nx*d, dy=ny*d, dz=nz*d
        if (faces && side===0) {
          faces[h]=dx
          faces[h+1]=dy
          faces[h+2]=dz
        }
        if (!areaWeight) {
          nx=dx
          ny=dy
          nz=dz
        }
      }
      if (fast) {
        // The same face area gives all three sines. Form the third
        // edge from the original points to keep a short side intact.
        const r=p[k]-p[j], s=p[k+1]-p[j+1], t=p[k+2]-p[j+2]
        const wa=tiny ? tiny.c : edgeAngle(area,r*u+s*v+t*w,r,s,t,u,v,w)
        const wb=tiny ? tiny.a : edgeAngle(area,dot,x,y,z,u,v,w)
        const wc=tiny ? tiny.b : edgeAngle(area,-(x*r+y*s+z*t),-x,-y,-z,r,s,t)
        add(sums,3*a,nx,ny,nz,wa)
        add(sums,3*b,nx,ny,nz,wb)
        add(sums,3*c,nx,ny,nz,wc)
        mass[a]+=wa
        mass[b]+=wb
        mass[c]+=wc
      } else if (angles) {
        // Use the two local edges at each corner. A cosine close to
        // either endpoint can erase a small angle. Keep the sine too.
        const product=(x*x+y*y+z*z)*(u*u+v*v+w*w)
        const cosine=product>=1e-280 && product<Infinity ? dot/Math.sqrt(product) : NaN
        const scale=tiny ? tiny.a : Math.abs(cosine)<1-1e-8
          ? Math.acos(cosine) : edgeAngle(area,dot,x,y,z,u,v,w)
        const id=side===0 ? b : side===1 ? c : a
        add(sums,3*id,nx,ny,nz,scale)
        mass[id]+=scale
        const first=i
        i=j; j=k; k=first
      } else {
        if (tiny && areaWeight) {
          area=tiny.area
          nx=tiny.x/(lift*lift)
          ny=tiny.y/(lift*lift)
          nz=tiny.z/(lift*lift)
        }
        const scale=areaWeight ? area : 1
        mass[a]+=scale
        mass[b]+=scale
        mass[c]+=scale
        if (!f && !weld) {
          for (let m=3*h;m<3*h+9;m+=3) {
            sums[m]=nx
            sums[m+1]=ny
            sums[m+2]=nz
          }
        } else {
          add(sums,3*a,nx,ny,nz,1)
          add(sums,3*b,nx,ny,nz,1)
          add(sums,3*c,nx,ny,nz,1)
        }
      }
    }
  }
  // An isolated vertex and two opposing faces both have no direction.
  // Leave them zero and report them so the caller can repair the mesh.
  const floor=out instanceof Float32Array ? 2**-21 : relativeFloor
  for (let row=0;row<count;row++) {
    const id=weld ? weld[row] : row, i=3*id, j=3*row
    const x=sums[i], y=sums[i+1], z=sums[i+2], d=length(x,y,z,true)
    if (!Number.isFinite(d) || !Number.isFinite(mass[id])) throw Error('Normal sum outside numeric range')
    if (d<=floor*mass[id]) {
      out[j]=out[j+1]=out[j+2]=0
      zero++
    } else {
      writeUnit(out,j,x,y,z,d)
    }
  }
  return {skipped, zero}
}
