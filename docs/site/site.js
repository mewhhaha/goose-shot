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

// The render, its accessible description and its source change together.
const models = all("[data-art]");
for (const choice of models) {
  choice.addEventListener("click", () => {
    for (const model of models) {
      model.setAttribute("aria-pressed", String(model === choice));
      document.getElementById(model.dataset.art).setAttribute("aria-hidden", String(model !== choice));
    }
    const source = select(".source");
    source.href = project + "docs/" + choice.dataset.art + ".goose";
    source.setAttribute("aria-label", "View " + choice.textContent + " source on GitHub");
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
function screenFilm(link, play = true) {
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
  frame.setAttribute("aria-label", scene ? "Open " + title + " still, frame " + link.dataset.frame : "Open contact sheet");
  select(".film-links .arrows").hidden = !scene;
  playError.hidden = true;
  playError.querySelector("a").href = link.href;
  video.loop = Boolean(scene);
  if (scene) video.poster = link.querySelector("img").src;
  else if (!play) video.poster = frame.href;
  else video.removeAttribute("poster");
  video.src = link.href;
  if (!viewer.open) viewer.showModal();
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
  if (link) screenFilm(link, !reducedMotion.matches);
  else if (viewer.open) viewer.close();
}
if (typeof viewer.showModal === "function") {
  for (const [hash, link] of screenings) {
    link.addEventListener("click", event => {
      if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey || event.button) return;
      event.preventDefault();
      history.pushState({fromPage: true}, "", hash);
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
select(".film-heading button").addEventListener("click", () => viewer.close());
viewer.addEventListener("click", event => {
  if (event.target === viewer) viewer.close();
});
viewer.addEventListener("close", () => {
  if (viewer.open) return;
  document.title = homeTitle;
  video.pause();
  video.removeAttribute("src");
  video.removeAttribute("poster");
  video.load();
  if (!screenings.has(location.hash)) return;
  if (history.state?.fromPage) {
    history.back();
  } else {
    // A shared URL has no preceding gallery entry in this tab.
    const section = current < 0 ? "#top" : "#showcase";
    history.replaceState(null, "", section);
    select(section).scrollIntoView();
  }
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

// Medians from bench/results/{skyline,celadon-move}-d6961a5.json.
// The direct tests are in milliseconds. Delivery includes all eight PNGs.
const timings = {
  warm: {
    goose: 40.333924, blood: 500.254082,
    note: "Skyline with one point light and one sample per pixel. Median of 15 warm frames, excluding setup and output."
  },
  first: {
    goose: 78.345486, blood: 759.984881,
    note: "Skyline with one point light and one sample per pixel. Median of five first frames, including scene setup."
  },
  full: {
    goose: 42.070385757, blood: 80.515785526, seconds: true,
    note: "Eight Celadon frames with five bounces and independent light paths. Median of three runs from launch through PNG output."
  },
  preview: {
    goose: 6.864048419, blood: 80.515785526, seconds: true,
    note: "Same eight Celadon frames, including PNG output. Goose Shot shares light paths in preview, which can soften detail."
  }
};
const workload = select("#workload");
function showTimings() {
  const {goose, blood, seconds, note} = timings[workload.value];
  const format = time => seconds ? time.toFixed(3) + " s" : time.toFixed(2) + " ms";
  select("#factor").textContent = (blood / goose).toFixed(2) + "×";
  select(".ours strong").textContent = format(goose);
  select(".theirs strong").textContent = format(blood);
  select(".ours .track div").style.width = (goose / blood * 100) + "%";
  select("#method").textContent = note;
}
workload.addEventListener("change", showTimings);
showTimings();
