// Sparse optical flow for canvas ImageData. The same code runs in a worker or Node.
const clamp = (x, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, x));
const bytes = a => a instanceof Uint8Array || a instanceof Uint8ClampedArray;

function checkFrame(frame) {
  const {width: w, height: h, data} = frame ?? {};
  if (!Number.isSafeInteger(w) || !Number.isSafeInteger(h) || w < 1 || h < 1 ||
      !bytes(data) || data.length !== 4*w*h) {
    throw new TypeError("Expected positive integer dimensions and one RGBA byte quartet per pixel");
  }
}

function checkPoints(points) {
  if (!Array.isArray(points)) throw new TypeError("Expected an array of points");
  for (const point of points) {
    if (!Array.isArray(point) || point.length !== 2 ||
        !Number.isFinite(point[0]) || !Number.isFinite(point[1]) ||
        point[0] < 0 || point[0] > 1 || point[1] < 0 || point[1] > 1) {
      throw new TypeError("Expected normalized [x, y] points");
    }
  }
}

// Separable [1 3 3 1] / 8 reduction. Output centres are halfway between
// input pixels, including on levels where the final row/column is dropped.
function reduce(src, w, h) {
  const width = w >> 1, height = h >> 1;
  const tmp = new Float32Array(width*h), out = new Float32Array(width*height);
  for (let y=0; y<h; ++y) {
    for (let x=0; x<width; ++x) {
      const i = y*w+2*x;
      tmp[y*width+x] = (src[x ? i-1 : i]+3*(src[i]+src[i+1])+src[2*x+2 < w ? i+2 : i+1])*.125;
    }
  }
  for (let y=0; y<height; ++y) {
    for (let x=0; x<width; ++x) {
      const i = y*2*width+x;
      out[y*width+x] = (tmp[y ? i-width : i]+3*(tmp[i]+tmp[i+width])+
                         tmp[2*y+2 < h ? i+2*width : i+width])*.125;
    }
  }
  return out;
}

function pyramid({data, width, height}, mask) {
  const gray = new Float32Array(width*height);
  for (let i=0, j=0; i<gray.length; ++i, j+=4) {
    const luma = .299*data[j]+.587*data[j+1]+.114*data[j+2];
    gray[i] = 127.5+(luma-127.5)*data[j+3]/255;
  }
  const weights = mask && new Float32Array(gray.length);
  if (mask) {
    // A one-pixel skirt retains silhouette gradients on solid foreground.
    for (let i=0; i<mask.length; ++i) {
      if (mask[i]) weights[i] = 1;
      else if (mask[i-width] || mask[i+width] || (i%width && mask[i-1]) ||
               ((i+1)%width && mask[i+1])) weights[i] = .12;
    }
  }
  const layers = [{gray, weights, width, height}];
  while (Math.min(width, height) >= 40 && layers.length < 3) {
    const p = layers.at(-1), w = width, h = height;
    width >>= 1;
    height >>= 1;
    layers.push({gray: reduce(p.gray,w,h), weights: p.weights && reduce(p.weights,w,h), width, height});
  }
  return layers;
}

function sample(data, w, x, y) {
  const ix = x|0, iy = y|0, fx = x-ix, fy = y-iy, i = iy*w+ix;
  if (!fx && !fy) return data[i];
  const row = data[i]*(1-fx)+data[i+1]*fx;
  return fy ? row*(1-fy)+(data[i+w]*(1-fx)+data[i+w+1]*fx)*fy : row;
}

function patch(layer, x, y, radius, mask, mx, my, angle) {
  const {width: w, height: h, gray} = layer;
  const r = Math.min(radius, Math.floor(Math.min(x,y,w-1-x,h-1-y))-1);
  if (r < 3) return;
  const cos = Math.cos(angle), sin = Math.sin(angle), size = (2*r+1)**2;
  const float = () => new Float32Array(size);
  const index = new Int32Array(size), dx = float(), dy = float(), weight = float(), ref = float();
  let n = 0, sum = 0, area = 0;
  for (let j=-r; j<=r; ++j) {
    for (let i=-r; i<=r; ++i) {
      let a = 1-(i*i+j*j)/((r+1)*(r+1));
      if (a <= 0) continue;
      if (mask) {
        // In the backward check sample the original mask in its own coordinates.
        const u = mx+cos*i-sin*j, v = my+sin*i+cos*j;
        if (u < 0 || v < 0 || u >= w-1 || v >= h-1) continue;
        const value = sample(mask,w,u,v);
        a *= value*value;
        if (a < .001) continue;
      }
      const value = sample(gray,w,x+i,y+j);
      index[n] = j*w+i;
      dx[n] = i;
      dy[n] = j;
      weight[n] = a;
      ref[n++] = value;
      area += a;
      sum += a*value;
    }
  }
  if (area < Math.max(6, r*r*.2)) return;
  const mean = sum/area;
  let energy = 0;
  for (let i=0; i<n; ++i) {
    ref[i] -= mean;
    energy += weight[i]*ref[i]*ref[i];
  }
  if (energy < area) return;
  return {r, x, y, n, ref, index, dx, dy, weight, mean, area, energy};
}

// Normalized correlation handles additive light changes. Penalize replacing
// an almost black patch by white, or normalizing noise into a strong signal.
function score(p, sum, squares, dot) {
  const energy = squares-sum*sum/p.area;
  if (energy < p.area*.5) return -1;
  const ratio = Math.sqrt(energy/p.energy);
  return dot/(ratio*p.energy) - .3*Math.max(0, .8-Math.min(ratio,1/ratio))
    - .004*Math.max(0, Math.abs(sum/p.area-p.mean)-15);
}

function search(p, target, seeds, prior, range) {
  const {width: w, height: h, gray} = target;
  const {r, n, index, weight, ref} = p;
  const best = [];
  for (const seed of seeds) {
    const left = Math.max(r,Math.round(seed.x)-seed.radius);
    const right = Math.min(w-r-1,Math.round(seed.x)+seed.radius);
    const top = Math.max(r,Math.round(seed.y)-seed.radius);
    const bottom = Math.min(h-r-1,Math.round(seed.y)+seed.radius);
    for (let y=top; y<=bottom; ++y) {
      for (let x=left; x<=right; ++x) {
        const d2 = (x-prior.x)**2+(y-prior.y)**2;
        if (Math.max(Math.abs(x-prior.x),Math.abs(y-prior.y)) > range+1) continue;
        let sum = 0, squares = 0, dot = 0;
        const start = y*w+x;
        for (let i=0; i<n; ++i) {
          const g = gray[start+index[i]], v = weight[i]*g;
          sum += v;
          squares += v*g;
          dot += v*ref[i];
        }
        const fit = score(p,sum,squares,dot);
        const rank = fit-.035*d2/(d2+16);
        if (fit < .2 || (best.length === 3 && rank <= best[2].rank)) continue;
        // Keep spatially distinct peaks. A runner-up supports the fine
        // search on a moving limb when the coarsest patch favors the grass.
        const k = best.findIndex(b => (b.x-x)**2+(b.y-y)**2 < 6);
        if (k >= 0) {
          if (best[k].rank >= rank) continue;
          best.splice(k,1);
        }
        best.push({x,y,fit,rank});
        best.sort((a,b) => b.rank-a.rank);
        if (best.length > 3) best.pop();
      }
    }
  }
  return best;
}

// Inverse-compositional alignment of a small planar rigid patch. The
// rotation column is the tangent (-y,x) dotted with the source gradient.
function refine(p, source, target, start) {
  const {width: w, height: h, gray} = source;
  const {n, dx, dy, weight, ref} = p;
  const gx = new Float32Array(n), gy = new Float32Array(n), values = new Float32Array(n);
  let aa = 0, ab = 0, bb = 0;
  for (let i=0; i<n; ++i) {
    const x = p.x+dx[i], y = p.y+dy[i];
    const a = gx[i] = .5*(sample(gray,w,x+1,y)-sample(gray,w,x-1,y));
    const b = gy[i] = .5*(sample(gray,w,x,y+1)-sample(gray,w,x,y-1));
    aa += weight[i]*a*a;
    ab += weight[i]*a*b;
    bb += weight[i]*b*b;
  }
  // An isolated straight edge constrains motion along only one axis.
  const weak = .5*(aa+bb-Math.hypot(aa-bb,2*ab));
  const texture = clamp(weak/(.6*p.area+.012*(aa+bb)));
  if (texture < .1) return;
  let x = p.x+Math.round(start.x-p.x), y = p.y+Math.round(start.y-p.y);
  let angle = 0, best;
  for (let step=0; step<9; ++step) {
    const cos = Math.cos(angle), sin = Math.sin(angle);
    let sum = 0, squares = 0, dot = 0;
    for (let i=0; i<n; ++i) {
      const u = x+cos*dx[i]-sin*dy[i], v = y+sin*dx[i]+cos*dy[i];
      if (u < 0 || v < 0 || u >= w-1 || v >= h-1) return best;
      const g = values[i] = sample(target.gray,w,u,v);
      sum += weight[i]*g;
      squares += weight[i]*g*g;
      dot += weight[i]*g*ref[i];
    }
    const fit = score(p,sum,squares,dot);
    if (fit < .2) break;
    if (!best || fit > best.fit) best = {x,y,angle,fit,texture};
    if (best.fit-fit > .035) break;
    const gain = Math.sqrt(p.energy/(squares-sum*sum/p.area));
    const limit = 3+.35*Math.sqrt(p.energy/p.area);
    let xx = 0, xy = 0, yy = 0, xt = 0, yt = 0, tt = 0, ex = 0, ey = 0, et = 0;
    for (let i=0; i<n; ++i) {
      const residual = ref[i]-(values[i]-sum/p.area)*gain;
      const a = gx[i], b = gy[i], c = dx[i]*b-dy[i]*a;
      const k = weight[i]*Math.min(1,limit/Math.abs(residual));
      xx += k*a*a; xy += k*a*b; yy += k*b*b;
      xt += k*a*c; yt += k*b*c; tt += k*c*c;
      ex += k*residual*a; ey += k*residual*b; et += k*residual*c;
    }
    // Eliminate rotation, regularizing nearly rotationally symmetric patches.
    tt += .001*p.r*p.r*(xx+yy);
    xx -= xt*xt/tt; xy -= xt*yt/tt; yy -= yt*yt/tt;
    ex -= xt*et/tt; ey -= yt*et/tt;
    const det = xx*yy-xy*xy;
    if (!(det > 1e-8)) break;
    const a = clamp((ex*yy-ey*xy)/det,-1,1), b = clamp((ey*xx-ex*xy)/det,-1,1);
    const turn = clamp((et-xt*a-yt*b)/tt,-.12,.12);
    if (a*a+b*b+turn*turn*p.r*p.r < .0001) break;
    x += cos*a-sin*b;
    y += sin*a+cos*b;
    angle = clamp(angle+turn,-.45,.45);
  }
  // The integer peak can fall on either side of a half-pixel centre.
  // Don't let that initial rounding drift an exactly translated patch.
  if (best) {
    const u = p.x+Math.round(best.x-p.x), v = p.y+Math.round(best.y-p.y);
    if (u >= p.r && v >= p.r && u+p.r < w-1 && v+p.r < h-1) {
      let i = 0;
      while (i < n && Math.abs(sample(target.gray,w,u+dx[i],v+dy[i])-p.mean-ref[i]) < 1e-4) ++i;
      if (i === n) return {x:u,y:v,angle:0,fit:1,texture};
    }
  }
  return best;
}

function match(from, to, origin, prediction, masks, maskOrigin, angle, radius, range) {
  let peaks = [];
  for (let l=from.length-1; l>=0; --l) {
    const scale = 2**l;
    const coord = x => (x+.5)/scale-.5;
    const prior = {x:coord(prediction.x), y:coord(prediction.y)};
    const r = Math.max(3,Math.round(radius/Math.sqrt(scale)));
    const p = patch(from[l],coord(origin.x),coord(origin.y),r,masks[l].weights,
                    coord(maskOrigin.x),coord(maskOrigin.y),angle);
    if (!p) {
      peaks = [];
      continue;
    }
    const seeds = peaks.map(b => ({x:2*b.x+.5,y:2*b.y+.5,radius:2}));
    const local = l === 1 && (masks[l].weights || peaks[0]?.fit < .8) ? 7 : 2;
    // A tiny masked feature can disappear on both coarser levels. Its
    // short list of samples makes a wider fallback affordable.
    const fallback = Math.min(p.n <= 64 ? 32 : 12, Math.ceil(range/scale));
    seeds.push({...prior, radius:peaks.length ? local : fallback});
    peaks = search(p,to[l],seeds,prior,range/scale);
    if (!l && peaks.length) {
      const result = refine(p,from[0],to[0],peaks[0]);
      if (!result) return;
      let margin = 1;
      for (const b of peaks.slice(1)) {
        if (b.fit < result.fit-.18) continue;
        const other = refine(p,from[0],to[0],b);
        if (other && Math.hypot(result.x-other.x,result.y-other.y) > 2.5) {
          margin = Math.min(margin, result.fit-other.fit);
        }
      }
      result.quality = clamp((result.fit-.56)/.38)*Math.sqrt(result.texture*clamp(margin/.1));
      return result;
    }
  }
}

/** Track normalized canvas points in two equally sized RGBA frames. */
export function trackPoints(previous, current, points, options = {}) {
  checkFrame(previous);
  checkFrame(current);
  const {width:w, height:h} = previous;
  if (w !== current.width || h !== current.height) throw new RangeError("Frame dimensions changed");
  checkPoints(points);
  if (!options || typeof options !== "object" || Array.isArray(options)) throw new TypeError("Expected options");
  const {predicted = points, mask, radius = 8, searchRadius = 32} = options;
  checkPoints(predicted);
  if (points.length !== predicted.length) throw new RangeError("Expected one prediction per point");
  if (mask !== undefined && (!bytes(mask) || mask.length !== w*h)) throw new TypeError("Expected a byte mask for the previous frame");
  if (!Number.isInteger(radius) || radius < 4 || radius > 20 ||
      !Number.isInteger(searchRadius) || searchRadius < 1 || searchRadius > 48) {
    throw new RangeError("Patch radius must be 4–20 and search radius 1–48 pixels");
  }
  const result = {points:points.map(p => [...p]), confidence:points.map(() => 0)};
  if (!points.length) return result;
  const a = pyramid(previous,mask), b = pyramid(current);
  const pixel = ([u,v]) => ({x:u*w-.5, y:v*h-.5});
  for (let i=0; i<points.length; ++i) {
    const p = pixel(points[i]), guess = pixel(predicted[i]);
    if (mask && !mask[Math.round(p.y)*w+Math.round(p.x)]) continue;
    const q = match(a,b,p,guess,a,p,0,radius,searchRadius);
    if (!q || q.quality < .2) continue;
    if (Math.max(Math.abs(q.x-guess.x), Math.abs(q.y-guess.y)) > searchRadius+.5) continue;
    // Search backwards independently. Use the inverse prior only if the
    // displacement is too large to reach the original point without it.
    const reverse = Math.max(Math.abs(q.x-p.x), Math.abs(q.y-p.y)) <= searchRadius ?
      q : {x:q.x+p.x-guess.x, y:q.y+p.y-guess.y};
    const back = match(b,a,q,reverse,a,p,-q.angle,radius,searchRadius);
    if (!back) continue;
    const error = Math.hypot(back.x-p.x,back.y-p.y);
    const trust = Math.min(q.quality,back.quality)*Math.exp(-error*error/2);
    if (!(trust >= .2)) continue;
    if (Math.hypot(q.x-p.x,q.y-p.y) > .01) result.points[i] = [(q.x+.5)/w,(q.y+.5)/h];
    result.confidence[i] = trust;
  }
  return result;
}
