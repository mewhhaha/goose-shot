// Orthographic inspection in a 2D canvas, including on devices without WebGL.
// Use the actual posed triangles and normals, with a reusable depth buffer.
export function paint(mesh, target, depth, screen, shade, camera, wire) {
  const {positions, normals, colors, indices, uvs, texture} = mesh;
  const {width: w, height: h, data} = target;
  const {sy, cy, sp, cp, center, k} = camera;
  data.fill(0);
  depth.fill(-Infinity);
  for (let i = 0; i < positions.length; i += 3) {
    const x = positions[i] - center[0], y = positions[i+1] - center[1], z = positions[i+2] - center[2];
    const d = cy*z - sy*x;
    screen[i] = w/2 + k*(cy*x + sy*z);
    screen[i+1] = h/2 - k*(cp*y - sp*d);
    screen[i+2] = sp*y + cp*d;

    const nz = cy*normals[i+2] - sy*normals[i];
    const a = cy*normals[i] + sy*normals[i+2];
    const b = cp*normals[i+1] - sp*nz, c = sp*normals[i+1] + cp*nz;
    const sun = Math.max(0, -.45*a + .73*b + .51*c);
    const rim = Math.max(0, .64*a + .49*b - .59*c) ** 2;
    const spec = .22 * Math.max(0, -.25*a + .4*b + .88*c) ** 30;
    const key = .24 + .12*b + .95*sun;
    if (texture) {
      // Keep projected source detail, but still respond to orbit lighting.
      shade[i] = Math.sqrt(.46 + .65*key);
      shade[i+1] = 125*spec + 35*rim;
      shade[i+2] = 18*rim;
      continue;
    }
    shade[i] = 255*Math.sqrt(Math.max(0, colors[i]*key + spec + .3*rim));
    shade[i+1] = 255*Math.sqrt(Math.max(0, colors[i+1]*key + spec + .55*rim));
    shade[i+2] = 255*Math.sqrt(Math.max(0, colors[i+2]*key + spec + .61*rim));
  }

  for (let f = 0; f < indices.length; f += 3) {
    const a = 3*indices[f], b = 3*indices[f+1], c = 3*indices[f+2];
    const x = screen[a], y = screen[a+1];
    const bx = screen[b]-x, by = screen[b+1]-y;
    const cx = screen[c]-x, cy = screen[c+1]-y;
    const det = by*cx - bx*cy;
    if (det <= 1e-8) continue;  // +Z front, image Y down
    const l = Math.max(0, Math.ceil(x + Math.min(0,bx,cx)));
    const r = Math.min(w-1, Math.floor(x + Math.max(0,bx,cx)));
    const top = Math.max(0, Math.ceil(y + Math.min(0,by,cy)));
    const bottom = Math.min(h-1, Math.floor(y + Math.max(0,by,cy)));
    const line = wire ? Math.min(.25, .6 * Math.sqrt(Math.max(bx*bx+by*by, cx*cx+cy*cy))/det) : 0;
    for (let j = top; j <= bottom; j++) {
      for (let i = l; i <= r; i++) {
        const u = ((j-y)*cx - (i-x)*cy)/det;
        const v = ((i-x)*by - (j-y)*bx)/det;
        const t = 1-u-v;
        if (u < 0 || v < 0 || t < 0) continue;
        const at = j*w + i, z = t*screen[a+2] + u*screen[b+2] + v*screen[c+2];
        if (z <= depth[at]) continue;
        depth[at] = z;
        const m = Math.min(u,v,t) < line ? .38 : 1;
        if (texture) {
          const A = 2*indices[f], B = 2*indices[f+1], C = 2*indices[f+2];
          const tx = uvs[A]*t + uvs[B]*u + uvs[C]*v;
          const ty = uvs[A+1]*t + uvs[B+1]*u + uvs[C+1]*v;
          const {width, height, data: rgb} = texture;
          const x = Math.min(width-1.00001, Math.max(0, tx*width - .5));
          const y = Math.min(height-1.00001, Math.max(0, ty*height - .5));
          const dx = x - (x|0), dy = y - (y|0), row = width*3;
          const offset = (y|0)*row + 3*(x|0);
          const light = shade[a]*t + shade[b]*u + shade[c]*v;
          const shine = shade[a+1]*t + shade[b+1]*u + shade[c+1]*v;
          const cool = shade[a+2]*t + shade[b+2]*u + shade[c+2]*v;
          for (let k=0; k<3; k++) {
            const j = offset + k;
            const above = rgb[j]*(1-dx) + rgb[j+3]*dx;
            const below = rgb[j+row]*(1-dx) + rgb[j+row+3]*dx;
            data[4*at+k] = ((above*(1-dy) + below*dy)*light + shine + (k ? cool : 0))*m;
          }
          data[4*at+3] = 255;
          continue;
        }
        data[4*at] = (t*shade[a]+u*shade[b]+v*shade[c])*m;
        data[4*at+1] = (t*shade[a+1]+u*shade[b+1]+v*shade[c+1])*m;
        data[4*at+2] = (t*shade[a+2]+u*shade[b+2]+v*shade[c+2])*m;
        data[4*at+3] = 255;
      }
    }
  }
}
