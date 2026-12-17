// Real parsers for medical device protocols used by the Clinic Edge Agent / ingest API.

// ---------- HL7 v2.x (ORU^R01) ----------
// Returns { patientId, orderId, results:[{code,name,value,unit,flag}] }
function parseHL7(msg) {
  const segs = String(msg).split(/\r\n|\r|\n/).filter(Boolean);
  const out = { patientId: null, orderId: null, sampleBarcode: null, results: [] };
  for (const s of segs) {
    const f = s.split('|');
    if (f[0] === 'PID') out.patientId = (f[3] || '').split('^')[0] || null;
    if (f[0] === 'OBR') { out.orderId = (f[2] || '').split('^')[0] || null; out.sampleBarcode = (f[3] || '').split('^')[0] || out.orderId; }
    if (f[0] === 'OBX') {
      const id = (f[3] || '').split('^');
      out.results.push({ code: id[0], name: id[1] || id[0], value: f[5], unit: (f[6] || '').split('^')[0], flag: f[8] || '' });
    }
  }
  return out;
}

function hl7Ack(msg) {
  const msh = String(msg).split(/\r\n|\r|\n/)[0].split('|');
  const ctrl = msh[9] || '1';
  const ts = new Date().toISOString().replace(/[-:T]/g, '').slice(0, 14);
  return `\x0bMSH|^~\\&|YASHCLINIC|CLINIC|${msh[2] || ''}|${msh[3] || ''}|${ts}||ACK|${ctrl}|P|2.3\rMSA|AA|${ctrl}\r\x1c\r`;
}

// ---------- ASTM E1381/E1394 ----------
// H|\^&|||Analyzer^1.0\rP|1||UHID\rO|1|SAMPLEID||^^^GLUF\rR|1|^^^GLUF|95|mg/dL|70-100|N||F\rL|1|N
function parseASTM(msg) {
  const recs = String(msg).replace(/[\x02\x03\x04\x05\x06\x15\x17]/g, '').split(/\r\n|\r|\n/).filter(Boolean);
  const out = { patientId: null, orderId: null, sampleBarcode: null, results: [] };
  for (const rec of recs) {
    const f = rec.replace(/^\d(?=[HPORLC]\|)/, '').split('|');
    const t = f[0];
    if (t === 'P') out.patientId = (f[3] || f[2] || '').split('^')[0] || null;
    if (t === 'O') { out.orderId = (f[2] || '').split('^')[0] || null; out.sampleBarcode = out.orderId; }
    if (t === 'R') {
      const id = (f[2] || '').split('^');
      const code = id[3] || id[0];
      out.results.push({ code, name: code, value: f[3], unit: f[4], flag: f[6] || '' });
    }
  }
  return out;
}

// ---------- Vitals (BLE GATT standard profiles, decoded from raw bytes) ----------
// IEEE-11073 SFLOAT (16-bit)
function sfloat(lo, hi) {
  let raw = (hi << 8) | lo;
  let mant = raw & 0x0fff; let exp = raw >> 12;
  if (mant >= 0x0800) mant = -((0x0fff + 1) - mant);
  if (exp >= 0x08) exp = -((0x0f + 1) - exp);
  return mant * Math.pow(10, exp);
}
// Blood Pressure Measurement (0x2A35)
function decodeBP(bytes) {
  const flags = bytes[0]; const kpa = flags & 1;
  const sys = sfloat(bytes[1], bytes[2]), dia = sfloat(bytes[3], bytes[4]);
  let pulse = null; let idx = 7;
  if (flags & 2) idx += 7;
  if (flags & 4) { pulse = sfloat(bytes[idx], bytes[idx + 1]); }
  const k = kpa ? 7.50062 : 1;
  return { bp_sys: Math.round(sys * k), bp_dia: Math.round(dia * k), pulse: pulse ? Math.round(pulse) : null };
}
// PLX Spot-check (0x2A5E): flags, SpO2 SFLOAT, PR SFLOAT
function decodeSpO2(bytes) { return { spo2: Math.round(sfloat(bytes[1], bytes[2])), pulse: Math.round(sfloat(bytes[3], bytes[4])) }; }
// Health Thermometer (0x2A1C): flags, IEEE-11073 FLOAT (32-bit)
function float32(b0, b1, b2, b3) {
  let mant = (b2 << 16) | (b1 << 8) | b0; if (mant >= 0x800000) mant = -((0xffffff + 1) - mant);
  let exp = b3; if (exp >= 0x80) exp = -(0x100 - exp);
  return mant * Math.pow(10, exp);
}
function decodeTemp(bytes) {
  const flags = bytes[0]; let t = float32(bytes[1], bytes[2], bytes[3], bytes[4]);
  if (!(flags & 1) === false) t = (t - 32) * 5 / 9;
  return { temp: Math.round(t * 10) / 10 };
}
// Weight Scale (0x2A9D): flags, uint16 weight (0.005kg resolution SI)
function decodeWeight(bytes) { const raw = (bytes[2] << 8) | bytes[1]; return { weight: Math.round(raw * 0.005 * 10) / 10 }; }
// Glucose (simplified concentration kg/L SFLOAT)
function decodeGlucose(bytes) { const v = sfloat(bytes[10] ?? bytes[1], bytes[11] ?? bytes[2]); return { glucose: Math.round(v * 100000) }; }

const BLE_DECODERS = { bp: decodeBP, spo2: decodeSpO2, temp: decodeTemp, weight: decodeWeight, glucose: decodeGlucose };

// ---------- ECG: SCP-ECG / XML light parser ----------
function parseECGXml(xml) {
  const g = (re) => { const m = String(xml).match(re); return m ? m[1].trim() : null; };
  return {
    patientId: g(/<(?:PatientID|patient_id|PID)>([^<]+)</i),
    heartRate: Number(g(/<(?:HeartRate|VentricularRate|HR)>([^<]+)</i)) || null,
    pr: Number(g(/<(?:PRInterval|PR)>([^<]+)</i)) || null,
    qrs: Number(g(/<(?:QRSDuration|QRS)>([^<]+)</i)) || null,
    qt: Number(g(/<(?:QTInterval|QT)>([^<]+)</i)) || null,
    interpretation: g(/<(?:Interpretation|Diagnosis)>([^<]+)</i),
  };
}

// ---------- ZKTeco / eSSL ADMS push ----------
// ATTLOG lines: "PIN\tYYYY-MM-DD HH:MM:SS\tstatus\tverify\t..."
function parseADMS(body) {
  return String(body).split(/\r?\n/).filter(Boolean).map((l) => {
    const p = l.split('\t'); return { pin: p[0], time: p[1], status: p[2], verify: p[3] };
  }).filter((x) => x.pin && x.time);
}

// ---------- Clinical Decision Support ----------
function checkInteractions(drugRows, patient) {
  const alerts = [];
  const names = drugRows.map((d) => ({ n: d.name.toLowerCase(), g: (d.generic || '').toLowerCase(), c: (d.drug_class || '').toLowerCase(), i: (d.interacts || '').toLowerCase().split(',').filter(Boolean) }));
  for (let a = 0; a < names.length; a++) for (let b = a + 1; b < names.length; b++) {
    const A = names[a], B = names[b];
    const hit = A.i.find((x) => B.g.includes(x) || B.n.includes(x) || B.c.includes(x)) || B.i.find((x) => A.g.includes(x) || A.n.includes(x) || A.c.includes(x));
    if (hit) alerts.push({ severity: 'high', type: 'drug-drug', message: `${drugRows[a].name} + ${drugRows[b].name}: interaction (${hit})` });
  }
  const allergies = (patient?.allergies || '').toLowerCase().split(/[,;]/).map((s) => s.trim()).filter(Boolean);
  for (const d of drugRows) for (const al of allergies) {
    if (d.name.toLowerCase().includes(al) || (d.generic || '').toLowerCase().includes(al) || (d.drug_class || '').toLowerCase().includes(al))
      alerts.push({ severity: 'critical', type: 'allergy', message: `${d.name}: patient is allergic to ${al}` });
  }
  const dup = {};
  for (const d of drugRows) { const g = (d.generic || d.name).toLowerCase(); dup[g] = (dup[g] || 0) + 1; }
  for (const [g, c] of Object.entries(dup)) if (c > 1) alerts.push({ severity: 'medium', type: 'duplicate', message: `Duplicate therapy: ${g} prescribed ${c} times` });
  return alerts;
}

module.exports = { parseHL7, hl7Ack, parseASTM, BLE_DECODERS, parseECGXml, parseADMS, checkInteractions, decodeBP, decodeSpO2, decodeTemp, decodeWeight };
