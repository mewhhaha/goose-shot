"use strict";

const select = selector => document.querySelector(selector);
const all = selector => Array.from(document.querySelectorAll(selector));
const project = "https://github.com/mewhhaha/goose-shot/blob/main/";
document.documentElement.classList.add("js");

const menu = select(".menu-button");
const navigation = select("#navigation");
function showMenu(open) {
  navigation.classList.toggle("open", open);
  menu.setAttribute("aria-expanded", String(open));
}
menu.addEventListener("click", () => {
  const opening = !navigation.classList.contains("open");
  showMenu(opening);
  if (opening) navigation.querySelector("a").focus({preventScroll: true});
});
document.addEventListener("click", event => {
  if (!menu.contains(event.target)) showMenu(false);
});
document.addEventListener("focusin", event => {
  if (!event.target.closest(".mast")) showMenu(false);
});
document.addEventListener("keydown", event => {
  if (event.key === "Escape" && navigation.classList.contains("open")) {
    showMenu(false);
    menu.focus();
  }
});
matchMedia("(max-width: 720px)").addEventListener("change", () => showMenu(false));

// The still remains visible until the chosen loop has a decoded frame.
// A model change alone never starts a download.
const models = all("[data-art]");
const motion = select("#motion");
const playArt = select("#play-art");
const artError = select("#art-error");
let model = models[0];
function updatePlay() {
  const action = motion.paused ? "Play " : "Pause ";
  playArt.title = action + model.textContent + " animation";
  playArt.setAttribute("aria-label", playArt.title);
  playArt.classList.toggle("playing", !motion.paused);
}
function releaseLoop() {
  motion.parentElement.classList.remove("in-motion");
  motion.pause();
  motion.removeAttribute("src");
  motion.load();
  updatePlay();
}
function failedLoop() {
  if (!motion.hasAttribute("src")) return;
  releaseLoop();
  artError.hidden = false;
}
function startLoop() {
  artError.hidden = true;
  const clip = model.dataset.loop;
  if (!motion.hasAttribute("src")) motion.src = clip;
  motion.play().catch(error => {
    if (error.name !== "AbortError" && motion.getAttribute("src") === clip) failedLoop();
  });
}
motion.addEventListener("play", updatePlay);
motion.addEventListener("pause", updatePlay);
motion.addEventListener("playing", () => {
  if (!motion.paused) motion.parentElement.classList.add("in-motion");
});
motion.addEventListener("error", () => {
  if (motion.error) failedLoop();
});
playArt.addEventListener("click", () => {
  if (motion.paused) startLoop();
  else motion.pause();
});
document.addEventListener("visibilitychange", () => {
  if (document.hidden) motion.pause();
});
if ("IntersectionObserver" in window) {
  new IntersectionObserver(([entry]) => {
    if (!entry.isIntersecting) motion.pause();
  }).observe(select(".hero-art"));
}
for (const choice of models) {
  choice.addEventListener("click", () => {
    if (choice === model) return;
    const playing = !motion.paused;
    model = choice;
    artError.hidden = true;
    if (motion.hasAttribute("src")) releaseLoop();
    else updatePlay();
    for (const item of models) {
      item.setAttribute("aria-pressed", String(item === choice));
      document.getElementById(item.dataset.art).setAttribute("aria-hidden", String(item !== choice));
    }
    const source = select(".source");
    source.href = project + "docs/" + choice.dataset.art + ".goose";
    source.setAttribute("aria-label", "View " + choice.textContent + " source on GitHub");
    if (playing) startLoop();
  });
}

const gallery = select("#films");
const films = all("[data-film]");
const expand = select("#view-all");
const controls = select(".gallery-controls .arrows");
const [back, next] = all("[data-direction]");
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
function updateArrows() {
  const {scrollLeft, clientWidth, scrollWidth} = gallery;
  back.disabled = scrollLeft <= 1;
  next.disabled = scrollLeft + clientWidth >= scrollWidth - 1;
}
for (const button of [back, next]) {
  button.addEventListener("click", () => {
    const stride = films[1].getBoundingClientRect().left - films[0].getBoundingClientRect().left;
    const count = Math.max(1, Math.round(gallery.clientWidth / stride));
    gallery.scrollBy({left: Number(button.dataset.direction) * count * stride,
      behavior: reducedMotion.matches ? "instant" : "smooth"});
  });
}
expand.addEventListener("click", () => {
  const open = gallery.classList.toggle("expanded");
  expand.setAttribute("aria-expanded", String(open));
  expand.querySelector("span").textContent = open ? "Show less" : "View all";
  controls.hidden = open;
  gallery.scrollLeft = 0;
  updateArrows();
});
gallery.addEventListener("scroll", updateArrows, {passive: true});
if ("ResizeObserver" in window) {
  new ResizeObserver(updateArrows).observe(gallery);
} else {
  window.addEventListener("load", updateArrows);
  window.addEventListener("resize", updateArrows);
}

// Only the film the visitor opens requests a video stream. Without dialog
// support, the same links play the MP4 directly in the browser.
const viewer = select("#viewer");
const video = viewer.querySelector("video");
const source = select("#open-source");
const guide = select("#open-guide");
const frame = select("#open-frame");
const reel = select("[data-reel]");
const playError = select(".play-error");
const filmHash = link => link === reel ? "#reel" : "#film/" + link.dataset.film;
const screenings = new Map([reel, ...films].map(link => [filmHash(link), link]));
const homeTitle = document.title;
let current;
let returnFocus;
function screenFilm(link, play = true) {
  motion.pause();
  current = films.indexOf(link);
  const scene = link.dataset.film;
  const title = scene ? link.querySelector("strong").textContent : "Showreel";
  document.title = title + " — Goose Shot";
  select("#view-title").textContent = title;
  select("#view-description").textContent = scene ? link.querySelector("img").alt
    : "A silent montage of the twelve films in the showcase.";
  select("#specs").textContent = scene
    ? link.dataset.count + " frames · " + link.dataset.fps + " fps"
    : "12 films · 16 sec";
  source.href = project + (scene ? "examples/" + scene + ".goose" : "scripts/reel");
  guide.href = project + "docs/" + (scene ? link.dataset.guide + ".md" : "gallery/README.md#motion");
  frame.href = scene ? "gallery/" + scene + ".png" : "gallery/reel.png";
  frame.querySelector("span").textContent = scene ? "Still" : "Contact sheet";
  frame.setAttribute("aria-label", scene ? "Open " + title + " still, frame " + link.dataset.frame : "Open contact sheet");
  select(".film-links .arrows").hidden = !scene;
  playError.hidden = true;
  playError.querySelector("a").href = link.href;
  video.loop = Boolean(scene);
  if (scene) video.poster = link.querySelector("img").src;
  else if (!play) video.poster = frame.href;
  else video.removeAttribute("poster");
  video.src = link.href;
  if (!viewer.open) {
    returnFocus = history.state?.fromPage ? {link, hash: history.state.previousHash} : null;
    viewer.showModal();
  }
  // Native controls stay available if a browser requires another tap.
  if (play) video.play().catch(() => {});
}
function stepFilm(delta) {
  if (current < 0) return;
  const link = films[(current + delta + films.length) % films.length];
  history.replaceState(history.state, "", filmHash(link));
  screenFilm(link);
}
// Share a film with its URL. Keep the whole screening in one history entry
// so the Back button returns to the gallery, even after stepping through films.
function followFilmLink() {
  const link = screenings.get(location.hash);
  if (link) {
    screenFilm(link, !reducedMotion.matches);
    return;
  }
  if (viewer.open) stopFilm();
  // Returning to a fragment can move focus again after dialog.close().
  if (returnFocus?.hash === location.hash) returnFocus.link.focus();
  returnFocus = null;
}
if (typeof viewer.showModal === "function") {
  for (const [hash, link] of screenings) {
    link.addEventListener("click", event => {
      if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey || event.button) return;
      event.preventDefault();
      history.pushState({fromPage: true, previousHash: location.hash}, "", hash);
      screenFilm(link);
    });
  }
  window.addEventListener("hashchange", followFilmLink);
  followFilmLink();
}
video.addEventListener("error", () => {
  if (video.error && viewer.open) playError.hidden = false;
});
for (const button of all("[data-step]")) {
  button.addEventListener("click", () => stepFilm(Number(button.dataset.step)));
}
viewer.addEventListener("keydown", event => {
  if (event.target === video || event.repeat || event.altKey || event.ctrlKey || event.metaKey) return;
  if (event.key === "ArrowRight") stepFilm(1);
  if (event.key === "ArrowLeft") stepFilm(-1);
});
function stopFilm() {
  viewer.close();
  document.title = homeTitle;
  video.pause();
  video.removeAttribute("src");
  video.removeAttribute("poster");
  video.load();
}
// Only an explicit dismissal changes the URL. A delayed native close event
// from Back must not undo a subsequent Forward navigation.
function dismissFilm() {
  if (!viewer.open) return;
  stopFilm();
  if (history.state?.fromPage) {
    history.back();
  } else {
    // A shared URL has no preceding gallery entry in this tab.
    const section = current < 0 ? "#top" : "#showcase";
    history.replaceState(null, "", section);
    const focus = current < 0 ? reel : select("#showcase-title");
    focus.focus({preventScroll: true});
    select(section).scrollIntoView();
  }
}
select(".film-heading button").addEventListener("click", dismissFilm);
viewer.addEventListener("click", event => {
  if (event.target === viewer) dismissFilm();
});
viewer.addEventListener("cancel", event => {
  event.preventDefault();
  dismissFilm();
});

const copy = select("#copy");
let copyTimer;
copy.addEventListener("click", async () => {
  const code = select("#commands");
  const label = copy.querySelector("span");
  const icon = copy.querySelector("use");
  const status = select("#copy-result");
  clearTimeout(copyTimer);
  try {
    await navigator.clipboard.writeText(code.textContent);
    label.textContent = "Copied";
    status.textContent = "Commands copied to clipboard.";
    copy.classList.add("copied");
    icon.setAttribute("href", "site/icons.svg#check");
  } catch {
    const range = document.createRange();
    range.selectNodeContents(code);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    label.textContent = "Text selected";
    status.textContent = "Copy the selected commands using your device’s copy action.";
  }
  copyTimer = setTimeout(() => {
    label.textContent = "Copy";
    status.textContent = "";
    copy.classList.remove("copied");
    icon.setAttribute("href", "site/icons.svg#copy");
  }, 2500);
});

// The page carries only the medians needed by this chart. See bench/page_timings.py.
const timings = JSON.parse(select("#timing-data").textContent);
const workload = select("#workload");
function showTimings() {
  const mode = workload.value;
  const direct = mode === "warm" || mode === "first";
  select("#light-options").hidden = !direct;
  select("#film-options").hidden = direct;
  let goose, blood, note, settings;
  if (direct) {
    const scene = select("#scene-choice");
    const cpus = select("#cpu-choice").value;
    const spp = select("#spp-choice").value;
    const sample = spp === "1" ? "one sample" : "four samples";
    const view = scene.selectedOptions[0].textContent;
    const test = timings[scene.value][cpus + "-" + spp];
    [goose, blood] = test[mode];
    settings = "1080p · " + cpus + (cpus === "1" ? " CPU" : " CPUs");
    note = view + " with one point light and " + sample + " per pixel. " +
      (mode === "warm" ? "Median of 15 warm frames, excluding setup and output." :
        "Median of five first frames, including scene setup and excluding output.");
  } else {
    const frame = select("#frame-choice").value;
    const size = select("#size-choice").value;
    const film = timings[frame][size];
    goose = film[mode];
    blood = film.blood;
    settings = (size === "1920x1080" ? "1080p" : "360p") + " · 4 CPUs";
    note = (frame === "celadon" ? "Frame 57 of Celadon. " : "Eight Celadon frames. ") +
      "Median of three runs from launch through PNG output. " +
      (mode === "preview" ? "Preview shares light paths, which can soften fine detail." :
        "Full shading uses independent light paths and five bounces.");
  }
  const format = time => direct ? time.toFixed(2) + " ms" : time.toFixed(3) + " s";
  select("#factor").textContent = (blood / goose).toFixed(2) + "×";
  select(".stats span").textContent = settings;
  select(".ours strong").textContent = format(goose);
  select(".theirs strong").textContent = format(blood);
  select(".ours .track div").style.width = (goose / blood * 100) + "%";
  select("#method").textContent = note;
}
select(".comparison").addEventListener("change", showTimings);
showTimings();
