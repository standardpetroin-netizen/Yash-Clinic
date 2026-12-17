// NEWS2 early warning score. One number that tells a nurse whether this patient
// is quietly deteriorating, instead of five separate "within range" readings.

function scoreResp(v) {
  if (v == null || v === '') return null;
  const n = Number(v);
  if (n <= 8) return 3; if (n <= 11) return 1; if (n <= 20) return 0; if (n <= 24) return 2; return 3;
}
function scoreSpo2(v) {
  if (v == null || v === '') return null;
  const n = Number(v);
  if (n <= 91) return 3; if (n <= 93) return 2; if (n <= 95) return 1; return 0;
}
function scoreSbp(v) {
  if (v == null || v === '') return null;
  const n = Number(v);
  if (n <= 90) return 3; if (n <= 100) return 2; if (n <= 110) return 1; if (n <= 219) return 0; return 3;
}
function scorePulse(v) {
  if (v == null || v === '') return null;
  const n = Number(v);
  if (n <= 40) return 3; if (n <= 50) return 1; if (n <= 90) return 0; if (n <= 110) return 1; if (n <= 130) return 2; return 3;
}
function scoreTemp(v) {
  if (v == null || v === '') return null;
  const n = Number(v);
  if (n <= 35.0) return 3; if (n <= 36.0) return 1; if (n <= 38.0) return 0; if (n <= 39.0) return 1; return 2;
}
function scoreConscious(c) {
  const s = String(c || 'alert').toLowerCase();
  return /^(a|alert|c|confus|v|voice|p|pain|u|unresp)/.test(s) && !/^(a|alert)/.test(s) ? 3 : 0;
}

function news2(v = {}) {
  const parts = {
    resp: scoreResp(v.resp_rate),
    spo2: scoreSpo2(v.spo2),
    oxygen: v.on_oxygen ? 2 : 0,
    sbp: scoreSbp(v.bp_sys),
    pulse: scorePulse(v.pulse),
    conscious: scoreConscious(v.consciousness),
    temp: scoreTemp(v.temp),
  };
  const scored = Object.values(parts).filter((x) => x !== null);
  if (!scored.length) return { score: null, band: 'no_data', parts, advice: 'Vitals daalein', red_flag: false };
  const total = scored.reduce((a, b) => a + b, 0);
  const single3 = Object.entries(parts).some(([k, x]) => x === 3 && k !== 'oxygen');
  let band = 'low', advice = 'Routine observation in 4-6 hours.';
  if (total >= 7) { band = 'high'; advice = 'Emergency: call the doctor now, continuous monitoring, consider shifting.'; }
  else if (total >= 5) { band = 'medium'; advice = 'Urgent: doctor review within 30 minutes, hourly observations.'; }
  else if (single3) { band = 'low_medium'; advice = 'One parameter is critical: doctor review within an hour.'; }
  else if (total >= 1) { band = 'low'; advice = 'Observe every 4-6 hours, repeat the score.'; }
  return { score: total, band, parts, advice, red_flag: total >= 5 || single3 };
}

// Daily aggregate for the OPD board: how many patients scored high today.
function bandColor(band) {
  return ({ high: 'critical', medium: 'warn', low_medium: 'warn', low: 'ok', no_data: 'muted' })[band] || 'muted';
}

module.exports = { news2, bandColor };
