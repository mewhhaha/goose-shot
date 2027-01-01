import {stage} from "./postmark-view.js?v=3";

// One shoulder height in the shadow camera's coordinate system.
const size = .41;
const feet = [12, 16, 20, 24];
const heights = [.55, .25, 1.4];
const soles = [[.036, .075], [.06, .08], [.085, .085]];
const meadow = `
  uniform vec3 feet[4];
  out vec4 result;
  uniform sampler2D landscape;
  float noise(vec2 p) {
    vec2 i = floor(p);
    vec3 q = fract(i.xyx*vec3(.1031,.1030,.0973));
    q += dot(q,q.yzx+33.33);
    return fract((q.x+q.y)*q.z);
  }
  float grain(vec2 p) {
    vec2 f = fract(p);
    f = f*f*(3.-2.*f);
    return mix(mix(noise(p),noise(p+vec2(1.,0.)),f.x),
               mix(noise(p+vec2(0.,1.)),noise(p+1.),f.x),f.y);
  }
  float shade(vec2 ground, vec3 foot) {
    vec2 d = (ground-foot.xz-vec2(0.,0.008))/vec2(.045,.065);
    return exp(-dot(d,d)-max(0.,foot.y-.024)*22.);
  }
  void main() {
    vec2 uv = xy/projection;
    // Keep an exact horizon at floor height in the side elevation.
    float base = -follow.x*units*turn.z;
    float horizon = base + turn.w*.79;
    float x = .53 + uv.x*.417 + follow.y*units*turn.y*.053;
    float v = .999 - max(0., uv.y-horizon)*.84;
    vec3 sky = texture(landscape,vec2(x, max(v,.002))).rgb;
    float z = (base-uv.y)/max(turn.w,.0001);
    // Project the trail on a world-fixed plane so contact doesn't slide
    // with the tracking camera. Ticks are one shoulder height apart.
    vec2 world = mat2(turn.x,turn.y,-turn.y,turn.x)*vec2(uv.x,z);
    vec2 st = world + vec2(0.,follow.y*units);
    float detail = 1.-smoothstep(.004,.024,length(fwidth(st)));
    float tuft = grain(st*vec2(85.,114.));
    float speck = (grain(st*151.)-.5)*detail;
    float edge = abs(st.x) + .019*sin(st.y*13.) + .009*sin(st.y*24.) + .041*(tuft-.5);
    float trail = 1.-smoothstep(.177,.237,edge);
    float row = st.y/.41;
    float width = max(.008, fwidth(row));
    float dash = 1.-smoothstep(.011,.011+width,abs(fract(row+.5)-.5));
    float tick = 1.-smoothstep(.025,.033,abs(abs(st.x)-.183));
    vec3 grass = mix(vec3(.33,.37,.145),vec3(.74,.68,.33),.17+.59*grain(st*17.)+.23*tuft);
    vec3 dirt = vec3(.79,.667,.482) * (.93 + .14*grain(st*23.));
    vec3 earth = mix(grass,dirt,trail) + speck*.135;
    earth = mix(earth,vec3(1.,.96,.84),tick*dash*.79*(1.-smoothstep(.03,.20,width)));
    float cover = max(max(shade(st,feet[0]),shade(st,feet[1])),
                      max(shade(st,feet[2]),shade(st,feet[3])));
    vec3 pos = vec3(uv,turn.z*z-follow.x*units*turn.w);
    earth *= (1.-.49*cover) * (.74+.26*visible(pos));
    float border = max(.001, turn.w*(.14+.09*tuft));
    float distant = smoothstep(horizon-border,horizon+border,uv.y);
    if (turn.w < .001) {
      earth = vec3(.684,.57,.421) * (.86+.14*smoothstep(.001,.006,base-uv.y));
      distant = smoothstep(base-.0007,base+.0007,uv.y);
    }
    vec3 image = mix(earth,sky,distant);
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

export function viewport(canvas, overlay, models, landscape) {
  const render = stage(canvas, overlay, models, meadow, landscape);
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
    const tall = animal === 1;
    let z = travel;
    let y = h*(tall ? 1.13 : running ? .862 : .925);
    let width = size*(running ? 4.53 : 4.27);
    const endOn = Math.sin(pitch)*Math.abs(Math.cos(yaw));
    let span = (tall ? 2.92 : 2.59) + .78*endOn;
    if (running && tall) {
      // The tail is highest as the forepaws take the weight.
      // Keep that tip below the toolbar throughout the orbit.
      const extent = 1.1*Math.cos(pitch) + 1.19*endOn + .09*Math.sin(pitch);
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
