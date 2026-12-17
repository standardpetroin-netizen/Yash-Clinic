# Features — module by module

Har module ke saamne API endpoints aur screens diye hain, taaki koi bhi developer ya staff member seedha samajh sake.

## 1. Clinic setup & admin

- Clinic profile, GSTIN, UPI VPA, geo-fence (radius), multi-branch list with branch-wise patients/revenue.
- Master admin login: dashboard (today's patients, waiting, completed, revenue, outstanding, lab/pharmacy pending, offline devices & cameras, license alerts, 7-day collection chart).
- Doctor payouts: percent of consultation revenue / per-patient / fixed salary, monthly.
- Audit trail of every write action.
- Screens: `AdminDashboard`, `HrScreen`, `DevicesScreen`, `CctvScreen`. APIs: `/api/dashboard`, `/api/branches`, `/api/doctor-payouts`, `/api/audit`, `/api/staff`.

## 2. Registration & front desk

- 1-click quick registration: mobile number lookup first (10 digits) → existing patient chip → "Yahi hai", else new with name/age/gender/address.
- UHID auto-generated (`YC-000001`).
- Family linking: same mobile number = family; patient app can book for any family member.
- ABHA (ABDM): Aadhaar/mobile OTP flow, verification, ABHA number stored on patient (demo mode when `ABDM_CLIENT_ID` is not set).
- Digital consent: on-screen signature pad + DPDP consent text, stored on patient record.
- KYC document attachment field.
- Welcome WhatsApp on registration, token confirmation on booking.
- Screens: `RegisterPatientSheet`, `PatientToolsSheet`, `AbhaSheet`, `ConsentSheet`, `FamilySheet`. APIs: `/api/patients`, `/api/patients/lookup`, `/api/abha/send-otp`, `/api/abha/verify`, `/api/patients/:id/consent`.

## 3. Appointments & smart queue

- Channels: walk-in, phone, website, WhatsApp, patient app.
- Slot engine: per-doctor weekly schedule (weekday, start, end, slot minutes), leave-aware (approved leave blocks slots), booked slots disabled.
- Priority queue: emergency → senior citizen → VIP → follow-up → normal, then token order. Auto-senior for age ≥ 60.
- Token numbering per doctor per day.
- Doctor "call next" pulls the highest-priority triaged patient, opens a visit, notifies patient ("aapka number aa gaya hai, Room X").
- Queue position + ETA per patient; live refresh every 10–12 s.
- Doctor delay alert broadcasts a new ETA to everyone still waiting.
- Waiting-room TV board (`/board`, no login) shows per-room current / next / waiting / ETA, refreshes every 4 s.
- Screens: `ReceptionHome`, `BookingSheet`, `DoctorHome`, `BoardScreen`. APIs: `/api/appointments*`, `/api/queue/:doctorId`, `/api/public/board`, `/api/doctors/:id/slots`.

## 4. Nurse triage

- Vitals: BP (sys/dia), pulse, SpO2, temperature, height, weight, BMI (auto), random glucose.
- **Device auto-fill**: BLE/USB devices post readings; the triage screen polls `/api/triage/live/:patientId` and fills fields, marking them with a Bluetooth badge. Manual edits clear the badge.
- Chief complaints as tap tags + free text; allergy, chronic illness and lifestyle tags.
- Known allergy banner from the patient record.
- Save → appointment status `triaged`, patient appears in doctor queue; allergies/chronic updated on the patient record.
- Screens: `NurseHome`, `TriageForm`. APIs: `/api/vitals`, `/api/patients/:id/vitals`, `/api/triage/live/:patientId`.

## 5. Doctor console & EMR

- Patient 360°: header with UHID/age/blood group/ABHA, allergy banner, chronic list, active medications, vitals trend chart (BP dual line, pulse, SpO2, weight, temp), ECG cards with waveform, visit history with Rx, lab results.
- Exam templates: general, pediatric (WHO weight reference + UIP immunization reminder), dental (interactive odontogram with caries/filled/missing/RCT), gynae, ophthalmology, dermatology. Voice-to-text via keyboard mic.
- Diagnosis + ICD-10 search (30 common codes) + advice + follow-up date.
- Certificates: fitness, sick leave (days), referral letter — generated with doctor name and registration number, saved to the patient's documents.
- Lab orders created from the consult; pharmacy order auto-created from the Rx.
- Screens: `ConsultScreen`, `DrugPicker`, `IcdPicker`, `OdontogramCard`. APIs: `/api/visits/:id`, `/api/visits/:id/complete`, `/api/patients/:id/timeline`, `/api/icd10`, `/api/certificates`.

## 6. E-prescription & clinical decision support

- Drug search by brand or generic, with live stock.
- One-tap dosage patterns (`1-0-0`, `0-0-1`, `1-0-1`, `1-1-1`, `0-1-0`), day counter, timing (before/after food/bedtime). Quantity computed automatically.
- **CDSS before save**: drug-drug interactions (curated class/generic map), allergy cross-check against patient allergies, duplicate therapy. Critical/high alerts block the save with an override option ("Phir bhi likhein"); the override is audited.
- Rx language: English or Hindi (for the printed/WhatsApp copy).
- APIs: `/api/drugs`, `/api/drugs/:id/substitutes`, `/api/cdss/check`, `/api/prescriptions/:id`.

## 7. Pharmacy

- E-orders queue from doctors; dispense with FEFO batch picking (earliest expiry first).
- Generic substitute suggestion (same generic, cheaper) before dispensing.
- Batch-wise stock, near-expiry (< 90 days) and low-stock lists, auto reorder suggestion (3× reorder level − current).
- Barcode lookup (`/api/pharmacy/barcode/:code`) and counter (OTC) sale with cart.
- GST per drug, invoice auto-created and handed to billing for payment.
- Screens: `PharmacyScreen` (E-Orders, Inventory, Counter sale). APIs: `/api/pharmacy/*`.

## 8. Laboratory (LIS)

- Test master with reference ranges (CBC, sugar, HbA1c, lipid, LFT, KFT, TSH, urine, dengue).
- Order from consult or desk; barcode per sample; sample collection step.
- **Analyzer auto-populate**: HL7 v2.x ORU and ASTM E1381/94 frames are parsed, matched to the pending order by sample barcode (fallback: patient + result code), values auto-filled, H/L flags computed.
- Manual result entry with ranges; report finalize → WhatsApp to patient with report link.
- Screens: `LabScreen`, `ResultEntry`. APIs: `/api/lab/*`, `/api/ingest/lab/hl7`, `/api/ingest/lab/astm`.

## 9. Billing & accounts

- Invoices: OPD consultation (auto on visit complete), pharmacy, lab, packages, OTC.
- Payments: cash, UPI (dynamic QR with amount from `/api/upi-qr/:invoiceId`), card, wallet, and **split** payments across modes with reference/UTR.
- Patient advance wallet (top-up, auto-deduct).
- Discount with admin OTP approval (audited).
- Shift closure, day reconciliation (billed/collected/outstanding by mode), GST/Tally XML and CSV export.
- Corporate/panel and insurance fields on invoices.
- Screens: `BillingScreen`, `InvoiceSheet`, `WalletSheet`, `ExportSheet`. APIs: `/api/invoices*`, `/api/wallet/*`, `/api/billing/*`.

## 10. Staff & HR

- Staff records: role, specialty, council registration number, license expiry with expired/expiring alerts (45-day window).
- Attendance: biometric terminal push (ZKTeco/eSSL ADMS) **and** geo-fenced app punch (haversine distance vs clinic radius; out-of-fence rejected with distance shown). Overtime computed beyond 9 h.
- Roster: day/shift grid, morning/evening.
- Leave: apply, approve/reject, substitute doctor; approved leave blocks appointment slots.
- Payroll: base salary, attendance-linked deductions, doctor commission, overtime; finalize per month.
- Tasks/checklists: autoclave log, biomedical waste, cold-chain fridge temperature (captures the value), housekeeping.
- Screens: `HrScreen` (Staff, Attendance, Roster & Leave, Payroll, Tasks), `MyWorkScreen`. APIs: `/api/staff`, `/api/attendance*`, `/api/roster`, `/api/leaves`, `/api/payroll`, `/api/tasks`.

## 11. CCTV & surveillance

- Camera registry with zone, brand, RTSP/ONVIF host, NVR; live view via Edge Agent relay (RTSP → WebRTC/WHEP), multi-camera grid wall.
- **Privacy masking**: exam rooms and back-office are masked for non-admin roles; the API refuses sensitive streams.
- Every view/export is written to `camera_audit` and shown to the admin ("kisne footage dekhi").
- Health: cameras online/offline, NVR disk usage; offline alert on the dashboard.
- Event bookmarks (cash drawer opened, after-hours motion) linked to camera + time.
- Footfall analytics: hourly count and average dwell in the waiting room, peak hour, live occupancy.
- APIs: `/api/cctv/*`. Screen: `CctvScreen`.

## 12. Patient app

- Booking for self or any family member (same mobile), slot or walk-in.
- Live token card: current token in the room, waiting count, ETA; "aapka number aa gaya hai" state.
- Telemedicine: video room link per appointment.
- Health locker: prescriptions, lab reports, ECG, visit history for the whole family.
- Visit summary; review flow: 4–5 stars → Google review link, 1–3 stars → private feedback to the clinic.
- Screens: `PatientHome`, `BookScreen`, `HealthLocker`, `PatientBills`. APIs: `/api/appointments`, `/api/patients/:id/timeline`, `/api/telemedicine/rooms`, `/api/reviews`.

## 13. Notifications

- WhatsApp/SMS queue (`notifications` table) on: registration, booking, check-in, token call, doctor delay, visit complete, lab report ready, Rx ready.
- Firebase Cloud Messaging is the only channel: free, and it reaches the phone with the app closed.
- API: `/api/notifications` (admin view of outbox).

## 14. Devices (IoMT)

- Device registry with category, model, protocol, host/port, location, device token, status, last-seen, last payload, stale detection (> 15 min).
- Connection test (real TCP probe for LAN devices; Edge-Agent note for USB/BLE).
- Per-device event log linked to patient / visit / lab order / document.
- Simulator for commissioning and demos (`/api/devices/simulate`).
- Screen: `DevicesScreen`, `DeviceDetail`. APIs: `/api/devices*`. Details in `docs/HARDWARE.md`.

## Language

The website is English only. The app asks for a language once, right after the splash screen, and
remembers it: English, Hinglish (Roman Hindi), Hindi, Urdu (right-to-left layout) plus Marathi,
Gujarati, Bengali, Tamil, Telugu, Kannada, Malayalam, Punjabi and Odia.

- The choice is stored in `shared_preferences` (`app_language`) and applied to the whole app.
- Change it any time from the globe on the login card, the translate icon in the app bar, or the
  avatar menu.
- Labels go through `I18n.t('English label')` (`lib/i18n.dart`). Hindi, Hinglish and Urdu carry the
  full app vocabulary; the regional languages carry the shared core and fall back to English where a
  string is not written yet.
- Ten Noto script fonts are bundled (`app/assets/fonts`), so every script renders on devices and
  browsers that have no local Indic font.

## Operations (added 17 Dec 2026)

- Real Firebase push delivery with a durable outbox, retries and per-message errors (no per-message cost)
- GST invoice, thermal receipt, prescription, lab report, payslip and full patient record as PDFs
- Expenses, profit and loss, day book, GSTR-1, HSN, TDS register and CSV exports for the CA
- Pharmacy GRN: supplier bills create batches with expiry and cost; payables, near-expiry,
  expiry returns, stock value
- Dispense safety: allergy families, duplicate therapy, paediatric and pregnancy checks that
  block a dispense unless a reason is recorded
- Follow-up recall list with reminders, no-show tracking, staff and patient reschedule, visit
  feedback with NPS and an instant SMS to the owner on a low score
- Insurance / TPA claims with pre-auth and settlement tracking
- Equipment register with calibration and AMC due alerts
- Nightly database backups with rotation, download and one-click restore
- Login rate limits and lockouts, patient record view audit, prescription files encrypted at rest
- Firebase push plumbing for alarms when the app is closed (needs one service account key)

## Wave three: the eleven gaps closed (v2.0.0)

| Gap | What now exists |
| --- | --- |
| Interaction checking was only as good as a free-text column | `server/modules/rxrules.js`: a curated pair table (warfarin+aspirin, ACE+potassium, metformin+contrast, ceftriaxone+calcium, sildenafil+nitrate, clarithromycin+simvastatin and more), matched on brand, generic or class. Severity is critical / high / medium and every alert carries the advice, not just the name. |
| No dose ceiling, kidney or pregnancy guard | Same engine: adult max per dose and per day, eGFR bands per drug, pregnancy category X/D, paediatric age limits. eGFR is computed with CKD-EPI 2021 from the latest creatinine in the patient's lab results (`GET /api/patients/:id/egfr`). |
| Five separate vital thresholds, no combined score | NEWS2 in `server/modules/ews.js`, scored on every set of triage vitals, stored on the row, red flags raised as alarms, `GET /api/patients/:id/ews` (with trend) and `GET /api/ews/board` for the whole day, worst first. |
| No line across visits | `GET /api/patients/:id/trends` and `/trends/:analyte`: every numeric lab value becomes a series with first, latest, change and the reference range. Handles both the lab's array shape and plain name→value maps. |
| Branch numbers were placeholders | `/api/branches` computes appointments, patients and revenue per branch from real rows; `/api/branches/truth` is the same view with the date spelled out. Nothing is hardcoded any more. |
| No shift cash reconciliation | `cash_shifts` table, `GET /api/cash/shift` (expected cash from the payments actually recorded, cash in minus expenses and refunds, split by mode), `POST /api/cash/shift/close` with denominations, counted vs expected, variance, handover and note. A variance of Rs 1 or more also goes out on push. |
| Claims had no documents | `claim_documents` table with `POST /api/claims/:id/documents` (8 MB, base64), list and `GET /api/claim-documents/:id/file`. Preauth, discharge summary, bills. |
| Audit said what, not how much | `audit_log.before_json` / `after_json`, filled on payments, and `GET /api/audit/diffs` returns both values so a changed amount is explainable. |
| New screens were English-only | 238 Hindi and 127 Hinglish strings added for the Ops centre, the clinical cards and the front desk. |
| Duplicate patients split the history | `GET /api/patient-duplicates` finds the same person filed twice (same phone plus same name or same age and gender); `POST /api/patients/merge` moves appointments, visits, invoices, vitals, lab orders, prescriptions, documents, captures, readings, messages, claims and wallet to the surviving record and retires the duplicate. Dry run supported. |
| A full slot was a lost patient | `waitlist` table with priority ordering (emergency, senior, VIP, follow-up, normal), `POST /api/waitlist`, `POST /api/waitlist/offer` to give the next cancellation to the first in line (with a push), and `POST /api/waitlist/:id/done`. |
