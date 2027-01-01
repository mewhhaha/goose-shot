import {stage} from "./postmark-view.js?v=2";

// One shoulder height in the shadow camera's coordinate system.
const size = .41;
const feet = [12, 16, 20, 24];
const heights = [.55, .25, 1.4];
const soles = [[.036, .075], [.08, .08], [.085, .085]];
const meadow = `
  uniform vec3 feet[4];
  out vec4 result;
  float hill(float x, float y, float height, float scale, float seed) {
    float a = x*scale + seed;
    float edge = height + sin(a)*0.043 + sin(a*2.7)*0.012 + sin(a*4.2)*0.005;
    return 1. - smoothstep(edge-.003,edge+.003,y);
  }
  float shade(vec2 ground, vec3 foot) {
    vec2 d = (ground-foot.xz-vec2(0.,0.008))/vec2(.045,.065);
    return exp(-dot(d,d)-max(0.,foot.y-.024)*22.);
  }
  void main() {
    vec2 uv = xy/projection;
    // Keep an exact horizon at floor height in the side elevation.
    float base = -follow.x*units*turn.z;
    float horizon = base + turn.w*1.35;
    float x = uv.x + follow.y*units*turn.y*.008;
    float y = uv.y - horizon;
    vec3 sky = mix(vec3(.94,.91,.77),vec3(.49,.73,.81),smoothstep(.0,.73,y));
    sky = mix(sky,vec3(.56,.75,.73),hill(x,y,.155,4.7,.1));
    sky = mix(sky,vec3(.43,.66,.63),hill(x*1.02,y,.097,6.1,2.1));
    sky = mix(sky,vec3(.62,.73,.50),hill(x*1.15,y,.037,5.,5.3));
    float z = (base-uv.y)/max(turn.w,.0001);
    // Project the trail on a world-fixed plane so contact doesn't slide
    // with the tracking camera. Ticks are one shoulder height apart.
    vec2 world = mat2(turn.x,turn.y,-turn.y,turn.x)*vec2(uv.x,z);
    vec2 st = world + vec2(0.,follow.y*units);
    float edge = abs(st.x) + .008*sin(st.y*13.) + .005*sin(st.y*24.);
    float trail = 1.-smoothstep(.215,.247,edge);
    float row = st.y/.41;
    float width = max(.008, fwidth(row));
    float dash = 1.-smoothstep(.011,.011+width,abs(fract(row+.5)-.5));
    float tick = 1.-smoothstep(.025,.033,abs(abs(st.x)-.183));
    vec3 earth = mix(vec3(.68,.77,.48),vec3(.88,.77,.58),trail);
    earth = mix(earth,vec3(1.,.96,.84),tick*dash*.84*(1.-smoothstep(.03,.20,width)));
    float fade = 1.-smoothstep(.42,1.42,abs(z));
    float cover = max(max(shade(st,feet[0]),shade(st,feet[1])),
                      max(shade(st,feet[2]),shade(st,feet[3])));
    vec3 pos = vec3(uv,turn.z*z-follow.x*units*turn.w);
    earth *= (1.-.49*cover) * (.74+.26*visible(pos));
    vec3 grass = mix(vec3(.69,.77,.50),vec3(.54,.65,.40),smoothstep(.1,.8,base-uv.y));
    vec3 field = mix(grass,earth,fade);
    if (turn.w < .001) {
      field = vec3(.79,.71,.55) * (1.-.14*smoothstep(.03,.3,base-uv.y));
      field *= .86+.14*smoothstep(.001,.006,base-uv.y);
    }
    vec3 image = mix(field,sky,smoothstep(horizon-.0015,horizon+.0015,uv.y));
    result = vec4(image*(1.-.058*dot(xy,xy)),1.);
  }`;

function skeleton(canvas, model, view, contacts, activation) {
  const ctx = canvas.getContext("2d");
  const {width: w, height: h} = canvas;
  const {cy, sy, cp, sp, sx, sy0, y, z} = view;
  ctx.clearRect(0, 0, w, h);
  function project(x, height, depth) {
    const dz = depth-z;
    return [w*(1+sx*(cy*x+sy*dz))/2, h*(1-sy0*(cp*(height-y)-sp*(cy*dz-sy*x)))/2];
  }
  const points = model.bones.map(({world: m}) => project(m[12], m[13], m[14]));
  const line = Math.max(1.7, h/244);
  const gold = `hsl(${Math.round(45-39*activation)} 98% 62%)`;
  const tint = i => i < 3 ? gold : i < 9 ? "#fff7eb" :
    Math.floor((i-9)/4) % 2 ? "#96e8ff" : "#f2fbff";
  ctx.lineCap = "round";
  for (const outline of [true, false]) {
    ctx.lineWidth = line * (outline ? 2.4 : 1);
    for (let i = 1; i < points.length; ++i) {
      const parent = model.bones[i].parent;
      ctx.strokeStyle = outline ? "#0a1922dc" : tint(i);
      ctx.beginPath();
      ctx.moveTo(...points[parent]);
      ctx.lineTo(...points[i]);
      ctx.stroke();
    }
  }
  function dot(x, y, radius, color) {
    ctx.beginPath();
    ctx.arc(x, y, line*radius, 0, Math.PI*2);
    ctx.fillStyle = color;
    ctx.strokeStyle = "#0b2932";
    ctx.fill();
    ctx.stroke();
  }
  points.forEach(([x, y], i) => dot(x, y, 1.85, tint(i)));
  // A raised heel can still bear weight at the toe. Connect the ankle
  // to the same point the solver holds on the trail and saves to CSV.
  contacts.forEach(({planted, x, y, z}, leg) => {
    if (!planted) return;
    const point = project(x, y, z);
    ctx.beginPath();
    ctx.moveTo(...points[feet[leg]]);
    ctx.lineTo(...point);
    ctx.strokeStyle = "#81ffc0";
    ctx.stroke();
    dot(...point, 3.2, "#81ffc0");
  });
}

export function viewport(canvas, overlay, models) {
  const render = stage(canvas, overlay, models, meadow);
  const toolbar = canvas.parentElement.querySelector(".scene-top");
  const controls = canvas.parentElement.querySelector(".scene-bottom");
  return function draw({model, contacts, travel, activation}, {yaw, pitch, rig, focus}, gait) {
    const animal = models.indexOf(model);
    const h = heights[animal], units = size/h;
    const running = gait === 3;
    const floor = contacts.flatMap(({x, z}, leg) => {
      // Fade the shadow with the height of the same point during swing.
      // Switching to ankle height at release makes the shadow jump.
      const m = model.bones[feet[leg]].world;
      const sole = soles[animal][leg >> 1];
      const toe = running && animal === 2 ? (leg < 2 ? .05730 : .05168) : 0;
      const y = m[13] + h*(toe*m[9] - sole*m[5]);
      return [x*units, y*units, z*units];
    });
    const tall = !running && animal === 1;
    let z = travel;
    let y = h*(tall ? 1.13 : running ? .862 : .925);
    let width = size*(running ? 4.53 : 4.27);
    const endOn = Math.sin(pitch)*Math.abs(Math.cos(yaw));
    let span = (tall ? 2.92 : 2.59) + .78*endOn;
    if (running && animal === 1) {
      // Allow for the ears above the centre and the trailing tail's
      // reach along the view axis. Use the same envelope for the whole
      // stride to keep the camera steady and clear of the buttons.
      const extent = .96*Math.cos(pitch) + 1.85*endOn + .05*Math.sin(pitch);
      const top = toolbar.offsetTop + toolbar.offsetHeight + 3;
      span = Math.max(span, extent / Math.max(.28, .5 - top/canvas.clientHeight));
    }
    // At steep angles a toe at full reach can disappear under the
    // bottom buttons. Project the whole stance in shoulder heights so
    // the camera stays steady as each foot lands or lifts.
    if (focus === "foot") {
      // Follow the right forefoot through swing. Hold the floor still
      // as it lands, leaving room behind the toes for the low wrist.
      const m = model.bones[feet[1]].world;
      y = Math.max(.10*h, m[13]) + m[12]*Math.sin(yaw)*Math.tan(pitch);
      z = m[14] - .05*h;
      span = .44 + .24*Math.sin(pitch);
      width = size*(.68 + .36*Math.abs(Math.cos(yaw)));
    } else if (!focus) {
      const along = running ? [1.24, 1.22, 1.18][animal] : 1.02;
      const across = running && animal === 0 ? .31 : .18;
      const extent = y/h*Math.cos(pitch) + along*endOn +
                     across*Math.sin(pitch)*Math.abs(Math.sin(yaw));
      const margin = Math.max(9, .018*canvas.clientHeight);
      const available = (controls.offsetTop-margin)/canvas.clientHeight - .5;
      span = Math.max(span, extent/Math.max(.25, available));
    } else {
      // The poll is behind the face. Follow a fixed local point between
      // the eyes and muzzle, with room for both the ears and the nose.
      const m = model.bones[4].world;
      const [up, forward, framing, rise, reach] = [
        [-.015, .18, .56, .154, .30],
        [.035, .12, .91, .27, .35],
        [-.10, .121, .81, .266, .18],
      ][animal];
      y = m[13] + h*(up*m[5] + forward*m[9]);
      z = m[14] + h*(up*m[6] + forward*m[10]);
      // Looking down projects the muzzle toward the bottom buttons.
      // Bound the ears, whiskers and nose in shoulder heights across
      // the stride, so neither the head turn nor a blink changes zoom.
      const extent = rise*Math.cos(pitch) + reach*Math.sin(pitch);
      const inset = Math.max(toolbar.offsetTop + toolbar.offsetHeight,
                             canvas.clientHeight - controls.offsetTop) + 3;
      const available = Math.max(.28, .5 - inset/canvas.clientHeight);
      span = Math.max(framing * (canvas.clientHeight < 320 ? 1.16 : 1), extent/available);
      width = size*framing*1.32;
    }
    const height = size*span;
    const view = render(model, {yaw, pitch, width, height, y, z, units, feet: floor});
    overlay.hidden = !rig;
    if (rig && view) skeleton(overlay, model, view, contacts, activation);
    return view;
  };
}
