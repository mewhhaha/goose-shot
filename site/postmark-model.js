// This is a reader for the two GLBs in the downloadable replay, not a
// general archive or glTF importer. Never make a separate display mesh.
const decoder = new TextDecoder();

async function asset(url) {
  const response = await fetch(new URL(url, import.meta.url));
  if (!response.ok) throw Error("Missing Postmark asset");
  return response.arrayBuffer();
}

// scripts/godot_zip.py writes ordinary local headers with sizes, no
// encryption or data descriptors. Inflate just the requested character.
async function modelFile(archive, name) {
  const view = new DataView(archive);
  let offset = 0;
  while (offset + 30 <= view.byteLength && view.getUint32(offset, true) === 0x04034b50) {
    const size = view.getUint32(offset + 18, true);
    const length = view.getUint16(offset + 26, true);
    const start = offset + 30 + length + view.getUint16(offset + 28, true);
    const filename = decoder.decode(new Uint8Array(archive, offset + 30, length));
    if (filename === name) {
      const expected = view.getUint32(offset + 22, true);
      if (view.getUint16(offset + 8, true) !== 8 || expected > 8 * 1024 * 1024) throw Error("Unexpected ZIP");
      const data = new Blob([new Uint8Array(archive, start, size)]);
      const stream = data.stream().pipeThrough(new DecompressionStream("deflate-raw"));
      const glb = await new Response(stream).arrayBuffer();
      if (glb.byteLength !== expected) throw Error("Incomplete Postmark model");
      return glb;
    }
    offset = start + size;
  }
  throw Error("Missing Postmark model");
}

function matrix(out, {translation: p, rotation: q, scale: s}) {
  const [x, y, z, w] = q;
  out[0] = (1-2*(y*y+z*z))*s[0];
  out[1] = 2*(x*y+z*w)*s[0];
  out[2] = 2*(x*z-y*w)*s[0];
  out[4] = 2*(x*y-z*w)*s[1];
  out[5] = (1-2*(x*x+z*z))*s[1];
  out[6] = 2*(y*z+x*w)*s[1];
  out[8] = 2*(x*z+y*w)*s[2];
  out[9] = 2*(y*z-x*w)*s[2];
  out[10] = (1-2*(x*x+y*y))*s[2];
  out[12] = p[0];
  out[13] = p[1];
  out[14] = p[2];
  out[15] = 1;
}

// Column-major transforms, including nonuniform scales on the eyes and lips.
function multiply(out, a, b) {
  for (let k = 0; k < 16; k += 4) {
    for (let i = 0; i < 4; ++i) {
      out[k+i] = a[i]*b[k] + a[i+4]*b[k+1] + a[i+8]*b[k+2] + a[i+12]*b[k+3];
    }
  }
}

function character(buffer) {
  const header = new DataView(buffer);
  if (header.getUint32(0, true) !== 0x46546c67 || header.getUint32(4, true) !== 2 ||
      header.getUint32(8, true) !== buffer.byteLength) throw Error("Invalid GLB");
  const size = header.getUint32(12, true);
  const doc = JSON.parse(decoder.decode(new Uint8Array(buffer, 20, size)));
  const bytes = new Uint8Array(buffer, 28 + size);
  const nodes = doc.nodes.map(node => ({
    ...node, translation: node.translation || [0, 0, 0],
    rotation: node.rotation || [0, 0, 0, 1], scale: node.scale || [1, 1, 1],
    local: new Float32Array(16), world: new Float32Array(16), parent: -1,
  }));
  nodes.forEach((node, id) => {
    for (const child of node.children || []) {
      if (child <= id) throw Error("Expected parent-first joints");
      nodes[child].parent = id;
    }
  });
  const skin = doc.skins[0];
  if (skin.joints.length !== 28 || nodes[3].name !== "Jaw" || nodes[16].name !== "Paw" ||
      !skin.joints.every((id, i) => nodes[id].name === "Skin_0_" + nodes[i].name)) {
    throw Error("The browser solver and model use different joints");
  }
  function attribute(index) {
    const a = doc.accessors[index];
    const view = doc.bufferViews[a.bufferView];
    const width = {SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4, MAT4: 16}[a.type];
    return {width, count: a.count, type: a.componentType, stride: view.byteStride || 0,
            offset: (view.byteOffset || 0) + (a.byteOffset || 0)};
  }
  function floats(index) {
    const a = attribute(index);
    if (a.type !== 5126 || (a.stride && a.stride !== a.width * 4)) throw Error("Unexpected track");
    return new Float32Array(buffer, bytes.byteOffset + a.offset, a.width * a.count);
  }
  const bones = skin.joints.map((_, i) => nodes[i]);
  const inverse = floats(skin.inverseBindMatrices);
  const palette = new Float32Array(inverse.length);
  const joints = bones.map((node, i) => ({
    node, bind: inverse.subarray(i*16, i*16+16), slot: palette.subarray(i*16, i*16+16),
  }));

  // Goose calculates the twenty-seven driven joints at the exact seek.
  // Read only the jaw, visemes, blink and other expression keys from GLB.
  const clip = doc.animations[0];
  const tracks = [], driven = [];
  for (const {target, sampler} of clip.channels) {
    const node = nodes[target.node];
    if (node.name.startsWith("Skin_0_")) continue;
    const values = floats(clip.samplers[sampler].output);
    const dest = node[target.path];
    if (values.length !== 181 * dest.length) throw Error("Unexpected Postmark key count");
    if (node.name !== "Jaw" && target.node < bones.length) {
      // The socket hierarchy and its skin share the same animation data.
      const partner = clip.channels.find(c => c.target.node === skin.joints[target.node] &&
                                              c.target.path === target.path);
      if (!partner || clip.samplers[partner.sampler].output !== clip.samplers[sampler].output)
        throw Error("Expected shared Postmark key data");
      driven.push({offset: values.byteOffset - bytes.byteOffset, dest});
      continue;
    }
    tracks.push({values, dest});
  }

  function update(seconds) {
    const frame = Math.min(180, Math.max(0, seconds * 60));
    const key = Math.min(179, Math.floor(frame));
    const blend = frame - key;
    for (const {values, dest} of tracks) {
      const n = dest.length;
      const i = key * n;
      let sign = 1;
      if (n === 4) {
        let dot = 0;
        for (let j = 0; j < n; ++j) dot += values[i+j]*values[i+n+j];
        if (dot < 0) sign = -1;
      }
      for (let j = 0; j < n; ++j) dest[j] = (1-blend)*values[i+j] + sign*blend*values[i+n+j];
      if (n === 4) {
        const length = Math.hypot(...dest);
        for (let j = 0; j < n; ++j) dest[j] /= length;
      }
    }
    for (const node of nodes) {
      if (node.name.startsWith("Skin_0_")) continue;
      matrix(node.local, node);
      if (node.parent < 0) node.world.set(node.local);
      else multiply(node.world, nodes[node.parent].world, node.local);
    }
    for (const {node, slot, bind} of joints) multiply(slot, node.world, bind);
  }
  // Keep the original dialogue, skin weights, geometry and static bind
  // transforms. Write the new keys to a separate buffer for this download.
  function bake(params, pose) {
    const data = bytes.slice();
    const outputs = driven.map(({offset, dest}) => ({
      keys: new Float32Array(data.buffer, offset, 181 * dest.length), dest,
    }));
    for (let frame = 0; frame <= 180; ++frame) {
      pose(frame / 60, params);
      for (const {keys, dest} of outputs) {
        const k = frame * dest.length;
        if (dest.length === 4 && k && dest.reduce((s, v, j) => s + v * keys[k-4+j], 0) < 0) {
          for (let j = 0; j < 4; ++j) keys[k+j] = -dest[j];
        } else {
          keys.set(dest, k);
        }
      }
    }
    // Read the unposed node defaults, since the renderer updates each local.
    const json = JSON.parse(decoder.decode(new Uint8Array(buffer, 20, size)));
    const clip = json.animations[0];
    clip.name = "Postmark";
    clip.extras = {gooseShot: {film: "rig/postmark", ...params}};
    const chunk = new TextEncoder().encode(JSON.stringify(json));
    const length = (chunk.length + 3) & ~3;
    const file = new Uint8Array(28 + length + data.length);
    const view = new DataView(file.buffer);
    file.set(new Uint8Array(buffer, 0, 20));
    view.setUint32(8, file.length, true);
    view.setUint32(12, length, true);
    file.set(chunk, 20);
    file.fill(0x20, 20 + chunk.length, 20 + length);
    file.set(new Uint8Array(buffer, 20 + size, 8), 20 + length);
    file.set(data, 28 + length);
    return file;
  }
  return {bytes, doc, nodes, bones, palette, attribute, update, bake};
}

export async function loadRig() {
  const [archive, wasm] = await Promise.all([
    asset("../gallery/postmark-godot.zip"), asset("./postmark.wasm"),
  ]);
  const files = await Promise.all(["compact.glb", "tall.glb"].map(name => modelFile(archive, name)));
  return bindRig(files, wasm);
}

export async function bindRig(files, wasm) {
  const models = files.map(character);
  let model;
  const reading = {};
  const env = {
    bone(id, tx, ty, tz, x, y, z, w) {
      const bone = model.bones[id];
      const p = bone.translation, q = bone.rotation;
      p[0] = tx; p[1] = ty; p[2] = tz;
      q[0] = x; q[1] = y; q[2] = z; q[3] = w;
    },
    effort(shoulder, elbow, activation, clearance) {
      Object.assign(reading, {shoulder, elbow, activation, clearance});
    },
  };
  const quiet = () => {};
  const failed = () => { throw Error("Pose solver stopped"); };
  const goose = {write: quiet, newline: quiet, print_i64: quiet, print_u64: quiet,
    print_f64: quiet, print_f32: quiet, print_bool: quiet, abort: failed, exit: failed};
  const {instance} = await WebAssembly.instantiate(wasm, {goose, env});
  instance.exports._start();

  function solve(t, {tall, strength, brace, load, impact, hit_time}) {
    model = models[tall];
    const tone = instance.exports.pose(t, tall, strength, brace, load, impact, hit_time);
    if (!(tone >= 0)) throw Error("Invalid pose");
    return tone;
  }
  function seek(t, params) {
    const tone = solve(t, params);
    model.update(t);
    const height = model.bones[16].world[13] - model.bones[1].world[13];
    return {model, height, tone, ...reading};
  }
  return {models, seek, bake: params => models[params.tall].bake(params, solve)};
}
