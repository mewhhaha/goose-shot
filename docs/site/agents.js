// Load measured Goose renders. Changing a threshold never alters a sample.
(() => {
  const byId = id => document.getElementById(id);
  const number = new Intl.NumberFormat("en-US");
  const angle = byId("angle");
  const minimum = byId("minimum");
  const image = byId("sample");
  const command = byId("command");
  const copy = byId("copy-check");
  const views = [...document.querySelectorAll("[data-view]")];
  const captions = {
    beauty: "Wayfinder · Frame 0 · 320 × 320",
    occlusion: "Green shows visible enamel. Red shows blocked enamel.",
    masks: "White marks the visible enamel."
  };

  function start(samples) {
    if (samples.length !== 13 || !samples.every((s, i) => s.degrees === 15 * i && s.isolated > 0)) {
      throw new Error("Missing Wayfinder measurements");
    }
    let mode = "beauty";

    function update() {
      const row = samples[angle.valueAsNumber / 15];
      const goal = minimum.valueAsNumber / 100;
      const ratio = row.visible / row.isolated;
      const passed = ratio >= goal;
      const path = "site/agents/" + row.images[mode];
      if (image.getAttribute("src") !== path) image.setAttribute("src", path);
      image.alt = "Wayfinder " + (mode === "masks" ? "mask" : mode) + " at " + row.degrees +
        " degrees with " + number.format(row.visible) + " visible enamel pixels";
      byId("caption").textContent = captions[mode];
      byId("angle-value").value = row.degrees + "°";
      byId("goal").value = minimum.value + "%";
      angle.setAttribute("aria-valuetext", row.degrees + " degrees");
      minimum.setAttribute("aria-valuetext", minimum.value + " percent");
      byId("percent").textContent = (100 * ratio).toFixed(1) + "%";
      byId("pixels").textContent = number.format(row.visible) + " of " + number.format(row.isolated) + " pixels visible";
      byId("verdict").textContent = passed ? "Pass" : "Fail";
      byId("verdict").classList.toggle("failed", !passed);
      byId("amount").classList.toggle("failed", !passed);
      byId("amount").style.width = 100 * ratio + "%";
      byId("mark").style.left = minimum.value + "%";
      const names = row.blockers.map(b => b.path.split("/").pop() + " (" + number.format(b.pixels) + ")");
      byId("blockers").textContent = names.length ?
        "Blocked pixels by part · " + names.join(" · ") : "No enamel pixels are blocked at this angle.";
      command.textContent = "./goose-shot visibility game/wayfinder --draft --object Enamel --set turn=" +
        row.turn + " --min-visible " + goal.toFixed(2);
      copy.querySelector("span").textContent = "Copy";
      copy.classList.remove("copied");
    }

    views.forEach(button => button.addEventListener("click", () => {
      mode = button.dataset.view;
      views.forEach(b => b.setAttribute("aria-pressed", String(b === button)));
      update();
    }));
    [angle, minimum].forEach(input => input.addEventListener("input", update));
    copy.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(command.textContent);
        copy.querySelector("span").textContent = "Copied";
        copy.classList.add("copied");
      } catch {
        const range = document.createRange();
        range.selectNodeContents(command);
        const selection = window.getSelection();
        selection.removeAllRanges();
        selection.addRange(range);
        copy.querySelector("span").textContent = "Selected";
      }
    });
    update();
    byId("fallback").hidden = true;
    document.documentElement.classList.add("js");
  }

  fetch("site/agents/samples.json")
    .then(response => {
      if (!response.ok) throw new Error("Measurements unavailable");
      return response.json();
    })
    .then(start)
    .catch(() => { /* Keep the measured front view and reverse-view link. */ });
})();
