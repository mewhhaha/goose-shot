import {asset, character, modelFile, startSolver} from "./postmark-model.js?v=5";

export const animals = ["dog", "cat", "horse"];
export const feet = ["ForeL", "ForeR", "HindL", "HindR"];
export const defaults = {animal: 0, gait: 3, lead_left: 0, strength: 1, brace: .4, impact: 0, hit_time: 1.5};
export const last = 240;
export const fps = 60;

// All three species use the same local joint order. Only the horse
// has a moving forelock and three groups of locks along the crest.
const format = {
  film: "rig/footfall", title: "Footfall", last, joints: 25, startPosed: true,
  markers: {0: "Pelvis", 4: "Head", 12: "ForeL", 16: "ForeR", 20: "HindL", 24: "HindR"},
  sockets: ["EarL", "EarR"],
};

export async function loadRig() {
  const [archive, wasm] = await Promise.all([
    asset("../gallery/footfall-godot.zip?v=23"), asset("./footfall.wasm?v=23"),
  ]);
  const files = await Promise.all(animals.map(name => modelFile(archive, name + ".glb")));
  const rig = await bindRig(files, wasm);
  // Only the browser needs bitmaps. Keep the writer and solver usable
  // offline with the original PNG bytes, even in a headless process.
  const bitmap = (bytes, type) => createImageBitmap(new Blob([bytes], {type}), {colorSpaceConversion:"none"});
  rig.landscape = await bitmap(await modelFile(archive, "meadow.jpg"), "image/jpeg");
  await Promise.all(rig.models.map(async model => {
    model.images = await Promise.all(model.doc.images.map(image =>
      bitmap(model.view(image.bufferView), image.mimeType)));
  }));
  return rig;
}

export async function bindRig(files, wasm) {
  const models = files.map((file, i) => character(file, i === 2 ?
    {...format, sockets: [...format.sockets, "Forelock", "ManePoll", "Mane", "ManeWithers"]} : format));
  // A foot's inverse bind maps the flat trail (y=0) into its local
  // coordinates. This works even when the opening key is airborne.
  for (const model of models) {
    const inverse = model.accessor(model.doc.skins[0].inverseBindMatrices);
    model.soles = [12, 16, 20, 24].map(i => inverse[16*i + 13]);
  }
  let model, reading;
  const pose = await startSolver(wasm, {
    bone(id, tx, ty, tz, x, y, z, w) {
      const {translation: p, rotation: q} = model.bones[id];
      p[0] = tx; p[1] = ty; p[2] = tz;
      q[0] = x; q[1] = y; q[2] = z; q[3] = w;
    },
    socket(id, x, y, z, w) {
      const q = model.sockets[id].rotation;
      q[0] = x; q[1] = y; q[2] = z; q[3] = w;
    },
    contact(id, planted, load, x, y, z, residual) {
      if (reading) reading.contacts[id] = {planted, load, x, y, z, residual};
    },
    effort(travel, speed, cycle, angle, mass, capacity, impulse, limited) {
      if (reading) Object.assign(reading, {travel, speed, cycle, angle, mass, capacity, impulse, limited});
    },
  });
  function solve(time, {animal, gait, lead_left, strength, brace, impact, hit_time}) {
    model = models[animal];
    const activation = pose(time, animal, gait, lead_left, strength, brace, impact, hit_time);
    if (!(activation >= 0)) throw Error("Invalid pose");
    return activation;
  }
  function sample(time, params) {
    reading = {contacts: []};
    reading.activation = solve(time, params);
    const result = reading;
    reading = null;
    return result;
  }
  function seek(time, params) {
    const data = sample(time, params);
    model.update(time);
    return {model, ...data};
  }
  function bake(params, substeps = 1) {
    return models[params.animal].bake(params, solve, substeps);
  }
  async function download(params, substeps, progress) {
    const steps = models[params.animal].baking({...params}, solve, substeps);
    for (let result = steps.next(); ; result = steps.next()) {
      if (result.done) return result.value;
      await progress(result.value);
    }
  }
  return {models, sample, seek, bake, download};
}

export function clipName({animal, gait, lead_left}) {
  const take = ["walk-trot", "walk", "trot", lead_left ? "gallop-left" : "gallop-right"];
  return animals[animal] + "-" + take[gait];
}

export function command(params, substeps = 1) {
  const flags = Object.keys(defaults).map(key => "--set " + key + "=" + params[key]);
  const rate = substeps === 1 ? "" : " --animation-substeps " + substeps;
  return "./goose-shot rig/footfall " + flags.join(" ") + " --set stage=0" + rate +
         " --export-animation build/" + clipName(params) + ".glb";
}

// Return independent readings, including the final key of the export.
// A hold is the solver's support flag. Load is a timing weight, not force.
export function samples(rig, params) {
  return Array.from({length: last+1}, (_, i) => rig.sample(i / fps, params));
}

export function csv(rows) {
  const footFields = ["planted", "weight", "x_m", "y_m", "z_m", "target_error_m"];
  const header = ["key", "seconds", "travel_m", "speed_m_s", "cycle", "angle_rad",
    "mass_kg", "capacity_Nm", "impulse_Ns", "limited", "activation",
    ...feet.flatMap(name => footFields.map(field => name + "_" + field))];
  const lines = rows.map((r, i) => [
    i, i/fps, r.travel, r.speed, r.cycle, r.angle, r.mass, r.capacity, r.impulse, r.limited, r.activation,
    ...r.contacts.flatMap(f => [f.planted, f.load, f.x, f.y, f.z, f.residual]),
  ].join(","));
  return [header.join(","), ...lines, ""].join("\r\n");
}
