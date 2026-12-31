// One local decoder per open document. Keep playback and tracking on the same
// media clock. A later scrub cancels the waiter for the previous seek.
function ready(element, event, signal) {
  return new Promise((resolve, reject) => {
    const timeout = setTimeout(() => finish(new Error("Media did not load. Try a shorter local clip.")), 15000);
    const success = () => finish();
    const failure = () => finish(new Error("This browser could not decode the file. Try PNG, JPEG, MP4 or WebM."));
    const abort = () => finish(signal.reason);
    function finish(error) {
      clearTimeout(timeout);
      element.removeEventListener(event, success);
      element.removeEventListener("error", failure);
      signal.removeEventListener("abort", abort);
      if (error) reject(error);
      else resolve();
    }
    element.addEventListener(event, success);
    element.addEventListener("error", failure);
    signal.addEventListener("abort", abort);
    if (signal.aborted) abort();
  });
}

export async function openMedia(file, signal) {
  const url = URL.createObjectURL(file);
  const video = file.type.startsWith("video/") || /\.(webm|mov|mp4|ogv|m4v|avi)$/i.test(file.name);
  const element = video ? document.createElement("video") : new Image();
  let seeking;
  function dispose() {
    seeking?.abort();
    element.removeAttribute("src");
    if (video) element.load();
    URL.revokeObjectURL(url);
  }
  try {
    if (video) {
      element.preload = "auto";
      element.muted = element.playsInline = element.loop = true;
    }
    const loaded = ready(element, video ? "loadeddata" : "load", signal);
    element.src = url;
    await loaded;
    const w = video ? element.videoWidth : element.naturalWidth;
    const h = video ? element.videoHeight : element.naturalHeight;
    const duration = video ? element.duration : 0;
    if (!w || !h || !Number.isFinite(duration))
      throw new Error("Please choose an image or a video with a known duration.");
    if (duration > 86400) throw new Error("Choose a clip no longer than 24 hours.");
    const k = Math.min(1, 1152 / Math.max(w, h));
    const canvas = document.createElement("canvas");
    const width = canvas.width = Math.max(1, Math.round(w * k));
    const height = canvas.height = Math.max(1, Math.round(h * k));
    const ctx = canvas.getContext("2d", {willReadFrequently: true});
    function sample() {
      ctx.clearRect(0, 0, width, height);
      ctx.drawImage(element, 0, 0, width, height);
      return ctx.getImageData(0, 0, width, height);
    }
    async function seek(time, signal) {
      signal?.throwIfAborted();
      if (!video) return;
      // Seek just inside a frame, never beyond the last decodable sample.
      const target = Math.max(0, Math.min(time + 0.0001, duration - 0.0001));
      if (!element.seeking && Math.abs(element.currentTime - target) < .00015) return;
      seeking?.abort();
      const request = seeking = new AbortController();
      const cancel = () => request.abort();
      signal?.addEventListener("abort", cancel);
      try {
        const settled = ready(element, "seeked", request.signal);
        element.currentTime = target;
        await settled;
      } finally {
        signal?.removeEventListener("abort", cancel);
        if (request === seeking) seeking = null;
      }
    }
    return {element, video, duration, width, height, seek, sample, dispose};
  } catch (error) {
    dispose();
    throw error;
  }
}
