// Match tests/run_export.py on the current skinned pose. This runs only
// when selecting a reference image. Coordinates are forward (Z), up (Y).
const paws = [12, 16, 20, 24];

export function measure(model, field, leadLeft = false) {
  const {doc, nodes, bones, palette, bytes} = model;
  const mesh = nodes.find(n => n.name === "Coat").mesh;
  const {attributes} = doc.meshes[mesh].primitives[0];
  const bind = model.attribute(doc.skins[0].inverseBindMatrices);
  const inverse = new Float32Array(bytes.buffer, bytes.byteOffset + bind.offset);
  const h = -inverse[2*16+13];
  const zones = paws.map(() => []);
  const back = field === "arch" || field === "tail_drop" || field === "rump_rise";
  const lift = field === "tail_lift";
  const top = [-Infinity, -Infinity, -Infinity];
  const a = bones[5].world[14], b = bones[2].world[14];
  function fieldData(name, Type) {
    const {offset, stride, width} = model.attribute(attributes[name]);
    const values = new Type(bytes.buffer, bytes.byteOffset + offset);
    const step = stride ? stride / Type.BYTES_PER_ELEMENT : width;
    return i => values.subarray(i*step, i*step+width);
  }
  const pos = fieldData("POSITION", Float32Array);
  const skin = fieldData("JOINTS_0", Uint16Array);
  const weights = fieldData("WEIGHTS_0", Float32Array);
  const n = model.attribute(attributes.POSITION).count;
  let end = Infinity, zSum = 0, ySum = 0, count = 0;
  if (lift) {
    // Select the white tip once in the bind pose, even with a leg behind it.
    for (let i=0; i<n; ++i) end = Math.min(end, pos(i)[2]);
    end += .017*h;
  }
  for (let i=0; i<n; ++i) {
    const [x,y,z] = pos(i);
    const trunk = y > .95*h && Math.abs(z) < .79*h && Math.abs(x) < .18*h;
    if ((back && !trunk) || (lift && z >= end)) continue;
    const ids = skin(i), ws = weights(i);
    let joint = 0;
    for (let j=1; j<4; ++j) if (ws[j] > ws[joint]) joint = j;
    // A raised tail can project directly over the rump.
    if (back && ids[joint] >= 5 && ids[joint] <= 8) continue;
    const foot = paws.indexOf(ids[joint]);
    if (!back && !lift && foot < 0) continue;
    let total = 0, up = 0, forward = 0;
    for (let j=0; j<4; ++j) {
      if (!ws[j]) continue;
      const m = ids[j]*16;
      up += ws[j]*(palette[m+1]*x + palette[m+5]*y + palette[m+9]*z + palette[m+13]);
      forward += ws[j]*(palette[m+2]*x + palette[m+6]*y + palette[m+10]*z + palette[m+14]);
      total += ws[j];
    }
    up /= total;
    forward /= total;
    if (lift) {
      zSum += forward;
      ySum += up;
      ++count;
    } else if (back) {
      const t = 2*(forward-a)/(b-a), band = Math.round(t);
      if (band >= 0 && band <= 2 && Math.abs(t-band)*(b-a) <= .045*h)
        top[band] = Math.max(top[band], up);
    } else zones[foot].push({z, up, forward});
  }
  if (lift) {
    const root = bones[5].world[13], z = zSum/count, y = ySum/count;
    return {value:y-root, base:[z,root], tip:[z,y], chord:[[a,root],[z,root]]};
  }
  if (field === "rump_rise") {
    return {value:top[0]-top[2], base:[a,top[2]], tip:[a,top[0]], chord:[[a,top[2]],[b,top[2]]]};
  }
  if (field === "tail_drop") {
    // Fur cap centre on the cat's TailTip, as in footfall::pattern.
    const tip = bones[8].world;
    const z = tip[14]+h*(.079*tip[6]+.15*tip[10]);
    const y = tip[13]+h*(.079*tip[5]+.15*tip[9]);
    return {value:top[0]-y, base:[z,top[0]], tip:[z,y], chord:[[a,top[0]],[z,top[0]]]};
  }
  if (field === "arch") {
    const rise = top[2]-top[0], run = b-a;
    const length = Math.hypot(run,rise);
    const value = (top[1]-(top[0]+top[2])/2)*run/length;
    const tip = [(a+b)/2, top[1]];
    const base = [tip[0]+rise*value/length, tip[1]-run*value/length];
    return {value, base, tip, chord:[[a,top[0]],[b,top[2]]]};
  }
  if (field === "clearance") {
    const p = zones.flat().reduce((p,q) => q.up < p.up ? q : p);
    return {value:p.up, base:[p.forward,0], tip:[p.forward,p.up]};
  }
  const toes = zones.map(zone => {
    const end = Math.max(...zone.map(p => p.z));
    const tip = zone.filter(p => p.z >= end-.02*h);
    return [tip.reduce((sum,p) => sum+p.forward,0)/tip.length,
            tip.reduce((sum,p) => sum+p.up,0)/tip.length];
  });
  if (field === "paw_drop") {
    // The paw that lands second is the leading one. The wrist is
    // the joint immediately above that foot in the exported skeleton.
    const lead = Number(!leadLeft);
    const wrist = bones[paws[lead]-1].world;
    const tip = toes[lead];
    const base = [tip[0],wrist[13]];
    return {value:base[1]-tip[1],base,tip,chord:[[wrist[14],wrist[13]],base]};
  }
  const min = (p,q) => p[0] < q[0] ? p : q;
  const max = (p,q) => p[0] > q[0] ? p : q;
  const crossover = field === "crossover";
  const base = crossover ? min(toes[0],toes[1]) : toes.reduce(min);
  const tip = crossover ? max(toes[2],toes[3]) : toes.reduce(max);
  return {value:tip[0]-base[0],base,tip,horizontal:true};
}

export function annotate(canvas, view, mark) {
  const {width:w, height:h} = canvas;
  const {sx, sy0, y, z} = view;
  const ctx = canvas.getContext("2d");
  const scale = Math.max(1.25, h/310);
  function point([f,u]) {
    return [w*(1+sx*(f-z))/2, h*(1-sy0*(u-y))/2];
  }
  const base = point(mark.base), tip = point(mark.tip);
  const bottom = point([z,0])[1]+5*scale;
  ctx.save();
  ctx.clearRect(0,0,w,h);
  ctx.lineCap = "round";
  function line(a,b,muted=false) {
    ctx.beginPath();
    ctx.moveTo(...a);
    ctx.lineTo(...b);
    ctx.setLineDash(muted ? [3*scale,3*scale] : []);
    ctx.strokeStyle = "#13212ecc";
    ctx.lineWidth = scale*(muted ? 2 : 3.8);
    ctx.stroke();
    ctx.strokeStyle = muted ? "#f8fbff" : "#ffad70";
    ctx.lineWidth = scale*(muted ? .95 : 1.65);
    ctx.stroke();
  }
  if (mark.chord) line(...mark.chord.map(point),true);
  if (mark.horizontal) {
    for (const p of [base,tip]) {
      line(p,[p[0],bottom],true);
      line([p[0],bottom-2.5*scale],[p[0],bottom+2.5*scale]);
    }
    line([base[0],bottom],[tip[0],bottom]);
  } else line(base,tip);
  for (const p of [base,tip]) {
    ctx.beginPath();
    ctx.arc(...p,3*scale,0,Math.PI*2);
    ctx.fillStyle = "#ffad70";
    ctx.fill();
    ctx.lineWidth = scale*1.35;
    ctx.strokeStyle = "#14242f";
    ctx.setLineDash([]);
    ctx.stroke();
  }
  ctx.restore();
}
