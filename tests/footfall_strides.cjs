// Run with node tests/footfall_strides.cjs. Probe the browser solver between
// video keys, without using Goose's preset phases to seed the search.
const assert = require("node:assert/strict");
const {sample} = require("./footfall_web.cjs");
const feet = ["ForeL", "ForeR", "HindL", "HindR"];
const wrap = x => x - Math.floor(x);

function schedule(animal, frames, left) {
  function flags(phase) {
    const {effort, contacts} = sample([phase * frames / 60, animal, 3, +left, 1, .4, 0, 1.5]);
    assert(Math.abs(effort[2] - phase) < 1e-6, "unexpected gallop period");
    return contacts.map(c => c[0]);
  }
  const times = feet.map(() => []);
  const initial = flags(0);
  let prev = initial;
  for (let k = 1; k <= frames; k++) {
    const next = flags(k / frames);
    next.forEach((down, i) => {
      if (down === prev[i]) return;
      let lo = (k - 1) / frames, hi = k / frames;
      while (hi - lo > 1e-7) {
        const mid = (lo + hi) / 2;
        if (flags(mid)[i] === down) hi = mid;
        else lo = mid;
      }
      // The first hind landing repeats at the closing boundary.
      const edge = down ? 0 : 1;
      assert.equal(times[i][edge], undefined, "extra contact transition");
      times[i][edge] = hi > 1 - 1e-6 ? 0 : hi;
    });
    prev = next;
  }
  assert.deepEqual(prev, initial);
  for (const [land, lift] of times) assert(land >= 0 && land < lift && lift < 1);
  return times;
}

function checkStrides(reports) {
  assert.deepEqual(reports.map(r => r.animal), ["dog", "cat", "horse"]);
  const rows = [];
  for (const [animal, r] of reports.entries()) {
    const {period_frames, source_origin, source_period, second} = r;
    assert(Number.isInteger(period_frames) && period_frames > 0);
    const schedules = [false, true].map(left => schedule(animal, period_frames, left));
    schedules[0].forEach((pair, i) => assert.deepEqual(pair, schedules[1][i ^ 1]));
    const fitted = schedules[+r.lead_left];
    const {start, end, clock, lead_left} = second;
    assert.equal(typeof lead_left, "boolean");
    const run = schedules[+lead_left];
    assert([source_origin, source_period, start, end].every(Number.isInteger));
    assert(source_period > 0 && end > start && second.feet[clock][0] === start);
    const origin = run[feet.indexOf(clock)][0];
    assert(Number.isFinite(second.clock_phase) && Math.abs(second.clock_phase - origin) < 1e-6,
           r.animal + " clock disagrees with the solver");

    for (const [i, foot] of feet.entries()) {
      for (const [j, edge] of ["land", "lift"].entries()) {
        // Check the original observations separately on their published clock.
        const ref = r.feet[foot][edge];
        // The second cat is from LaSOT. Its frame numbers are independent.
        if (r.animal === "cat") assert(ref.source_frame >= 114 && ref.source_frame < 182);
        else assert(ref.source_frame > end, "overlap with the fitted stride");
        if (ref.source_phase === 0) assert.equal(ref.source_frame, source_origin);
        const phase = wrap((ref.source_frame - source_origin) / source_period);
        assert(Math.abs(phase - ref.source_phase) < .000051);
        assert.equal(Math.ceil(fitted[i][j] * period_frames), ref.key);

        const image = second.feet[foot][j];
        if (image === null || (foot === clock && j === 0)) continue;
        assert(Number.isInteger(image) && start < image && image < end);
        const observed = (image - start) / (end - start);
        const solver = wrap(run[i][j] - origin);
        // Both landing annotations carry ±2 images. Moving them together
        // in the opposite direction to the event maximizes the phase shift.
        const uncertainty = r.animal === "cat" && foot === "ForeL" && j === 1 ? 3 : 2;
        const delta = 100 * (wrap(solver - observed + .5) - .5);
        rows.push({animal:r.animal, foot, edge, image, uncertainty, observed, solver,
                   delta_pp:delta, uncertainty_pp:100 * (uncertainty + 2) / (end - start)});
      }
    }
  }
  // Regression values in stride percentage points, solver minus recording.
  // These preserve the reported differences as the code evolves.
  assert.deepEqual(rows.map(row => +row.delta_pp.toFixed(2)), [
    -4.67, -2.30, -5.66, -5.67,  2.52, 6.19,        // greyhound
     8.67,  8.61, 12.49, 16.57, -5.80,              // cat
     4.93,  3.05,  6.41,  2.78, -2.63, 0.83, -2.90, // horse
  ]);
  return rows;
}

module.exports = {checkStrides};
if (require.main === module) {
  const reports = require("../docs/site/footfall-reference.json");
  const rows = checkStrides(reports);
  console.table(rows.map(row => Object.fromEntries(Object.entries(row)
    .map(([k, v]) => [k, typeof v === "number" ? +v.toFixed(5) : v]))));
  for (const {animal} of reports) {
    const errors = rows.filter(r => r.animal === animal).map(r => Math.abs(r.delta_pp));
    const mean = errors.reduce((a,b) => a+b) / errors.length;
    console.log(animal, errors.length, "events, mean absolute difference", mean.toFixed(2),
                "pp, maximum", Math.max(...errors).toFixed(2), "pp");
  }
}
