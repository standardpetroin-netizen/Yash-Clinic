#!/usr/bin/env node
/* Yash Clinic Edge Agent
 * Runs on a clinic PC / mini server. Talks to devices on the LAN, USB-serial and the file system,
 * and pushes everything to the Yash Clinic server over OUTBOUND HTTPS only (no inbound ports).
 * Zero npm dependencies: Node 18+ is enough. Serial ports use the optional "serialport" package.
 *
 *   node agent.js            (reads ./config.json, see config.example.json)
 *   node agent.js --check    (tests the server link and every device token, then exits)
 *
 * If the internet drops, readings are queued in ./queue.jsonl and replayed in order when it returns.
 */
'use strict';
const fs = require('fs'); const path = require('path'); const net = require('net'); const http = require('http'); const https = require('https');

const CFG_PATH = process.env.AGENT_CONFIG || path.join(__dirname, 'config.json');
if (!fs.existsSync(CFG_PATH)) { console.error('config.json nahi mila. config.example.json ko copy karke bharein.'); process.exit(1); }
const cfg = JSON.parse(fs.readFileSync(CFG_PATH, 'utf8'));
const SERVER = String(cfg.server || '').replace(/\/$/, '');
const QUEUE = path.join(__dirname, 'queue.jsonl');
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);
let online = true; let flushing = false;

// ---------- transport ----------
function send(method, urlPath, deviceToken, body, contentType) {
  return new Promise((resolve, reject) => {
    const u = new URL(SERVER + urlPath); const lib = u.protocol === 'https:' ? https : http;
    const data = body === undefined ? null : (typeof body === 'string' ? body : JSON.stringify(body));
    const req = lib.request({ method, hostname: u.hostname, port: u.port || (u.protocol === 'https:' ? 443 : 80), path: u.pathname + u.search, timeout: 15000,
      headers: { 'x-device-token': deviceToken, 'Content-Type': contentType || 'application/json', ...(data ? { 'Content-Length': Buffer.byteLength(data) } : {}) } }, (res) => {
      let buf = ''; res.on('data', (c) => (buf += c)); res.on('end', () => (res.statusCode >= 200 && res.statusCode < 300 ? resolve(buf) : reject(Object.assign(new Error('HTTP ' + res.statusCode + ' ' + buf.slice(0, 120)), { status: res.statusCode }))));
    });
    req.on('timeout', () => req.destroy(new Error('timeout'))); req.on('error', reject); if (data) req.write(data); req.end();
  });
}
// 4xx means the server understood and refused (bad token, unknown patient): retrying will not help, so drop it.
async function push(item) {
  try { const r = await send('POST', item.path, item.token, item.body, item.type); if (!online) { online = true; log('server wapas mil gaya'); } return r; }
  catch (e) {
    if (e.status && e.status >= 400 && e.status < 500) { log('server ne reject kiya, drop:', item.path, e.message); return null; }
    if (online) { online = false; log('server unreachable, queue mein rakh rahe hain:', e.message); }
    fs.appendFileSync(QUEUE, JSON.stringify(item) + '\n'); return null;
  }
}
async function flushQueue() {
  if (flushing || !fs.existsSync(QUEUE)) return; flushing = true;
  try {
    const lines = fs.readFileSync(QUEUE, 'utf8').split('\n').filter(Boolean); if (!lines.length) { fs.unlinkSync(QUEUE); return; }
    const keep = []; let sent = 0;
    for (let i = 0; i < lines.length; i++) {
      try { const it = JSON.parse(lines[i]); await send('POST', it.path, it.token, it.body, it.type); sent++; }
      catch (e) { if (e.status && e.status >= 400 && e.status < 500) continue; keep.push(...lines.slice(i)); break; }
    }
    if (keep.length) fs.writeFileSync(QUEUE, keep.join('\n') + '\n'); else fs.unlinkSync(QUEUE);
    if (sent) log(`queue se ${sent} reading bhej di`);
  } finally { flushing = false; }
}
setInterval(flushQueue, 20000).unref();

// ---------- 1. watched folders (ECG / spirometer / PDF exports) ----------
// Each file is sent once. A sidecar .sent marker survives restarts. XML is posted as ECG data, PDF as a base64 document.
function watchFolder(w) {
  const dir = w.path; if (!fs.existsSync(dir)) { log('folder nahi mila:', dir); return; }
  const seen = new Set(fs.readdirSync(dir).filter((f) => f.endsWith('.sent')).map((f) => f.slice(0, -5)));
  const scan = async () => {
    for (const f of fs.readdirSync(dir)) {
      if (f.endsWith('.sent') || seen.has(f)) continue; const full = path.join(dir, f); const st = fs.statSync(full); if (!st.isFile()) continue;
      if (Date.now() - st.mtimeMs < 3000) continue; // still being written by the machine
      const ext = path.extname(f).toLowerCase(); const uhid = (f.match(/YC-\d{4,}/i) || [])[0] || (w.uhidFromFile ? null : undefined);
      let body;
      if (ext === '.xml') body = { uhid, xml: fs.readFileSync(full, 'utf8'), filename: f };
      else if (ext === '.pdf') body = { uhid, filename: f, pdf_base64: fs.readFileSync(full).toString('base64') };
      else continue;
      await push({ path: w.endpoint || '/api/ingest/ecg', token: w.token, body });
      fs.writeFileSync(full + '.sent', new Date().toISOString()); seen.add(f); log('file bheji:', f);
    }
  };
  setInterval(() => scan().catch((e) => log('scan error', e.message)), 4000).unref(); log('folder dekh rahe hain:', dir);
}

// ---------- 2. lab analyzers over TCP (HL7 MLLP, ASTM E1381) ----------
const VT = 0x0b, FS = 0x1c, CR = 0x0d, ENQ = 0x05, EOT = 0x04, STX = 0x02, ETX = 0x03, ACK = 0x06;
function listenAnalyzer(a) {
  const srv = net.createServer((sock) => {
    log(`${a.name}: analyzer juda`, sock.remoteAddress); let buf = Buffer.alloc(0); let astm = '';
    sock.on('data', async (chunk) => {
      buf = Buffer.concat([buf, chunk]);
      if (a.protocol === 'astm') {
        for (const b of chunk) {
          if (b === ENQ) sock.write(Buffer.from([ACK]));
          else if (b === EOT) { if (astm.trim()) { await push({ path: '/api/ingest/lab/astm', token: a.token, body: astm }); astm = ''; } }
        }
        const t = chunk.toString('latin1'); if (chunk.includes(STX)) { astm += t.replace(/[\x02\x03]/g, '').replace(/\r?\n?[0-9A-F]{2}\r?\n?$/, ''); sock.write(Buffer.from([ACK])); buf = Buffer.alloc(0); }
        return;
      }
      // MLLP: <VT> message <FS><CR>
      while (true) {
        const s = buf.indexOf(VT), e = buf.indexOf(FS); if (s === -1 || e === -1 || e < s) break;
        const msg = buf.slice(s + 1, e).toString('utf8'); buf = buf.slice(e + 2);
        const r = await push({ path: '/api/ingest/lab/hl7', token: a.token, body: msg, type: 'text/plain' });
        const ctrl = (msg.split(/\r|\n/)[0].split('|')[9]) || '1';
        sock.write(Buffer.concat([Buffer.from([VT]), Buffer.from(`MSH|^~\\&|YASHEDGE|CLINIC|${a.name}|LAB|${Date.now()}||ACK|${ctrl}|P|2.3\rMSA|AA|${ctrl}\r`), Buffer.from([FS, CR])]));
        if (r) log(`${a.name}: result gaya`, r.slice(-70).replace(/\s+/g, ' '));
      }
    });
    sock.on('error', () => {});
  });
  srv.listen(a.listenPort, '0.0.0.0', () => log(`${a.name}: ${String(a.protocol || 'hl7').toUpperCase()} sun raha hai :${a.listenPort}`));
}

// ---------- 3. serial devices (RS-232 / USB-serial analyzers, scales, ECG) ----------
function openSerial(d) {
  let SerialPort; try { ({ SerialPort } = require('serialport')); } catch { log(`${d.name}: serial ke liye "npm i serialport" chahiye (optional)`); return; }
  const port = new SerialPort({ path: d.port, baudRate: d.baud || 9600, autoOpen: false });
  let line = '';
  port.on('data', async (c) => { line += c.toString('latin1'); let i; while ((i = line.search(/\r\n|\n|\r/)) >= 0) { const l = line.slice(0, i).trim(); line = line.slice(i + 1); if (!l) continue;
    const values = parseSerialLine(l, d.format); if (values) await push({ path: '/api/ingest/vitals', token: d.token, body: { uhid: d.uhid || null, values } }); } });
  const reopen = () => port.open((e) => { if (e) { log(`${d.name}: port nahi khula (${e.message}), 10s mein retry`); setTimeout(reopen, 10000); } else log(`${d.name}: serial khula ${d.port}`); });
  port.on('close', () => setTimeout(reopen, 5000)); reopen();
}
// formats: "weight" -> "ST,GS, 72.4 kg"; "kv" -> "bp_sys=120,bp_dia=80,pulse=72"; "json" -> {"temp":98.4}
function parseSerialLine(l, fmt) {
  try {
    if (fmt === 'json') return JSON.parse(l);
    if (fmt === 'kv') return Object.fromEntries(l.split(',').map((p) => p.split('=')).map(([k, v]) => [k.trim(), Number(v)]).filter(([, v]) => !isNaN(v)));
    if (fmt === 'weight') { const m = l.match(/(\d+(?:\.\d+)?)\s*kg/i); return m ? { weight: Number(m[1]) } : null; }
  } catch { return null; }
  return null;
}

// ---------- 4. heartbeat so the admin's Live flow shows this device as live ----------
function heartbeat(list) { for (const d of list) push({ path: '/api/ingest/heartbeat', token: d.token, body: { agent: cfg.name || 'edge', at: new Date().toISOString() } }); }

// ---------- boot ----------
async function check() {
  let bad = 0;
  for (const d of [...(cfg.folders || []), ...(cfg.analyzers || []), ...(cfg.serial || [])]) {
    try { await send('POST', '/api/ingest/heartbeat', d.token, { agent: 'check' }); log('OK  ', d.name || d.path); } catch (e) { bad++; log('FAIL', d.name || d.path, e.message); }
  }
  process.exit(bad ? 1 : 0);
}
if (process.argv.includes('--check')) check();
else {
  log(`Yash Clinic Edge Agent chalu. Server: ${SERVER}`);
  (cfg.folders || []).forEach(watchFolder); (cfg.analyzers || []).forEach(listenAnalyzer); (cfg.serial || []).forEach(openSerial);
  const all = [...(cfg.folders || []), ...(cfg.analyzers || []), ...(cfg.serial || [])]; heartbeat(all); setInterval(() => heartbeat(all), 60000).unref();
  flushQueue();
}
