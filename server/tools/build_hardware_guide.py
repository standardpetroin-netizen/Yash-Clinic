#!/usr/bin/env python3
"""Builds the Yash Clinic hardware guide PDF (Hinglish) straight from server/hardware.js.

Run from the repo root:  python3 server/tools/build_hardware_guide.py
Needs: google-chrome (or chromium) for --print-to-pdf, and shots/crop/*.png screenshots.
"""
import base64, json, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT_DIR = os.path.join(ROOT, 'server', 'public', 'downloads')
HTML_PATH = '/tmp/yash-hardware-guide.html'
PDF_GUIDE = 'Yash-Clinic-Hardware-Guide.pdf'
PDF_PRICES = 'Yash-Clinic-Hardware-Prices.pdf'


def catalog():
    js = "const h=require('./server/hardware.js');console.log(JSON.stringify(h.catalog()))"
    out = subprocess.run(['node', '-e', js], cwd=ROOT, capture_output=True, text=True, check=True)
    return json.loads(out.stdout)


def inr(v):
    if v is None:
        return '—'
    s = str(int(round(v)))
    if len(s) <= 3:
        return '₹' + s
    head, tail = s[:-3], s[-3:]
    parts = []
    while len(head) > 2:
        parts.insert(0, head[-2:])
        head = head[:-2]
    if head:
        parts.insert(0, head)
    return '₹' + ','.join(parts) + ',' + tail


def img(name):
    p = os.path.join(ROOT, 'server', 'tools', 'guide-shots', name + '.png')
    if not os.path.exists(p):
        return ''
    b = base64.b64encode(open(p, 'rb').read()).decode()
    return f'data:image/png;base64,{b}'


# How each family of machines actually reaches the software, in plain Hinglish.
WIRING = {
    'ecg': 'ECG machine ka USB cable clinic computer mein lagao. Machine se report save karte hi PDF/XML seedha patient ke file mein aa jati hai. LAN wale model mein machine ka IP daal do.',
    'vitals': 'BP, oximeter, thermometer, weighing scale sab Bluetooth se jude hain. Clinic computer par Edge Agent chalta hai, woh reading apne aap patient ke naam par bhej deta hai. Koi wire nahi.',
    'poc': 'Glucometer Bluetooth se judta hai. Sugar ka reading strip lagane ke baad apne aap patient ke file mein chala jata hai.',
    'lab': 'Analyzer ka LAN cable clinic network mein lagao. Analyzer ki setting mein server ka IP, port (5000) aur token daalo. Report aate hi lab module mein aa jati hai (HL7/ASTM).',
    'imaging': 'X-ray ya USG ka DICOM address software mein daalo. Film aur report patient ke Imaging tab mein aa jati hai.',
    'dental': 'Dental chair ka koi wire nahi chahiye. Intraoral camera USB se lagti hai; photo seedha teeth chart (odontogram) mein chipak jati hai.',
    'biometric': 'Terminal ko clinic Wi-Fi/LAN se jodo. Terminal ki ADMS (Cloud Server) setting mein push address aur port 80 daalo. Staff ka punch apne aap attendance mein aata hai.',
    'cctv': 'Camera ka RTSP/ONVIF address CCTV tab mein daalo. Waiting area, reception, pharmacy ka live view admin console mein dikhta hai.',
    'desk': 'Bill printer aur barcode scanner USB se computer mein lagao. Windows driver install karo, phir print/scan chalu.',
    'display': 'Waiting area ki TV mein browser kholo aur /board ka address daal do. Token board chalu. Koi wiring nahi.',
}


def page(body, cls=''):
    return f'<section class="page {cls}">{body}</section>'


def build(cats):
    cover = page(f'''
      <div class="cover">
        <div class="logo">✚</div>
        <h1>Yash Clinic</h1>
        <h2>Hardware Guide</h2>
        <p class="lead">Kaun si machine lena hai, kitne ka padega, aur usko software se kaise jodna hai.</p>
        <div class="cover-facts">
          <div><b>10</b><span>tarah ki machines</span></div>
          <div><b>4</b><span>famous company har machine mein</span></div>
          <div><b>4</b><span>step mein connect</span></div>
        </div>
        <p class="foot">Price mein 5% service aur 18% GST juda hua hai. Fitting aur wiring ka charge alag se clinic dekh kar bataya jata hai.</p>
      </div>''', 'cover-page')

    price_cover = page(f'''
      <div class="cover">
        <div class="logo">₹</div>
        <h1>Yash Clinic</h1>
        <h2>Hardware Price List</h2>
        <p class="lead">Har machine ke 4 famous company, model number aur aapka final price (5% service + 18% GST ke saath).</p>
        <div class="cover-facts">
          <div><b>10</b><span>machine group</span></div>
          <div><b>40</b><span>model</span></div>
          <div><b>1</b><span>final price, koi chhupa charge nahi</span></div>
        </div>
        <p class="foot">Price Dec 2026 ke dealer rate par. Dealer rate badle to quote dobara nikal lo. Fitting aur wiring ka charge alag hai.</p>
      </div>''', 'cover-page')

    how = page('''
      <h2 class="ph">Pehle ye samajh lo (ek minute)</h2>
      <p class="big">Machine ka data teen jagah se hokar patient ke file tak aata hai. Aapko sirf pehla step karna hai.</p>
      <div class="flow">
        <div class="flow-box"><span>1</span><b>Machine</b><i>ECG, BP, analyzer, camera</i></div>
        <div class="arrow">→</div>
        <div class="flow-box"><span>2</span><b>Clinic computer / Wi-Fi</b><i>Edge Agent apne aap bhejta hai</i></div>
        <div class="arrow">→</div>
        <div class="flow-box"><span>3</span><b>Yash Clinic</b><i>Doctor, lab, billing, admin</i></div>
      </div>
      <h3>Do hi tarah ki machine hoti hai</h3>
      <table class="simple">
        <tr><th>Machine</th><th>Kaise judti hai</th><th>Aapko kya karna hai</th></tr>
        <tr><td><b>Bluetooth / USB wali</b><br><small>BP, oximeter, thermometer, scale, glucometer, ECG, dental camera, printer, scanner</small></td>
            <td>Clinic computer se</td><td>Machine app mein add karo, phir cable lagao ya Bluetooth se pair karo. Bas.</td></tr>
        <tr><td><b>Internet / LAN wali</b><br><small>Lab analyzer, CCTV, biometric, X-ray, USG</small></td>
            <td>Clinic ke network se</td><td>Machine ka IP daalo (ya push address machine mein daalo), phir test button dabao.</td></tr>
      </table>
      <div class="note"><b>Yaad rakho:</b> har machine ka apna token hota hai. Wo token sirf aapke clinic ka hai. Kisi ko na do.</div>
    ''', 'how-page')

    steps = page(f'''
      <h2 class="ph">Machine jodne ke 4 step</h2>
      <p class="big">Admin → Devices → <b>+ Add hardware</b>. Uske baad ye chaar screen aati hain.</p>
      <div class="shots">
        <figure><img src="{img('hw8')}"><figcaption><b>1.</b> Machine chuno (10 option)</figcaption></figure>
        <figure><img src="{img('hw9')}"><figcaption><b>2.</b> Company chuno (4 option)</figcaption></figure>
        <figure><img src="{img('hw10')}"><figcaption><b>3.</b> Model chuno (price saath mein)</figcaption></figure>
        <figure><img src="{img('hw12')}"><figcaption><b>4.</b> Naam aur jagah likho → Connect</figcaption></figure>
      </div>
      <div class="note"><b>Step 4 ke baad jo screen aati hai</b> usme do cheezein milti hain: <b>address</b> (machine mein daalna hai) aur <b>token</b>. Dono ke aage "Copy" ka button hai. Usi screen se picture guide bhi khul jati hai.</div>
      <p class="big small-gap">Machine ki setting kahan milti hai: biometric mein <i>ADMS / Cloud Server</i>, analyzer mein <i>HL7 host + port</i>, CCTV mein <i>RTSP URL</i>. Naam alag ho sakta hai, kaam ek hi hai.</p>
    ''', 'steps-page')

    # price pages: two categories per page
    price_pages = []
    for i in range(0, len(cats), 2):
        chunk = cats[i:i + 2]
        rows = []
        for c in chunk:
            rows.append(f'''<h3 class="cat">{c['label']}</h3>
              <p class="cat-hint">{c['hint']}</p>
              <table class="price">
                <tr><th>Company</th><th>Model</th><th class="n">Dealer</th><th class="n">+5%</th><th class="n">GST 18%</th><th class="n">Aapka price</th></tr>''')
            for b in c['brands']:
                for j, m in enumerate(b['models']):
                    p = m['price']
                    rows.append(f'''<tr><td class="brand">{b['brand'] if j == 0 else ''}</td>
                      <td>{m['model']}<br><small>{m['note']}</small></td>
                      <td class="n">{inr(p['base'])}</td><td class="n">{inr(p['margin'])}</td>
                      <td class="n">{inr(p['gst'])}</td><td class="n total">{inr(p['final'])}</td></tr>''')
            rows.append('</table>')
        price_pages.append(page('<h2 class="ph">Kaun si company, kitne ka padega</h2>' + ''.join(rows), 'price-page'))

    wiring = ['<h2 class="ph">Har machine ko jodne ka tarika</h2>']
    for c in cats:
        wiring.append(f'''<div class="wire"><h4>{c['label']}</h4><p>{WIRING.get(c['id'], '')}</p>
          <p class="proto">Connection: <b>{c['protocol']}</b></p></div>''')
    wiring_page = page(''.join(wiring), 'wire-page')

    kit = page('''
      <h2 class="ph">Ek chhote clinic ka poora setup</h2>
      <p class="big">Sirf zaroori machines. Total ek nazar mein.</p>
      <table class="price kit">
        <tr><th>Machine</th><th>Suggested model</th><th class="n">Aapka price</th></tr>
        <tr><td>ECG</td><td>BPL Cardiart 6208 View</td><td class="n total">₹66,906</td></tr>
        <tr><td>BP + oximeter + thermometer + scale</td><td>Omron HEM-7156T + Contec CMS50D+ + Rossmax FT-09 + Omron HN-300T2</td><td class="n total">₹12,895</td></tr>
        <tr><td>Sugar meter</td><td>Roche Accu-Chek Guide</td><td class="n total">₹2,106</td></tr>
        <tr><td>CBC analyzer</td><td>Mindray BC-10</td><td class="n total">₹2,04,435</td></tr>
        <tr><td>Biometric attendance</td><td>eSSL X990</td><td class="n total">₹16,727</td></tr>
        <tr><td>CCTV (2 camera + NVR)</td><td>Hikvision DS-2CD1123G0E-I ×2 + DS-7608NI</td><td class="n total">₹27,255</td></tr>
        <tr><td>Bill printer + scanner</td><td>TVS RP 3230 + Honeywell 1250g</td><td class="n total">₹16,227</td></tr>
        <tr><td>Queue TV</td><td>Samsung 43" Crystal 4K</td><td class="n total">₹34,692</td></tr>
        <tr class="sum"><td colspan="2">Total (machine ka paisa)</td><td class="n total">₹3,81,243</td></tr>
      </table>
      <div class="note">Software ka charge isme nahi hai. Ye sirf machine ka price hai, 5% service aur 18% GST ke saath.</div>
      <h3>Machine kharidne se pehle 3 sawaal</h3>
      <ol class="q">
        <li>Machine ka data bahar nikalta hai? (USB, LAN, Bluetooth) — nahi to software ko reading nahi milegi.</li>
        <li>Company ka service centre aapke sheher mein hai?</li>
        <li>Warranty kitne saal ki hai, aur consumable (strip, paper, reagent) ka rate kya hai?</li>
      </ol>
    ''', 'kit-page')

    help_page = page('''
      <h2 class="ph">Kuch kaam na kare to</h2>
      <table class="simple fix">
        <tr><th>Dikkat</th><th>Kya karo</th></tr>
        <tr><td>Machine "offline" dikh rahi hai</td><td>Devices tab mein machine kholo → <b>Connection test</b> dabao. Cable/Wi-Fi check karo. Phir bhi na chale to machine ka IP badal gaya hoga, naya IP daal do.</td></tr>
        <tr><td>Reading aati hai par patient se nahi judti</td><td>Patient ko triage mein le lo (token generate karo). Edge Agent sabse pehle triage/consult wale patient se reading jodta hai.</td></tr>
        <tr><td>Token galat likh gaya</td><td>Devices → machine → naya token dikhta hai. Wahi copy karke machine mein daalo.</td></tr>
        <tr><td>Analyzer ka report software mein nahi aata</td><td>Analyzer mein host = server ka IP, port = 5000, aur HL7 on hai ya nahi dekho. Test print ke bajaye "send" dabao.</td></tr>
        <tr><td>Biometric ka punch attendance mein nahi</td><td>Terminal ki ADMS setting mein push address aur port 80 sahi hona chahiye. Terminal ka time sahi rakho.</td></tr>
        <tr><td>Camera ka live view nahi khulta</td><td>RTSP URL dobara copy karo, password mein @ ya # ho to usko encode karo.</td></tr>
        <tr><td>Machine 10 minute se chup hai</td><td>Admin dashboard par apne aap alert aa jata hai. Machine ka power aur network dekho.</td></tr>
      </table>
      <h3>Sabse zaroori baat</h3>
      <p class="big">Har machine add karne ke baad ek baar <b>Connection test</b> dabana mat bhoolo. Test pass ho gaya matlab machine software se jud gayi.</p>
      <div class="note">Guide dobara chahiye? Admin → Devices → <b>Guide</b> button. Ya website par: justdeal24x7.com/downloads/Yash-Clinic-Hardware-Guide.pdf</div>
    ''', 'help-page')

    guide_pages = [cover, how, steps, wiring_page, help_page]
    price_pages_all = [price_cover] + price_pages + [kit]

    css = '''
    @page { size: A4; margin: 0; }
    * { box-sizing: border-box; }
    body { margin: 0; font-family: "Noto Sans", "DejaVu Sans", Arial, sans-serif; color: #10203A; }
    .page { width: 210mm; height: 297mm; padding: 16mm 15mm; page-break-after: always; position: relative; overflow: hidden; }
    .page:last-child { page-break-after: auto; }
    h1 { font-size: 34pt; margin: 4mm 0 0; letter-spacing: -0.5pt; }
    h2 { font-size: 21pt; margin: 0 0 3mm; letter-spacing: -0.3pt; }
    h2.ph { color: #1A73E8; }
    h3 { font-size: 13pt; margin: 6mm 0 2mm; }
    h4 { font-size: 12pt; margin: 0 0 1mm; color: #0B3B8C; }
    p { font-size: 10.5pt; line-height: 1.5; margin: 0 0 3mm; }
    .big { font-size: 11.5pt; }
    .small-gap { margin-top: 4mm; }
    .cover-page { background: linear-gradient(160deg, #F4F9FF 0%, #FFFFFF 55%, #EAF2FF 100%); display: flex; align-items: center; }
    .cover { text-align: center; width: 100%; }
    .logo { width: 26mm; height: 26mm; border-radius: 9mm; background: #1A73E8; color: #fff; font-size: 30pt; line-height: 26mm; margin: 0 auto 6mm; }
    .cover h2 { color: #1A73E8; font-size: 24pt; }
    .lead { font-size: 13pt; max-width: 130mm; margin: 0 auto 8mm; }
    .cover-facts { display: flex; justify-content: center; gap: 6mm; margin: 10mm 0; }
    .cover-facts div { background: #fff; border: 1px solid #D6E4FA; border-radius: 4mm; padding: 5mm 6mm; width: 42mm; }
    .cover-facts b { display: block; font-size: 24pt; color: #1A73E8; }
    .cover-facts span { font-size: 8.5pt; color: #5A6B85; }
    .foot { font-size: 8.5pt; color: #5A6B85; margin-top: 8mm; }
    .flow { display: flex; align-items: center; gap: 3mm; margin: 6mm 0; }
    .flow-box { flex: 1; background: #F4F9FF; border: 1px solid #CFE0F8; border-radius: 4mm; padding: 5mm; text-align: center; }
    .flow-box span { display: inline-block; width: 7mm; height: 7mm; border-radius: 50%; background: #1A73E8; color: #fff; font-size: 9pt; line-height: 7mm; margin-bottom: 2mm; }
    .flow-box b { display: block; font-size: 11pt; }
    .flow-box i { font-size: 8.5pt; color: #5A6B85; font-style: normal; }
    .arrow { color: #1A73E8; font-size: 16pt; }
    table { width: 100%; border-collapse: collapse; }
    .simple th, .simple td { border: 1px solid #DCE7F7; padding: 3mm; font-size: 9.5pt; vertical-align: top; text-align: left; }
    .simple th { background: #EAF2FF; color: #0B3B8C; }
    .price th, .price td { border-bottom: 1px solid #E6EEF9; padding: 2.2mm 2mm; font-size: 9pt; vertical-align: top; }
    .price th { background: #EAF2FF; color: #0B3B8C; font-size: 8.5pt; text-align: left; }
    .price .n { text-align: right; white-space: nowrap; }
    .price .total { font-weight: 700; color: #0B3B8C; }
    .price .brand { font-weight: 700; }
    .price small { color: #6B7C95; font-size: 7.5pt; }
    .cat { margin-top: 5mm; }
    .cat-hint { font-size: 9pt; color: #5A6B85; margin-bottom: 2mm; }
    .note { background: #FFF8E1; border: 1px solid #F3DFA2; border-radius: 3mm; padding: 3.5mm; font-size: 9.5pt; line-height: 1.45; }
    .shots { display: grid; grid-template-columns: 1fr 1fr; gap: 4mm; }
    .shots figure { margin: 0; border: 1px solid #DCE7F7; border-radius: 3mm; overflow: hidden; background: #F7FAFF; }
    .shots img { width: 100%; display: block; }
    .shots figcaption { font-size: 9pt; padding: 2mm 3mm; }
    .wire { border-left: 3px solid #1A73E8; padding: 0 0 0 4mm; margin-bottom: 4.5mm; }
    .wire p { font-size: 9.5pt; margin: 0 0 1mm; }
    .proto { color: #5A6B85; font-size: 8.5pt !important; }
    .kit td, .kit th { font-size: 9pt; }
    .kit .sum td { background: #EAF2FF; font-weight: 700; }
    .q li { font-size: 10pt; margin-bottom: 2mm; }
    .fix td { font-size: 9pt; }
    '''

    def render(pages, title, path):
        html = f'''<!doctype html><html lang="hi"><head><meta charset="utf-8">
<title>{title}</title><style>{css}</style></head><body>{''.join(pages)}</body></html>'''
        open(path, 'w').write(html)
        return path

    g = render(guide_pages, 'Yash Clinic Hardware Guide', '/tmp/yash-hardware-guide.html')
    pr = render(price_pages_all, 'Yash Clinic Hardware Price List', '/tmp/yash-hardware-prices.html')
    return g, pr


def to_pdf(html, pdf):
    for bin_ in ('google-chrome', 'chromium', 'chromium-browser'):
        try:
            subprocess.run([bin_, '--headless', '--no-sandbox', '--disable-gpu', '--no-pdf-header-footer',
                            '--print-to-pdf=' + pdf, 'file://' + html], check=True, capture_output=True)
            return os.path.getsize(pdf)
        except FileNotFoundError:
            continue
    sys.exit('chrome not found')


def main():
    cats = catalog()
    guide_html, price_html = build(cats)
    os.makedirs(OUT_DIR, exist_ok=True)
    for html, name in ((guide_html, PDF_GUIDE), (price_html, PDF_PRICES)):
        pdf = os.path.join(OUT_DIR, name)
        print('built', pdf, to_pdf(html, pdf), 'bytes')


if __name__ == '__main__':
    main()
