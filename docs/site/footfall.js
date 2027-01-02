import {clipName, command, csv, defaults, fps, last, loadRig, samples} from "./footfall-model.js?v=19";
import {chart, comparison, contactState, fields as labels, references} from "./footfall-study.js?v=19";
import {annotate, measure} from "./footfall-marks.js?v=18";
import {viewport} from "./footfall-view.js?v=18";

const el = id => document.getElementById(id);
const surface = el("surface");
const slider = el("frame");
const fields = [...document.querySelectorAll("#settings input")];
const names = ["Dog","Cat","Horse"];
const start = {yaw: Math.PI/2 - .23, pitch: .155};
const view = {...start, rig: false};
const poses = [
  {animal: 0, key: 13, focus: "foot", id: "#dog-paw"},
  {animal: 1, key: 11, focus: "foot", id: "#cat-paw"},
  {animal: 1, key: 9, id: "#cat-stride"},
];
const settings = {...defaults};
const takes = {
  free: {strength: 1, brace: .4, impact: 0, hit_time: 1.5},
  yield: {strength: .5, brace: .15, impact: .8, hit_time: 1.5},
  brace: {strength: 1.6, brace: .85, impact: .8, hit_time: 1.5},
};
let rig, draw, reports, pointer, copied, tick, matched;
let frame = 8, chartStart = 0, looping = false, saving = false;
const substeps = () => el("dense").checked ? 8 : 1;
const gallop = () => settings.gait === 3;
const study = () => reports[settings.animal];
const end = () => looping ? study().period_frames : last;
const reach = () => [8, 9, 11][settings.animal];

function press(group, value) {
  for (const button of document.querySelectorAll("[data-" + group + "]"))
    button.setAttribute("aria-pressed", button.dataset[group] === String(value));
}
function fraction(input) {
  input.style.setProperty("--fraction", 100*(+input.value-input.min)/(input.max-input.min) + "%");
}

function render() {
  if (!draw) return;
  const time = frame / fps;
  const state = rig.seek(time, settings);
  const projection = draw(state, view, settings.gait);
  if (matched && projection) dimension(state.model, projection);
  slider.value = Math.round(frame);
  fraction(slider);
  el("key").textContent = "f"+slider.value;
  el("time").textContent = time.toFixed(2)+" s";
  el("prev").disabled = frame <= 0;
  el("next").disabled = frame >= end();
  // A stride boundary can be either end of the plot. Keep the active
  // stride while the user drags to Home or End, then moves back inside it.
  const length = +el("phase").max;
  if (looping) chartStart = 0;
  else if (chartStart % length || frame < chartStart || frame > chartStart + length)
    chartStart = Math.floor(frame / length) * length;
  contactState(frame - chartStart, state.contacts);
  el("impact-out").textContent = state.impulse.toFixed(2)+" N·s";
  el("torque").textContent = state.capacity.toFixed(state.capacity > 100 ? 0 : 1)+" N·m";
  el("effort").textContent = Math.round(state.activation * 100)+"%";
  el("bend").textContent = (state.angle * 180/Math.PI).toFixed(2)+"°";
  el("hint").textContent = state.limited ?
    "The rig reached a joint limit. It reduced the bend to preserve the foot targets." :
    !settings.impact ? "Positive impulses push down. Compare Yield and Brace at frame 98 to see the response to the same hit." :
    settings.hit_time >= 4 ? "A hit at the last key leaves no time for recovery. Move the hit earlier to see the response." :
    "The motor has " + state.capacity.toFixed(2) + " N·m available to absorb a " +
    Math.abs(state.impulse).toFixed(2) + " N·s " + (state.impulse > 0 ? "downward" : "upward") +
    " impulse on a " + state.mass.toFixed(1) + " kg body.";
}

function pause() {
  cancelAnimationFrame(tick);
  tick = undefined;
  el("play").setAttribute("aria-label", "Play animation");
  el("play-icon").style.display = "";
  el("pause-icon").setAttribute("hidden", "");
}
function jump(key) {
  pause();
  frame = Math.min(end(), Math.max(0, key));
  render();
}
function play(from, until) {
  pause();
  el("play").setAttribute("aria-label", "Pause animation");
  el("play-icon").style.display = "none";
  el("pause-icon").removeAttribute("hidden");
  frame = from;
  let previous = performance.now();
  function step(now) {
    frame += Math.max(0, now - previous)/1000 * fps * Number(el("speed").value);
    previous = now;
    // Moving the impulse slider can switch a playing loop to the full take.
    const stop = until ?? end();
    if (frame >= stop && !looping) return jump(stop);
    if (looping) frame %= stop;
    render();
    tick = requestAnimationFrame(step);
  }
  tick = requestAnimationFrame(step);
}
function setLoop(enabled) {
  looping = enabled && gallop();
  slider.max = end();
  el("stride").setAttribute("aria-pressed", looping);
  if (frame > end()) frame %= end();
  el("mark").hidden = !settings.impact || settings.hit_time * fps > end();
  el("mark").style.left = (settings.hit_time*fps / end())*100+"%";
}

function output() {
  el("command").textContent = command(settings, substeps());
  if (!saving) el("save-note").textContent =
    "Save all " + (last*substeps()+1) + " poses over 4 seconds. CSV uses 60 Hz.";
  el("copy").querySelector("span").textContent = "Copy";
}

function refresh() {
  for (const input of fields) {
    input.value = settings[input.id];
    fraction(input);
  }
  el("strength-out").textContent = settings.strength.toFixed(2)+"×";
  el("brace-out").textContent = Math.round(settings.brace*100)+"%";
  el("hit_time-out").textContent = settings.hit_time.toFixed(2)+" s";
  el("replay").disabled = !settings.impact;
  const preset = Object.keys(takes).find(name =>
    fields.every(input => takes[name][input.id] === settings[input.id]));
  press("take", preset);
  setLoop(looping);
  output();
}

function configure() {
  const {animal, gait, lead_left} = settings;
  const title = names[animal];
  press("animal", animal);
  press("study", animal);
  press("gait", gait);
  press("lead", lead_left);
  el("leads").hidden = el("stride").hidden = !gallop();
  el("pattern").textContent = [
    "The walk changes to a diagonal trot between 1.30 and 2.55 seconds.",
    "Four beats. Each hind foot lands before the forefoot on the same side.",
    "Two beats. Diagonally opposite feet land together.",
    animal === 2 ? "Transverse gallop. The fore and hind pairs lead on the same side." :
    "Rotary gallop. The fore and hind pairs lead on opposite sides.",
  ][gait];
  el("chart-help").textContent = gallop() ? "Compare poses" : "Study a gallop";
  surface.setAttribute("aria-label", title + " in 3D · " + ["walk to trot", "walk", "trot", "gallop"][gait]);
  chart(rig, settings, study());
  comparison(animal, study(), match);
  refresh();
  render();
}

function poseId(animal, row) {
  if (row.id) return row.id;
  return "#" + reports[animal].animal + "-" + row.source_frame + "-" + row.field;
}

function clearMatch() {
  if (!matched) return;
  if (location.hash === poseId(matched.animal, matched.row))
    history.replaceState(null, "", location.pathname + location.search);
  el("reading").hidden = el("marks").hidden = true;
  el("orbit").hidden = false;
  matched = undefined;
}

function dimension(model, projection) {
  const {animal, row} = matched;
  if (animal !== settings.animal || !gallop() || settings.impact || frame !== row.key ||
      settings.lead_left !== +study().lead_left || view.rig || view.focus !== row.focus || view.pitch || view.yaw !== Math.PI/2)
    return clearMatch();
  if (!row.field) return;
  // Reproject on resize. Sample the coat only once for this matched pose.
  if (!matched.mark) {
    matched.mark = measure(model, row.field, study().lead_left);
    const length = matched.mark.value / study().withers_m;
    el("measure").textContent = labels[row.field];
    el("image").textContent = (animal === 2 ? "Muybridge" : "Image") + " " + row.source_frame;
    el("recorded").textContent = "Observed " + row.source_h.toFixed(3) + " H";
    el("skin").textContent = "Rig " + length.toFixed(3) + " H";
    el("reading").hidden = false;
    el("orbit").hidden = true;
  }
  const canvas = el("marks");
  canvas.width = surface.width;
  canvas.height = surface.height;
  annotate(canvas, projection, matched.mark);
  canvas.hidden = false;
}

el("clear").onclick = () => {
  clearMatch();
  surface.focus({preventScroll: true});
};

function match(animal, row) {
  pause();
  clearMatch();
  Object.assign(settings, defaults, {animal, lead_left: +reports[animal].lead_left});
  frame = row.key;
  matched = {animal, row};
  history.replaceState(null, "", poseId(animal, row));
  previousView = start;
  setFocus(row.focus);
  view.yaw = Math.PI/2;
  view.pitch = 0;
  view.rig = false;
  el("skeleton").setAttribute("aria-pressed", false);
  el("side").setAttribute("aria-pressed", true);
  el("speed").value = "0.25";
  setLoop(true);
  configure();
  el("studio").scrollIntoView({block: "start"});
  surface.focus({preventScroll: true});
}

el("play").onclick = () => tick === undefined ? play(frame >= end() ? 0 : frame) : pause();
el("prev").onclick = () => jump(Math.ceil(frame)-1);
el("next").onclick = () => jump(Math.floor(frame)+1);
slider.oninput = () => jump(+slider.value);
el("phase").oninput = () => {
  const key = +el("phase").value;
  // A partial final stride has no samples beyond the end of the clip.
  if (chartStart + key > end()) chartStart -= +el("phase").max;
  jump(chartStart + key);
};
el("stride").onclick = () => {
  const resume = tick !== undefined;
  pause();
  setLoop(!looping);
  render();
  if (resume) play(frame);
};
el("replay").onclick = () => {
  setLoop(false);
  const hit = fps*settings.hit_time;
  play(Math.max(0, hit-13), Math.min(last, Math.ceil(hit)+40));
};
document.addEventListener("visibilitychange", () => { if (document.hidden) pause(); });

for (const input of fields) {
  input.oninput = () => {
    settings[input.id] = +input.value;
    if (settings.impact) setLoop(false);
    refresh();
    if (settings.impact && tick === undefined && ["impact","hit_time"].includes(input.id))
      jump(Math.round(settings.hit_time*fps)+8);
    else render();
  };
}
for (const button of document.querySelectorAll("[data-take]")) {
  button.onclick = () => {
    Object.assign(settings, takes[button.dataset.take]);
    setLoop(false);
    refresh();
    jump(settings.impact ? 98 : gallop() ? reach() : 0);
  };
}
for (const group of ["animal", "lead", "gait", "study"]) {
  for (const button of document.querySelectorAll("[data-" + group + "]")) {
    button.onclick = () => {
      const index = +button.dataset[group];
      if (group === "study") {
        press("study", index);
        comparison(index, reports[index], match);
        return;
      }
      const resume = tick !== undefined;
      pause();
      if (group === "animal") {
        settings.animal = index;
        settings.lead_left = +study().lead_left;
      } else if (group === "lead") settings.lead_left = index;
      else {
        settings.gait = index;
        el("speed").value = gallop() ? "0.25" : "1";
      }
      if (!settings.impact && group !== "lead") frame = gallop() ? reach() : 43;
      configure();
      if (resume) play(frame);
    };
  }
}

el("skeleton").onclick = () => {
  view.rig = !view.rig;
  el("skeleton").setAttribute("aria-pressed", view.rig);
  render();
};

function rotate(yaw, pitch) {
  view.yaw = yaw;
  view.pitch = pitch === 0 ? 0 : Math.min(.60, Math.max(.035, pitch));
  el("side").setAttribute("aria-pressed", pitch === 0 && yaw === Math.PI/2);
  render();
}
el("side").onclick = () => {
  if (view.pitch === 0 && view.yaw === Math.PI/2) rotate(start.yaw, start.pitch);
  else rotate(Math.PI/2, 0);
};
function setFocus(subject) {
  view.focus = subject;
  el("portrait").setAttribute("aria-pressed", subject === "portrait");
  el("foot").setAttribute("aria-pressed", subject === "foot");
}
function resetCamera() {
  setFocus();
  rotate(start.yaw, start.pitch);
}
let previousView;
function follow(subject, yaw, pitch) {
  if (view.focus === subject) {
    setFocus();
    rotate(previousView.yaw, previousView.pitch);
  } else {
    if (!view.focus) previousView = {yaw:view.yaw, pitch:view.pitch};
    setFocus(subject);
    rotate(yaw, pitch);
  }
  surface.focus({preventScroll: true});
}
el("portrait").onclick = () => follow("portrait", .64, .095);
el("foot").onclick = () => follow("foot", Math.PI/2, 0);
el("reset-view").onclick = resetCamera;
surface.onpointerdown = e => {
  if (!e.isPrimary || e.button !== 0) return;
  surface.setPointerCapture(e.pointerId);
  pointer = {id: e.pointerId, x: e.clientX, y: e.clientY, ...view};
};
surface.onpointermove = e => {
  if (e.pointerId === pointer?.id) {
    rotate(pointer.yaw + (e.clientX-pointer.x)*.011, pointer.pitch - (e.clientY-pointer.y)*.006);
  }
};
surface.onlostpointercapture = () => { pointer = null; };
surface.onkeydown = e => {
  const keys = {ArrowLeft: [-.15,0], ArrowRight: [.15,0], ArrowUp: [0,.07], ArrowDown: [0,-.07]};
  if (e.key === "Home") resetCamera();
  else if (e.key.toLowerCase() === "f" && !e.metaKey && !e.ctrlKey && !e.altKey) {
    if (!e.repeat) el("portrait").click();
  }
  else if (e.key === " ") el("play").click();
  else if (keys[e.key]) rotate(view.yaw + keys[e.key][0], view.pitch + keys[e.key][1]);
  else return;
  e.preventDefault();
};

el("copy").onclick = async () => {
  const code = el("command");
  const label = el("copy").lastElementChild;
  clearTimeout(copied);
  try {
    await navigator.clipboard.writeText(code.textContent);
    label.textContent = "Copied";
  } catch {
    code.focus();
    window.getSelection().selectAllChildren(code);
    label.textContent = "Selected";
  }
  copied = setTimeout(() => { label.textContent = "Copy"; }, 2300);
};

function save(name, type, data) {
  const file = new Blob([data], {type});
  const link = document.createElement("a");
  link.href = URL.createObjectURL(file);
  link.download = name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 60000);
}

el("dense").onchange = output;
el("csv").onclick = () => {
  save(clipName(settings)+".csv", "text/csv", csv(samples(rig, settings)));
  render();
};
el("bake").onclick = async () => {
  pause();
  const options = {...settings}, rate = substeps();
  const name = clipName(options)+".glb";
  saving = el("bake").disabled = true;
  try {
    const data = await rig.download(options, rate, progress => {
      el("save-note").textContent = "Baking "+name+" · "+Math.floor(100*progress)+"%";
      return new Promise(resolve => setTimeout(resolve, 0));
    });
    save(name, "model/gltf-binary", data);
    el("save-note").textContent = name+" · 4 seconds at "+(fps*rate)+" Hz";
  } catch {
    el("save-note").textContent = "Couldn’t save the GLB. Try the animation command below.";
  } finally {
    saving = el("bake").disabled = false;
    render();
  }
};

function findPose() {
  if (!draw || (matched && poseId(matched.animal, matched.row) === location.hash)) return;
  const pose = poses.find(row => row.id === location.hash);
  if (pose) return match(pose.animal, pose);
  for (const [animal, report] of reports.entries()) {
    const row = report.comparison.find(row => poseId(animal, row) === location.hash);
    if (row) return match(animal, row);
  }
  clearMatch();
  if (location.hash === "#comparison") el("comparison").scrollIntoView();
}

function fallback() {
  pause();
  draw = null;
  el("studio").hidden = el("source").hidden = el("comparison").hidden = true;
  el("fallback").hidden = false;
  el("status").textContent = "The live rig couldn’t start. Read the measurements or download the animated models for Godot.";
}
function activate() {
  try {
    draw = viewport(surface, el("bones"), rig.models, rig.landscape);
    el("studio").hidden = el("source").hidden = el("comparison").hidden = false;
    el("fallback").hidden = true;
    configure();
    // A pose link may have changed while the WebGL context was lost.
    findPose();
  } catch (error) {
    console.warn("Footfall", error);
    fallback();
  }
}
surface.addEventListener("webglcontextlost", event => {
  event.preventDefault();
  fallback();
});
surface.addEventListener("webglcontextrestored", () => { if (rig) activate(); });
el("status").textContent = "Loading the animals and the Goose animation solver…";
Promise.all([loadRig(), references()]).then(loaded => {
  [rig, reports] = loaded;
  activate();
  window.addEventListener("hashchange", findPose);
  new ResizeObserver(render).observe(surface);
}).catch(fallback);
