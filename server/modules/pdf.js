// Zero-dependency PDF writer. The host is shared Node hosting, so no native
// modules and no npm packages: everything below is plain PDF syntax with the
// standard Helvetica fonts, which every reader already has.
const zlib = require('zlib');

const SIZES = { A4: [595.28, 841.89], A5: [419.53, 595.28], A6: [297.64, 419.53] };
// 58mm and 80mm thermal rolls (dots at 203dpi -> points).
const ROLL = { 58: [164, 620], 80: [226, 760] };

const W_REG = [278,278,355,556,556,889,667,191,333,333,389,584,278,333,278,278,556,556,556,556,556,556,556,556,556,556,278,278,584,584,584,556,1015,667,667,722,722,667,611,778,722,278,500,667,556,833,722,778,667,778,722,667,611,722,667,944,667,667,611,278,278,278,469,556,333,556,556,500,556,556,278,556,556,222,222,500,222,833,556,556,556,556,333,500,278,556,500,722,500,500,500,334,260,334,584];
const W_BOLD = [278,333,474,556,556,889,722,238,333,333,389,584,278,333,278,278,556,556,556,556,556,556,556,556,556,556,333,333,584,584,584,611,975,722,722,722,722,667,611,778,722,278,556,722,611,833,722,778,667,778,722,667,611,722,667,944,667,667,611,333,278,333,584,556,333,556,611,556,611,556,333,611,611,278,278,556,278,889,611,611,611,611,389,556,333,611,556,778,556,556,500,389,280,389,584];

function strWidth(str, size, bold) {
  const t = bold ? W_BOLD : W_REG;
  let w = 0;
  for (const ch of String(str)) {
    const c = ch.charCodeAt(0);
    w += c >= 32 && c <= 126 ? t[c - 32] : c > 126 ? 556 : 278;
  }
  return (w * size) / 1000;
}

// WinAnsi cannot carry the rupee sign or Indic scripts; keep output honest.
function clean(s) {
  return String(s === null || s === undefined ? '' : s)
    .replace(/₹/g, 'Rs.')
    .replace(/[\u2018\u2019]/g, "'")
    .replace(/[\u201c\u201d]/g, '"')
    .replace(/[\u2013\u2014]/g, '-')
    .replace(/[^\x20-\x7E\n]/g, '');
}
const esc = (s) => clean(s).replace(/\\/g, '\\\\').replace(/\(/g, '\\(').replace(/\)/g, '\\)');

const rgb = (c) => {
  if (!c) return '0 0 0';
  if (Array.isArray(c)) return c.map((x) => (x / 255).toFixed(3)).join(' ');
  const h = String(c).replace('#', '');
  const n = parseInt(h.length === 3 ? h.split('').map((x) => x + x).join('') : h, 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255].map((x) => (x / 255).toFixed(3)).join(' ');
};

class PDF {
  constructor(opts = {}) {
    this.size = opts.size || 'A4';
    this.margin = opts.margin === undefined ? 36 : opts.margin;
    this.setSize(this.size, opts.roll);
    this.pages = [];
    this.newPage();
  }

  setSize(name, roll) {
    if (name === 'roll') {
      const w = ROLL[roll || 80] || ROLL[80];
      this.W = w[0]; this.H = w[1]; this.margin = this.margin === 36 ? 8 : this.margin;
    } else {
      const s = SIZES[name] || SIZES.A4;
      this.W = s[0]; this.H = s[1];
    }
    this.size = name;
  }

  get width() { return this.W; }
  get height() { return this.H; }

  // Horizontal rule at y.
  hr(x1, y, x2, o = {}) { return this.line(x1, y, x2, y, o); }

  // Wrapped paragraph. Advances this.y and returns the new y so callers can
  // simply stack paragraphs without measuring text themselves.
  paragraph(str, x, y, o = {}) {
    const size = o.size || 9.5;
    const lh = o.lineHeight || size * 1.35;
    const width = o.width || this.W - x * 2;
    const lines = this.wrap(String(str || ''), width, size, !!o.bold);
    lines.forEach((line, i) => this.text(line, x, y + i * lh, { size, bold: o.bold, color: o.color }));
    this.y = y + lines.length * lh;
    return this;
  }

  newPage() {
    this.ops = [];
    this.pages.push(this.ops);
    this.y = this.margin;
    return this;
  }

  space(h) {
    if (this.y + h > this.H - this.margin) this.newPage();
    return this;
  }

  // y is measured from the top of the page.
  text(str, x, y, o = {}) {
    const size = o.size || 10;
    const bold = !!o.bold;
    const color = rgb(o.color || '#0A204B');
    const s = clean(str);
    if (!s) return this;
    const lines = o.width ? this.wrap(s, o.width, size, bold) : [s];
    lines.forEach((line, i) => {
      let lx = x;
      if (o.align === 'right') lx = x - strWidth(line, size, bold);
      else if (o.align === 'center') lx = x - strWidth(line, size, bold) / 2;
      const ly = this.H - (y + i * (o.lineHeight || size * 1.28));
      this.ops.push(`BT /${bold ? 'F2' : 'F1'} ${size} Tf ${color} rg ${lx.toFixed(2)} ${ly.toFixed(2)} Td (${esc(line)}) Tj ET`);
    });
    return this;
  }

  wrap(str, width, size, bold) {
    const out = [];
    for (const para of String(str).split('\n')) {
      let line = '';
      for (const word of para.split(/\s+/)) {
        const test = line ? line + ' ' + word : word;
        if (strWidth(test, size, bold) > width && line) { out.push(line); line = word; } else line = test;
      }
      out.push(line);
    }
    return out;
  }

  rect(x, y, w, h, o = {}) {
    const top = this.H - y - h;
    if (o.fill) this.ops.push(`${rgb(o.fill)} rg ${x.toFixed(2)} ${top.toFixed(2)} ${w.toFixed(2)} ${h.toFixed(2)} re f`);
    if (o.stroke) this.ops.push(`${rgb(o.stroke)} RG ${(o.lw || 0.7).toFixed(2)} w ${x.toFixed(2)} ${top.toFixed(2)} ${w.toFixed(2)} ${h.toFixed(2)} re S`);
    return this;
  }

  line(x1, y1, x2, y2, o = {}) {
    this.ops.push(`${rgb(o.color || '#D8E4F5')} RG ${(o.lw || 0.7).toFixed(2)} w ${x1.toFixed(2)} ${(this.H - y1).toFixed(2)} m ${x2.toFixed(2)} ${(this.H - y2).toFixed(2)} l S`);
    return this;
  }

  // A clinic badge drawn with shapes: no image file needed.
  badge(x, y, size = 30, color = '#0C4EA2') {
    this.rect(x, y, size, size, { fill: color });
    const p = size * 0.26;
    this.rect(x + size / 2 - p / 2, y + size * 0.24, p, size * 0.52, { fill: '#FFFFFF' });
    this.rect(x + size * 0.24, y + size / 2 - p / 2, size * 0.52, p, { fill: '#FFFFFF' });
    return this;
  }

  // Simple table. Returns the y position after the last row.
  table(o) {
    const size = o.size || 9;
    const pad = o.pad === undefined ? 5 : o.pad;
    const headH = o.headH || size + pad * 2;
    let y = o.y;
    const drawRow = (cells, bold, fill) => {
      const heights = cells.map((c, i) => this.wrap(c === null || c === undefined ? '' : c, o.widths[i] - pad * 2, size, bold).length);
      const rowH = Math.max(...heights) * size * 1.25 + pad * 2;
      if (y + rowH > this.H - this.margin) { this.newPage(); y = this.margin; }
      if (fill) this.rect(o.x, y, o.widths.reduce((a, b) => a + b, 0), rowH, { fill });
      let x = o.x;
      cells.forEach((c, i) => {
        const align = (o.align && o.align[i]) || 'left';
        const tx = align === 'right' ? x + o.widths[i] - pad : align === 'center' ? x + o.widths[i] / 2 : x + pad;
        this.text(c === null || c === undefined ? '' : String(c), tx, y + pad + size * 0.95, { size, bold, align, width: o.widths[i] - pad * 2, color: o.color || '#0A204B' });
        x += o.widths[i];
      });
      y += rowH;
      return rowH;
    };
    if (o.header) drawRow(o.header, true, o.headFill || '#E3EEFB');
    (o.rows || []).forEach((r, i) => drawRow(r, false, i % 2 ? (o.zebra || '#F7FAFE') : null));
    return y;
  }

  build() {
    const objs = [];
    const push = (s) => { objs.push(s); return objs.length; };
    const font1 = push('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>');
    const font2 = push('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>');
    const pagesId = objs.length + 1 + this.pages.length * 2; // reserved below
    const pageIds = [];
    this.pages.forEach((ops) => {
      const stream = ops.join('\n');
      const contentId = push(`<< /Length ${Buffer.byteLength(stream, 'latin1')} >>\nstream\n${stream}\nendstream`);
      pageIds.push(push(`<< /Type /Page /Parent ${pagesId} 0 R /MediaBox [0 0 ${this.W.toFixed(2)} ${this.H.toFixed(2)}] /Resources << /Font << /F1 ${font1} 0 R /F2 ${font2} 0 R >> >> /Contents ${contentId} 0 R >>`));
    });
    const realPages = push(`<< /Type /Pages /Count ${pageIds.length} /Kids [${pageIds.map((i) => i + ' 0 R').join(' ')}] >>`);
    if (realPages !== pagesId) throw new Error('pdf page tree misnumbered');
    const catalog = push(`<< /Type /Catalog /Pages ${pagesId} 0 R >>`);
    const info = push(`<< /Producer (Yash Clinic) /Creator (Yash Clinic) >>`);

    let out = '%PDF-1.4\n%\xE2\xE3\xCF\xD3\n';
    const offsets = [];
    objs.forEach((body, i) => {
      offsets.push(Buffer.byteLength(out, 'latin1'));
      out += `${i + 1} 0 obj\n${body}\nendobj\n`;
    });
    const xref = Buffer.byteLength(out, 'latin1');
    out += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n`;
    offsets.forEach((o) => { out += String(o).padStart(10, '0') + ' 00000 n \n'; });
    out += `trailer\n<< /Size ${objs.length + 1} /Root ${catalog} 0 R /Info ${info} 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
    return Buffer.from(out, 'latin1');
  }
}

module.exports = { PDF, strWidth, clean };
