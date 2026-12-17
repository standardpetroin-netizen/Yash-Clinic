# Ops centre — what each section does and what it needs

Everything below is live in the app (Admin → **Ops centre**, Pharmacy → **Stock**,
Reception → **Follow-ups**) and in the API. No section is a mock: each one reads and
writes the clinic database, and anything that needs an outside service says so plainly
instead of pretending it worked.

## 1. Messages (WhatsApp / SMS)

`server/modules/messaging.js`

Every patient-facing message (booking confirmed, appointment reminder, report ready,
prescription ready, bill due, payment received, follow-up due, salary paid, danger alert)
is written to `message_outbox` first and then delivered by whichever gateway is configured.

| Env var | What it does |
| --- | --- |
| `WHATSAPP_TOKEN` | Permanent token of a WhatsApp Cloud API app |
| `WHATSAPP_PHONE_ID` | The phone number id from Meta |
| `WHATSAPP_API_VERSION` | Optional, default `v21.0` |
| `WHATSAPP_TEMPLATE_<NAME>` | Optional approved template name per message kind (needed outside the 24h window) |
| `MSG91_AUTHKEY` | MSG91 transactional SMS key |
| `MSG91_SENDER` | 6-character sender id, e.g. `YASHCL` |

Without keys, messages stay in the outbox as **no_provider** — kept, visible, retryable
from the Ops centre, never silently marked as sent. The worker retries queued and failed
messages every 45 seconds with a 1 → 30 minute backoff, up to 5 attempts.

Endpoints: `GET /api/messages`, `GET /api/messages/stats`, `POST /api/messages/:id/retry`,
`POST /api/messages/test`, `POST /api/messages/run-reminders`.

## 2. Printable documents (PDF)

`server/modules/pdf.js` + `server/modules/docs.js` — a zero-dependency PDF writer (the
shared host cannot take native npm modules), using the standard Helvetica fonts.

| Document | Route |
| --- | --- |
| GST invoice (A4, HSN, GST split, amount in words, payments) | `GET /api/invoices/:id/pdf` |
| Thermal receipt (58mm or 80mm) | `GET /api/invoices/:id/receipt.pdf?width=80` |
| Prescription (A5, doctor reg no, Rx table, advice, investigations) | `GET /api/prescriptions/:id/pdf` |
| Lab report (A4, reference ranges, HIGH/LOW flags) | `GET /api/lab/orders/:id/report.pdf` |
| Full patient record (consultations, vitals, prescriptions, labs, bills) | `GET /api/patients/:id/record.pdf` |
| Payslip | `GET /api/hr/payslips/:id/pdf` |

All of them accept `?token=<jwt>` so the phone's browser or downloader can open them, and
every open is written to the audit log.

## 3. Money out, P&L and CA exports

`server/modules/finance.js`

- `expenses` table + `GET/POST/PUT/DELETE /api/expenses`
- `GET /api/finance/pnl?from&to` — billed, collected, due, GST collected, expenses by
  category, net, margin, day-wise series, payment mode split, service mix
- `GET /api/finance/daybook?date` and `/api/finance/daybook.csv` — cash in, cash out,
  closing cash
- `GET /api/finance/gstr1?month=YYYY-MM&format=csv` — B2B/B2C, rate-wise taxable, CGST/SGST
- `GET /api/finance/hsn?month` — HSN-wise sales
- `GET /api/finance/tds?fy=2026` — salary TDS register (section 192B)
- `GET /api/finance/overview` — one payload for the app's Money tab

## 4. Pharmacy stock in

`server/modules/pharmacy.js`

- `suppliers`, `purchases` (GRN), `purchase_returns`
- `POST /api/pharmacy/purchases` receives a bill: creates or tops up `drug_batches` with
  batch number, expiry and cost, and creates the drug if the name is new
- `GET /api/pharmacy/payables`, `POST /api/pharmacy/purchases/:id/pay`
- `GET /api/pharmacy/expiring?days=90`, `GET /api/pharmacy/stock-value`
- `POST /api/pharmacy/returns` — expiry return to the supplier, stock goes back out

### Dispense safety

`GET /api/pharmacy/orders/:id/dispense-check` and the dispense route itself run
`checkBasket()`: allergy families (penicillin → Amoxil, sulfa → Septran, NSAID → ibuprofen,
and so on), duplicate therapy, paediatric tablet/capsule, pregnancy-avoid list. A **critical**
hit blocks the dispense with a 409; the pharmacist can override only with a reason, which is
written to the audit log.

## 5. Follow-ups, no-shows, reschedule, feedback

`server/modules/recalls.js`

- Follow-up dates from consultations become `recalls` rows automatically (`scan()`)
- `GET /api/recalls?days=7`, `POST /api/recalls/:id/contact` (sends the reminder),
  `POST /api/recalls/:id/done`
- `POST /api/jobs/daily` — recall scan, no-show marking, tomorrow's appointment reminders
- `GET /api/reports/no-shows?from&to`
- `POST /api/appointments/:id/reschedule` (staff) and
  `POST /api/my/appointments/:id/reschedule` (patient)
- `POST /api/feedback` (patient, 1–5) and `GET /api/feedback` (owner, with NPS). A score of
  2 or less SMSes the owner immediately.

## 6. Insurance and TPA claims

`server/modules/claims.js` — `claims` table, pre-auth → submitted → query → approved →
settled, patient share, insurer-wise summary and CSV export.

## 7. Equipment register

`server/modules/equipment.js` — calibration due, AMC due and warranty alerts, "calibrated
today" in one tap, and `POST /api/equipment/seed-from-devices` to pull in the machines the
clinic already has.

## 8. Backups

`server/modules/backup.js` — a copy of the SQLite file into
`~/yashclinic-data/backups` every night shortly after 02:00, keeping the last 30. Manual
backup, download, delete and restore are in the Ops centre. A restore first saves
`pre-restore-<time>.db`, so a wrong restore is reversible.

## 9. Login hardening, record audit, encryption

`server/modules/security.js`

- 10 logins / 12 code attempts per 10 minutes per IP+identifier, then a 15 minute lock;
  six failed attempts against one code lock that code for 30 minutes. Every failure is
  written to `audit_log` and shown in Ops centre → Security.
- `GET /api/patients/:id/view-log` — who opened this record, and patients can see their own.
- Uploaded prescription files are encrypted at rest with AES-256-GCM (key in
  `~/yashclinic-data/doc.key`, or `DOC_KEY`).

## 10. Background alarms (FCM)

`server/modules/push.js` — `POST /api/push/register`, `GET /api/push/status`,
`POST /api/push/test`. Add `FIREBASE_SERVICE_ACCOUNT` (base64 of the service account JSON)
and danger alerts go out as high-priority FCM messages even when the app is closed.

Until that key exists the alarm still rings inside an open app (three bursts of the system
alert tone plus haptics) and the Ops centre says **not set up** rather than claiming
otherwise.

---

# Second wave: clinical depth, compliance, money truth, reliability

## Clinical
- **Vaccination register** (`/api/clinical/vaccines/schedule`): 32-dose India routine schedule
  (BCG, OPV, Pentavalent, Rotavirus, PCV, MR, JE, Vitamin A, DPT boosters, Typhoid, Varicella, HPV, Td).
  Needs the patient's date of birth (`patients.dob`). `/api/clinical/vaccines/due?days=7` is the
  reception/nurse call list.
- **Growth chart** (`/api/clinical/growth`): weight and height percentiles against the WHO reference
  (0-60 months, boys/girls, linear interpolation between reference points).
- **Problem list** (`/api/clinical/problems`): active diagnoses travel with the patient and can be resolved.
- **Dose calculator** (`/api/clinical/dose`): mg/kg -> mg -> ml of the syrup actually on the shelf
  (parses `125mg/5ml` style strengths).
- **Rx templates and favourites** (`/api/rx/templates`, `/api/rx/favourites`, `/api/rx/last`):
  one-tap repeat of the last prescription, saved templates per doctor.
- In the app: Patient 360 -> **Clinical** tab (vaccines, growth, problems); doctor consult has
  Repeat last, Templates, Dose and a Hindi microphone (speech_to_text).

## Compliance
- **Licences** (`/api/compliance/licences`): fire NOC, PCB/BMW authorisation, clinical establishment,
  drug licence; warns 30 days before expiry.
- **Autoclave register** (`/api/compliance/autoclave`): cycle number, temperature, pressure, minutes,
  indicator, operator. `/api/compliance/alerts` flags a gap of more than 3 days.
- **Bio-medical waste** (`/api/compliance/bmw`): category, weight, bags, vendor, manifest number.
- **DPDP desk** (`/api/dpdp/*`): editable consent notice, purposes, retention years, DPO contact,
  data-principal requests (access / correction / erasure) with a 30-day due date, breach log and a
  summary of records past retention.
- **Consent forms** (`/api/consents`) print as an A5 PDF with signature and witness lines.
  **Referral letters** print from `/api/visits/:id/referral.pdf`.

## Quality
- **Lab two-person rule**: a report must be verified (`/api/lab/orders/:id/verify`) before it can be
  authorised (`/api/lab/orders/:id/authorise`), and the verifier cannot authorise their own report.
- **Critical value call-back** (`/api/lab/orders/:id/critical-callback`): who was told, when and the
  read-back. Full log at `/api/lab/critical-log`.

## Money
- **Credit notes** (`POST /api/invoices/:id/credit-note`): numbered `CN-YYYYMM-0001`, GST split on the
  invoice's own rate, cannot exceed the bill, updates the invoice paid/status, prints as a PDF.
- **Doctor payouts with 194J TDS** (`POST /api/doctor-payouts/run`): 10% above the 30,000 FY threshold
  (configurable in `settings` key `tds`), statement PDF per payout, 26Q CSV at `/api/finance/tds26q`.
- **Ageing**: `/api/claims/aging` and `/api/panels/aging` bucket outstanding money by 0-30/31-60/61-90/90+.
- **Acquisition** (`/api/reports/acquisition`): patients and revenue by referral source.
- **Review asks** (`/api/reviews/ask`): sends the Google review link on WhatsApp and logs it.

## Reliability
- **Tests**: `cd server && node --test tests/` — 29 end-to-end tests (billing, GST, stock, safety,
  TDS, vaccination, 2FA, rate limits, backups).
- **Error log + watchdog**: every server error is stored (`/api/security/errors`); the watchdog checks
  database read/write, disk, backup age, stuck messages and error rate every 15 minutes and messages the
  owner when something is wrong (`/api/monitor/status`, `/api/jobs/watchdog?key=...`).
- **File storage**: prescription scans are written to `~/yashclinic-data/files` (encrypted) instead of
  the database; `/api/admin/storage/migrate` moves the old blobs out.
- **2FA + sessions**: TOTP for the owner (`/api/security/2fa/*`) with six recovery codes, login devices
  listed, and "log out all devices" via a per-user token version.

## What it costs to run

| Item | Cost |
| --- | --- |
| Hosting (existing Hostinger plan) | already paid |
| Database, PDFs, backups, ops centre | Rs 0, everything is in this repo |
| WhatsApp Cloud API | free for the first 1,000 service conversations a month, then per conversation |
| MSG91 SMS | paid per SMS. Leave the keys blank and nothing is spent |
| Firebase push | free tier covers a single clinic many times over |
| Second factor, SMS OTP, paid plugins | deliberately not used |

There is no per-seat licence, no per-invoice fee and no paid dependency inside the code.
The only variable cost is the message channel you switch on, and that is a choice, not a
requirement: the outbox simply holds messages until a gateway exists.
