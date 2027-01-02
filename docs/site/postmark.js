import {loadRig} from "./postmark-model.js?v=4";
import {viewport} from "./postmark-view.js";

const el = id => document.getElementById(id);
const surface = el("surface");
const fields = [...document.querySelectorAll("#settings input")];
const slider = el("frame");
const start = {yaw: .325, pitch: .16, rig: false};
const view = {...start};
const settings = {tall: 0};
const wave = {strength: 1, brace: .4, load: 0, impact: 0, hit_time: 1.28};
const loaded = {...wave, load: .22, impact: .72};
const takes = {
  wave:    {frame: 76, params: wave},
  yield:   {frame: 86, params: {...loaded, strength: .55}},
  resist:  {frame: 86, params: {...loaded, strength: 1.55}},
  lift:    {frame: 77, params: {...wave, impact: -1, hit_time: 1.25}},
};
let frame = 76, rate = 1, clip = true, playing = false, firstPlay = true;
let draw, rig, tick, pointer, copied, lastKey = 180, runningRate = 1;

function press(group, value) {
  document.querySelectorAll("[data-" + group + "]").forEach(button => {
    button.setAttribute("aria-pressed", button.dataset[group] === String(value));
  });
}

function rail(input) {
  const ratio = (input.valueAsNumber - input.min) / (input.max - input.min);
  input.style.setProperty("--fraction", ratio * 100 + "%");
}

function updateSettings() {
  for (const input of fields) {
    const n = settings[input.id] = input.valueAsNumber;
    const value = {
      strength: n.toFixed(2) + "×", brace: Math.round(n*100) + "%",
      load: Math.round(n*1000) + " g",
      impact: (n === 0 ? "" : n < 0 ? "↑ " : "↓ ") + Math.abs(n).toFixed(2) + " N·s",
      hit_time: n.toFixed(2) + " s",
    }[input.id];
    el(input.id + "-out").value = value;
    input.setAttribute("aria-valuetext", value.replace("↑", "Up").replace("↓", "Down"));
    rail(input);
  }
  const {impact, hit_time} = settings;
  const active = Object.keys(takes).find(name =>
    fields.every(input => takes[name].params[input.id] === settings[input.id]));
  press("take", active || "");
  el("mark").hidden = impact === 0;
  el("mark").style.left = 100 * hit_time/3 + "%";
  el("replay").lastChild.textContent = impact ? "Replay hit" : "Play wave";
  el("save-note").textContent = "Save all 181 poses with your current settings.";
}

function command() {
  const options = Object.entries(settings).map(([k, v]) => "--set " + k + "=" + v);
  const end = clip ? "--set stage=0 --export-animation build/postmark.glb" :
                     "--at f" + frame + " --still build/postmark.png";
  const line = "./goose-shot rig/postmark " + options.join(" ") + " " + end;
  if (line !== el("command").textContent) {
    el("command").textContent = line;
    el("copy").lastElementChild.textContent = "Copy";
  }
}

function render() {
  if (!draw) return;
  const pose = rig.seek(frame/60, settings);
  draw(pose, view);
  slider.value = frame;
  slider.setAttribute("aria-valuetext", "Frame " + frame + " of 180 at " + (frame/60).toFixed(2) + " seconds");
  rail(slider);
  el("time").value = (frame/60).toFixed(2) + " s";
  el("key").textContent = "f" + frame;
  el("prev").disabled = frame === 0;
  el("next").disabled = frame === 180;
  el("height").textContent = Math.round(pose.height*100) + " cm";
  el("torque").textContent = pose.shoulder.toFixed(2) + " N·m";
  const effort = Math.round(pose.activation*100) + "%";
  el("effort").textContent = effort;
  el("meter").style.width = effort;
  el("meter").style.background = "hsl(" + (46-39*pose.activation) + " 98% 62%)";
  const guard = Math.round(Math.abs(pose.clearance)*180/Math.PI);
  const {impact, hit_time} = settings;
  el("hint").textContent = guard ?
    "The shoulder turns " + guard + "° to keep the paw clear of the face." :
    !impact ? "Compare Yield and Resist at frame 86. Both take the same downward hit." :
    hit_time >= 2.62 ? "The wave has ended by then. Move the hit earlier to see a reaction." :
    "The impulse pushes the paw " + (impact > 0 ? "down" : "up") +
    " at " + hit_time.toFixed(2) + " s. Replay the hit at quarter speed.";
  command();
}

function pause() {
  playing = false;
  cancelAnimationFrame(tick);
  el("play").setAttribute("aria-label", "Play animation");
  el("play-icon").removeAttribute("hidden");
  el("pause-icon").setAttribute("hidden", "");
  el("slow").setAttribute("aria-pressed", rate === .25);
}

function jump(key) {
  pause();
  firstPlay = false;
  frame = Math.min(180, Math.max(0, key));
  render();
}

function play(from, to = 180, speed = rate) {
  pause();
  firstPlay = false;
  playing = true;
  lastKey = to;
  runningRate = speed;
  el("slow").setAttribute("aria-pressed", speed === .25);
  el("play").setAttribute("aria-label", "Pause animation");
  el("play-icon").setAttribute("hidden", "");
  el("pause-icon").removeAttribute("hidden");
  let begin;
  function step(now) {
    begin ??= now;
    const key = Math.min(to, from + Math.floor((now-begin)*.06*speed));
    if (frame !== key) {
      frame = key;
      render();
    }
    if (key === to) pause();
    else tick = requestAnimationFrame(step);
  }
  tick = requestAnimationFrame(step);
}

el("play").onclick = () => playing ? pause() : play(firstPlay || frame === 180 ? 0 : frame);
el("prev").onclick = () => jump(frame-1);
el("next").onclick = () => jump(frame+1);
slider.oninput = () => jump(slider.valueAsNumber);
el("slow").onclick = () => {
  rate = (playing ? runningRate : rate) === 1 ? .25 : 1;
  el("slow").setAttribute("aria-pressed", rate === .25);
  if (playing) play(frame, lastKey);
};
el("replay").onclick = () => {
  if (!settings.impact) return play(0);
  const hit = Math.round(settings.hit_time * 60);
  play(Math.max(0, hit - 18), Math.min(180, hit + 40), .25);
};
document.addEventListener("visibilitychange", () => { if (document.hidden) pause(); });
for (const input of fields) {
  input.oninput = () => {
    updateSettings();
    if (!playing && settings.impact && ["hit_time","impact"].includes(input.id)) {
      jump(Math.round(settings.hit_time * 60) + (settings.impact > 0 ? 9 : 2));
    } else render();
  };
}

document.querySelectorAll("[data-take]").forEach(button => {
  button.onclick = () => {
    const take = button.dataset.take;
    for (const input of fields) input.value = takes[take].params[input.id];
    updateSettings();
    jump(takes[take].frame);
    firstPlay = take === "wave";
  };
});
document.querySelectorAll("[data-tall]").forEach(button => {
  button.onclick = () => {
    settings.tall = Number(button.dataset.tall);
    press("tall", settings.tall);
    updateSettings();
    surface.setAttribute("aria-label", button.textContent + " courier in 3D");
    render();
  };
});
el("skeleton").onclick = () => {
  view.rig = !view.rig;
  el("skeleton").setAttribute("aria-pressed", view.rig);
  render();
};

function rotate(yaw, pitch) {
  view.yaw = yaw;
  view.pitch = Math.min(.62, Math.max(.07, pitch));
  render();
}
el("reset-view").onclick = () => rotate(start.yaw, start.pitch);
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
  if (e.key === "Home") rotate(start.yaw, start.pitch);
  else if (e.key === " ") el("play").click();
  else if (keys[e.key]) rotate(view.yaw + keys[e.key][0], view.pitch + keys[e.key][1]);
  else return;
  e.preventDefault();
};

document.querySelectorAll("[data-format]").forEach(button => {
  button.onclick = () => {
    clip = button.dataset.format === "clip";
    press("format", button.dataset.format);
    command();
  };
});
el("copy").onclick = async () => {
  if (!clip) pause();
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

el("bake").onclick = () => {
  pause();
  try {
    const data = rig.bake(settings);
    const file = new Blob([data], {type: "model/gltf-binary"});
    const link = document.createElement("a");
    link.href = URL.createObjectURL(file);
    link.download = "postmark-" + (settings.tall ? "tall" : "compact") + ".glb";
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 60000);
    el("save-note").textContent = link.download + " · 3 seconds at 60 fps";
  } catch {
    el("save-note").textContent = "Couldn’t bake this clip. Try the animation command below.";
  }
  render();
};

// The comparison clip keeps one frame per key from 48 through 143,
// played at 24 fps. Derive the graph and CSV from the same two presets.
function comparison() {
  const film = el("pair");
  const x = t => 37 + (t - 48) * 408/95;
  const y = cm => 118 - 2*cm;
  const hit = x(60*loaded.hit_time);
  el("hit-point").setAttribute("d", "M" + hit + " 18v110");
  el("hit-label").setAttribute("x", hit-9);
  const samples = [];
  const csv = ["frame,time_s,strength,load_kg,impact_Ns,hit_time_s,wrist_above_chest_m,effort,shoulder_Nm,elbow_Nm,guard_rad"];
  for (const [label, take] of [["weak", takes.yield], ["strong", takes.resist]]) {
    const p = {tall: 0, ...take.params};
    const trace = [];
    for (let key = 48; key <= 143; ++key) {
      const reading = rig.seek(key/60, p);
      trace.push(100 * reading.height);
      csv.push([key, key/60, p.strength, p.load, p.impact, p.hit_time, reading.height, reading.activation,
                reading.shoulder, reading.elbow, reading.clearance].join(","));
    }
    const path = trace.map((cm, i) => x(i+48).toFixed(2) + " " + y(cm).toFixed(2));
    el(label + "-line").setAttribute("d", "M" + path.join("L"));
    samples.push([label, trace]);
  }
  el("csv").href = URL.createObjectURL(new Blob([csv.join("\n") + "\n"], {type: "text/csv"}));
  function mark(key) {
    el("cursor").setAttribute("d", "M" + x(key) + " 18v110");
    el("stamp").textContent = "f" + key + " · " + (key/60).toFixed(2) + " s";
    for (const [id, values] of samples) {
      const cm = values[key-48];
      el(id).textContent = Math.round(cm) + " cm";
      el(id + "-dot").setAttribute("cx", x(key));
      el(id + "-dot").setAttribute("cy", y(cm));
    }
  }
  const follow = time => mark(48 + Math.min(95, Math.floor(time*24+.0001)));
  let animation;
  function step() {
    follow(film.currentTime);
    if (!film.paused) animation = requestAnimationFrame(step);
  }
  // Playback may already be underway when the rig finishes loading.
  // Show the poster's frame until the video supplies its first sample.
  if (film.readyState) step();
  else mark(86);
  film.addEventListener("playing", () => { cancelAnimationFrame(animation); step(); });
  for (const event of ["seeked", "pause", "ended"]) film.addEventListener(event, () => follow(film.currentTime));
  el("trace").hidden = false;
}

function showFallback() {
  pause();
  draw = null;
  el("studio").hidden = el("source").hidden = true;
  el("fallback").hidden = false;
  el("status").textContent = "The live rig couldn’t start. Watch the film or download both animated characters for Godot.";
}
function activate() {
  try {
    draw = viewport(surface, el("bones"), rig.models);
    el("studio").hidden = el("source").hidden = false;
    el("fallback").hidden = true;
    render();
  } catch {
    showFallback();
  }
}
surface.addEventListener("webglcontextlost", e => {
  e.preventDefault();
  showFallback();
});
surface.addEventListener("webglcontextrestored", () => { if (rig) activate(); });
el("status").textContent = "Loading the courier and the Goose animation solver…";
updateSettings();
loadRig().then(result => {
  rig = result;
  activate();
  new ResizeObserver(render).observe(surface);
  const visible = new IntersectionObserver(entries => {
    if (entries.some(item => item.isIntersecting)) {
      visible.disconnect();
      comparison();
    }
  }, {rootMargin: "200px"});
  visible.observe(el("response"));
}).catch(showFallback);
