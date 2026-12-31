import {paint} from "./trace-ui-paint.mjs";

function bounds({positions}) {
  const min = [Infinity, Infinity, Infinity], max = [-Infinity, -Infinity, -Infinity];
  for (let i = 0; i < positions.length; i++) {
    min[i%3] = Math.min(min[i%3], positions[i]);
    max[i%3] = Math.max(max[i%3], positions[i]);
  }
  return {size: max.map((v,i) => v - min[i]), center: max.map((v,i) => (v + min[i])/2)};
}

// Frame the rest mesh once so translating the root actually moves the model.
// Follow only when a pose or orbit would take the silhouette out of view.
function camera(shape, mesh, yaw, pitch, w, h) {
  const {size,center} = shape, v = mesh.positions;
  const sy = Math.sin(yaw), cy = Math.cos(yaw), sp = Math.sin(pitch), cp = Math.cos(pitch);
  let l = Infinity, r = -Infinity, b = Infinity, t = -Infinity;
  for (let i = 0; i < v.length; i += 3) {
    const x = v[i]-center[0], y = v[i+1]-center[1], z = v[i+2]-center[2];
    const u = cy*x + sy*z, a = cp*y - sp*(cy*z-sy*x);
    l = Math.min(l,u); r = Math.max(r,u);
    b = Math.min(b,a); t = Math.max(t,a);
  }
  const k = Math.min(w*.90/size[0], h*.80/size[1], h*.80/size[2], w*.94/(r-l), h*.92/(t-b));
  const dx = Math.max(r-.47*w/k,Math.min(0,l+.47*w/k));
  const dy = Math.max(t-.46*h/k,Math.min(0,b+.46*h/k));
  return {sy,cy,sp,cp,k,dx,dy,shadow:(l+r)/2,
    center:[center[0]+cy*dx+sp*sy*dy, center[1]+cp*dy, center[2]+sy*dx-sp*cy*dy]};
}

// A faint construction grid fixed to the rest plane, and projected world axes.
function studio(ctx, view, size, ratio) {
  const {width: w, height: h} = ctx.canvas;
  const {sy, cy, sp, cp, k} = view;
  ctx.clearRect(0, 0, w, h);
  const y = h/2 + k*(cp*size[1]/2 + view.dy);
  const unit = Math.max(...size)*k/9;
  const mask = ctx.createLinearGradient(0, y-h*.45, 0, y+h*.35);
  mask.addColorStop(0, "#ffffff00");
  mask.addColorStop(.55, "#d0e7e830");
  mask.addColorStop(1, "#ffffff00");
  if (Math.abs(sp) > .04) {
    ctx.save();
    ctx.translate(-view.dx*k,0);
    ctx.strokeStyle = mask;
    ctx.lineWidth = ratio*.65;
    ctx.beginPath();
    for (let i = -18; i <= 18; i++) {
      const x = i*unit, m = 18*unit;
      ctx.moveTo(w/2 + cy*x - sy*m, y + sp*(-sy*x - cy*m));
      ctx.lineTo(w/2 + cy*x + sy*m, y + sp*(-sy*x + cy*m));
      ctx.moveTo(w/2 + sy*x - cy*m, y + sp*(cy*x + sy*m));
      ctx.lineTo(w/2 + sy*x + cy*m, y + sp*(cy*x - sy*m));
    }
    ctx.stroke();
    if (sp > 0) {
      ctx.save();
      ctx.translate(w/2+view.shadow*k,y);
      ctx.scale(1,sp);
      ctx.rotate(-Math.atan2(sy,cy));
      ctx.scale(Math.max(k*size[0]*.63,unit), Math.max(k*size[2]*1.4,unit));
      const shadow = ctx.createRadialGradient(0,0,0,0,0,1);
      shadow.addColorStop(0,"#030606be"); shadow.addColorStop(1,"#03060600");
      ctx.fillStyle = shadow;
      ctx.fillRect(-1,-1,2,2);
      ctx.restore();
    }
    ctx.restore();
  }
  ctx.save();
  ctx.translate(w-40*ratio,h-36*ratio);
  ctx.scale(ratio,ratio);
  ctx.font = "600 10px monospace";
  ctx.textAlign = "center"; ctx.textBaseline = "middle";
  for (const [label, dx, dy, color] of [
    ["X", cy, -sp*sy, "#f7b583"], ["Y", 0,-cp, "#94e0c3"], ["Z", sy,sp*cy, "#98bfe3"]
  ]) {
    ctx.strokeStyle = ctx.fillStyle = color;
    ctx.lineWidth = 1.5;
    ctx.beginPath(); ctx.moveTo(0,0); ctx.lineTo(16*dx,16*dy); ctx.stroke();
    ctx.fillText(label,25*dx,25*dy);
  }
  ctx.restore();
}

export function viewport(canvas, edges, home) {
  const ctx = canvas.getContext("2d");
  const layer = document.createElement("canvas").getContext("2d");
  let yaw = -.44, pitch = .22, wire = false;
  let shape, mesh, screen, shade, depth, target;
  function draw() {
    if (!mesh) return;
    const ratio = Math.min(2, Math.max(1.45,devicePixelRatio), 1280/canvas.clientWidth);
    const w = Math.round(canvas.clientWidth*ratio), h = Math.round(canvas.clientHeight*ratio);
    if (!w || !h) return;
    if (!target || target.width !== w || target.height !== h) {
      canvas.width = layer.canvas.width = w;
      canvas.height = layer.canvas.height = h;
      target = layer.createImageData(w,h);
      depth = new Float32Array(w*h);
    }
    const {size} = shape;
    const view = camera(shape,mesh,yaw,pitch,w,h);
    paint(mesh, target, depth, screen, shade, view, wire);
    layer.putImageData(target,0,0);
    studio(ctx, view, size, ratio);
    ctx.drawImage(layer.canvas,0,0);
  }
  let drag;
  function orbit(x, y) {
    yaw = x;
    pitch = Math.max(-1.5, Math.min(1.5,y));
    draw();
  }
  const reset = () => orbit(-.44, .22);
  home.onclick = reset;
  edges.onclick = () => {
    wire = !wire;
    edges.setAttribute("aria-pressed", String(wire));
    draw();
  };
  canvas.onpointerdown = e => {
    if (e.button || !e.isPrimary) return;
    canvas.setPointerCapture(e.pointerId);
    drag = {x:e.clientX, y:e.clientY, yaw, pitch};
  };
  canvas.onpointermove = e => {
    if (drag && e.isPrimary) orbit(drag.yaw + (e.clientX-drag.x)*.012, drag.pitch + (e.clientY-drag.y)*.01);
  };
  canvas.onlostpointercapture = () => { drag = null; };
  canvas.onkeydown = e => {
    if (e.key === "Home") reset();
    else if (e.key.startsWith("Arrow")) {
      orbit(yaw + .12*((e.key==="ArrowRight")-(e.key==="ArrowLeft")),
        pitch + .12*((e.key==="ArrowDown")-(e.key==="ArrowUp")));
    } else return;
    e.preventDefault();
  };
  new ResizeObserver(draw).observe(canvas);
  return {
    fit(base) {
      shape = base && bounds(base);
      if (base) {
        screen = new Float32Array(base.positions.length);
        shade = new Float32Array(screen.length);
      } else {
        mesh = null;
        ctx.clearRect(0,0,canvas.width,canvas.height);
      }
    },
    render(posed) { mesh = posed; draw(); },
    reset,
  };
}
