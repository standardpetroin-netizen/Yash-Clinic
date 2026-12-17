# Yash Clinic Edge Agent

Clinic ke PC par chalne wala chhota program. Ye clinic ke hardware (ECG machine, lab analyzers, weighing scale) ko Yash Clinic server se jodta hai.
Sirf **outbound HTTPS** use hota hai, clinic ke router mein koi port kholna nahi padta.

## Kya karta hai

| Hardware | Kaise jodta hai | Server par kahan jaata hai |
|---|---|---|
| 12-lead ECG | ECG machine ka export folder dekhta hai (`.xml`, `.pdf`) | Patient ki timeline, aaj ki visit se linked |
| Hematology / biochemistry analyzer | TCP port sunta hai, HL7 (MLLP) ya ASTM | Lab order par result, abnormal value flagged, patient ko WhatsApp |
| Weighing scale / serial device | COM / USB-serial port padhta hai | Nurse ki triage screen par live |
| Internet gaya | Reading `queue.jsonl` mein rakhta hai | Wapas aate hi sequence mein bhej deta hai |

## Setup (5 minute)

1. Clinic PC par Node 18+ install karein (https://nodejs.org).
2. Ye `edge-agent` folder copy karein. Serial device chahiye to `npm i serialport`, warna kuch install nahi karna.
3. Admin app mein **Devices** kholein. Har device ka token copy karein.
4. `config.example.json` ko `config.json` naam se copy karke apne paths, ports aur tokens bharein.
5. `node agent.js --check` chalayein. Har device par `OK` dikhna chahiye.
6. `node agent.js` se chalu karein. Windows par startup mein chalane ke liye Task Scheduler ya `pm2 start agent.js` use karein.

## Analyzer ko kya batana hai

Analyzer ki settings mein **LIS / host** ka IP = is PC ka IP, port = `listenPort` (jaise 6001), protocol HL7 ya ASTM. Sample barcode wahi rakhein jo clinic ne label par chhapa hai, taaki result sahi order par land ho.

## ECG file ka naam

File ke naam mein patient ka UHID ho (jaise `YC-000123_ecg.xml`) to seedha usi patient se jud jaati hai. Naam mein UHID na ho to aaj ke active patient se jodi jaati hai.

## Live flow par kaise dikhta hai

Agent har minute heartbeat bhejta hai, isliye admin ki **Live flow** screen par device "live" dikhta hai. 10 minute chup rahe to "offline" ho jaata hai aur admin ko alert jaata hai.
