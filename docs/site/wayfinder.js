"use strict";

// A viewer for Wayfinder's three rigid meshes. The download is the only
// model source. No duplicate geometry, textures or material presets.
(() => {
  const panel = document.querySelector("#shield");
  const canvas = panel.querySelector("canvas");
  const poster = panel.querySelector("img");
  const help = panel.querySelector("#shield-help");
  const buttons = panel.querySelectorAll("[data-team]");
  const light = panel.querySelector("#shield-light");
  const channel = panel.querySelector("select");
  let team = "Tide";
  let yaw = -0.3;
  let pitch = -0.12;
  let draw;
  let drag;

  const vertex = `#version 300 es
    layout(location=0) in vec3 position;
    layout(location=1) in vec3 normal;
    layout(location=2) in vec2 uv;
    layout(location=3) in vec4 tangent;
    uniform vec4 rotation;
    uniform vec2 angle;
    uniform vec2 scale;
    out vec3 n;
    out vec4 t;
    out vec2 texcoord;
    vec3 rotate(vec3 v) {
      v += 2. * cross(rotation.xyz, cross(rotation.xyz, v) + rotation.w * v);
      vec2 c = cos(angle), s = sin(angle);
      v.xz = mat2(c.x, -s.x, s.x, c.x) * v.xz;
      v.yz = mat2(c.y, s.y, -s.y, c.y) * v.yz;
      return v;
    }
    void main() {
      n = rotate(normal);
      t = vec4(rotate(tangent.xyz), tangent.w);
      texcoord = uv;
      vec3 p = rotate(position);
      gl_Position = vec4(p.xy * scale, -p.z, 1.);
    }`;

  const fragment = `#version 300 es
    precision highp float;
    in vec3 n;
    in vec4 t;
    in vec2 texcoord;
    uniform vec3 tint;
    uniform vec2 factors;
    uniform sampler2D paint;
    uniform sampler2D packedMap;
    uniform sampler2D bump;
    uniform bool mapped;
    uniform int channel;
    uniform float lamp;
    out vec4 color;
    const vec3 V = vec3(0., 0., 1.);
    vec3 fresnel(vec3 f0, float cosine) {
      return f0 + (1. - f0) * pow(clamp(1. - cosine, 0., 1.), 5.);
    }
    vec3 shade(vec3 N, vec3 L, vec3 albedo, float roughness, float metal) {
      vec3 H = normalize(V + L);
      float nl = max(0., dot(N, L)), nv = max(.001, N.z);
      float nh = max(0., dot(N, H));
      float a = max(.045, roughness * roughness);
      float d = nh * nh * (a*a - 1.) + 1.;
      float D = a*a / (3.14159265*d*d);
      float g = .5 / max(.001, nl * length(vec2(nv, a*sqrt(max(0.,1.-nv*nv))))
                            + nv * length(vec2(nl, a*sqrt(max(0.,1.-nl*nl)))));
      vec3 F = fresnel(mix(vec3(.04), albedo, metal), H.z);
      return nl * ((1. - F) * (1. - metal) * albedo / 3.14159265 + D*g*F);
    }
    vec3 srgb(vec3 x) {
      return mix(12.92*x, 1.055*pow(max(x, vec3(0.)), vec3(1./2.4))-.055, step(.0031308, x));
    }
    void main() {
      vec3 base = tint * texture(paint, texcoord).rgb;
      vec2 rm = factors * texture(packedMap, texcoord).gb;
      vec3 raw = mapped ? texture(bump, texcoord).rgb : vec3(.5, .5, 1.);
      if (channel != 0) {
        vec3 data = channel == 1 ? srgb(base) : channel == 2 ? vec3(rm.x)
                  : channel == 3 ? vec3(rm.y) : raw;
        color = vec4(data, 1.);
        return;
      }
      vec3 N = normalize(n);
      if (mapped) {
        vec3 T = normalize(t.xyz - N * dot(t.xyz, N));
        N = normalize(mat3(T, t.w * cross(N, T), N) * (raw * 2. - 1.));
      }
      vec3 key = normalize(vec3(sin(lamp), .72, cos(lamp)));
      vec3 fill = normalize(vec3(.8, -.3, .9));
      vec3 rim = normalize(vec3(.6, 1., -.4));
      vec3 lit = vec3(4., 3.65, 3.3) * shade(N, key, base, rm.x, rm.y)
               + vec3(.65, .88, 1.15) * shade(N, fill, base, rm.x, rm.y)
               + vec3(2., 2.3, 3.) * shade(N, rim, base, rm.x, rm.y);
      // A soft studio environment keeps brass readable away from highlights.
      vec3 R = reflect(-V, N);
      float window = smoothstep(.72, .98, abs(R.x - .21*R.y));
      vec3 F = fresnel(mix(vec3(.04), base, rm.y), N.z);
      lit += .18 * base * (1. - rm.y) + F * (.19 + .18*R.y + .64*window);
      vec3 film = lit * (2.51 * lit + .03) / (lit * (2.43 * lit + .59) + .14);
      color = vec4(srgb(film), 1.);
    }`;

  function program(gl) {
    const shader = gl.createProgram();
    for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
      const part = gl.createShader(type);
      gl.shaderSource(part, source);
      gl.compileShader(part);
      if (!gl.getShaderParameter(part, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(part));
      gl.attachShader(shader, part);
      gl.deleteShader(part);
    }
    gl.linkProgram(shader);
    if (!gl.getProgramParameter(shader, gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(shader));
    gl.useProgram(shader);
    return name => gl.getUniformLocation(shader, name);
  }

  async function scene(gl, bytes, signal) {
    const header = new DataView(bytes);
    if (header.getUint32(0, true) !== 0x46546c67 || header.getUint32(4, true) !== 2)
      throw Error("Expected Wayfinder GLB");
    const length = header.getUint32(12, true);
    const model = JSON.parse(new TextDecoder().decode(new Uint8Array(bytes, 20, length)));
    const binary = 28 + length;
    const uniform = program(gl);

    // Embedded PNGs use glTF's top-left image origin. Only the two paints
    // and leather base color use the sRGB transfer function.
    const srgb = new Set(model.materials.flatMap(({pbrMetallicRoughness: p}) =>
      p.baseColorTexture ? [model.textures[p.baseColorTexture.index].source] : []));
    const textures = await Promise.all(model.images.map(async (image, i) => {
      const view = model.bufferViews[image.bufferView];
      const data = new Uint8Array(bytes, binary + (view.byteOffset || 0), view.byteLength);
      const bitmap = await createImageBitmap(new Blob([data], {type: image.mimeType}),
        {colorSpaceConversion: "none", premultiplyAlpha: "none"});
      if (signal.aborted) return bitmap.close();
      const texture = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, texture);
      gl.texImage2D(gl.TEXTURE_2D, 0, srgb.has(i) ? gl.SRGB8_ALPHA8 : gl.RGBA8,
        gl.RGBA, gl.UNSIGNED_BYTE, bitmap);
      bitmap.close();
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
      gl.generateMipmap(gl.TEXTURE_2D);
      return texture;
    }));
    if (signal.aborted) return;
    const white = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, white);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE,
      new Uint8Array([255, 255, 255, 255]));
    function sampler(index, slot) {
      gl.activeTexture(gl.TEXTURE0 + index);
      gl.bindTexture(gl.TEXTURE_2D, slot ? textures[model.textures[slot.index].source] : white);
    }
    for (const [i, name] of ["paint", "packedMap", "bump"].entries()) gl.uniform1i(uniform(name), i);

    const buffers = new Map();
    function attribute(target, index, location) {
      const a = model.accessors[index];
      const view = model.bufferViews[a.bufferView];
      if (!buffers.has(view)) {
        const buffer = gl.createBuffer();
        gl.bindBuffer(target, buffer);
        gl.bufferData(target, new Uint8Array(bytes, binary + (view.byteOffset || 0), view.byteLength), gl.STATIC_DRAW);
        buffers.set(view, buffer);
      } else gl.bindBuffer(target, buffers.get(view));
      if (target === gl.ARRAY_BUFFER) {
        gl.enableVertexAttribArray(location);
        gl.vertexAttribPointer(location, Number(a.type.slice(-1)), a.componentType, false,
          view.byteStride || 0, a.byteOffset || 0);
      }
      return a;
    }
    const parts = model.nodes.filter(node => node.mesh != null).map(node => {
      const [primitive] = model.meshes[node.mesh].primitives;
      const vao = gl.createVertexArray();
      gl.bindVertexArray(vao);
      for (const [i, key] of ["POSITION", "NORMAL", "TEXCOORD_0", "TANGENT"].entries()) {
        if (key in primitive.attributes) attribute(gl.ARRAY_BUFFER, primitive.attributes[key], i);
      }
      const indices = attribute(gl.ELEMENT_ARRAY_BUFFER, primitive.indices);
      return {vao, indices, primitive, rotation: node.rotation};
    });
    const variants = model.extensions.KHR_materials_variants.variants;
    gl.enable(gl.DEPTH_TEST);
    gl.enable(gl.CULL_FACE);
    return () => {
      const dpr = Math.min(devicePixelRatio, 2);
      const width = Math.max(1, Math.round(canvas.clientWidth*dpr));
      const height = Math.max(1, Math.round(canvas.clientHeight*dpr));
      if (width !== canvas.width || height !== canvas.height) {
        canvas.width = width;
        canvas.height = height;
        gl.viewport(0, 0, width, height);
      }
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      const size = 1.63*Math.min(width, height);
      gl.uniform2f(uniform("scale"), size/width, size/height);
      gl.uniform2f(uniform("angle"), yaw, pitch);
      gl.uniform1f(uniform("lamp"), Number(light.value)*Math.PI/180);
      gl.uniform1i(uniform("channel"), Number(channel.value));
      const variant = variants.findIndex(v => v.name === team);
      for (const {vao, indices, primitive, rotation} of parts) {
        const mapping = primitive.extensions?.KHR_materials_variants?.mappings.find(m => m.variants.includes(variant));
        const surface = model.materials[mapping?.material ?? primitive.material];
        const p = surface.pbrMetallicRoughness;
        gl.bindVertexArray(vao);
        gl.uniform4fv(uniform("rotation"), rotation);
        gl.uniform3fv(uniform("tint"), p.baseColorFactor.slice(0, 3));
        gl.uniform2f(uniform("factors"), p.roughnessFactor, p.metallicFactor);
        gl.uniform1i(uniform("mapped"), !!surface.normalTexture);
        sampler(0, p.baseColorTexture);
        sampler(1, p.metallicRoughnessTexture);
        sampler(2, surface.normalTexture);
        gl.drawElements(gl.TRIANGLES, indices.count, indices.componentType, indices.byteOffset || 0);
      }
    };
  }

  function showStill() {
    draw = null;
    panel.classList.remove("live");
    poster.src = "wayfinder/godot-" + team + ".png";
    poster.alt = team + " shield with a raised brass compass rose";
    poster.hidden = false;
    canvas.hidden = true;
    help.textContent = "Godot still";
  }
  let frame = 0;
  function update() {
    if (!draw || frame) return;
    frame = requestAnimationFrame(() => {
      frame = 0;
      if (draw) draw();
    });
  }
  function changeSurface() {
    light.disabled = channel.value !== "0";
    canvas.setAttribute("aria-label", team + " shield, " + channel.selectedOptions[0].textContent);
    update();
  }
  for (const button of buttons) button.addEventListener("click", () => {
    team = button.dataset.team;
    for (const other of buttons) other.setAttribute("aria-pressed", other === button);
    if (!draw) showStill();
    else changeSurface();
  });
  channel.addEventListener("change", changeSurface);
  light.addEventListener("input", update);
  function reset() {
    yaw = -0.3;
    pitch = -0.12;
    light.value = light.defaultValue;
    channel.value = "0";
    changeSurface();
  }
  panel.querySelector("#shield-reset").addEventListener("click", reset);
  function rotate(x, y) {
    yaw += x;
    pitch = Math.max(-1.45, Math.min(1.45, pitch + y));
    update();
  }
  canvas.addEventListener("keydown", event => {
    const delta = {ArrowRight: [1, 0], ArrowLeft: [-1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1]}[event.key];
    if (delta) rotate(delta[0]*Math.PI/12, delta[1]*Math.PI/12);
    else if (event.key === "Home") reset();
    else return;
    event.preventDefault();
  });
  canvas.addEventListener("pointerdown", event => {
    if (event.button !== 0 || !event.isPrimary) return;
    canvas.setPointerCapture(event.pointerId);
    drag = event;
  });
  canvas.addEventListener("pointermove", event => {
    if (!drag || drag.pointerId !== event.pointerId) return;
    const rate = 2*Math.PI / Math.min(canvas.clientWidth, canvas.clientHeight);
    rotate((event.clientX - drag.clientX)*rate, (event.clientY - drag.clientY)*rate);
    drag = event;
  });
  canvas.addEventListener("lostpointercapture", () => { drag = null; });
  panel.querySelector(".shield-settings").hidden = false;
  if (!window.ResizeObserver || !window.IntersectionObserver) return showStill();
  let pending;
  canvas.addEventListener("webglcontextlost", event => {
    event.preventDefault();
    // A stale fetch or image decode must never replace a restored context.
    pending?.abort();
    showStill();
  });
  canvas.addEventListener("webglcontextrestored", load);
  const resize = new ResizeObserver(update);
  async function load() {
    const gl = canvas.getContext("webgl2", {antialias: true, alpha: true});
    if (!gl) return showStill();
    pending = new AbortController();
    const {signal} = pending;
    try {
      const response = await fetch(panel.querySelector("#shield-download").href, {signal});
      if (!response.ok) throw Error(response.statusText);
      const bytes = await response.arrayBuffer();
      if (signal.aborted) return;
      const render = await scene(gl, bytes, signal);
      if (signal.aborted || gl.isContextLost()) return;
      draw = render;
      panel.classList.add("live");
      canvas.hidden = false;
      poster.hidden = true;
      help.textContent = "Drag or use arrow keys";
      changeSurface();
      resize.observe(canvas);
      render();
      if (gl.getError() !== gl.NO_ERROR) throw Error("Unable to draw the shield");
    } catch (error) {
      if (signal.aborted) return;
      console.warn("Using the Godot stills for Wayfinder.", error);
      showStill();
    }
  }
  const lazy = new IntersectionObserver(entries => {
    if (!entries.some(entry => entry.isIntersecting)) return;
    lazy.disconnect();
    load();
  }, {rootMargin: "150px"});
  lazy.observe(panel);
})();
