// Minimal text-only PDF writer (A4, Helvetica). No dependencies.
const W = [278,278,355,556,556,889,667,191,333,333,389,584,278,333,278,278,556,556,556,556,556,556,556,556,556,556,278,278,584,584,584,556,1015,667,667,722,722,667,611,778,722,278,500,667,556,833,722,778,667,778,722,667,611,722,667,944,667,667,611,278,278,278,469,556,333,556,556,500,556,556,278,556,556,222,222,500,222,833,556,556,556,556,333,500,278,556,500,722,500,500,500,334,260,334,584];
// Characters that WinAnsi places between 0x80 and 0x9F
const EXTRA = { "€":128, "‚":130, "ƒ":131, "„":132, "…":133, "†":134, "‡":135, "‰":137, "‹":139, "Œ":140, "‘":145, "’":146, "“":147, "”":148, "•":149, "–":150, "—":151, "™":153, "›":155, "œ":156 };

function code(ch) {
  const c = ch.codePointAt(0);
  if ((c >= 32 && c <= 126) || (c >= 160 && c <= 255)) return c;
  return EXTRA[ch] || 0;
}

// Turn any text into codes the built-in font can draw
function encode(str) {
  const out = [];
  for (const ch of str.normalize("NFC")) {
    if (ch === "₦") { out.push(78); continue; }
    let c = code(ch);
    if (!c) {
      const base = ch.normalize("NFD").replace(/\p{M}/gu, "");
      if (!base) continue;
      c = code(base) || 63;
    }
    out.push(c);
  }
  return out;
}

const width = (c) => (c <= 126 ? W[c - 32] : c === 133 || c === 151 ? 1000 : 600);

function wrap(codes, size, max) {
  const lines = [];
  let start = 0, space = -1, w = 0;
  for (let i = 0; i < codes.length; i++) {
    if (codes[i] === 32) space = i;
    w += width(codes[i]) * size / 1000;
    if (w > max && i > start) {
      const cut = space > start ? space : i;
      lines.push(codes.slice(start, cut));
      start = space > start ? space + 1 : i;
      space = -1; w = 0; i = start - 1;
    }
  }
  lines.push(codes.slice(start));
  return lines;
}

const literal = (codes) => codes.map((c) => {
  if (c === 40 || c === 41 || c === 92) return "\\" + String.fromCharCode(c);
  return c > 126 ? "\\" + c.toString(8) : String.fromCharCode(c);
}).join("");

export function textToPdf(title, subtitle, text) {
  const MARGIN = 56, TOP = 786, BOTTOM = 56, MAXW = 595 - MARGIN * 2;
  const pages = [[]];
  let y = TOP;
  const add = (codes, font, size) => {
    const lead = size * 1.4;
    if (y - lead < BOTTOM) { pages.push([]); y = TOP; }
    y -= lead;
    if (codes.length) pages[pages.length - 1].push(`BT /${font} ${size} Tf ${MARGIN} ${y.toFixed(1)} Td (${literal(codes)}) Tj ET`);
  };
  wrap(encode(title), 16, MAXW).forEach((l) => add(l, "F2", 16));
  wrap(encode(subtitle), 10, MAXW).forEach((l) => add(l, "F1", 10));
  add([], "F1", 11);
  for (const para of text.replace(/\r\n?/g, "\n").replace(/\t/g, "    ").split("\n")) {
    wrap(encode(para), 11, MAXW).forEach((l) => add(l, "F1", 11));
  }

  const font = (name) => `<< /Type /Font /Subtype /Type1 /BaseFont /${name} /Encoding /WinAnsiEncoding >>`;
  const objs = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    `<< /Type /Pages /Count ${pages.length} /Kids [${pages.map((_, i) => `${5 + i * 2} 0 R`).join(" ")}] >>`,
    font("Helvetica"),
    font("Helvetica-Bold"),
  ];
  pages.forEach((ops, i) => {
    const body = ops.join("\n");
    objs.push(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents ${6 + i * 2} 0 R >>`);
    objs.push(`<< /Length ${body.length} >>\nstream\n${body}\nendstream`);
  });

  // Everything is ASCII, so string length equals byte offset
  let pdf = "%PDF-1.4\n";
  const offsets = objs.map((o, i) => {
    const at = pdf.length;
    pdf += `${i + 1} 0 obj\n${o}\nendobj\n`;
    return at;
  });
  const xref = pdf.length;
  pdf += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n`;
  pdf += offsets.map((o) => String(o).padStart(10, "0") + " 00000 n \n").join("");
  pdf += `trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF`;
  return new TextEncoder().encode(pdf);
}
