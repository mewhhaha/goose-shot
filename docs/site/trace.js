import {
  initTrace, createProject, parseProject, serializeProject, segment, suggestRig,
  buildModel, samplePose, setPose, poseModel, trackClip, exportGLB,
} from "./trace-core.mjs";
import {openMedia} from "./trace-ui-media.js?v=1";
import {brush, sourceView, timeline} from "./trace-ui-source.js?v=1";
import {viewport} from "./trace-ui-view.js?v=1";

const el = id => document.getElementById(id);
const text = (id, value) => { el(id).textContent = value; };
const pressed = (id, value) => el(id).setAttribute("aria-pressed", String(value));
const clamp = (x, a, b) => Math.min(b, Math.max(a, x));
const canvas = el("source"), source = sourceView(canvas);
const view = viewport(el("preview"), el("wire"), el("reset-camera"));
const tools = [...document.querySelectorAll("[data-tool]")];
const undo = [], redo = [];
let p, media, restFrame, model, task, saved, name, playing, drag, cursor, statusTimer;
let selected = -1, tool = "pose", overlay = true, ink = 1, time = 0, stillTime = 2;
const frame = () => Math.round(time * p.fps);
function last() {
  // A saved key can round up to the duration when the rate drops. Keep its
  // exact time for key navigation, but only offer decodable frame numbers.
  const duration = Math.min(86400, media?.video ? media.duration : stillTime);
  const end = Math.max(0, Math.ceil(duration * p.fps - 1e-6) - 1);
  const key = Math.max(p.restTime, p.poses.at(-1)?.time || 0);
  return media?.video ? end : Math.max(end, Math.round(key * p.fps));
}
const currentKey = () => p.poses.find(k => Math.abs(k.time-time) < 1e-6);
const radius = () => +el("size").value / 2;

function message(value, error = false) {
  text("status", value);
  el("status").classList.toggle("error", error);
  clearTimeout(statusTimer);
  if (error) statusTimer = setTimeout(() => el("status").classList.remove("error"), 4800);
}
function report(error) {
  if (error.name !== "AbortError") message(error.message, true);
}
function controls() {
  el("editor").inert = !!task || !p;
  el("open").disabled = el("example").disabled = !!task;
  el("save").disabled = !!task || !p;
  el("export").disabled = !!task || !model;
  el("attach").disabled = !!task || !p;
  el("undo").disabled = !!task || !undo.length;
  el("redo").disabled = !!task || !redo.length;
}
async function run(title, action) {
  if (task || drag) return;
  stop();
  task = new AbortController();
  controls();
  text("done", title);
  el("progress").removeAttribute("value");
  el("busy").hidden = false;
  try {
    await action(task.signal);
  } catch (error) {
    if (error.name === "AbortError") message("Cancelled. The project is unchanged.");
    else report(error);
  } finally {
    task = null;
    el("busy").hidden = true;
    controls();
  }
}
function ask(id) {
  const box = el(id);
  box.returnValue = "cancel";
  return new Promise(resolve => {
    box.onclose = () => resolve(box.returnValue);
    box.showModal();
  });
}
async function confirm(question) {
  text("question", question);
  return await ask("confirm") === "ok";
}
el("cancel").onclick = () => task?.abort();
el("guide").onclick = () => { stop(); el("help").showModal(); };

function bind() {
  try {
    model = buildModel(p, el("project-colors").checked ? restFrame : undefined);
    text("geometry", (model.indices.length/3).toLocaleString() + " triangles");
    el("empty").hidden = true;
  } catch (error) {
    model = null;
    text("geometry", "No mesh");
    text("empty", error.message + ". Use Mask to paint a silhouette.");
    el("empty").hidden = false;
  }
  view.fit(model);
}
function sourcePose(project) {
  return tool === "pose" ? samplePose(project,time) : {
    points: project.joints.map(j => [j.x,j.y]), confidence: project.joints.map(() => 1),
  };
}
function drawSource(pose = sourcePose(p), project = p) {
  source.draw(project,media,pose,{selected,tool,overlay,cursor,start:drag?.start,radius:radius()});
}
function clock() {
  const end = last(), f = clamp(frame(),0,end);
  el("frame").max = end;
  el("frame").value = f;
  text("time", time.toFixed(2) + " s");
  text("frame-count", f + " / " + end);
  el("frame").setAttribute("aria-valuetext", "Frame " + f + " of " + end);
  el("prev").disabled = f <= 0;
  el("next").disabled = f >= end;
  const manual = currentKey()?.manual;
  const label = manual ? "Remove key" : "Add key";
  el("key").setAttribute("aria-label", label);
  el("key").title = label + " at this frame (K)";
  el("key").querySelector("span").textContent = label;
  el("rest").disabled = !media?.video || Math.abs(time-p.restTime) < 1e-6;
  timeline(el("ticks"),p,time,end);
}
function render(project = p, pose = sourcePose(project)) {
  drawSource(pose,project);
  if (model) view.render(tool === "pose" ? poseModel(model,project,time) : model);
  const joint = project.joints[selected];
  if (joint) {
    const parent = project.joints[joint.parent], score = pose.confidence[selected];
    const label = parent ? "Child of " + parent.name : "Root";
    text("joint-info", label + (tool === "pose" && p.poses.length ?
      " · " + Math.round(100*score) + "% confidence" + (score < .5 ? " · Check pose" : "") : ""));
  } else text("joint-info","Place the first joint or suggest a rig.");
  clock();
}
function select(index) {
  selected = index;
  const joint = p.joints[index];
  el("joint").value = String(index);
  el("name").value = joint?.name || "";
  el("z").value = joint?.z ?? "";
  for (const id of ["name","z","delete"]) el(id).disabled = !joint;
}
function toolState(value) {
  tool = canvas.dataset.tool = value;
  cursor = null;
  overlay = true;
  pressed("overlay",true);
  for (const b of tools) b.setAttribute("aria-pressed", String(b.dataset.tool === tool));
  el("skeleton").hidden = tool === "mask";
  el("silhouette").hidden = tool !== "mask";
  text("hint", {
    pose: p.joints.length ? "Drag a joint to correct this pose." : "Use Draw or Suggest rig to start.",
    move: "Drag joints to edit the rest skeleton.",
    draw: p.joints.length ? "Click to extend. Select a joint to branch." : "Click to place a root or drag out a bone.",
    mask: ink ? "Paint missing areas of the silhouette." : "Erase unwanted areas of the silhouette.",
  }[tool]);
}
function refresh() {
  const n = p.joints.length, keys = p.poses.length;
  text("meta", p.width + " × " + p.height + (media?.video ? "  ·  " + media.duration.toFixed(2) + " s" : ""));
  text("joint-count", n + (n===1 ? " joint" : " joints"));
  text("pose-count", keys + (keys===1 ? " key" : " keys"));
  text("scale", +(p.width*p.heightM/p.height).toFixed(3) + " × " + +p.heightM.toFixed(3) + " m");
  el("project-colors").disabled = !restFrame;
  el("color").disabled = el("project-colors").checked;
  el("joint").replaceChildren(...p.joints.map((j,i) => new Option(j.name,i)));
  select(clamp(selected,n ? 0 : -1,n-1));
  for (const id of ["joint","clear","key"]) el(id).disabled = !n;
  for (const id of ["prev-key","next-key"]) el(id).disabled = !keys;
  const warnings = p.poses.filter(k => k.confidence.some(c => c < .5)).length;
  el("review").hidden = !warnings;
  text("review", "Check " + warnings + (warnings === 1 ? " pose" : " poses"));
  el("review").title = "Jump to the next joint with confidence below 50%";
  el("attach").hidden = !!media && !media.poster;
  el("track").disabled = !media?.video || !n;
  el("track").title = !media?.video ? "Open or attach a video to track" :
    n ? "Track the frame range, in either direction" : "Draw a skeleton before tracking";
  el("auto").disabled = !media;
  for (const id of ["from","to"]) {
    const max = media?.video ? last() : Math.floor(86400*p.fps);
    el(id).max = max;
    if (+el(id).value > max) el(id).value = max;
  }
  for (const key of ["fps","depth","color"]) el(key).value = p[key];
  el("height").value = p.heightM;
  if (![...el("resolution").options].some(o => +o.value === p.resolution))
    el("resolution").add(new Option(p.resolution,p.resolution));
  el("resolution").value = p.resolution;
  toolState(tool);
  controls();
  render();
}

// History stores immutable projects. A pointer gesture uses one draft and
// commits only on pointerup. Cancelling leaves the live project untouched.
function snapshot() {
  return {p, selected, time, tool, stillTime, restFrame, from: el("from").value, to: el("to").value};
}
function commit(draft, changes = {}) {
  undo.push(snapshot());
  if (undo.length > 24) undo.shift();
  redo.length = 0;
  p = draft;
  selected = changes.index ?? selected;
  tool = changes.tool ?? tool;
  if (changes.time != null) time = changes.time;
  if (changes.restFrame) restFrame = changes.restFrame;
  if (changes.from != null) el("from").value = changes.from;
  if (changes.to != null) el("to").value = changes.to;
  if (changes.bind) bind();
  refresh();
}
function history(from, to) {
  if (task || drag || !from.length) return;
  stop();
  to.push(snapshot());
  const state = from.pop();
  ({p,selected,time,tool,stillTime,restFrame} = state);
  el("from").value = state.from;
  el("to").value = state.to;
  bind();
  refresh();
  seek(time,false);
}
el("undo").onclick = () => history(undo,redo);
el("redo").onclick = () => history(redo,undo);

function install(project, file, title, note, demo = false) {
  media?.dispose();
  media = file;
  if (file) file.poster = demo && !file.video;
  restFrame = file?.sample();
  el("project-colors").checked = !!restFrame && demo;
  saved = p = project;
  name = title;
  text("filename",title);
  time = p.restTime;
  selected = p.joints.length ? 0 : -1;
  tool = p.joints.length ? "pose" : "draw";
  stillTime = 2;
  undo.length = redo.length = 0;
  el("from").value = frame();
  el("to").value = last();
  el("threshold").value = demo ? 29 : 36;
  el("size").oninput();
  el("threshold").oninput();
  bind();
  view.reset();
  refresh();
  message(note);
}
async function example(signal) {
  const response = await fetch("site/trace-cat.json",{signal});
  if (!response.ok) throw Error("The example is unavailable. Open an image or video to begin.");
  const project = parseProject(await response.text());
  let file;
  for (const url of ["gallery/trace-cat.mp4","gallery/trace-cat.png"]) {
    try {
      const r = await fetch(url,{signal});
      if (r.ok) file = await openMedia(await r.blob(),signal);
      if (file) break;
    } catch (error) {
      signal.throwIfAborted();
    }
  }
  signal.throwIfAborted();
  install(project,file,"Tabby on alert",file?.video ?
    "Try the example or drop your own image or video." :
    "Video unavailable. You can still edit and play the saved poses.",true);
}
async function replace(action) {
  if (task || drag) return;
  stop();
  if (p !== saved && !await confirm("Opening another file will discard unsaved changes.")) return;
  await run("Opening…",action);
}
el("example").onclick = () => replace(example);
el("open").onclick = () => { stop(); el("file").click(); };
el("attach").onclick = () => { stop(); el("media-file").click(); };
function load(file, attach) {
  if (!file) return;
  if (attach) return run("Attaching media…",async signal => {
    const input = await openMedia(file,signal);
    if (input.width !== p.width || input.height !== p.height || p.restTime > input.duration) {
      input.dispose();
      throw Error("Attach the original media with the same dimensions and rest frame.");
    }
    let rest;
    try {
      await input.seek(p.restTime,signal);
      rest = input.sample();
      await input.seek(time,signal);
    }
    catch (error) { input.dispose(); throw error; }
    media?.dispose();
    media = input;
    restFrame = rest;
    el("project-colors").checked = false;
    bind();
    for (const state of [...undo,...redo]) state.restFrame = rest;
    el("to").value = last();
    refresh();
    message("Attached " + file.name + ". The saved skeleton and keys are unchanged.");
  });
  return replace(async signal => {
    if (/\.json$/i.test(file.name) || file.type === "application/json") {
      if (file.size > 24*1024*1024) throw Error("Choose a project up to 24 MiB.");
      const project = parseProject(await file.text());
      signal.throwIfAborted();
      install(project,null,file.name,"Project reopened. Attach the original media to keep tracing.");
    } else {
      const input = await openMedia(file,signal);
      let project;
      try { project = createProject(input.sample()); }
      catch (error) { input.dispose(); throw error; }
      install(project,input,file.name,"Check the silhouette with Mask, then draw a skeleton or try Suggest rig.");
    }
  });
}
for (const id of ["file","media-file"]) el(id).onchange = e => {
  load(e.target.files[0],id === "media-file");
  e.target.value = "";
};
document.ondragover = e => {
  if (!e.dataTransfer.types.includes("Files")) return;
  e.preventDefault();
  if (!task) el("drop-label").hidden = false;
};
document.ondragleave = e => { if (!e.relatedTarget) el("drop-label").hidden = true; };
document.ondrop = e => {
  e.preventDefault();
  el("drop-label").hidden = true;
  if (!document.querySelector("dialog[open]")) load(e.dataTransfer.files[0]);
};

function download(data, type, extension) {
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([data],{type}));
  a.download = (name.replace(/\.[^.]*$/,"").replace(/[^\w-]+/g,"-") || "trace") + extension;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href),60000);
}
el("save").onclick = () => {
  try {
    download(serializeProject(p),"application/json",".json");
    saved = p;
    message("Project saved. Keep the original media to attach when reopening.");
  } catch (error) { report(error); }
};
el("export").onclick = () => {
  try {
    download(exportGLB(model,p),"model/gltf-binary",".glb");
    message("GLB exported with " + p.joints.length + " joints and " + p.poses.length + " keys.");
  } catch (error) { report(error); }
};

// Times in projects are seconds. UI frame numbers are zero-based samples at
// the chosen rate. Changing the rate never rewrites existing key times.
async function seek(seconds, pose = true) {
  stop();
  if (pose && tool !== "pose") toolState("pose");
  time = clamp(seconds,0,86400);
  clock();
  try {
    await media?.seek(time);
    render();
  } catch (error) { report(error); }
}
function step(n) {
  seek(clamp(frame()+n,0,last()) / p.fps);
}
function playState(value) {
  playing = value;
  el("play").setAttribute("aria-label", value ? "Pause" : "Play");
  el("play-icon").toggleAttribute("hidden",!!value);
  el("pause-icon").toggleAttribute("hidden",!value);
}
function stop() {
  if (!playing) return;
  if (media?.video) media.element.pause();
  cancelAnimationFrame(playing.tick);
  playState(null);
}
function play() {
  if (playing) {
    stop();
    step(0);
    return;
  }
  toolState("pose");
  const session = {stamp: performance.now()};
  playState(session);
  function loop(now) {
    if (playing !== session) return;
    if (media?.video) time = media.element.currentTime;
    else {
      time += (now-session.stamp)*el("speed").value/1000;
      if (time > (last()+1)/p.fps) time = 0;
      session.stamp = now;
    }
    render();
    session.tick = requestAnimationFrame(loop);
  }
  if (media?.video) {
    media.element.playbackRate = +el("speed").value;
    media.element.play().catch(error => {
      if (playing === session) { stop(); report(error); }
    });
  }
  session.tick = requestAnimationFrame(loop);
}
el("play").onclick = play;
el("speed").onchange = () => {
  if (media?.video) media.element.playbackRate = +el("speed").value;
};
el("prev").onclick = () => step(-1);
el("next").onclick = () => step(1);
el("frame").oninput = e => seek(+e.target.value/p.fps);
el("go-rest").onclick = () => seek(p.restTime);
el("set-from").onclick = () => { stop(); el("from").value = Math.min(frame(),last()); };
el("set-to").onclick = () => { stop(); el("to").value = Math.min(frame(),last()); };
for (const id of ["from","to"]) el(id).onchange = e => {
  const max = +e.target.max;
  const n = clamp(Math.round(+e.target.value),0,max);
  e.target.value = n;
  if (!media?.video) {
    stillTime = Math.max(stillTime,(n+1)/p.fps);
    clock();
  }
};
function jump(direction, review = false) {
  const keys = p.poses.filter(k => !review || k.confidence.some(c => c < .5));
  if (direction < 0) keys.reverse();
  const next = keys.find(k => (k.time-time)*direction > 1e-6) || keys[0];
  if (!next) return;
  if (review) {
    select(next.confidence.findIndex(c => c < .5));
    overlay = true;
    pressed("overlay",true);
  }
  seek(next.time);
}
el("prev-key").onclick = () => jump(-1);
el("next-key").onclick = () => jump(1);
el("review").onclick = () => jump(1,true);
el("key").onclick = () => {
  stop();
  const draft = {...p, poses: [...p.poses]}, key = currentKey();
  try {
    if (key?.manual) draft.poses.splice(p.poses.indexOf(key),1);
    else {
      const {points,confidence} = samplePose(p,time);
      setPose(draft,time,points,{confidence});
    }
    commit(draft,{tool:"pose"});
    message(key?.manual ? "Manual key removed." : "Manual key added. Tracking will keep this pose.");
  } catch (error) { report(error); }
};
el("fps").onchange = e => {
  const fps = e.target.valueAsNumber;
  if (!Number.isFinite(fps) || fps < 1 || fps > 60) { e.target.value = p.fps; return; }
  stop();
  const convert = id => Math.round(+el(id).value / p.fps*fps);
  const from = convert("from"), to = convert("to"), end = +el("to").value === last();
  commit({...p,fps},{from,to});
  if (end || to > last()) el("to").value = last();
  if (from > last()) el("from").value = last();
};
el("rest").onclick = async () => {
  stop();
  if (p.poses.length && !await confirm("A new rest frame replaces the silhouette and clears motion. The skeleton will start at this pose.")) return;
  await run("Setting rest frame…",async signal => {
    await media.seek(time,signal);
    const restFrame = media.sample();
    const mask = segment(restFrame,{threshold:+el("threshold").value});
    const {points} = samplePose(p,time);
    const joints = p.joints.map((j,i) => ({...j,x:points[i][0],y:points[i][1]}));
    if (joints.some(j => j.x<0 || j.x>1 || j.y<0 || j.y>1))
      throw Error("Choose a rest frame with every joint inside the image.");
    commit({...p,mask,joints,restTime:time,poses:[]},{bind:true,from:frame(),restFrame});
    message("Rest frame set. Check the mask and joint placement.");
  });
};
el("track").onclick = () => run("Preparing frames…",async signal => {
  const start = +el("from").value/p.fps, end = +el("to").value/p.fps;
  if (Math.max(start,end) >= media.duration) throw Error("Choose frames inside this video.");
  const old = snapshot(), draft = {...p, poses: [...p.poses]};
  toolState("pose");
  try {
    const frameAt = async t => { await media.seek(t,signal); return media.sample(); };
    await trackClip(draft,frameAt,{start,end,signal,onProgress({index,total,time:t,pose}) {
      el("progress").max = total;
      el("progress").value = index;
      text("done", "Tracking " + index + " / " + total);
      time = t;
      render({...p,poses:[pose]},pose);
    }});
    time = old.time;
    tool = old.tool;
    commit(draft,{time:end,tool:"pose"});
    const count = p.poses.filter(k => k.confidence.some(c => c < .5)).length;
    message(count ? "Tracking complete. Review amber joints and drag to correct them." :
      "Tracking complete. Scrub to inspect the motion.");
  } catch (error) {
    toolState(old.tool);
    await seek(old.time,false);
    throw error;
  }
});

el("project-colors").onchange = () => {
  bind();
  el("color").disabled = el("project-colors").checked;
  controls();
  render();
  message(el("project-colors").checked ?
    "The GLB will include masked rest pixels on both sides. Project JSON stays free of pixels." :
    "Using a solid mesh color. Source pixels stay out of the GLB.");
};
for (const [id,key] of [["height","heightM"],["depth","depth"],["resolution","resolution"],["color","color"]]) {
  el(id).onchange = e => {
    const input = e.target;
    if (!input.value || !input.checkValidity()) { input.value = p[key]; return; }
    const value = id === "color" ? input.value : +input.value;
    if (value !== p[key]) commit({...p,[key]:value},{bind:true});
  };
}
el("overlay").onclick = () => {
  overlay = !overlay;
  pressed("overlay",overlay);
  drawSource();
};
function changeTool(value) {
  if (drag || task || !p) return;
  stop();
  toolState(value);
  if (value !== "pose") seek(p.restTime,false);
  else render();
}
for (const b of tools) b.onclick = () => changeTool(b.dataset.tool);
for (const id of ["paint","erase"]) el(id).onclick = () => {
  ink = +(id === "paint");
  pressed("paint",!!ink); pressed("erase",!ink);
  toolState("mask");
  drawSource();
};
for (const id of ["size","threshold"]) el(id).oninput = () => {
  text(id+"-value",el(id).value);
};
el("auto").onclick = () => run("Finding silhouette…",async signal => {
  await media.seek(p.restTime,signal);
  const mask = segment(restFrame,{threshold:+el("threshold").value});
  commit({...p,mask},{bind:true});
  message("Silhouette updated. Paint or erase to refine it.");
});

// A bind edit changes the bone lengths or hierarchy. Pose edits never take
// this path. Renaming and depth adjustments also leave 2D motion intact.
async function rig(joints,index,question,mode=tool) {
  stop();
  if (joints.length > 64) return message("This skeleton already has 64 joints.",true);
  for (const j of joints) {
    const parent = joints[j.parent];
    if (parent && Math.hypot(j.x-parent.x,j.y-parent.y) < 1e-7)
      return message("Separate the joint from its parent to give the bone a length.",true);
  }
  if (question && p.poses.length && !await confirm(question + " This clears all existing motion.")) {
    render();
    return;
  }
  commit({...p,joints,poses:[]},{bind:true,index,time:p.restTime,tool:mode});
  await seek(time,false);
}
el("suggest").onclick = async () => {
  stop();
  el("rig-warning").hidden = !p.joints.length;
  const style = await ask("rig-options");
  if (style === "cancel") return;
  try {
    const joints = suggestRig(p,style);
    await rig(joints,0,null,"move");
    message("Suggested skeleton. Drag joints to fit the image or select Draw to add branches.");
  } catch (error) { report(error); }
};
el("clear").onclick = async () => {
  stop();
  if (await confirm("Clear the entire skeleton and all motion? The silhouette stays in place."))
    await rig([],-1,null,"draw");
};
el("delete").onclick = () => {
  const parent = p.joints[selected].parent;
  const joints = p.joints.filter((j,i) => i !== selected).map(j => ({
    ...j,parent:j.parent === selected ? parent : j.parent - (j.parent > selected),
  }));
  rig(joints,Math.max(0,parent),"Delete this joint and reconnect its children?");
};
el("joint").onchange = e => { select(+e.target.value); render(); };
for (const id of ["name","z"]) el(id).onchange = e => {
  const value = id === "name" ? e.target.value.trim() : +e.target.value;
  if (!e.target.value || !e.target.checkValidity() || (id === "name" && (!value || /[\x00-\x1f]/.test(value)))) {
    select(selected);
    return;
  }
  const joints = p.joints.map((j,i) => i===selected ? {...j,[id]:value} : j);
  commit({...p,joints},{bind:id==="z"});
};
function add(points) {
  const joints = [...p.joints];
  let parent = selected;
  for (const [x,y] of points) {
    let n = joints.length+1;
    while (joints.some(j => j.name === "Joint " + n)) n++;
    joints.push({parent,x,y,z:0,name:"Joint " + n});
    parent = joints.length-1;
  }
  return rig(joints,parent,"Add to the rest skeleton?");
}
function move(point) {
  const joints = p.joints.map((j,i) => i === selected ? {...j,x:point[0],y:point[1]} : j);
  return rig(joints,selected,"Move the rest joint? Use Pose to correct just one frame.");
}
function poseAt(point) {
  const draft = {...p, poses:[...p.poses]};
  const {points,confidence} = samplePose(p,time);
  points[selected] = point;
  confidence[selected] = 1;
  setPose(draft,time,points,{pin:selected,confidence});
  return draft;
}
function correct(point) {
  try {
    commit(poseAt(point));
    message("Manual pose saved at " + time.toFixed(3) + " s. Other keys are unchanged.");
  } catch (error) { report(error); render(); }
}
function dab(stroke,point) {
  brush(stroke.draft,stroke.last,point,radius(),ink);
  stroke.last = point;
  source.invalidate();
  drawSource(sourcePose(p),stroke.draft);
}
canvas.onpointerdown = e => {
  if (!p || task || drag || e.button || !e.isPrimary) return;
  const point = source.point(e);
  if (!point) return;
  stop();
  const hit = source.hit(e,selected);
  if ((tool==="pose" || tool==="move") && hit < 0) return;
  if (hit >= 0 && tool !== "mask") select(hit);
  canvas.setPointerCapture(e.pointerId);
  cursor = point;
  drag = {id:e.pointerId,x:e.clientX,y:e.clientY,start:point,last:point,hit};
  overlay = true;
  pressed("overlay",true);
  if (tool === "mask") {
    drag.draft = {...p,mask:p.mask.slice()};
    dab(drag,point);
  } else render();
};
function moved(e) {
  return Math.hypot(e.clientX-drag.x, e.clientY-drag.y) >= 3;
}
canvas.onpointermove = e => {
  if (!p || task || playing || !e.isPrimary) return;
  if (!drag) {
    canvas.classList.toggle("over", tool !== "mask" && source.hit(e) >= 0);
    if (tool==="mask") { cursor = source.point(e); drawSource(); }
    return;
  }
  if (drag.id !== e.pointerId) return;
  cursor = source.point(e,true);
  if (tool === "mask") dab(drag,cursor);
  if (!moved(e)) return;
  if (tool === "pose") {
    try { render(poseAt(cursor)); }
    catch (error) { report(error); }
  } else if (tool === "move") {
    const pose = sourcePose(p);
    pose.points[selected] = cursor;
    drawSource(pose);
  } else if (tool === "draw") drawSource();
};
canvas.onpointerup = e => {
  if (!drag || drag.id !== e.pointerId) return;
  const stroke = drag, point = source.point(e,true), dragged = moved(e);
  drag = cursor = null;
  if (tool==="mask") {
    dab(stroke,point);
    commit(stroke.draft,{bind:true});
  } else if (tool==="draw" && (stroke.hit<0 || dragged)) {
    add(!p.joints.length && dragged ? [stroke.start,point] : [point]);
  } else if (tool==="move" && dragged) move(point);
  else if (tool==="pose" && dragged) correct(point);
  else render();
};
canvas.onlostpointercapture = e => {
  if (!drag || drag.id !== e.pointerId) return;
  drag = cursor = null;
  render();
};
canvas.onpointerleave = () => {
  if (cursor && !drag && p) { cursor = null; drawSource(); }
};

function editKey(event) {
  const key = event.key, n = event.shiftKey ? 10 : 1;
  const dx = (key==="ArrowRight")-(key==="ArrowLeft");
  const dy = (key==="ArrowDown")-(key==="ArrowUp");
  if (dx || dy) {
    const point = cursor || sourcePose(p).points[selected] || [.5,.5];
    const to = [clamp(point[0]+n*dx/p.width,0,1),clamp(point[1]+n*dy/p.height,0,1)];
    if (tool==="draw" || tool==="mask") { cursor = to; drawSource(); }
    if (selected>=0 && tool==="move") move(to);
    if (selected>=0 && tool==="pose") correct(to);
    return true;
  }
  if (key==="Enter" && (tool==="draw" || tool==="mask")) {
    const at = cursor || [.5,.5];
    if (tool === "draw") add([at]);
    else {
      const draft = {...p,mask:p.mask.slice()};
      brush(draft,at,at,radius(),ink);
      commit(draft,{bind:true});
      cursor = at;
      drawSource();
    }
    return true;
  }
  return false;
}
document.addEventListener("keydown", e => {
  if (e.defaultPrevented || document.querySelector("dialog[open]")) return;
  if (task && e.key === "Escape") task.abort();
  if (!p || drag || task || e.target.matches("input,select,textarea")) return;
  const key = e.key.toLowerCase(), mode = {p:"pose",m:"move",d:"draw",b:"mask"}[key];
  if (e.ctrlKey || e.metaKey) {
    if (key==="z") el(e.shiftKey ? "redo" : "undo").click();
    else if (key==="y") el("redo").click();
    else return;
  } else if (e.altKey) return;
  else if (e.target === canvas && editKey(e)) stop();
  else if (key===" " && !e.target.closest("button,a")) play();
  else if (key==="arrowleft" || key==="arrowright") step(key==="arrowleft" ? -1 : 1);
  else if (mode) changeTool(mode);
  else if (key==="k") el("key").click();
  else if (key==="delete") el("delete").click();
  else return;
  e.preventDefault();
});
new ResizeObserver(() => { if (p) render(); }).observe(canvas);

run("Loading Trace…",async signal => {
  await initTrace();
  await example(signal);
});
