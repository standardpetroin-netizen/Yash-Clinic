# Yash Clinic — Smart OPD Clinic Management

Complete OPD clinic software: reception, smart queue, nurse triage, doctor EMR + e-prescription, pharmacy, laboratory, billing, HR/payroll, CCTV and medical-device integration. One Flutter app for every role, a web portal, a public marketing site and a waiting-room TV board.

```
app/      Flutter app (Android APK + web build) — "Yash Clinic"
server/   Node.js + Express + SQLite API, marketing site, web portal bundle, TV board
docs/     Feature list, hardware integration, deployment
```

## What is inside

| Part | Where | Notes |
|---|---|---|
| Flutter app | `app/` | One APK, role-based home: admin, doctor, reception, nurse, pharmacy, lab, patient |
| API server | `server/index.js` | ~60 REST endpoints, JWT auth, role guards |
| Database | `server/db.js` | SQLite (WAL). Schema + demo seed created on first run |
| Device protocols | `server/protocols.js` | HL7 v2.x, ASTM E1381/94, BLE GATT decoders, ECG XML, ZKTeco ADMS, CDSS |
| Marketing site | `server/public/site/` | Served at `/` |
| Web portal | `server/public/app/` | Prebuilt Flutter web, served at `/app/` |
| TV queue board | `server/public/board.html` | Served at `/board`, polls `/api/public/board` |
| APK downloads | `server/public/downloads/` | Served at `/downloads/` |

## Quick start (local)

```bash
cd server
npm install
PORT=8080 node index.js
# open http://localhost:8080        marketing site
# open http://localhost:8080/app/   web portal
# open http://localhost:8080/board  waiting-room board
```

Demo data (clinic, 4 doctors, staff, 24 drugs, 9 lab tests, 11 devices, 7 cameras) seeds itself on first boot. Delete `server/yashclinic.db` to reseed.

### Demo logins

| Role | Phone | Password |
|---|---|---|
| Admin | 9000000001 | admin123 |
| Doctor | 9000000002 | doctor123 |
| Reception | 9000000005 | desk123 |
| Nurse | 9000000006 | nurse123 |
| Pharmacy | 9000000007 | pharma123 |
| Lab | 9000000008 | lab123 |
| Patient | 9811111111 | patient123 |


## Live

| What | URL |
|---|---|
| Website | https://justdeal24x7.com |
| Web portal (same app in the browser) | https://justdeal24x7.com/app/ |
| Waiting-room TV board | https://justdeal24x7.com/board |
| API health | https://justdeal24x7.com/api/health |

Hosted on Hostinger (Node 22). The API, portal and board run on the Node app;
`server/public/site` is the marketing page. Deployment notes, including why a Git
pull alone can leave a 503 and how the app now recovers on its own, are in
[HOSTINGER.md](HOSTINGER.md).

The database opens through a driver cascade: `better-sqlite3` when the host's glibc
allows the prebuilt binary, otherwise Node's built-in `node:sqlite`. The live host
uses `node:sqlite` (its glibc is older than the prebuilt expects). `/api/health`
reports which driver is active.

## App build

```bash
cd app
flutter pub get
flutter build apk --release            # Android APK
flutter build web --release --base-href /app/   # web bundle for server/public/app
```

The app asks for the clinic server address on first launch (Settings on the login screen), so the same APK works against staging or production. To bake the address in:

```bash
flutter build apk --release --dart-define=API_BASE=https://clinic.example.com
```

## The clinic flow

```
Register (15 s, mobile lookup)
  → Token (priority queue, WhatsApp confirm)
  → Triage (vitals auto-filled from devices, complaint/allergy tags)
  → Consult (360° timeline, templates, Rx with CDSS, ICD-10, lab orders, certificates)
  → Pharmacy (e-orders, generic substitute, batch/FEFO stock, GST bill)
  → Lab (barcode, analyzer auto-populate, H/L flags, WhatsApp report)
  → Pay (cash / UPI QR / card / wallet / split, OTP discount, shift close, Tally export)
  → Patient app (live token, health locker, telemedicine, review routing)
```

## Roles and access

| Role | Screens |
|---|---|
| Admin | Dashboard, Reception, Staff & HR (attendance, roster, leave, payroll, payouts), Devices, CCTV |
| Doctor | Consult queue, EMR, Patients, Lab results, My work |
| Reception | Queue, booking, billing, wallet, roster, CCTV |
| Nurse | Triage with device capture, devices, tasks |
| Pharmacy | E-orders, inventory, counter sale |
| Lab | Orders, sample collection, result entry, analyzer auto-fill |
| Patient | Book for family, live token, health locker, visit summary, review |

Every write is recorded in `audit_log`; CCTV views are recorded in `camera_audit`.

## Hardware

The clinic runs a small **Edge Agent** on a local PC/Raspberry Pi. It talks to devices over USB/BLE/serial/LAN and pushes to this server over outbound HTTPS only — no inbound ports, no public exposure of devices or NVRs. See `docs/HARDWARE.md` for wiring, protocols and sample payloads.

## Docs

- `docs/FEATURES.md` — every module and screen, module by module
- `docs/HARDWARE.md` — device integration, protocols, ingest API, test payloads
- `docs/DEPLOY.md` — Hostinger / VPS deployment, env vars, backups, app release

## Security

JWT auth, bcrypt password hashes, role guards per endpoint, clinic-scoped records, audit trail, CCTV privacy masking, patient-scoped access in the patient app. Designed for DPDP Act 2023: consent capture with signature, purpose-limited access, audit of access.

## Disclaimer

This software supports clinical work; it is not a substitute for medical judgement. Drug interaction and allergy alerts are decision support only and must be verified by the treating doctor.

## Brand assets

`brand/` holds the logo: `logo.svg` (badge), `logo-light.svg` (white badge for blue surfaces),
`mark.svg` (mark only, for maskable icons) and `icon-1024.png`. The mark is a stethoscope cradling
a medical plus on a blue rounded badge; the same geometry is drawn in the app by `LogoMark`
(`app/lib/main.dart`) and inlined in the website nav and footer.
