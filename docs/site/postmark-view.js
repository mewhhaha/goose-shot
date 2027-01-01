// Shared WebGL 2 renderer for the two studios' maps, vertex paint, props
// and skinned characters. The same matrices drive the image and rig overlay.
const common = `
  precision highp float;
  uniform vec4 turn;
  uniform vec2 projection;
  uniform vec2 follow;
  uniform float units;
  vec3 camera(vec3 p) {
    vec2 h = mat2(turn.x, -turn.y, turn.y, turn.x) * p.xz;
    return vec3(h.x, mat2(turn.z, turn.w, -turn.w, turn.z) * vec2(p.y, h.y));
  }
  const vec3 key = normalize(vec3(-0.57, 0.95, 0.87));
  vec3 lightPoint(vec3 p) {
    vec3 x = normalize(cross(vec3(0.,1.,0.), key));
    return vec3(dot(p,x), dot(p,cross(key,x)), -dot(p,key)*0.58);
  }`;

const surface = `#version 300 es
  ${common}
  layout(location=0) in vec3 position;
  layout(location=1) in vec3 normal;
  layout(location=2) in vec4 color;
  layout(location=3) in vec4 links;
  layout(location=4) in vec4 weights;
  layout(location=5) in vec2 uv;
  out vec2 texcoord;
  uniform mat4 world, palette[28];
  uniform bool skinned, depthOnly;
  out vec3 p, n, dye;
  void main() {
    mat4 m = world;
    if (skinned) {
      ivec4 i = ivec4(links);
      m = palette[i.x]*weights.x + palette[i.y]*weights.y +
          palette[i.z]*weights.z + palette[i.w]*weights.w;
    }
    p = camera(((m * vec4(position, 1.)).xyz - vec3(0., follow))*units);
    if (depthOnly) {
      gl_Position = vec4(lightPoint(p), 1.);
    } else {
      n = camera(normalize(transpose(inverse(mat3(m))) * normal));
      dye = color.rgb;
      texcoord = uv;
      gl_Position = vec4(p.xy * projection, -0.5*p.z, 1.);
    }
  }`;

const shadows = `
  uniform highp sampler2DShadow depthMap;
  float visible(vec3 point) {
    vec3 q = 0.5 + 0.5*lightPoint(point);
    if (any(lessThan(q, vec3(0.))) || any(greaterThan(q, vec3(1.)))) return 1.;
    q.z -= 0.0007;
    vec2 step0 = vec2(0.0014, 0.0006);
    return 0.25 * (texture(depthMap,q+vec3(step0,0.)) + texture(depthMap,q-vec3(step0,0.)) +
      texture(depthMap,q+vec3(-step0.y, step0.x,0.)) + texture(depthMap,q+vec3(step0.y,-step0.x,0.)));
  }`;

const material = `#version 300 es
  ${common}
  ${shadows}
  in vec3 p, n, dye;
  in vec2 texcoord;
  uniform sampler2D baseMap;
  uniform bool painted;
  uniform vec3 tint;
  uniform vec2 finish;
  uniform bool depthOnly;
  out vec4 result;
  vec3 lamp(vec3 N, vec3 L, vec3 paint) {
    vec3 H = normalize(L+vec3(0., 0., 1.));
    float nl = max(0.,dot(N,L)), nv = max(0.001,N.z);
    float nh = max(0.,dot(N,H));
    float a = max(0.055,finish.x*finish.x);
    float d = 1.+(a*a-1.)*nh*nh;
    float D = a*a/(3.141593*d*d);
    float g = 0.5/max(0.001,nl*length(vec2(nv,a*sqrt(max(0.,1.-nv*nv))))
                          +nv*length(vec2(nl,a*sqrt(max(0.,1.-nl*nl)))));
    vec3 f = mix(vec3(0.04),paint,finish.y);
    f += (1.-f)*pow(1.-H.z,5.);
    return nl*((1.-finish.y)*(1.-f)*paint/3.141593 + f*g*D);
  }
  void main() {
    if (depthOnly) { result = vec4(1.); return; }
    vec3 N = normalize(n);
    vec3 paint = tint*dye;
    if (painted) paint *= texture(baseMap, texcoord).rgb;
    float light = visible(p+N*0.0018);
    vec3 energy = vec3(3.4,2.95,2.5)*lamp(N,key,paint)*light;
    energy += vec3(0.56,0.76,1.04)*lamp(N,normalize(vec3(1.,0.04,0.65)),paint);
    energy += vec3(2.8,2.1,1.47)*lamp(N,normalize(vec3(0.66,0.95,-0.75)),paint);
    vec3 R = reflect(vec3(0.,0.,-1.),N);
    float window = smoothstep(0.84,0.98,abs(R.x-0.18*R.y));
    energy += paint*(0.14+0.07*N.y)*(1.-finish.y);
    energy += mix(vec3(0.04),paint,finish.y)*(0.12+0.38*window+0.1*R.y);
    if (painted) {
      // Warm light skims the coat. Keep a little sky in the shadows.
      float edge = pow(1.-clamp(N.z,0.,1.),3.);
      energy += paint*vec3(.20,.17,.13)*(.86+.3*N.y);
      energy += edge*vec3(.23,.18,.12)*max(0.,dot(N,normalize(vec3(.48,.86,.12))));
    }
    vec3 film = energy*(2.51*energy+0.03)/(energy*(2.43*energy+0.59)+0.14);
    result = vec4(mix(12.92*film, 1.055*pow(film, vec3(1./2.4))-0.055, step(0.0031308,film)), 1.);
  }`;

const screen = `#version 300 es
  out vec2 xy;
  void main() {
    xy = vec2(gl_VertexID == 1 ? 3. : -1., gl_VertexID == 2 ? 3. : -1.);
    gl_Position = vec4(xy,0.,1.);
  }`;

const backdrop = `
  uniform vec3 feet[2];
  out vec4 result;
  float boot(vec2 st, vec3 foot) {
    vec2 d = (st-foot.xz-vec2(0.,0.04))/vec2(0.134,0.19);
    return exp(-1.6*dot(d,d)-max(0.,foot.y-0.07)*15.);
  }
  void main() {
    vec2 uv = xy/projection;
    float edge = smoothstep(0.,1.4,length(uv+vec2(0.13,0.18)));
    vec3 sky = mix(vec3(0.30,0.54,0.55),vec3(0.044,0.133,0.173),edge);
    float z = (-follow.x*turn.z-uv.y)/turn.w;
    vec2 board = mat2(turn.x,turn.y,-turn.y,turn.x)*vec2(uv.x,z);
    board.y += follow.y;
    // Intersect the ray again at the studio floor, below the board
    // surface. Between the two planes the planks show a darker end grain.
    float drop = 0.045*turn.z/turn.w;
    vec2 shift = drop*vec2(turn.y,-turn.x);
    vec2 floorUV = board + shift;
    float plane = 1.-smoothstep(0.65, 2.4, abs(z-drop));
    float ambient = exp(-12.*max(0.,abs(floorUV.x)-0.58));
    sky = mix(sky, sky*vec3(1.,1.02,1.05)*(0.96-0.42*ambient),plane);
    float end = (0.58*sign(board.x)-board.x)/(abs(shift.x) > 0.0001 ? shift.x : 0.0001);
    if (abs(board.x) > 0.58 && end > 0. && end < 1.) {
      float seam = abs(fract((board.y+shift.y*end)/0.27)-0.5);
      float rim = (1.-.55*end) * (1.-.35*smoothstep(.43,.5,seam));
      sky = mix(sky,vec3(.58,.42,.29)*rim,1.-smoothstep(0.75,2.3,abs(z-drop*end)));
    }
    float line = board.y/0.27;
    float tile = floor(line);
    float gap = smoothstep(0.,max(0.05, fwidth(line)),min(fract(line),1.-fract(line)));
    float stud = length(vec2(abs(board.x)-0.53,0.27*(fract(line)-0.5)));
    float grain = cos(130.*board.y+1.6*sin(9.*board.x)+tile*7.);
    float shade = 0.84+0.13*fract(tile*0.73)+0.012*grain;
    shade *= 0.78+0.22*gap;
    shade *= 0.60+0.40*smoothstep(0.007,0.018,stud);
    float plank = 1.-smoothstep(0.575,0.582,abs(board.x));
    shade *= 1.+.11*smoothstep(.566,.58,abs(board.x));
    float floorMask = (1.-smoothstep(0.75,2.3,abs(z)))*plank;
    if (floorMask > 0.) {
      vec3 pos = vec3(uv,turn.z*z-follow.x*turn.w);
      float shadow = visible(pos);
      shade *= (0.72+0.28*shadow)*(1.-0.5*max(boot(board,feet[0]),boot(board,feet[1])));
      sky = mix(sky,vec3(0.84,0.69,0.51)*shade,floorMask);
    }
    result = vec4(sky,1.);
  }`;

function program(gl, vertex, fragment) {
  const id = gl.createProgram();
  for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(shader));
    gl.attachShader(id, shader);
    gl.deleteShader(shader);
  }
  gl.linkProgram(id);
  if (!gl.getProgramParameter(id, gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(id));
  const result = {id};
  for (let i = 0; i < gl.getProgramParameter(id, gl.ACTIVE_UNIFORMS); ++i) {
    const {name} = gl.getActiveUniform(id, i);
    result[name.replace("[0]", "")] = gl.getUniformLocation(id, name);
  }
  return result;
}

// UVs and the embedded images both start at the top. Decode the paint
// into linear light for shading. The backdrop is already display RGB.
function upload(gl, image, format) {
  const map = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D, map);
  gl.texImage2D(gl.TEXTURE_2D, 0, format, gl.RGBA, gl.UNSIGNED_BYTE, image);
  for (const axis of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T])
    gl.texParameteri(gl.TEXTURE_2D, axis, gl.MIRRORED_REPEAT);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
  gl.generateMipmap(gl.TEXTURE_2D);
  return map;
}

function buffers(gl, model) {
  const maps = model.images?.map(image => upload(gl, image, gl.SRGB8_ALPHA8));
  gl.bindVertexArray(null);
  const buffer = target => {
    const id = gl.createBuffer();
    gl.bindBuffer(target, id);
    gl.bufferData(target, model.bytes, gl.STATIC_DRAW);
    return id;
  };
  buffer(gl.ARRAY_BUFFER);
  const indices = buffer(gl.ELEMENT_ARRAY_BUFFER);
  const meshes = model.doc.meshes.map(({primitives: [part]}) => {
    const vao = gl.createVertexArray();
    gl.bindVertexArray(vao);
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, indices);
    const names = ["POSITION", "NORMAL", "COLOR_0", "JOINTS_0", "WEIGHTS_0", "TEXCOORD_0"];
    names.forEach((name, i) => {
      if (!(name in part.attributes)) return;
      const a = model.attribute(part.attributes[name]);
      gl.vertexAttribPointer(i, a.width, a.type, false, a.stride, a.offset);
      gl.enableVertexAttribArray(i);
    });
    const m = model.doc.materials[part.material].pbrMetallicRoughness;
    const map = m.baseColorTexture && maps[model.doc.textures[m.baseColorTexture.index].source];
    return {vao, map, color: m.baseColorFactor.slice(0, 3), rough: m.roughnessFactor, metal: m.metallicFactor,
            ...model.attribute(part.indices)};
  });
  return model.nodes.filter(node => node.mesh !== undefined).map(node => ({node, mesh: meshes[node.mesh]}));
}

function shadowMap(gl, size) {
  const depth = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D, depth);
  gl.texStorage2D(gl.TEXTURE_2D, 1, gl.DEPTH_COMPONENT24, size, size);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_COMPARE_MODE, gl.COMPARE_REF_TO_TEXTURE);
  const fbo = gl.createFramebuffer();
  gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
  gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.TEXTURE_2D, depth, 0);
  gl.drawBuffers([gl.NONE]);
  gl.readBuffer(gl.NONE);
  if (gl.checkFramebufferStatus(gl.FRAMEBUFFER) !== gl.FRAMEBUFFER_COMPLETE) throw Error("No shadow map");
  gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  return {depth, fbo, size};
}

function skeleton(canvas, model, view, activation) {
  const ctx = canvas.getContext("2d");
  const {width: w, height: h} = canvas;
  const {cy, sy, cp, sp, sx, sy0, y, z} = view;
  ctx.clearRect(0, 0, w, h);
  const points = model.bones.map(({world: m}) => {
    const x = m[12], dz = m[14]-z;
    const px = cy*x+sy*dz, py = cp*(m[13]-y)-sp*(cy*dz-sy*x);
    return [w*(1+sx*px)/2, h*(1-sy0*py)/2];
  });
  const active = `hsl(${Math.round(46-39*activation)} 98% 62%)`;
  ctx.lineCap = "round";
  function links(back) {
    for (const j of [2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 25, 26, 27]) {
      const parent = model.bones[j].parent;
      ctx.lineWidth = Math.max(1.6, h/245) * (back ? 2.4 : 1);
      ctx.strokeStyle = back ? "#0a1922dc" : j >= 14 && j <= 16 ? active : "#e4faff";
      ctx.beginPath();
      ctx.moveTo(...points[parent]);
      ctx.lineTo(...points[j]);
      ctx.stroke();
    }
  }
  links(true);
  links(false);
  points.forEach(([x, y], i) => {
    if (i === 1 || i === 3 || (i >= 17 && i < 25)) return;
    ctx.beginPath();
    ctx.arc(x, y, Math.max(3, h/105), 0, Math.PI*2);
    ctx.strokeStyle = "#0b2932";
    ctx.fillStyle = i >= 14 && i <= 16 ? active : "#defaff";
    ctx.fill();
    ctx.stroke();
  });
}

export function stage(canvas, overlay, models, floor, landscape) {
  const gl = canvas.getContext("webgl2", {alpha: false, antialias: true});
  if (!gl) throw Error("WebGL 2 unavailable");
  const skin = program(gl, surface, material);
  const shadow = program(gl, surface, "#version 300 es\nprecision highp float; void main() {}");
  const ground = program(gl, screen, `#version 300 es
    ${common}
    ${shadows}
    in vec2 xy;
    ${floor}`);
  const items = new Map(models.map(m => [m, buffers(gl, m)]));
  const sky = landscape && upload(gl, landscape, gl.RGBA8);
  const map = shadowMap(gl, 768);
  gl.vertexAttrib4f(2, 1, 1, 1, 1);
  gl.enable(gl.CULL_FACE);
  gl.enable(gl.DEPTH_TEST);

  return function draw(model, {yaw, pitch, width, height, y, z, feet, units = 1}) {
    const {clientWidth, clientHeight} = canvas;
    if (!clientWidth || !clientHeight) return;
    const pixel = Math.min(window.devicePixelRatio || 1, 2, 1152/Math.max(clientWidth, clientHeight));
    const w = Math.round(clientWidth * pixel), h = Math.round(clientHeight * pixel);
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = overlay.width = w;
      canvas.height = overlay.height = h;
    }
    const sy0 = 2/Math.max(height, width*h/w);
    const sx = sy0*h/w;
    const cy = Math.cos(yaw), sy = Math.sin(yaw), cp = Math.cos(pitch), sp = Math.sin(pitch);
    function setup(p) {
      gl.useProgram(p.id);
      gl.uniform4f(p.turn, cy, sy, cp, sp);
      gl.uniform2f(p.follow, y, z);
      if (p.units) gl.uniform1f(p.units, units);
      if (p.projection) gl.uniform2f(p.projection, sx, sy0);
    }
    function meshes(p) {
      setup(p);
      gl.uniform1i(p.depthOnly, p === shadow);
      if (p === skin) gl.uniform1i(p.baseMap, 1);
      gl.uniformMatrix4fv(p.palette, false, model.palette);
      for (const {mesh, node} of items.get(model)) {
        gl.bindVertexArray(mesh.vao);
        gl.uniformMatrix4fv(p.world, false, node.world);
        gl.uniform1i(p.skinned, node.skin !== undefined);
        if (p === skin) {
          gl.uniform1i(p.painted, !!mesh.map);
          if (mesh.map) gl.bindTexture(gl.TEXTURE_2D, mesh.map);
          gl.uniform3fv(p.tint, mesh.color);
          gl.uniform2f(p.finish, mesh.rough, mesh.metal);
        }
        gl.drawElements(gl.TRIANGLES, mesh.count, mesh.type, mesh.offset);
      }
    }
    gl.bindFramebuffer(gl.FRAMEBUFFER, map.fbo);
    gl.viewport(0, 0, map.size, map.size);
    gl.clear(gl.DEPTH_BUFFER_BIT);
    gl.enable(gl.POLYGON_OFFSET_FILL);
    gl.polygonOffset(1.5, 2);
    meshes(shadow);
    gl.disable(gl.POLYGON_OFFSET_FILL);

    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.viewport(0, 0, w, h);
    gl.clear(gl.DEPTH_BUFFER_BIT);
    gl.disable(gl.DEPTH_TEST);
    gl.bindVertexArray(null);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindTexture(gl.TEXTURE_2D, map.depth);
    gl.activeTexture(gl.TEXTURE1);
    setup(ground);
    if (sky) {
      gl.uniform1i(ground.landscape, 1);
      gl.bindTexture(gl.TEXTURE_2D, sky);
    }
    gl.uniform3fv(ground.feet, feet);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    gl.enable(gl.DEPTH_TEST);
    meshes(skin);
    return {cy, sy, cp, sp, sx: sx*units, sy0: sy0*units, y, z};
  };
}

export function viewport(canvas, overlay, models) {
  const render = stage(canvas, overlay, models, backdrop);
  return function draw({model, activation}, {yaw, pitch, rig}) {
    const tall = model === models[1];
    const y = tall ? 0.695 : 0.616;
    const z = model.bones[0].world[14];
    const {clientWidth: w, clientHeight: h} = canvas;
    // Keep ears and feet clear of the floating controls on narrow stages.
    const height = (tall ? 1.77 : 1.60) * (w < 335 ? 1.17 : w/h < 1.28 ? 1.09 : 1);
    const left = model.bones[7].world, right = model.bones[10].world;
    const feet = [left[12], left[13], left[14], right[12], right[13], right[14]];
    const view = render(model, {yaw, pitch, width: 1.73, height, y, z, feet});
    overlay.hidden = !rig;
    if (rig && view) skeleton(overlay, model, view, activation);
  };
}
