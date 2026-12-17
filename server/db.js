const bcrypt = require('bcryptjs');
const path = require('path');

// ---- SQLite driver cascade -------------------------------------------------
// Shared hosting often ships a glibc older than the prebuilt better-sqlite3
// binary expects ("/lib64/libm.so.6: version GLIBC_x not found"). Fall back to
// Node's built-in SQLite so the clinic still runs on any Node 22.5+ host.
function normalise(v) {
  if (v === true) return 1;
  if (v === false) return 0;
  if (v === undefined) return null;
  return v;
}

function wrapNodeSqlite(raw) {
  return {
    driver: 'node:sqlite',
    exec: (sql) => raw.exec(sql),
    pragma: (sql) => raw.exec('PRAGMA ' + sql),
    prepare: (sql) => {
      const st = raw.prepare(sql);
      return {
        run: (...a) => st.run(...a.map(normalise)),
        get: (...a) => st.get(...a.map(normalise)),
        all: (...a) => st.all(...a.map(normalise)),
      };
    },
    close: () => raw.close(),
  };
}

function openDatabase(file) {
  const attempts = [];
  try {
    const Database = require('better-sqlite3');
    const raw = new Database(file);
    raw.driver = 'better-sqlite3';
    return raw;
  } catch (e) {
    attempts.push('better-sqlite3: ' + ((e && e.message) || e));
    console.error('[yash-clinic] better-sqlite3 unavailable:', (e && e.message) || e);
  }
  try {
    const { DatabaseSync } = require('node:sqlite');
    const wrapped = wrapNodeSqlite(new DatabaseSync(file));
    console.log('[yash-clinic] using built-in node:sqlite');
    return wrapped;
  } catch (e) {
    attempts.push('node:sqlite: ' + ((e && e.message) || e));
    console.error('[yash-clinic] node:sqlite unavailable:', (e && e.message) || e);
  }
  const err = new Error('Koi SQLite driver load nahi hua (' + attempts.join(' | ') + ')');
  throw err;
}

// ---- where the database lives ---------------------------------------------
// The app root is a Git checkout, so anything inside it can be replaced by a
// deploy. Keep patient data outside the checkout: DB_PATH, else a data folder in
// the hosting account's home directory, else the old in-checkout file.
const fs = require('fs');
const os = require('os');

function pickDbFile() {
  if (process.env.DB_PATH) return { file: process.env.DB_PATH, external: true };
  const legacy = path.join(__dirname, 'yashclinic.db');
  const home = process.env.HOME || os.homedir();
  if (home) {
    const external = path.join(home, 'yashclinic-data', 'yashclinic.db');
    try {
      fs.mkdirSync(path.dirname(external), { recursive: true });
      fs.accessSync(path.dirname(external), fs.constants.W_OK);
      if (!fs.existsSync(external) && fs.existsSync(legacy)) {
        try {
          fs.copyFileSync(legacy, external);
          console.log('[yash-clinic] moved existing database to', external);
        } catch (e) {
          console.error('[yash-clinic] could not migrate database:', (e && e.message) || e);
        }
      }
      return { file: external, external: true };
    } catch (e) {
      console.error('[yash-clinic] external data folder not usable:', (e && e.message) || e);
    }
  }
  return { file: legacy, external: false };
}

const picked = pickDbFile();
const dbFile = picked.file;
console.log('[yash-clinic] database file:', dbFile, picked.external ? '(outside checkout)' : '(inside checkout)');
const db = openDatabase(dbFile);
const dbDriver = db.driver || 'unknown';
db.pragma('journal_mode = WAL');
db.pragma('foreign_keys = ON');

db.exec(`
CREATE TABLE IF NOT EXISTS clinics (
  id INTEGER PRIMARY KEY, name TEXT, city TEXT, phone TEXT, address TEXT, gstin TEXT
);
CREATE TABLE IF NOT EXISTS users (
  id INTEGER PRIMARY KEY AUTOINCREMENT, clinic_id INTEGER DEFAULT 1,
  name TEXT NOT NULL, phone TEXT UNIQUE NOT NULL, email TEXT, password TEXT NOT NULL,
  role TEXT NOT NULL, specialty TEXT, reg_no TEXT, fee INTEGER DEFAULT 0,
  commission_type TEXT DEFAULT 'percent', commission_value REAL DEFAULT 0,
  salary INTEGER DEFAULT 0, license_expiry TEXT, active INTEGER DEFAULT 1, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS patients (
  id INTEGER PRIMARY KEY AUTOINCREMENT, clinic_id INTEGER DEFAULT 1, uhid TEXT UNIQUE,
  name TEXT NOT NULL, age INTEGER, gender TEXT, phone TEXT NOT NULL, address TEXT,
  abha_id TEXT, abha_verified INTEGER DEFAULT 0, primary_phone_id INTEGER,
  blood_group TEXT, allergies TEXT, chronic TEXT, consent_signed INTEGER DEFAULT 0, consent_at TEXT,
  consent_sign TEXT, kyc_doc TEXT, user_id INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_pat_phone ON patients(phone);
CREATE TABLE IF NOT EXISTS doctor_slots (
  id INTEGER PRIMARY KEY AUTOINCREMENT, doctor_id INTEGER, weekday INTEGER, start TEXT, end TEXT, slot_minutes INTEGER DEFAULT 15
);
CREATE TABLE IF NOT EXISTS leaves (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, from_date TEXT, to_date TEXT, reason TEXT,
  status TEXT DEFAULT 'pending', substitute_id INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS appointment_requests (
  id INTEGER PRIMARY KEY AUTOINCREMENT, clinic_id INTEGER DEFAULT 1, name TEXT, phone TEXT,
  doctor_id INTEGER, preferred_date TEXT, slot TEXT, reason TEXT, channel TEXT DEFAULT 'clinic',
  status TEXT DEFAULT 'new', source TEXT DEFAULT 'website', created_at TEXT
);
CREATE TABLE IF NOT EXISTS appointments (
  id INTEGER PRIMARY KEY AUTOINCREMENT, clinic_id INTEGER DEFAULT 1, patient_id INTEGER, doctor_id INTEGER,
  date TEXT, time TEXT, channel TEXT DEFAULT 'walk-in', priority TEXT DEFAULT 'normal',
  token INTEGER, status TEXT DEFAULT 'booked', reason TEXT, room TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP,
  called_at TEXT, started_at TEXT, ended_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_appt_date ON appointments(date, doctor_id);
CREATE TABLE IF NOT EXISTS vitals (
  id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, appointment_id INTEGER,
  bp_sys INTEGER, bp_dia INTEGER, pulse INTEGER, spo2 INTEGER, temp REAL, height REAL, weight REAL, bmi REAL,
  glucose REAL, resp_rate INTEGER, source TEXT DEFAULT 'manual', device_id INTEGER,
  complaints TEXT, history TEXT, recorded_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS visits (
  id INTEGER PRIMARY KEY AUTOINCREMENT, appointment_id INTEGER, patient_id INTEGER, doctor_id INTEGER,
  template TEXT, exam TEXT, notes TEXT, diagnosis TEXT, icd10 TEXT, advice TEXT, follow_up_date TEXT,
  status TEXT DEFAULT 'open', created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS prescriptions (
  id INTEGER PRIMARY KEY AUTOINCREMENT, visit_id INTEGER, patient_id INTEGER, doctor_id INTEGER,
  items TEXT, language TEXT DEFAULT 'en', created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS documents (
  id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, visit_id INTEGER, kind TEXT, title TEXT,
  content TEXT, source TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS drugs (
  id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, generic TEXT, form TEXT, strength TEXT, price REAL, gst REAL DEFAULT 12,
  drug_class TEXT, interacts TEXT, barcode TEXT
);
CREATE TABLE IF NOT EXISTS drug_batches (
  id INTEGER PRIMARY KEY AUTOINCREMENT, drug_id INTEGER, batch_no TEXT, expiry TEXT, qty INTEGER, reorder_level INTEGER DEFAULT 20
);
CREATE TABLE IF NOT EXISTS lab_tests (
  id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, price REAL, params TEXT
);
CREATE TABLE IF NOT EXISTS lab_orders (
  id INTEGER PRIMARY KEY AUTOINCREMENT, visit_id INTEGER, patient_id INTEGER, doctor_id INTEGER, test_id INTEGER,
  status TEXT DEFAULT 'ordered', barcode TEXT, results TEXT, collected_at TEXT, reported_at TEXT,
  source TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS pharmacy_orders (
  id INTEGER PRIMARY KEY AUTOINCREMENT, visit_id INTEGER, patient_id INTEGER, prescription_id INTEGER,
  status TEXT DEFAULT 'pending', invoice_id INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS invoices (
  id INTEGER PRIMARY KEY AUTOINCREMENT, clinic_id INTEGER DEFAULT 1, patient_id INTEGER, visit_id INTEGER,
  kind TEXT DEFAULT 'opd', items TEXT, subtotal REAL, discount REAL DEFAULT 0, gst REAL DEFAULT 0, total REAL,
  paid REAL DEFAULT 0, payments TEXT, status TEXT DEFAULT 'unpaid', panel TEXT, insurance TEXT,
  doctor_id INTEGER, shift_closed INTEGER DEFAULT 0, created_by INTEGER, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS wallets (patient_id INTEGER PRIMARY KEY, balance REAL DEFAULT 0);
CREATE TABLE IF NOT EXISTS packages (
  id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, price REAL, includes TEXT, panel TEXT
);
CREATE TABLE IF NOT EXISTS devices (
  id INTEGER PRIMARY KEY AUTOINCREMENT, clinic_id INTEGER DEFAULT 1, name TEXT, category TEXT, model TEXT,
  protocol TEXT, host TEXT, port INTEGER, location TEXT, token TEXT UNIQUE, status TEXT DEFAULT 'offline',
  last_seen TEXT, last_payload TEXT, firmware TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS device_events (
  id INTEGER PRIMARY KEY AUTOINCREMENT, device_id INTEGER, kind TEXT, payload TEXT, patient_id INTEGER,
  linked_to TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS cameras (
  id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, zone TEXT, brand TEXT, rtsp_url TEXT, onvif_host TEXT,
  sensitive INTEGER DEFAULT 0, status TEXT DEFAULT 'online', last_seen TEXT, nvr TEXT
);
CREATE TABLE IF NOT EXISTS camera_audit (
  id INTEGER PRIMARY KEY AUTOINCREMENT, camera_id INTEGER, user_id INTEGER, action TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS video_bookmarks (
  id INTEGER PRIMARY KEY AUTOINCREMENT, camera_id INTEGER, event TEXT, note TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS footfall (
  id INTEGER PRIMARY KEY AUTOINCREMENT, zone TEXT, hour TEXT, count INTEGER, dwell_min REAL, date TEXT
);
CREATE TABLE IF NOT EXISTS attendance (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, date TEXT, check_in TEXT, check_out TEXT,
  source TEXT DEFAULT 'app', lat REAL, lng REAL, geo_ok INTEGER DEFAULT 1, overtime_min INTEGER DEFAULT 0
);
CREATE TABLE IF NOT EXISTS roster (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, date TEXT, shift TEXT
);
CREATE TABLE IF NOT EXISTS payroll (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, month TEXT, base REAL, deductions REAL, incentive REAL, net REAL,
  details TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS tasks (
  id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT, category TEXT, assigned_to INTEGER, due TEXT, done INTEGER DEFAULT 0,
  value TEXT, done_at TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS notifications (
  id INTEGER PRIMARY KEY AUTOINCREMENT, channel TEXT, to_phone TEXT, patient_id INTEGER, message TEXT,
  status TEXT DEFAULT 'queued', created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS audit_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, action TEXT, entity TEXT, entity_id INTEGER, detail TEXT,
  created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS branches (
  id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, city TEXT, phone TEXT, active INTEGER DEFAULT 1
);
CREATE TABLE IF NOT EXISTS reviews (
  id INTEGER PRIMARY KEY AUTOINCREMENT, patient_id INTEGER, rating INTEGER, comment TEXT, routed TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS video_rooms (
  id INTEGER PRIMARY KEY AUTOINCREMENT, appointment_id INTEGER, room TEXT, status TEXT DEFAULT 'scheduled', created_at TEXT DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT);
`);

// The clinic runs on India time. A UTC date is still yesterday until 05:30 IST,
// so bookings made early morning were filed under the previous day and never
// showed in today's queue.
const IST_OFFSET_MS = 5.5 * 60 * 60 * 1000;
const istDate = (d = new Date()) => new Date(d.getTime() + IST_OFFSET_MS).toISOString().slice(0, 10);
const today = () => istDate();
const J = JSON.stringify;

function seed() {
  if (db.prepare('SELECT COUNT(*) c FROM users').get().c > 0) return;
  const h = (p) => bcrypt.hashSync(p, 8);
  db.prepare(`INSERT OR IGNORE INTO clinics(id,name,city,phone,address,gstin) VALUES(1,'Yash Clinic','Indore','+91 98765 43210','12 MG Road, Indore, MP','23ABCDE1234F1Z5')`).run();
  db.prepare(`INSERT INTO branches(name,city,phone) VALUES('Yash Clinic - Main','Indore','+91 98765 43210'),('Yash Clinic - Vijay Nagar','Indore','+91 98765 43211')`).run();

  const u = db.prepare(`INSERT INTO users(name,phone,email,password,role,specialty,reg_no,fee,commission_type,commission_value,salary,license_expiry) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`);
  u.run('Manish', '9905846149', 'admin@yashclinic.in', h('Manish@2026'), 'admin', null, null, 0, 'fixed', 0, 80000, null);
  u.run('Dr. Yash Sharma', '9000000002', 'yash@yashclinic.in', h('doctor123'), 'doctor', 'General Physician', 'MP-NMC-48213', 500, 'percent', 60, 0, '2027-03-31');
  u.run('Dr. Neha Verma', '9000000003', 'neha@yashclinic.in', h('doctor123'), 'doctor', 'Pediatrician', 'MP-NMC-51877', 600, 'percent', 55, 0, '2026-12-31');
  u.run('Dr. Rohit Jain', '9000000004', 'rohit@yashclinic.in', h('doctor123'), 'doctor', 'Dentist', 'MP-DCI-20991', 400, 'per_patient', 150, 0, '2027-08-15');
  u.run('Priya Reception', '9000000005', 'priya@yashclinic.in', h('desk123'), 'reception', null, null, 0, 'fixed', 0, 22000, null);
  u.run('Sunita Nurse', '9000000006', 'sunita@yashclinic.in', h('nurse123'), 'nurse', null, 'NRC-77231', 0, 'fixed', 0, 28000, '2026-12-28');
  u.run('Amit Pharmacist', '9000000007', 'amit@yashclinic.in', h('pharma123'), 'pharmacy', null, 'PCI-33120', 0, 'fixed', 0, 30000, '2027-05-01');
  u.run('Kavita Lab Tech', '9000000008', 'kavita@yashclinic.in', h('lab123'), 'lab', null, 'DMLT-9921', 0, 'fixed', 0, 26000, '2027-01-20');
  u.run('Ramesh Housekeeping', '9000000009', null, h('staff123'), 'support', null, null, 0, 'fixed', 0, 14000, null);

  const ds = db.prepare('INSERT INTO doctor_slots(doctor_id,weekday,start,end,slot_minutes) VALUES(?,?,?,?,?)');
  for (const w of [1, 2, 3, 4, 5, 6]) {
    ds.run(2, w, '10:00', '14:00', 15); ds.run(2, w, '17:00', '20:00', 15);
    ds.run(3, w, '11:00', '15:00', 15);
    ds.run(4, w, '10:00', '13:00', 30); ds.run(4, w, '16:00', '19:00', 30);
  }

  const pat = db.prepare(`INSERT INTO patients(uhid,name,age,gender,phone,address,blood_group,allergies,chronic,consent_signed,consent_at,abha_id,abha_verified) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)`);
  const nowIso = new Date().toISOString();
  pat.run('YC-000001', 'Ramesh Patel', 54, 'Male', '9811111111', 'Vijay Nagar, Indore', 'B+', 'Penicillin', 'Diabetes, Hypertension', 1, nowIso, '91-1234-5678-9012', 1);
  pat.run('YC-000002', 'Sita Patel', 50, 'Female', '9811111111', 'Vijay Nagar, Indore', 'O+', '', 'Hypothyroid', 1, nowIso, null, 0);
  pat.run('YC-000003', 'Aarav Mehta', 6, 'Male', '9822222222', 'Palasia, Indore', 'A+', 'Peanuts', '', 1, nowIso, null, 0);
  pat.run('YC-000004', 'Kiran Joshi', 34, 'Female', '9833333333', 'Rau, Indore', 'AB+', '', '', 1, nowIso, null, 0);
  db.prepare('UPDATE patients SET primary_phone_id=1 WHERE phone=?').run('9811111111');
  db.prepare(`INSERT INTO users(name,phone,email,password,role) VALUES('Ramesh Patel','9811111111',NULL,?,'patient')`).run(h('patient123'));
  db.prepare('UPDATE patients SET user_id=(SELECT id FROM users WHERE phone=?) WHERE phone=?').run('9811111111', '9811111111');

  const dr = db.prepare('INSERT INTO drugs(name,generic,form,strength,price,gst,drug_class,interacts,barcode) VALUES(?,?,?,?,?,?,?,?,?)');
  const drugs = [
    ['Dolo 650', 'Paracetamol', 'Tablet', '650mg', 2.2, 12, 'analgesic', '', '8901001'],
    ['Crocin Advance', 'Paracetamol', 'Tablet', '500mg', 2.0, 12, 'analgesic', '', '8901002'],
    ['Augmentin 625', 'Amoxicillin+Clavulanate', 'Tablet', '625mg', 22.0, 12, 'penicillin', 'warfarin', '8901003'],
    ['Amoxil 500', 'Amoxicillin', 'Capsule', '500mg', 9.0, 12, 'penicillin', 'warfarin,methotrexate', '8901004'],
    ['Azithral 500', 'Azithromycin', 'Tablet', '500mg', 24.0, 12, 'macrolide', 'warfarin', '8901005'],
    ['Pan 40', 'Pantoprazole', 'Tablet', '40mg', 8.5, 12, 'ppi', '', '8901006'],
    ['Metformin 500', 'Metformin', 'Tablet', '500mg', 1.8, 5, 'antidiabetic', 'alcohol', '8901007'],
    ['Glimepiride 2', 'Glimepiride', 'Tablet', '2mg', 5.0, 5, 'antidiabetic', 'aspirin', '8901008'],
    ['Telma 40', 'Telmisartan', 'Tablet', '40mg', 7.5, 12, 'arb', 'ibuprofen,diclofenac', '8901009'],
    ['Amlodipine 5', 'Amlodipine', 'Tablet', '5mg', 2.5, 12, 'ccb', '', '8901010'],
    ['Ecosprin 75', 'Aspirin', 'Tablet', '75mg', 1.5, 12, 'antiplatelet', 'warfarin,glimepiride,ibuprofen', '8901011'],
    ['Brufen 400', 'Ibuprofen', 'Tablet', '400mg', 2.8, 12, 'nsaid', 'telmisartan,aspirin,warfarin', '8901012'],
    ['Voveran 50', 'Diclofenac', 'Tablet', '50mg', 3.2, 12, 'nsaid', 'telmisartan,warfarin', '8901013'],
    ['Cetirizine 10', 'Cetirizine', 'Tablet', '10mg', 1.2, 12, 'antihistamine', 'alcohol', '8901014'],
    ['Montair LC', 'Montelukast+Levocetirizine', 'Tablet', '10/5mg', 14.0, 12, 'antihistamine', '', '8901015'],
    ['Ondem 4', 'Ondansetron', 'Tablet', '4mg', 3.5, 12, 'antiemetic', '', '8901016'],
    ['ORS Powder', 'Oral Rehydration Salts', 'Sachet', '21g', 18.0, 5, 'electrolyte', '', '8901017'],
    ['Zincovit', 'Multivitamin+Zinc', 'Tablet', '', 6.0, 12, 'supplement', '', '8901018'],
    ['Calpol Syrup', 'Paracetamol', 'Syrup', '250mg/5ml', 45.0, 12, 'analgesic', '', '8901019'],
    ['Thyronorm 50', 'Levothyroxine', 'Tablet', '50mcg', 2.9, 12, 'thyroid', '', '8901020'],
    ['Warfarin 5', 'Warfarin', 'Tablet', '5mg', 3.0, 12, 'anticoagulant', 'aspirin,ibuprofen,diclofenac,amoxicillin,azithromycin', '8901021'],
    ['Atorva 10', 'Atorvastatin', 'Tablet', '10mg', 6.5, 12, 'statin', '', '8901022'],
    ['Betadine Gargle', 'Povidone Iodine', 'Liquid', '2%', 85.0, 12, 'antiseptic', '', '8901023'],
    ['Metrogyl 400', 'Metronidazole', 'Tablet', '400mg', 2.6, 12, 'antibiotic', 'alcohol,warfarin', '8901024'],
  ];
  const bt = db.prepare('INSERT INTO drug_batches(drug_id,batch_no,expiry,qty,reorder_level) VALUES(?,?,?,?,?)');
  drugs.forEach((d, i) => {
    dr.run(...d);
    bt.run(i + 1, 'B' + (1000 + i), '2027-' + String((i % 12) + 1).padStart(2, '0') + '-28', 40 + (i * 13) % 200, 30);
  });
  bt.run(1, 'B0999', '2027-01-10', 15, 30);
  bt.run(5, 'B0998', '2027-01-05', 8, 30);

  const lt = db.prepare('INSERT INTO lab_tests(name,price,params) VALUES(?,?,?)');
  lt.run('CBC (Complete Blood Count)', 350, J([
    { code: 'HGB', name: 'Hemoglobin', unit: 'g/dL', low: 12, high: 16 }, { code: 'WBC', name: 'WBC Count', unit: '/cumm', low: 4000, high: 11000 },
    { code: 'PLT', name: 'Platelets', unit: 'lakh/cumm', low: 1.5, high: 4.5 }, { code: 'RBC', name: 'RBC Count', unit: 'mil/cumm', low: 4.0, high: 5.5 }]));
  lt.run('Blood Sugar Fasting', 80, J([{ code: 'GLUF', name: 'Glucose Fasting', unit: 'mg/dL', low: 70, high: 100 }]));
  lt.run('HbA1c', 450, J([{ code: 'A1C', name: 'HbA1c', unit: '%', low: 4, high: 5.6 }]));
  lt.run('Lipid Profile', 600, J([
    { code: 'CHOL', name: 'Total Cholesterol', unit: 'mg/dL', low: 0, high: 200 }, { code: 'TRIG', name: 'Triglycerides', unit: 'mg/dL', low: 0, high: 150 },
    { code: 'HDL', name: 'HDL', unit: 'mg/dL', low: 40, high: 90 }, { code: 'LDL', name: 'LDL', unit: 'mg/dL', low: 0, high: 100 }]));
  lt.run('Liver Function Test', 700, J([
    { code: 'SGOT', name: 'SGOT (AST)', unit: 'U/L', low: 5, high: 40 }, { code: 'SGPT', name: 'SGPT (ALT)', unit: 'U/L', low: 7, high: 56 }, { code: 'BILT', name: 'Bilirubin Total', unit: 'mg/dL', low: 0.2, high: 1.2 }]));
  lt.run('Kidney Function Test', 650, J([
    { code: 'CREA', name: 'Creatinine', unit: 'mg/dL', low: 0.6, high: 1.3 }, { code: 'UREA', name: 'Urea', unit: 'mg/dL', low: 15, high: 40 }, { code: 'UA', name: 'Uric Acid', unit: 'mg/dL', low: 3.5, high: 7.2 }]));
  lt.run('Thyroid Profile (TSH)', 400, J([{ code: 'TSH', name: 'TSH', unit: 'uIU/mL', low: 0.4, high: 4.5 }]));
  lt.run('Urine Routine', 120, J([{ code: 'PH', name: 'pH', unit: '', low: 4.5, high: 8 }, { code: 'SG', name: 'Specific Gravity', unit: '', low: 1.005, high: 1.03 }]));
  lt.run('Dengue NS1', 700, J([{ code: 'NS1', name: 'NS1 Antigen', unit: 'index', low: 0, high: 1 }]));

  const pk = db.prepare('INSERT INTO packages(name,price,includes,panel) VALUES(?,?,?,?)');
  pk.run('Basic Health Checkup', 999, J(['CBC', 'Blood Sugar Fasting', 'Urine Routine', 'Consultation']), null);
  pk.run('Diabetes Care Package', 1499, J(['HbA1c', 'Blood Sugar Fasting', 'Lipid Profile', 'Kidney Function Test', 'Consultation']), null);
  pk.run('Corporate Executive Checkup', 2499, J(['CBC', 'Lipid Profile', 'LFT', 'KFT', 'Thyroid', 'ECG', 'Consultation']), 'Corporate');

  const dv = db.prepare('INSERT INTO devices(name,category,model,protocol,host,port,location,token,status,last_seen) VALUES(?,?,?,?,?,?,?,?,?,?)');
  dv.run('12-Lead ECG', 'ecg', 'Contec ECG1200G', 'Watched folder / USB-HID', '192.168.1.40', null, 'Procedure Room', 'dev_ecg_01', 'online', nowIso);
  dv.run('BP Monitor', 'vitals', 'Omron HEM-7156T', 'BLE GATT', null, null, 'Triage', 'dev_bp_01', 'online', nowIso);
  dv.run('Pulse Oximeter', 'vitals', 'Contec CMS50D+', 'BLE GATT', null, null, 'Triage', 'dev_spo2_01', 'online', nowIso);
  dv.run('IR Thermometer', 'vitals', 'Dr Trust IR', 'BLE GATT', null, null, 'Triage', 'dev_temp_01', 'online', nowIso);
  dv.run('Smart Weighing Scale', 'vitals', 'Omron HN-300T2', 'BLE GATT', null, null, 'Triage', 'dev_wt_01', 'online', nowIso);
  dv.run('Glucometer', 'poc', 'Accu-Chek Guide', 'BLE GATT', null, null, 'Triage', 'dev_glu_01', 'online', nowIso);
  dv.run('Spirometer', 'poc', 'Contec SP10', 'USB Serial', null, null, 'Procedure Room', 'dev_spiro_01', 'offline', null);
  dv.run('Hematology Analyzer', 'lab', 'Mindray BC-5000', 'HL7 v2.x over TCP', '192.168.1.50', 5000, 'Lab', 'dev_lab_hema', 'online', nowIso);
  dv.run('Biochemistry Analyzer', 'lab', 'Erba XL-200', 'ASTM E1381/E1394 RS-232', null, null, 'Lab', 'dev_lab_bio', 'online', nowIso);
  dv.run('X-Ray / USG (DICOM)', 'imaging', 'Orthanc PACS', 'DICOM C-STORE', '192.168.1.60', 4242, 'Imaging', 'dev_dicom_01', 'online', nowIso);
  dv.run('Biometric Terminal', 'biometric', 'eSSL / ZKTeco F22', 'HTTP Push (ADMS)', '192.168.1.70', 8080, 'Entrance', 'dev_bio_01', 'online', nowIso);

  const cm = db.prepare('INSERT INTO cameras(name,zone,brand,rtsp_url,onvif_host,sensitive,status,last_seen,nvr) VALUES(?,?,?,?,?,?,?,?,?)');
  cm.run('Reception Desk', 'Reception', 'Hikvision', 'rtsp://192.168.1.101:554/Streaming/Channels/101', '192.168.1.101', 0, 'online', nowIso, 'NVR-1');
  cm.run('Waiting Lounge', 'Waiting Room', 'CP Plus', 'rtsp://192.168.1.102:554/cam/realmonitor?channel=1', '192.168.1.102', 0, 'online', nowIso, 'NVR-1');
  cm.run('Pharmacy Counter', 'Pharmacy', 'Dahua', 'rtsp://192.168.1.103:554/cam/realmonitor?channel=1', '192.168.1.103', 0, 'online', nowIso, 'NVR-1');
  cm.run('Main Corridor', 'Corridor', 'Uniview', 'rtsp://192.168.1.104:554/unicast/c1/s1/live', '192.168.1.104', 0, 'online', nowIso, 'NVR-1');
  cm.run('Entrance', 'Entrance', 'Hikvision', 'rtsp://192.168.1.105:554/Streaming/Channels/101', '192.168.1.105', 0, 'online', nowIso, 'NVR-1');
  cm.run('Exam Room 1', 'Exam Room', 'Hikvision', null, '192.168.1.106', 1, 'masked', nowIso, 'NVR-1');
  cm.run('Server Room', 'Back Office', 'Dahua', 'rtsp://192.168.1.107:554/cam/realmonitor?channel=1', '192.168.1.107', 0, 'offline', null, 'NVR-1');

  const ff = db.prepare('INSERT INTO footfall(zone,hour,count,dwell_min,date) VALUES(?,?,?,?,?)');
  const base = [2, 4, 12, 18, 15, 9, 6, 8, 14, 17, 11, 5];
  for (let i = 0; i < 12; i++) ff.run('Waiting Room', String(9 + i).padStart(2, '0') + ':00', base[i], Math.round((8 + base[i] * 0.9) * 10) / 10, today());

  const tk = db.prepare('INSERT INTO tasks(title,category,assigned_to,due,value) VALUES(?,?,?,?,?)');
  tk.run('Autoclave sterilization cycle log', 'sterilization', 6, today(), null);
  tk.run('Biomedical waste disposal (yellow/red bags)', 'biomedical', 9, today(), null);
  tk.run('Vaccine fridge temperature check (2-8 C)', 'cold-chain', 6, today(), null);
  tk.run('Clean examination rooms', 'housekeeping', 9, today(), null);

  db.prepare('INSERT INTO video_bookmarks(camera_id,event,note) VALUES(3,?,?)').run('Cash drawer opened', 'Pharmacy cash drawer opened');

  const rs = db.prepare('INSERT INTO roster(user_id,date,shift) VALUES(?,?,?)');
  for (let d = 0; d < 7; d++) {
    const dt = new Date(Date.now() + d * 86400000).toISOString().slice(0, 10);
    [5, 6, 7, 8].forEach((id, i) => rs.run(id, dt, (i + d) % 2 === 0 ? 'morning' : 'evening'));
  }

  db.prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('geofence',?)").run(J({ lat: 22.7196, lng: 75.8577, radius: 150 }));
  db.prepare("INSERT OR REPLACE INTO settings(key,value) VALUES('upi_vpa','yashclinic@upi')").run();

  const ap = db.prepare('INSERT INTO appointments(patient_id,doctor_id,date,time,channel,priority,token,status,reason,room) VALUES(?,?,?,?,?,?,?,?,?,?)');
  ap.run(1, 2, today(), '10:00', 'whatsapp', 'senior', 1, 'waiting', 'Sugar and BP follow-up', 'Room 1');
  ap.run(4, 2, today(), '10:15', 'walk-in', 'normal', 2, 'booked', 'Fever 2 days', 'Room 1');
  ap.run(3, 3, today(), '11:00', 'website', 'normal', 1, 'booked', 'Cough and cold', 'Room 2');
}
seed();

// ---- additive migrations (safe to run on every boot) ----
(function migrate() {
  const cols = (t) => db.prepare('PRAGMA table_info(' + t + ')').all().map((c) => c.name);
  if (!cols('users').includes('biometric_pin')) db.exec('ALTER TABLE users ADD COLUMN biometric_pin TEXT');
  // seed demo PINs once so the terminal demo works: staff id 5..9 -> 1005..1009
  db.prepare("UPDATE users SET biometric_pin = '10' || printf('%02d', id) WHERE biometric_pin IS NULL AND role != 'patient'").run();
  if (!cols('devices').includes('offline_alerted')) db.exec('ALTER TABLE devices ADD COLUMN offline_alerted INTEGER DEFAULT 0');
  // a website request can be for the clinic or for a video consult
  if (!cols('appointment_requests').includes('channel')) db.exec("ALTER TABLE appointment_requests ADD COLUMN channel TEXT DEFAULT 'clinic'");
})();

module.exports = { db, today, dbDriver, dbFile, dbExternal: picked.external };
