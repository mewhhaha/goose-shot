const dark = "#112228", cream = "#fff1d2", teal = "#87f0dc", amber = "#ffb36b";
const clamp = (v, max) => Math.min(max, Math.max(0,v));

function circle(ctx, [x,y], radius, color) {
  ctx.beginPath(); ctx.arc(x,y,radius,0,2*Math.PI);
  ctx.strokeStyle = dark; ctx.lineWidth = 2.2;
  ctx.stroke(); ctx.fillStyle = color; ctx.fill();
}

function bone(ctx, a, b, color, size) {
  const x = b[0]-a[0], y = b[1]-a[1];
  const r = Math.min(.13, size/Math.hypot(x,y));
  ctx.beginPath();
  ctx.moveTo(...a);
  ctx.lineTo(a[0]+x*.25-r*y, a[1]+y*.25+r*x);
  ctx.lineTo(...b);
  ctx.lineTo(a[0]+x*.25+r*y, a[1]+y*.25-r*x);
  ctx.closePath();
  ctx.lineJoin = "round";
  ctx.strokeStyle = dark; ctx.lineWidth = 2.7;
  ctx.stroke(); ctx.fillStyle = color; ctx.fill();
}

function tag(ctx, [x,y], name, color, w) {
  ctx.font = "600 12px DM Sans, sans-serif";
  const length = Math.min(w*.5,ctx.measureText(name).width+16);
  const a = clamp(x+8,w-length-5);
  const b = y < 40 ? y+13 : y-34;
  ctx.beginPath();
  ctx.roundRect(a,b,length,21,5);
  ctx.fillStyle = dark;
  ctx.fill();
  ctx.fillStyle = color;
  ctx.fillText(name,a+8,b+14,length-16);
}

export function sourceView(canvas) {
  const ctx = canvas.getContext("2d");
  const layer = document.createElement("canvas").getContext("2d");
  let left, top, width, height, points, mask;

  function draw(p, media, pose, {selected, tool, overlay, cursor, start, radius}) {
    const w = canvas.clientWidth, h = canvas.clientHeight;
    if (!w || !h) return;
    const k = Math.min(w/p.width,h/p.height), ratio = Math.min(2,Math.max(1.5,devicePixelRatio));
    width = k*p.width; height = k*p.height;
    left = (w-width)/2; top = (h-height)/2;
    const map = ([x,y]) => [left+x*width,top+y*height];
    points = pose.points.map(map);
    if (canvas.width !== Math.round(w*ratio)) canvas.width = Math.round(w*ratio);
    if (canvas.height !== Math.round(h*ratio)) canvas.height = Math.round(h*ratio);
    ctx.setTransform(canvas.width/w,0,0,canvas.height/h,0,0);
    ctx.clearRect(0,0,w,h);
    ctx.fillStyle = "#263036";
    ctx.fillRect(left,top,width,height);
    if (media) ctx.drawImage(media.element,left,top,width,height);
    if (!media || (tool === "mask" && overlay)) {
      if (p.mask !== mask) {
        mask = p.mask;
        layer.canvas.width = p.width; layer.canvas.height = p.height;
        const image = layer.createImageData(p.width,p.height), data = image.data;
        for (let i = 0; i < mask.length; i++) {
          data[4*i] = mask[i] ? 119 : 11;
          data[4*i+1] = mask[i] ? 226 : 19;
          data[4*i+2] = mask[i] ? 205 : 22;
          data[4*i+3] = 255;
        }
        layer.putImageData(image,0,0);
      }
      ctx.globalAlpha = media ? .47 : .74;
      ctx.drawImage(layer.canvas,left,top,width,height);
      ctx.globalAlpha = 1;
    }
    if (!overlay) return;

    if (tool !== "mask") {
      const r = w < 475 ? 3.4 : 4.5;
      for (const [i,{parent}] of p.joints.entries()) {
        if (parent < 0) continue;
        bone(ctx,points[parent],points[i],pose.confidence[i] < .5 ? amber : cream,r*.8);
      }
      for (const [i,point] of points.entries()) {
        const warning = pose.confidence[i] < .5;
        const color = warning ? amber : teal;
        circle(ctx,point,r+(p.joints[i].parent < 0),color);
        if (i === selected || warning) {
          ctx.strokeStyle = i === selected ? cream : amber;
          ctx.lineWidth = 1.8;
          ctx.beginPath(); ctx.arc(...point,r+3.4,0,Math.PI*2); ctx.stroke();
        }
      }
      const point = points[selected];
      if (point && point[0] >= 0 && point[0] <= w && point[1] >= 0 && point[1] <= h)
        tag(ctx,point,p.joints[selected].name,pose.confidence[selected]<.5 ? amber : cream,w);
    }
    if (cursor) {
      const xy = map(cursor);
      if (tool === "draw" && (points[selected] || start)) {
        ctx.beginPath(); ctx.moveTo(...(points[selected] || map(start))); ctx.lineTo(...xy);
        ctx.strokeStyle = cream; ctx.lineWidth = 2;
        ctx.setLineDash([5,4]); ctx.stroke(); ctx.setLineDash([]);
      }
      if (tool === "draw" || tool === "mask") {
        ctx.beginPath(); ctx.arc(...xy,tool === "mask" ? radius*k : 5,0,2*Math.PI);
        ctx.strokeStyle = dark; ctx.lineWidth = 3; ctx.stroke();
        ctx.strokeStyle = cream; ctx.lineWidth = 1.5; ctx.stroke();
      }
    }
  }

  return {
    draw,
    invalidate() { mask = null; },
    point(e, limit = false) {
      const rect = canvas.getBoundingClientRect();
      const x = (e.clientX-rect.left-left)/width, y = (e.clientY-rect.top-top)/height;
      if (!limit && (x < 0 || y < 0 || x > 1 || y > 1)) return null;
      return [clamp(x,1),clamp(y,1)];
    },
    hit(e, selected) {
      const rect = canvas.getBoundingClientRect();
      const radius = e.pointerType === "touch" ? 19 : 12;
      let nearest = radius, hit = -1, chosen = Infinity;
      points.forEach(([x,y],i) => {
        const d = Math.hypot(e.clientX-rect.left-x,e.clientY-rect.top-y);
        if (i === selected) chosen = d;
        if (d < nearest) { hit = i; nearest = d; }
      });
      // When paws overlap, the joint picker decides which one to drag.
      return chosen < radius && chosen <= nearest + 1 ? selected : hit;
    }
  };
}

// A swept circular brush avoids holes when pointer events arrive far apart.
export function brush({mask, width, height}, from, to, r, value) {
  const x = from[0]*width, y = from[1]*height;
  const dx = to[0]*width-x, dy = to[1]*height-y;
  const n = Math.ceil(Math.hypot(dx,dy)/Math.max(.5,r/2)) || 1;
  for (let i = 0; i <= n; i++) {
    const cx = x+dx*i/n, cy = y+dy*i/n;
    for (let row = Math.max(0,Math.ceil(cy-r-.5)); row <= Math.min(height-1,cy+r-.5); row++) {
      const span = Math.sqrt(Math.max(0,r*r-(row+.5-cy)**2));
      mask.fill(value, row*width+clamp(Math.ceil(cx-span-.5),width),
        row*width+clamp(Math.floor(cx+span-.5)+1,width));
    }
  }
}

export function timeline(canvas, p, time, last) {
  const w = canvas.clientWidth, h = canvas.clientHeight;
  if (!w || !h) return;
  if (canvas.width !== 2*w || canvas.height !== 2*h) {
    canvas.width = 2*w; canvas.height = 2*h;
  }
  const ctx = canvas.getContext("2d");
  ctx.setTransform(2,0,0,2,0,0);
  ctx.clearRect(0,0,w,h);
  const x = t => 8+(w-16)*clamp(t*p.fps/(last||1),1);
  ctx.fillStyle = "#526069"; ctx.fillRect(8,h-7,w-16,2);
  ctx.fillStyle = "#a9b5b9";
  const step = Math.max(1,Math.ceil(5*last/w));
  for (let i = 0; i <= last; i += step) ctx.fillRect(x(i/p.fps),4,1,i%(step*5) ? 3 : 6);
  for (const key of p.poses) {
    ctx.fillStyle = key.confidence.some(c => c < .5) ? amber : teal;
    const u = x(key.time);
    if (key.manual) {
      ctx.beginPath();
      ctx.moveTo(u-4,h-15); ctx.lineTo(u,h-20);
      ctx.lineTo(u+4,h-15); ctx.lineTo(u,h-10);
      ctx.fill();
    } else ctx.fillRect(u-1,h-18,2,6);
  }
  ctx.fillStyle = cream; ctx.fillRect(x(p.restTime)-1,h-10,2,8);
  ctx.fillStyle = amber;
  const u = x(time);
  ctx.fillRect(8,h-7,u-8,2);
  ctx.fillRect(u-1,3,2,h-4);
  ctx.beginPath(); ctx.roundRect(u-4,2,8,7,2); ctx.fill();
}
