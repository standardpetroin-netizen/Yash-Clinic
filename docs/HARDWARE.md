# Hardware integration — medical devices, analyzers, CCTV, biometric

The clinic never exposes devices to the internet. A small **Edge Agent** runs inside the clinic (mini PC, NUC or Raspberry Pi 4). It speaks to devices over USB / Bluetooth LE / serial / LAN, and pushes results to this server over **outbound HTTPS only** with a device token.

```
[BP cuff / SpO2 / thermometer / scale]  --BLE-->  ┐
[ECG machine / spirometer]              --USB--->  │
[Hematology / biochemistry analyzer]    --TCP----> ├─ Edge Agent ── outbound HTTPS ──> server /api/ingest/*
[CCTV NVR]                              --RTSP---> │     (device token per device)
[Biometric terminal]                    --HTTP---> ┘
```

Why this shape: no port forwarding, no public RTSP, no DICOM PACS on the internet, works behind any clinic router, and every device has its own revocable token.

> **Edge Agent ka code ab repo mein hai:** [`edge-agent/`](../edge-agent/README.md). Setup 5 minute ka hai, `node agent.js --check` se pehle test karein.

## Device registry

Each device row carries `category`, `protocol`, `host`, `port`, `location`, a unique `token`, and `status` / `last_seen` / `last_payload`. The admin screen shows online/offline, stale (> 15 min) and a real TCP connection test for LAN devices.

| Category | Examples | Protocol | Ingest endpoint |
|---|---|---|---|
| `ecg` | Contec ECG1200G, BPL Cardiart | Watched folder XML / SCP-ECG / PDF, USB HID | `POST /api/ingest/ecg` |
| `vitals` | Omron HEM-7156T, Contec CMS50D+, Dr Trust IR, Omron HN-300T2 | Bluetooth LE GATT standard profiles | `POST /api/ingest/vitals` |
| `poc` | Accu-Chek Guide, Contec SP10 spirometer | BLE / USB serial | `POST /api/ingest/vitals` |
| `lab` | Mindray BC-5000, Erba XL-200 | HL7 v2.x over TCP, ASTM E1381/E1394 over RS-232 | `POST /api/ingest/lab/hl7`, `/api/ingest/lab/astm` |
| `imaging` | X-ray CR, USG, dental RVG | DICOM C-STORE (Orthanc) | `POST /api/ingest/dicom` |
| `biometric` | eSSL / ZKTeco F22 | ADMS HTTP push | `POST /iclock/cdata` |

## Vitals (Bluetooth LE GATT)

The Edge Agent subscribes to the standard GATT characteristics and posts either the raw bytes or the decoded values.

```bash
curl -X POST https://clinic.example.com/api/ingest/vitals \
  -H "x-device-token: dev_bp_01" -H "content-type: application/json" \
  -d '{"kind":"bp","bytes":[0,120,0,80,0,0,0,0,0,0,0,72,0],"uhid":"YC-000001"}'
# -> {"ok":true,"decoded":{"bp_sys":120,"bp_dia":80,"pulse":null},"patient":"YC-000001"}
```

Decoders in `server/protocols.js`:

| `kind` | GATT characteristic | Output |
|---|---|---|
| `bp` | 0x2A35 Blood Pressure Measurement | `bp_sys`, `bp_dia`, `pulse` (IEEE-11073 SFLOAT, kPa or mmHg flag) |
| `spo2` | 0x2A5E PLX Spot-check | `spo2`, `pulse` |
| `temp` | 0x2A1C Health Thermometer | `temp` (°C/°F flag, FLOAT 32-bit) |
| `weight` | 0x2A9D Weight Scale | `weight` kg (0.005 kg resolution) |
| `glucose` | 0x2A18 Glucose Measurement | `glucose` mg/dL |

Already-decoded devices can simply post `{"values":{"bp_sys":128,"bp_dia":82,"pulse":74}}`.

The triage screen polls `/api/triage/live/:patientId` and auto-fills the fields, so the nurse only confirms. If no `uhid` is sent, the reading attaches to the patient currently in triage/consult.

## ECG

```bash
curl -X POST https://clinic.example.com/api/ingest/ecg \
  -H "x-device-token: dev_ecg_01" -H "content-type: application/json" \
  -d '{"xml":"<ECG><PatientID>YC-000001</PatientID><HeartRate>78</HeartRate><PR>160</PR><QRS>92</QRS><QT>400</QT><Interpretation>Normal sinus rhythm</Interpretation></ECG>",
       "samples":[0,12,80,4,-30,18,0],"pdf_base64":"..."}'
```

Stored as a patient document (`kind='ecg'`), linked to today's visit, shown in the doctor console with a waveform card and HR/PR/QRS/QT. The Edge Agent watches the ECG machine's export folder (USB or LAN share) and posts new files automatically.

## Lab analyzers

The Edge Agent forwards the analyzer's frames unchanged; the server parses, matches and flags.

HL7 v2.x (ORU^R01):

```bash
curl -X POST https://clinic.example.com/api/ingest/lab/hl7 \
  -H "x-device-token: dev_lab_bio" -H "content-type: text/plain" \
  --data-binary $'MSH|^~\\&|ERBA|LAB|YC|CLINIC|20261217||ORU^R01|M1|P|2.3\rPID|1||YC-000001\rOBR|1||LB312303124|A1C\rOBX|1|NM|A1C^HbA1c||8.4|%|4-5.6|H\r'
# returns an HL7 ACK (MSA|AA) + JSON match result
```

ASTM E1381/E1394:

```bash
curl -X POST https://clinic.example.com/api/ingest/lab/astm \
  -H "x-device-token: dev_lab_bio" -H "content-type: text/plain" \
  --data-binary $'H|\\^&|||Erba\rP|1||YC-000001\rO|1|LB312303124||^^^A1C\rR|1|^^^A1C|8.4|%||H\rL|1|N\r'
```

Matching order: sample barcode → pending order whose reference ranges cover the result codes → patient's latest pending order. Values get `N`/`H`/`L` flags from the test's reference ranges, and the patient gets a WhatsApp report notification.

## Imaging (DICOM)

Point the modality or Orthanc's `OnStableStudy` webhook at `/api/ingest/dicom` with the device token. PatientID is matched to UHID; the study metadata is attached to the patient as a `dicom` document.

## Biometric attendance

ZKTeco / eSSL ADMS push mode: set the server address in the device to `https://clinic.example.com` (port 443, no path). The device posts `ATTLOG` to `/iclock/cdata`, and `/iclock/getrequest` answers `OK`.

```
POST /iclock/cdata?SN=F22-001&table=ATTLOG
5\t2026-12-17 09:05:00\t0\t1
5\t2026-12-17 18:10:00\t1\t1
```

First punch = check-in, next = check-out, with overtime beyond 9 hours. Staff can also punch from the app inside the geo-fence (`/api/attendance/punch`, haversine vs clinic radius).

## CCTV

- Cameras are registered with RTSP URL and ONVIF host. The Edge Agent runs MediaMTX: it pulls RTSP from the NVR/camera and republishes WebRTC (WHEP) at `/relay/<cameraId>/whep` for the browser/app.
- `POST /api/cctv/cameras/:id/view` returns the relay path and writes `camera_audit`. Sensitive zones (exam rooms, back office) are refused for non-admin and masked in the UI.
- Event webhooks (`POST /api/cctv/event`) let an NVR, panic button or cash-drawer sensor create a bookmark tied to camera + time.
- Footfall: the Edge Agent's AI counter posts hourly counts/dwell to the `footfall` table (the admin screen charts peak hour, dwell and live occupancy).

## Commissioning checklist

1. `POST /api/devices` (admin) → copy the returned `token` into the Edge Agent config for that device.
2. Devices screen → connection test (LAN) or "Test" button in triage (vitals) to confirm the path.
3. ECG: run one export from the machine, confirm it appears in the patient's timeline.
4. Lab: run a control sample, confirm the order auto-fills with flags.
5. Biometric: punch once, confirm attendance row with source `biometric`.
6. CCTV: open a live view as reception (allowed zones) and as nurse (should be refused), check the audit log.
