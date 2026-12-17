# Deployment

## 1. Server (Hostinger Node.js or any VPS)

Requirements: Node 18+ (Node 20/22 recommended), a persistent disk for the SQLite file.

**Hostinger (hPanel)**

1. hPanel → Advanced → Node.js → Create application.
2. Application root: the `server/` folder of this repo. Startup file: `index.js`. Node version: 20 or 22.
3. Run `npm install` from hPanel, then Restart.
4. Add the environment variables (below) in the Node.js panel.
5. Point the domain/subdomain at the app. Enable SSL (free Let's Encrypt in hPanel).

**VPS**

```bash
git clone https://github.com/standardpetroin-netizen/Yash-Clinic.git
cd Yash-Clinic/server && npm install
PORT=8080 JWT_SECRET=... node index.js
# or with pm2
pm2 start index.js --name yashclinic --update-env
pm2 save && pm2 startup
```

Put nginx in front with TLS and `proxy_pass http://127.0.0.1:8080`.

### Environment variables

| Variable | Purpose |
|---|---|
| `PORT` | HTTP port (default 8080) |
| `JWT_SECRET` | **Set this in production.** Long random string |
| `DB_PATH` | SQLite file path (default `server/yashclinic.db`) |
| `ABDM_CLIENT_ID` / `ABDM_CLIENT_SECRET` | ABHA/ABDM sandbox or production credentials. Without them ABHA runs in demo mode |
| `WHATSAPP_TOKEN` / `WHATSAPP_PHONE_ID` | WhatsApp Cloud API sender (wire into `notify()` in `server/index.js`) |
| `API_BASE` | Only for the Flutter build (`--dart-define`), not the server |

First boot creates the schema and demo data. Delete the demo data before go-live (see the go-live checklist).

## 2. Web portal and site

The repo already contains the prebuilt Flutter web bundle at `server/public/app/`. The Express server serves:

| Path | Content |
|---|---|
| `/` | Marketing site (`server/public/site`) |
| `/app/` | Web portal (Flutter web) |
| `/board` | Waiting-room TV board |
| `/downloads/` | APK folder |
| `/api/*` | REST API |

To rebuild the web bundle after an app change:

```bash
cd app
flutter build web --release --base-href /app/
# replace server/public/app with build/web, then delete its canvaskit folder
# (canvaskit is served from the Flutter CDN, keeping the repo small)
```

## 3. Android app

```bash
cd app
flutter build apk --release --dart-define=API_BASE=https://clinic.example.com
```

Output: `app/build/app/outputs/flutter-apk/app-release.apk`.

Distribute it as a GitHub Release asset (Releases → Draft a new release → attach the APK). APKs are gitignored on purpose so the repository stays light.

The app also lets the user type the server address on the login screen, so one APK works for demo, staging and production.

For Play Store: `flutter build appbundle --release`, bump `version:` in `pubspec.yaml`, and add a signing config (`android/key.properties` + keystore) before uploading.

## 4. Go-live checklist

1. Set `JWT_SECRET`, and start on a fresh database (no demo patients/staff).
2. Create real users (Admin → Staff), set roles, council numbers and license expiry dates.
3. Set the clinic profile, GSTIN, UPI VPA and the geo-fence lat/lng/radius (in the `settings` table).
4. Configure doctor schedules (Admin → doctor → schedule) and the weekly roster.
5. Register devices, copy the tokens into the Edge Agent, run the commissioning checklist in `docs/HARDWARE.md`.
6. Test one full patient journey end to end: register → token → triage → consult → Rx → pharmacy → lab → payment.
7. Enable backups (below) and connect the WhatsApp sender.
8. Keep the TV board URL (`/board`) open on the waiting-room screen.

## 5. Backups

SQLite runs in WAL mode: back up with the online backup command, not a plain file copy while the server is running.

```bash
sqlite3 server/yashclinic.db ".backup '/backups/yashclinic-$(date +%F).db'"
```

Keep 30 days and copy off-server (S3/Drive). The `documents` table holds ECG/imaging metadata; if PDFs are stored as base64 they live inside the DB, so the backup grows with them.

## 6. Scaling notes

- Single clinic: this setup is enough; SQLite handles a busy OPD comfortably.
- Multi-branch with many concurrent writers: move to PostgreSQL (swap `better-sqlite3` calls in `server/db.js` for a `pg` pool), and run one Edge Agent (MediaMTX relay) per site.
- Always serve the API over HTTPS: the app disables cleartext traffic in production (cleartext is enabled only for LAN commissioning).

## Go-live: clearing the demo data

The server ships with a demo clinic (three sample patients) so every screen has something to show.
Before the first real patient, an admin can clear all patient-side records in one call. Staff, doctors, drug and lab catalogues, devices, cameras, settings and the audit trail are kept, and the next patient gets `YC-000001`.

```
POST /api/admin/reset-demo-data      (admin token)
{ "confirm": "CLEAR ALL PATIENT DATA" }
```

It refuses without the exact phrase, is admin-only, runs in one transaction (all or nothing) and is written to the audit trail.
