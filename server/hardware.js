'use strict';
/**
 * Yash Clinic hardware catalog.
 *
 * Every clinic machine the software can talk to, grouped by what it does in the clinic.
 * Four famous companies per group, with the models that are actually sold in India.
 *
 * `base` is the dealer price we buy at (ex-GST, INR). The clinic price shown to the buyer is
 *   base + 5% service margin, then 18% GST on that total.
 * Prices are indicative for Dec 2026 and move with the dealer; the quote route always
 * recomputes from `base` so nothing is ever hard-coded twice.
 */

const MARGIN_PCT = 5;
const GST_PCT = 18;

function quote(base) {
  if (base == null) return { base: null, margin: null, gst: null, final: null, on_request: true };
  const margin = Math.round(base * MARGIN_PCT) / 100;
  const taxable = base + margin;
  const gst = Math.round(taxable * GST_PCT) / 100;
  return {
    base: Math.round(base),
    margin: Math.round(margin),
    gst: Math.round(gst),
    final: Math.round(taxable + gst),
    on_request: false,
  };
}

// protocol: how the machine reaches the clinic server. lan => needs IP + port on the clinic network.
const CATALOG = [
  {
    id: 'ecg',
    label: 'ECG machine',
    hint: '12-lead / 3-channel ECG, report seedha patient ke file mein',
    icon: 'ecg',
    protocol: 'USB / LAN (PDF + XML auto-import)',
    lan: false,
    brands: [
      { brand: 'BPL', models: [
        { model: 'Cardiart 6208 View (3-channel)', base: 54000, note: 'Sabse common clinic ECG, USB se PDF' },
        { model: 'Cardiart 9108 (12-channel)', base: 115000, note: '12-lead, LAN + USB' },
      ] },
      { brand: 'Contec', models: [
        { model: 'ECG1200G (12-lead)', base: 42000, note: 'Value 12-lead, USB + LAN' },
        { model: 'ECG100G (single channel)', base: 18500, note: 'Chhota clinic ke liye' },
      ] },
      { brand: 'Schiller', models: [
        { model: 'Cardiovit ET-2', base: 195000, note: 'Premium, DICOM + LAN' },
      ] },
      { brand: 'Nihon Kohden', models: [
        { model: 'Cardiofax GEM ECG-1150', base: 210000, note: 'Hospital grade, LAN' },
      ] },
    ],
  },
  {
    id: 'vitals',
    label: 'Vitals (BP, SpO2, temp, weight)',
    hint: 'Triage room ki machine, reading apne aap patient se jud jaati hai',
    icon: 'vitals',
    protocol: 'BLE GATT / USB (Edge Agent)',
    lan: false,
    brands: [
      { brand: 'Omron', models: [
        { model: 'HEM-7156T BP monitor', base: 2600, note: 'Bluetooth BP' },
        { model: 'HBP-1320 professional BP', base: 9800, note: 'Clinic grade BP' },
        { model: 'HN-300T2 weighing scale', base: 3400, note: 'Bluetooth weight' },
      ] },
      { brand: 'Contec', models: [
        { model: 'CMS5100 vitals monitor (3-para)', base: 28000, note: 'BP + SpO2 + pulse ek screen' },
        { model: 'CMS50D+ pulse oximeter', base: 2400, note: 'Bluetooth SpO2' },
        { model: 'SP10 spirometer', base: 21000, note: 'PFT, USB' },
      ] },
      { brand: 'Philips', models: [
        { model: 'SureSigns VS2+ vitals monitor', base: 125000, note: 'Premium vitals, LAN' },
      ] },
      { brand: 'Rossmax', models: [
        { model: 'X5 BP monitor', base: 2900, note: 'Bluetooth BP' },
        { model: 'FT-09 IR thermometer', base: 1900, note: 'Contactless temp' },
      ] },
    ],
  },
  {
    id: 'poc',
    label: 'Point-of-care (glucometer, rapid tests)',
    hint: 'Sugar aur rapid test reading seedha file mein',
    icon: 'poc',
    protocol: 'BLE GATT',
    lan: false,
    brands: [
      { brand: 'Roche', models: [
        { model: 'Accu-Chek Guide', base: 1700, note: 'Bluetooth sugar meter' },
        { model: 'Accu-Chek Active', base: 1150, note: 'Strip + meter' },
      ] },
      { brand: 'OneTouch', models: [
        { model: 'Select Plus Flex', base: 1450, note: 'Bluetooth sugar meter' },
      ] },
      { brand: 'Dr. Morepen', models: [
        { model: 'Gluco One BG-03', base: 850, note: 'Budget sugar meter' },
      ] },
      { brand: 'Contour', models: [
        { model: 'Contour Plus One', base: 1600, note: 'Bluetooth sugar meter' },
      ] },
    ],
  },
  {
    id: 'lab',
    label: 'Lab analyzer',
    hint: 'Hematology / biochemistry, report HL7-ASTM se seedha lab module mein',
    icon: 'lab',
    protocol: 'HL7 v2.x over TCP / ASTM RS-232',
    lan: true,
    brands: [
      { brand: 'Mindray', models: [
        { model: 'BC-10 (3-part CBC)', base: 165000, note: '20 parameter CBC, HL7 LAN' },
        { model: 'BA-88A semi-auto biochemistry', base: 135000, note: 'ASTM serial' },
      ] },
      { brand: 'Erba (Transasia)', models: [
        { model: 'XL-200 biochemistry', base: 380000, note: 'Fully auto, ASTM' },
        { model: 'H-360 hematology', base: 120000, note: '3-part CBC' },
      ] },
      { brand: 'Sysmex', models: [
        { model: 'XN-330 hematology', base: 950000, note: '5-part CBC, HL7' },
      ] },
      { brand: 'Roche', models: [
        { model: 'Urisys 1100 urine analyzer', base: 120000, note: 'Urine strip, serial' },
      ] },
    ],
  },
  {
    id: 'imaging',
    label: 'Imaging (X-ray / USG)',
    hint: 'DICOM se patient ki report aur film attach',
    icon: 'imaging',
    protocol: 'DICOM C-STORE',
    lan: true,
    brands: [
      { brand: 'GE', models: [{ model: 'Optima XR200amx X-ray', base: 1450000, note: 'DICOM digital X-ray' }] },
      { brand: 'Siemens', models: [{ model: 'Multix Impact X-ray', base: 1850000, note: 'DICOM' }] },
      { brand: 'Philips', models: [{ model: 'Affiniti 50 USG', base: 1250000, note: 'DICOM ultrasound' }] },
      { brand: 'Samsung', models: [{ model: 'HS40 USG', base: 780000, note: 'DICOM ultrasound' }] },
    ],
  },
  {
    id: 'dental',
    label: 'Dental chair / intraoral',
    hint: 'Odontogram ke saath chair aur camera',
    icon: 'dental',
    protocol: 'USB (photos) / LAN',
    lan: false,
    brands: [
      { brand: 'Confident', models: [
        { model: 'Penta dental chair', base: 245000, note: 'Indian workhorse chair' },
        { model: 'Intraoral camera', base: 28000, note: 'USB, photo seedha odontogram mein' },
      ] },
      { brand: 'Gnatus', models: [{ model: 'S500 dental chair', base: 320000, note: 'Brazil make' }] },
      { brand: 'Dentsply Sirona', models: [{ model: 'Intego chair', base: 950000, note: 'Premium, LAN' }] },
      { brand: 'Runyes', models: [{ model: 'RJ-A6 chair', base: 210000, note: 'Value chair' }] },
    ],
  },
  {
    id: 'biometric',
    label: 'Biometric attendance',
    hint: 'Staff punch, attendance apne aap HR module mein',
    icon: 'biometric',
    protocol: 'HTTP Push (ADMS / iclock)',
    lan: true,
    brands: [
      { brand: 'eSSL', models: [
        { model: 'X990 fingerprint', base: 13500, note: 'Sabse common, ADMS push' },
        { model: 'Face Mark face + finger', base: 18000, note: 'Face + finger' },
      ] },
      { brand: 'ZKTeco', models: [
        { model: 'K40 fingerprint', base: 9500, note: 'Budget, iclock push' },
        { model: 'SpeedFace V5L', base: 32000, note: 'Face + mask detection' },
      ] },
      { brand: 'Realtime', models: [{ model: 'T502 fingerprint', base: 8500, note: 'Budget push terminal' }] },
      { brand: 'Matrix', models: [{ model: 'COSEC ARGO FACE', base: 45000, note: 'Premium face terminal' }] },
    ],
  },
  {
    id: 'cctv',
    label: 'CCTV camera + NVR',
    hint: 'Waiting area, reception, pharmacy; admin console se live',
    icon: 'cctv',
    protocol: 'RTSP / ONVIF',
    lan: true,
    brands: [
      { brand: 'Hikvision', models: [
        { model: 'DS-2CD1123G0E-I 2MP dome', base: 2100, note: 'Indoor dome, RTSP' },
        { model: 'DS-7608NI-K1 8-ch NVR', base: 9500, note: '8 channel recording' },
      ] },
      { brand: 'CP Plus', models: [
        { model: 'CP-UNC-DA21PL3 2MP dome', base: 2600, note: 'Indoor dome' },
        { model: 'CP-UNR-108F1 8-ch NVR', base: 8900, note: '8 channel' },
      ] },
      { brand: 'Dahua', models: [{ model: 'IPC-HDBW1230E 2MP dome', base: 2400, note: 'RTSP / ONVIF' }] },
      { brand: 'Godrej', models: [{ model: 'STP-E20 2MP dome', base: 2900, note: 'Indian support' }] },
    ],
  },
  {
    id: 'desk',
    label: 'Front desk (bill printer, scanner)',
    hint: 'Reception counter: bill print aur patient card scan',
    icon: 'desk',
    protocol: 'USB / LAN (Windows driver)',
    lan: false,
    brands: [
      { brand: 'TVS Electronics', models: [{ model: 'RP 3230 thermal printer', base: 9200, note: '58mm bill printer' }] },
      { brand: 'Epson', models: [{ model: 'TM-T82 thermal printer', base: 13500, note: '80mm, LAN + USB' }] },
      { brand: 'Honeywell', models: [{ model: 'Voyager 1250g barcode scanner', base: 3900, note: 'USB scanner' }] },
      { brand: 'Zebra', models: [{ model: 'DS2208 barcode scanner', base: 6800, note: 'USB scanner' }] },
    ],
  },
  {
    id: 'display',
    label: 'Queue TV / display',
    hint: 'Waiting area ka token board',
    icon: 'display',
    protocol: 'Browser (/board) - koi wiring nahi',
    lan: false,
    brands: [
      { brand: 'Samsung', models: [{ model: '43" Crystal 4K', base: 28000, note: 'Browser kholo, board chalu' }] },
      { brand: 'LG', models: [{ model: '43UR7500 4K', base: 27500, note: 'Browser board' }] },
      { brand: 'Panasonic', models: [{ model: '43" 4K TH-43MX', base: 26000, note: 'Browser board' }] },
      { brand: 'Sony', models: [{ model: 'Bravia KD-43X74L', base: 42000, note: 'Browser board' }] },
    ],
  },
];

function catalog() {
  return CATALOG.map((c) => ({
    id: c.id,
    label: c.label,
    hint: c.hint,
    icon: c.icon,
    protocol: c.protocol,
    lan: c.lan,
    brands: c.brands.map((b) => ({
      brand: b.brand,
      models: b.models.map((m) => ({
        id: `${c.id}:${b.brand}:${m.model}`.toLowerCase().replace(/[^a-z0-9:]+/g, '-'),
        model: m.model,
        note: m.note,
        price: quote(m.base),
      })),
    })),
  }));
}

function findModel(catalogId) {
  for (const c of CATALOG) {
    for (const b of c.brands) {
      for (const m of b.models) {
        const id = `${c.id}:${b.brand}:${m.model}`.toLowerCase().replace(/[^a-z0-9:]+/g, '-');
        if (id === String(catalogId).toLowerCase()) {
          return { category: c, brand: b.brand, model: m, price: quote(m.base), protocol: c.protocol, lan: c.lan };
        }
      }
    }
  }
  return null;
}

module.exports = { catalog, quote, findModel, CATALOG, MARGIN_PCT, GST_PCT };
