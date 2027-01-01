import {feet, fps, last, samples} from "./footfall-model.js?v=15";

const el = id => document.getElementById(id);
const studies = [
  {
    title: "A greyhound on a turn",
    timing: "The front paws land 11 images apart in a 79-image stride. The dog clears the ground twice, once at full reach and again as the paws pass under the chest. The slow-motion replay lacks a capture clock, so the rig uses a 0.30 s stride.",
    shape: "Compare Paw drop at f5 and f7. The first front paw reaches forward while the second hangs down, then the second swings forward to land. As the dog gathers, the hind toes pass the front paws and the white tail tip rises.",
    label: "Greyhound video",
    link: "https://commons.wikimedia.org/wiki/File:Slow_motion_of_running_greyhound.webm",
    second: "Muybridge · Maggie",
    secondURL: "https://commons.wikimedia.org/wiki/File:Dog_Maggie_galloping_(rbm-QP301M8-1887-710).jpg",
  },
  {
    title: "A cat crossing grass",
    timing: "The forepaws land 17 images apart in a 79-image stride. That’s 22% of the cycle, compared with 14% for the dog. The LaSOT cat-9 images have no capture timestamps. The rig uses a 0.30 s stride.",
    shape: "At image 1597 the cat spans 2.70 shoulder heights. The tabby spans 2.68 and has a smaller height difference between its hips and shoulders. Both round their backs as the paws gather. Grass obscures the far paw, so the exact handoff is uncertain.",
    label: "LaSOT · cat-9",
    link: "https://huggingface.co/datasets/l-lt/LaSOT/tree/a97464600e8c1ab91eb91a47332a20732830585e",
    second: "Muybridge · plate 718",
    secondURL: "https://wellcomecollection.org/works/ku7faefm",
  },
  {
    title: "A racehorse in profile",
    timing: "In UVG’s Jockey sequence the same hind hoof lands ten strides apart at frames 25 and 563. At 120 frames per second, that’s 0.448 s per cycle. Our horse takes 0.450 s, with a single flight after the leading fore hoof lifts.",
    shape: "The video crops part of the longest reach. The table uses Muybridge’s full side view. At key 11 the rig spans 2.11 shoulder heights, compared with about 2.20 in that sequence. Watch the heel rise over a planted toe before the front leg folds.",
    label: "UVG · Jockey",
    link: "https://ultravideo.fi/dataset.html",
    second: "Muybridge · racehorse",
    secondURL: "https://commons.wikimedia.org/wiki/File:Muybridge_race_horse_animated.gif",
  },
];
export const fields = {
  paw_drop: "Paw drop",
  tail_drop: "Tail drop", tail_lift: "Tail lift", rump_rise: "Rump rise",
  arch: "Back rise", span: "Toe span", crossover: "Crossover", clearance: "Clearance",
};
const live = [...document.querySelectorAll(".feet span")];

export async function references() {
  const request = await fetch(new URL("./footfall-reference.json?v=15", import.meta.url));
  if (!request.ok) throw Error("Missing comparisons");
  return request.json();
}

export function comparison(index, report, show) {
  const study = studies[index];
  el("compare-title").textContent = study.title;
  el("timing").textContent = study.timing;
  el("silhouette").textContent = study.shape;
  el("recording").href = study.link;
  el("recording").textContent = study.label;
  el("historical").href = study.secondURL;
  el("historical").textContent = study.second;
  const rows = el("results");
  rows.replaceChildren();
  for (const pair of report.comparison) {
    const {key, source_frame, field, source_h, skin_h} = pair;
    const row = rows.insertRow();
    const label = fields[field];
    const th = document.createElement("th");
    th.scope = "row";
    th.textContent = label;
    row.append(th);
    for (const value of [source_frame, source_h.toFixed(3), skin_h.toFixed(3)])
      row.insertCell().textContent = value;
    const jump = document.createElement("button");
    jump.textContent = "f"+key;
    jump.setAttribute("aria-label", "View " + report.animal + " frame " + key + " for " + label);
    jump.onclick = () => show(index, pair);
    row.insertCell().append(jump);
  }
}

function bar(line, name, begin, end) {
  const strip = document.createElement("span");
  strip.className = name;
  strip.style.left = 100*begin + "%";
  strip.style.width = 100*(end-begin) + "%";
  line.append(strip);
}

// Compare 60 Hz keys measured from the exported coat with the recording.
// Other gaits show the sampled four-second take without reference bars.
export function chart(rig, settings, report) {
  const running = settings.gait === 3;
  const count = running ? report.period_frames : last;
  const mirrored = Number(report.lead_left) ^ settings.lead_left;
  const rows = running ? null : samples(rig, settings);
  const tracks = el("tracks");
  tracks.replaceChildren();
  tracks.classList.toggle("single", !running);
  for (let i = 0; i < 4; ++i) {
    const line = document.createElement("div");
    tracks.append(line);
    if (running) {
      const {land, lift} = report.feet[feet[i ^ mirrored]];
      bar(line, "recorded", land.source_phase, lift.source_phase);
      bar(line, "baked", land.key / count, lift.key / count);
      live[i].title = "Observed " + land.source_frame + "–" + (lift.source_frame-1) +
                      " · keys " + land.key + "–" + (lift.key-1);
    } else {
      live[i].removeAttribute("title");
      let start = -1;
      for (let k = 0; k <= count; ++k) {
        const down = k < count && rows[k].contacts[i].planted;
        if (down && start < 0) start = k;
        if (!down && start >= 0) {
          bar(line, "baked", start/count, k/count);
          start = -1;
        }
      }
    }
  }
  el("observed").hidden = !running;
  el("observed").textContent = mirrored ? "Footage · mirrored" : "Footage";
  el("duration").textContent = (count / fps).toFixed(2) + " s" + (running ? " stride" : " clip");
  el("phase").max = count;
}

export function contactState(key, contacts) {
  const phase = el("phase");
  phase.value = Math.round(key);
  el("cursor").style.left = key / +phase.max * 100 + "%";
  const support = [];
  for (const [i, foot] of contacts.entries()) {
    live[i].classList.toggle("down", Boolean(foot.planted));
    if (foot.planted) support.push(live[i].textContent);
  }
  const state = support.length === 0 ? "Flight" : support.length === 1 ? support[0] : support.length+" down";
  el("contact-state").textContent = state;
  phase.setAttribute("aria-valuetext", "Frame " + Math.round(key) + ", " + (support.join(", ") || "in flight"));
}
