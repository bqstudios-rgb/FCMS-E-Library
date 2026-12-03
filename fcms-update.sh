#!/usr/bin/env bash
# FCMS update: bulk upload, pasted notes as PDF, new sections
set -euo pipefail
cd "${1:-$HOME/masscomm-library}"
die() { echo "STOPPED: $*" >&2; exit 1; }

# ---- check everything before changing anything ----
[ -f functions/utils/pub.js ] || die "this is not the project folder"
[ -z "$(git status --porcelain)" ] || die "you have uncommitted changes (run: git status)"
[ ! -e functions/api/admin/bulk.js ] || die "this update is already installed"
need() { grep -qF -- "$2" "$1" || die "$1 is not as expected (missing: $2). Nothing was changed."; }
need functions/utils/pub.js 'export const CATS = ['
need functions/api/public/browse.js "m.category = 'Textbook'"
need functions/api/public/upload.js 'if (!(await hit(env, ip, "upload"'
need functions/api/public/upload.js 'json, sameOrigin, verifyTurnstile }'
need src/pages/Contribute.jsx 'const CATS = ['
need src/pages/Contribute.jsx "import SubmitSuccess"
need src/pages/Contribute.jsx 'const [done, setDone]'
need src/pages/Contribute.jsx '<form onSubmit={submit}>'
need src/pages/Contribute.jsx '</form>'
need src/pages/CourseDetail.jsx 'const CATS = ['
need public/admin.html '<h2>Pending review</h2>'
[ -f src/components/Turnstile.jsx ] || die "src/components/Turnstile.jsx not found"

# ---- new files ----
mkdir -p 'functions/api/admin'
cat > 'functions/api/admin/bulk.js' <<'FCMS_EOF'
import { json, sameOrigin, getAdmin } from "../../utils/auth.js";
import { STANDARD, MIME, looksRight, cleanName, bufHash } from "../../utils/files.js";
import { storageReady } from "../../utils/storage.js";
import { notifyTelegram } from "../../utils/telegram.js";
import { CATS } from "../../utils/pub.js";
import { publish } from "../../utils/publish.js";

export async function onRequestPost(ctx) {
  const { request, env } = ctx;
  if (!sameOrigin(request)) return json({ error: "Forbidden" }, 403);
  const admin = await getAdmin(ctx);
  if (!admin) return json({ error: "Unauthorized" }, 401);

  // JSON body = the browser has finished a batch: send one Telegram summary
  if ((request.headers.get("content-type") || "").includes("application/json")) {
    const b = await request.json().catch(() => ({}));
    const n = (v) => Math.max(0, parseInt(v, 10) || 0);
    await notifyTelegram(env, "BULK UPLOAD\nAdmin: " + (admin.name || admin.email) + "\nBatch: " + String(b.batch || "").slice(0, 80) + "\nPublished: " + n(b.done) + "\nNot published: " + n(b.failed));
    return json({ ok: true });
  }

  if (!storageReady(env)) return json({ error: "Storage is not available." }, 503);
  if (parseInt(request.headers.get("content-length") || "0", 10) > STANDARD + 200 * 1024) return json({ error: "Over 3 MB. Use single upload and compress it." }, 413);
  let form;
  try { form = await request.formData(); } catch { return json({ error: "Bad request" }, 400); }
  const batch = String(form.get("batch") || "").trim();
  const category = String(form.get("category") || "");
  const file = form.get("file");
  if (batch.length < 2 || batch.length > 80) return json({ error: "Enter a batch name (2 to 80 characters)." }, 400);
  if (!CATS.includes(category)) return json({ error: "Choose a section." }, 400);
  if (!file || typeof file === "string" || !file.size) return json({ error: "Empty or missing file." }, 400);
  if (file.size > STANDARD) return json({ error: "Over 3 MB. Use single upload and compress it." }, 413);
  const course = await env.DB.prepare("SELECT id, level_id, code, title FROM courses WHERE id = ? AND is_approved = 1").bind(String(form.get("course") || "")).first();
  if (!course) return json({ error: "Choose a valid course." }, 400);

  const original = String(file.name);
  const ext = (original.split(".").pop() || "").toLowerCase();
  if (!MIME[ext]) return json({ error: "File type not allowed." }, 400);
  const bytes = await file.arrayBuffer();
  if (!looksRight(ext, new Uint8Array(bytes.slice(0, 1024)))) return json({ error: "Content does not match the file type." }, 400);
  const hash = await bufHash(bytes);
  const dup = await env.DB.prepare("SELECT id FROM submissions WHERE file_hash = ? AND status IN ('pending','approved') LIMIT 1").bind(hash).first();
  if (dup) return json({ error: "Duplicate: already uploaded." }, 409);

  let title = original.replace(/\.[^.]+$/, "").replace(/[_]+/g, " ").trim().slice(0, 120);
  if (title.length < 3) title = (course.code + " " + title).trim();
  try {
    await publish(env, admin.id, { bytes, hash, course, title, ext, mime: MIME[ext], filename: cleanName(original), category, action: "bulk_upload", details: "Batch: " + batch });
  } catch (e) { return json({ error: "Could not save. Retry." }, 500); }
  return json({ ok: true }, 201);
}
FCMS_EOF
mkdir -p 'functions/api/admin'
cat > 'functions/api/admin/paste.js' <<'FCMS_EOF'
import { json, sameOrigin, getAdmin } from "../../utils/auth.js";
import { bufHash, cleanName } from "../../utils/files.js";
import { storageReady } from "../../utils/storage.js";
import { notifyTelegram } from "../../utils/telegram.js";
import { textToPdf } from "../../utils/pdf.js";
import { hasScript } from "../../utils/scan.js";
import { publish } from "../../utils/publish.js";

export async function onRequestPost(ctx) {
  const { request, env } = ctx;
  if (!sameOrigin(request)) return json({ error: "Forbidden" }, 403);
  const admin = await getAdmin(ctx);
  if (!admin) return json({ error: "Unauthorized" }, 401);
  if (!storageReady(env)) return json({ error: "Storage is not available." }, 503);
  let body;
  try { body = await request.json(); } catch { return json({ error: "Bad request" }, 400); }
  const title = String(body?.title || "").trim();
  const text = String(body?.text || "").trim();
  if (hasScript(title, text)) return json({ error: "A script was detected. Remove it and try again." }, 400);
  if (title.length < 3 || title.length > 120) return json({ error: "Enter a title (3 to 120 characters)." }, 400);
  if (text.length < 20 || text.length > 50000) return json({ error: "Notes must be 20 to 50,000 characters." }, 400);
  const course = await env.DB.prepare("SELECT id, level_id, code, title FROM courses WHERE id = ? AND is_approved = 1").bind(String(body.course || "")).first();
  if (!course) return json({ error: "Choose a valid course." }, 400);
  const bytes = textToPdf(title, course.code + " " + course.title, text);
  const hash = await bufHash(bytes);
  const dup = await env.DB.prepare("SELECT id FROM submissions WHERE file_hash = ? AND status IN ('pending','approved') LIMIT 1").bind(hash).first();
  if (dup) return json({ error: "These notes are already in the library or awaiting review." }, 409);
  try {
    await publish(env, admin.id, { bytes, hash, course, title, ext: "pdf", mime: "application/pdf", filename: cleanName(title) + ".pdf", category: "Notes", action: "paste_notes", details: title });
  } catch (e) { return json({ error: "Could not publish. Please try again." }, 500); }
  await notifyTelegram(env, "ADMIN NOTES PUBLISHED\nAdmin: " + (admin.name || admin.email) + "\nTitle: " + title + "\nCourse: " + course.code);
  return json({ ok: true }, 201);
}
FCMS_EOF
mkdir -p 'functions/api/public'
cat > 'functions/api/public/paste.js' <<'FCMS_EOF'
import { json, sameOrigin, verifyTurnstile, checkLock } from "../../utils/auth.js";
import { hit } from "../../utils/limit.js";
import { sha256Hex } from "../../utils/crypto.js";
import { bufHash, cleanName, newTicket } from "../../utils/files.js";
import { storageReady, putFile, deleteFile } from "../../utils/storage.js";
import { notifyTelegram } from "../../utils/telegram.js";
import { textToPdf } from "../../utils/pdf.js";
import { hasScript, blockIp, BLOCK_ACTION } from "../../utils/scan.js";

const LIMIT = 50000;
const BLOCKED = "Uploads from your network are blocked for 24 hours.";

export async function onRequestPost({ request, env }) {
  if (!sameOrigin(request)) return json({ error: "Forbidden" }, 403);
  if (!storageReady(env)) return json({ error: "Uploads are not available yet." }, 503);
  if (parseInt(request.headers.get("content-length") || "0", 10) > 400 * 1024) return json({ error: "Your notes are too long." }, 413);
  const ip = request.headers.get("CF-Connecting-IP") || "unknown";
  if (await checkLock(env, ip, BLOCK_ACTION)) return json({ error: BLOCKED }, 403);
  if (!(await hit(env, ip, "upload", 6, 3600))) return json({ error: "Too many uploads. Please try again later." }, 429);
  let body;
  try { body = await request.json(); } catch { return json({ error: "Bad request" }, 400); }
  if (!(await verifyTurnstile(env, String(body?.turnstile || ""), ip, "contribute"))) return json({ error: "Verification failed. Please try again." }, 400);

  const name = String(body.name || "").trim();
  const title = String(body.title || "").trim();
  const text = String(body.text || "").trim();
  const courseId = String(body.course || "");
  if (hasScript(name, title, text)) {
    await blockIp(env, ip);
    await notifyTelegram(env, "BLOCKED: script detected in pasted notes. Uploads from that network are blocked for 24 hours. Time: " + new Date().toISOString());
    return json({ error: "A script was detected. " + BLOCKED }, 403);
  }
  if (name.length < 2 || name.length > 60) return json({ error: "Please enter your name (2 to 60 characters)." }, 400);
  if (title.length < 3 || title.length > 120) return json({ error: "Please enter a title (3 to 120 characters)." }, 400);
  if (text.length < 20 || text.length > LIMIT) return json({ error: "Notes must be 20 to 50,000 characters." }, 400);
  const course = await env.DB.prepare("SELECT id, level_id, code, title FROM courses WHERE id = ? AND is_approved = 1").bind(courseId).first();
  if (!course) return json({ error: "Please choose a valid course." }, 400);

  const bytes = textToPdf(title, course.code + " " + course.title, text);
  const hash = await bufHash(bytes);
  const dup = await env.DB.prepare("SELECT id FROM submissions WHERE file_hash = ? AND status IN ('pending','approved') LIMIT 1").bind(hash).first();
  if (dup) return json({ error: "These notes have already been submitted." }, 409);
  const sim = await env.DB.prepare("SELECT id FROM submissions WHERE course_id = ? AND status IN ('pending','approved') AND lower(title) = lower(?) LIMIT 1").bind(courseId, title).first();

  const id = crypto.randomUUID();
  let stored;
  try { stored = await putFile(env, "sub/" + id, bytes, "application/pdf", course.level_id); }
  catch (e) { return json({ error: "Could not store your notes. Please try again." }, 500); }
  for (let i = 0; i < 5; i++) {
    const ticket = newTicket(name);
    try {
      await env.DB.prepare("INSERT INTO submissions (id, ticket_number, secret_hash, contributor_name, course_id, title, type, original_filename, mime_type, size_bytes, file_hash, duplicate_warning, possible_duplicate_of, status, r2_original_key, category) VALUES (?,?,?,?,?,?,'pdf',?,'application/pdf',?,?,?,?,'pending',?,'Notes')")
        .bind(id, ticket, await sha256Hex(ticket + ":"), name, courseId, title, cleanName(title) + ".pdf", bytes.byteLength, hash, sim ? 1 : 0, sim ? sim.id : null, stored).run();
      await notifyTelegram(env, "NEW PASTED NOTES | Contributor: " + name + " | Title: " + title + " | Course: " + course.code + " | Time: " + new Date().toISOString());
      return json({ ok: true, ticket, secret: "", needsCompression: false }, 201);
    } catch (e) { /* retry with a new ticket */ }
  }
  try { await deleteFile(env, stored); } catch (e) {}
  return json({ error: "Could not save your notes. Please try again." }, 500);
}
FCMS_EOF
mkdir -p 'functions/utils'
cat > 'functions/utils/pdf.js' <<'FCMS_EOF'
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
FCMS_EOF
mkdir -p 'functions/utils'
cat > 'functions/utils/publish.js' <<'FCMS_EOF'
import { sha256Hex } from "./crypto.js";
import { newTicket } from "./files.js";
import { putFile, deleteFile } from "./storage.js";

// Admin content skips review: submissions + materials + search_index + activity_log in one batch
export async function publish(env, adminId, o) {
  const id = crypto.randomUUID();
  const mid = crypto.randomUUID();
  const stored = await putFile(env, "sub/" + id, o.bytes, o.mime, o.course.level_id);
  for (let i = 0; i < 5; i++) {
    const ticket = newTicket("Admin");
    try {
      await env.DB.batch([
        env.DB.prepare("INSERT INTO submissions (id, ticket_number, secret_hash, contributor_name, course_id, title, type, original_filename, mime_type, size_bytes, file_hash, duplicate_warning, status, r2_original_key, category) VALUES (?,?,?,'Admin',?,?,?,?,?,?,?,0,'approved',?,?)")
          .bind(id, ticket, await sha256Hex(ticket + ":"), o.course.id, o.title, o.ext, o.filename, o.mime, o.bytes.byteLength, o.hash, stored, o.category),
        env.DB.prepare("INSERT INTO materials (id, submission_id, course_id, contributor_name, title, type, size_bytes, r2_object_key, category) VALUES (?,?,?,'Admin',?,?,?,?,?)")
          .bind(mid, id, o.course.id, o.title, o.ext, o.bytes.byteLength, stored, o.category),
        env.DB.prepare("INSERT INTO search_index (title, course_code, course_title, contributor_name, material_id) VALUES (?,?,?,'Admin',?)")
          .bind(o.title, o.course.code, o.course.title, mid),
        env.DB.prepare("INSERT INTO activity_log (id, admin_id, action, target_type, target_id, details) VALUES (?,?,?,'material',?,?)")
          .bind(crypto.randomUUID(), adminId, o.action, mid, o.details),
      ]);
      return mid;
    } catch (e) { console.error("publish failed", e); }
  }
  try { await deleteFile(env, stored); } catch (e) {}
  throw new Error("could not save");
}
FCMS_EOF
mkdir -p 'functions/utils'
cat > 'functions/utils/scan.js' <<'FCMS_EOF'
// Looks for markup that only makes sense as an attempt to run code.
// Plain mentions such as "JavaScript: a history" are allowed.
const BAD = [
  /<\s*\/?\s*(script|iframe|object|embed|applet)\b/i,
  /<[a-z][^<>]*[\s\/"']on[a-z]+\s*=/i,
  /javascript:(?=\S)/i,
  /data:text\/html/i,
  /<\?php/i,
];

export function hasScript(...values) {
  return values.some((v) => {
    const s = String(v || "").replace(/[\u0000​-‍﻿]/g, "");
    return BAD.some((re) => re.test(s));
  });
}

export const BLOCK_ACTION = "script_block";

export async function blockIp(env, ip) {
  if (!ip || ip === "unknown") return;
  const until = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString();
  await env.DB.prepare("INSERT INTO rate_limits (ip_address, action, attempts, lockout_until) VALUES (?, ?, 1, ?) ON CONFLICT(ip_address, action) DO UPDATE SET attempts = rate_limits.attempts + 1, lockout_until = excluded.lockout_until")
    .bind(ip, BLOCK_ACTION, until).run();
}
FCMS_EOF
mkdir -p 'public'
cat > 'public/bulk.html' <<'FCMS_EOF'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<meta name="robots" content="noindex">
<title>Bulk upload | FCMS Library</title>
<style>
*{box-sizing:border-box;margin:0;font-family:system-ui,-apple-system,sans-serif}
[hidden]{display:none!important}
body{background:#fff;color:#1F2937}
main{max-width:420px;margin:20px auto;padding:0 16px 40px}
h1{color:#002F68;font-size:22px;margin:12px 0}
h2{color:#002F68;font-size:18px;margin:32px 0 12px;border-top:1px solid #E5E7EB;padding-top:20px}
a{color:#002F68}
label{display:block;font-size:14px;font-weight:500;color:#002F68;margin-bottom:14px}
input,select,textarea{display:block;width:100%;margin-top:4px;padding:10px;border:1px solid #E5E7EB;border-radius:8px;font-size:16px;background:#fff;color:#1F2937}
button{width:100%;padding:12px;border:none;border-radius:999px;background:#04CEFF;color:#002F68;font-weight:600;font-size:15px;cursor:pointer;margin-bottom:10px}
button:disabled{opacity:.5}
.note{font-size:14px;color:#6B7280;margin-bottom:12px}
li{list-style:none;border:1px solid #E5E7EB;border-radius:8px;padding:8px 10px;margin-bottom:6px;font-size:14px;overflow-wrap:anywhere}
ul{padding:0}
</style>
</head>
<body>
<main>
  <a href="/admin.html">Back to dashboard</a>
  <p id="signin" class="note" hidden>Sign in on the dashboard first.</p>
  <div id="app" hidden>
    <h1>Bulk upload</h1>
    <p class="note">Files publish straight away. 3 MB limit per file.</p>
    <form id="bulk">
      <label>Course<select id="course" required></select></label>
      <label>Section<select id="category"><option>Notes</option><option>Documents</option><option>Textbooks</option></select></label>
      <label>Batch name (admins only)<input id="batch" minlength="2" maxlength="80" required></label>
      <label>Choose a folder<input id="folder" type="file" webkitdirectory multiple></label>
      <label>Or choose files<input id="files" type="file" multiple></label>
      <button id="start" type="submit">Upload all</button>
      <button id="retry" type="button" hidden>Retry failed</button>
    </form>
    <p id="summary" class="note"></p>
    <ul id="list"></ul>

    <h2>Paste notes</h2>
    <p class="note">Published straight away as a PDF under Notes.</p>
    <form id="paste">
      <label>Course<select id="pcourse" required></select></label>
      <label>Title<input id="ptitle" minlength="3" maxlength="120" required></label>
      <label>Notes<textarea id="ptext" rows="12" minlength="20" maxlength="50000" required></textarea></label>
      <button id="publish" type="submit">Publish notes</button>
    </form>
    <p id="pmsg" class="note"></p>
  </div>
</main>
<script src="/bulk.js"></script>
</body>
</html>
FCMS_EOF
mkdir -p 'public'
cat > 'public/bulk.js' <<'FCMS_EOF'
(function () {
  const $ = (id) => document.getElementById(id);
  let rows = [];
  let settings = null;

  async function send(path, body) {
    const isForm = body instanceof FormData;
    try {
      const r = await fetch(path, { method: "POST", credentials: "same-origin", headers: isForm ? {} : { "Content-Type": "application/json" }, body: isForm ? body : JSON.stringify(body) });
      const d = await r.json().catch(() => ({}));
      return { ok: r.ok && d.ok === true, status: r.status, error: d.error || "Request failed (" + r.status + ")" };
    } catch (e) {
      return { ok: false, status: 0, error: "Network error" };
    }
  }

  async function init() {
    const me = await fetch("/api/admin/me", { credentials: "same-origin" });
    if (!me.ok) { $("signin").hidden = false; return; }
    $("app").hidden = false;
    const data = await (await fetch("/api/public/browse")).json();
    for (const id of ["course", "pcourse"]) {
      const sel = $(id);
      sel.append(new Option("Choose a course", ""));
      data.courses.forEach((c) => sel.append(new Option(c.code + " " + c.title, c.id)));
    }
  }

  async function run(list) {
    $("start").disabled = true;
    $("retry").hidden = true;
    let done = 0;
    for (const row of list) {
      row.li.textContent = row.file.name + ": uploading...";
      if (row.file.size > 3145728) {
        row.state = "skipped";
        row.li.textContent = row.file.name + ": over 3 MB. Use single upload and compress it.";
        continue;
      }
      const fd = new FormData();
      Object.entries(settings).forEach(([k, v]) => fd.append(k, v));
      fd.append("file", row.file);
      const r = await send("/api/admin/bulk", fd);
      if (r.ok) done++;
      // Only network and server errors are worth retrying
      row.state = r.ok ? "done" : (r.status === 0 || r.status >= 500 ? "failed" : "skipped");
      row.li.textContent = row.file.name + ": " + (r.ok ? "published" : r.error);
      if (r.status === 401) break;
    }
    const count = (s) => rows.filter((x) => x.state === s).length;
    $("summary").textContent = count("done") + " of " + rows.length + " published, " + count("skipped") + " skipped, " + count("failed") + " failed.";
    $("retry").hidden = !count("failed");
    $("start").disabled = false;
    await send("/api/admin/bulk", { batch: settings.batch, done, failed: list.length - done });
  }

  $("bulk").addEventListener("submit", (e) => {
    e.preventDefault();
    const picked = [...$("folder").files, ...$("files").files].filter((f) => !f.name.startsWith("."));
    if (!picked.length) { $("summary").textContent = "Choose a folder or some files."; return; }
    settings = { course: $("course").value, category: $("category").value, batch: $("batch").value.trim() };
    $("list").textContent = "";
    rows = picked.map((file) => {
      const li = document.createElement("li");
      li.textContent = file.name + ": waiting";
      $("list").append(li);
      return { file, li, state: "waiting" };
    });
    run(rows);
  });

  $("retry").addEventListener("click", () => run(rows.filter((x) => x.state === "failed")));

  $("paste").addEventListener("submit", async (e) => {
    e.preventDefault();
    $("publish").disabled = true;
    $("pmsg").textContent = "Publishing...";
    const r = await send("/api/admin/paste", { course: $("pcourse").value, title: $("ptitle").value, text: $("ptext").value });
    $("pmsg").textContent = r.ok ? "Published." : r.error;
    if (r.ok) { $("ptitle").value = ""; $("ptext").value = ""; }
    $("publish").disabled = false;
  });

  init();
})();
FCMS_EOF
mkdir -p 'src/components'
cat > 'src/components/PasteNotes.jsx' <<'FCMS_EOF'
import { useState } from 'react';
import Turnstile from './Turnstile';

export default function PasteNotes({ courses, onDone }) {
  const [f, setF] = useState({ name: '', title: '', course: '', text: '' });
  const [tok, setTok] = useState('');
  const [wkey, setWkey] = useState(0);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value });

  const submit = async (e) => {
    e.preventDefault();
    setErr('');
    if (!tok) return setErr('Please complete the verification.');
    setBusy(true);
    try {
      const r = await fetch('/api/public/paste', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ ...f, turnstile: tok }),
      });
      const d = await r.json().catch(() => ({}));
      if (!r.ok || !d.ticket) throw new Error(d.error || 'Submission failed. Please try again.');
      onDone(d);
    } catch (x) {
      setErr(x.message);
      setTok('');
      setWkey(wkey + 1);
    }
    setBusy(false);
  };

  return (
    <form onSubmit={submit}>
      <label>Your name
        <input value={f.name} onChange={set('name')} minLength={2} maxLength={60} required />
      </label>
      <label>Title
        <input value={f.title} onChange={set('title')} minLength={3} maxLength={120} required />
      </label>
      <label>Course
        <select value={f.course} onChange={set('course')} required>
          <option value="">Choose a course</option>
          {courses.map((c) => (
            <option key={c.id} value={c.id}>{c.code} {c.title}</option>
          ))}
        </select>
      </label>
      <label>Notes (plain text, 50,000 characters maximum)
        <textarea value={f.text} onChange={set('text')} rows={12} minLength={20} maxLength={50000} required />
      </label>
      <Turnstile key={wkey} action="contribute" onToken={setTok} />
      {err && <div className="notice">{err}</div>}
      <button type="submit" className="btn-primary" disabled={busy}>
        {busy ? 'Submitting...' : 'Submit for review'}
      </button>
    </form>
  );
}
FCMS_EOF

# ---- small patches to existing files ----
sed -i "s/^export const CATS = \[.*\];/export const CATS = [\"Notes\", \"Documents\", \"Textbooks\"];/" functions/utils/pub.js
sed -i "s/m\.category = 'Textbook'/m.category = 'Textbooks'/" functions/api/public/browse.js
sed -i "s/^const CATS = \[.*\];/const CATS = ['Notes', 'Documents', 'Textbooks'];/" src/pages/Contribute.jsx
sed -i "s/^const CATS = \[.*\];/const CATS = ['All', 'Notes', 'Documents', 'Textbooks'];/" src/pages/CourseDetail.jsx

# blocked networks cannot upload files either
sed -i 's/json, sameOrigin, verifyTurnstile }/json, sameOrigin, verifyTurnstile, checkLock }/' functions/api/public/upload.js
sed -i '/if (!(await hit(env, ip, "upload"/i\  if (await checkLock(env, ip, "script_block")) return json({ error: "Uploads from your network are blocked for 24 hours." }, 403);' functions/api/public/upload.js

# Upload / Paste switch on the Contribute page
sed -i "/^import SubmitSuccess/a import PasteNotes from '../components/PasteNotes';" src/pages/Contribute.jsx
sed -i "/const \[done, setDone\]/a\  const [mode, setMode] = useState('file');" src/pages/Contribute.jsx
sed -i "/<form onSubmit={submit}>/i\\
      <div className=\"tabs\">\\
        <button type=\"button\" className={'tab' + (mode === 'file' ? ' active' : '')} onClick={() => { setMode('file'); setTok(''); }}>Upload a file</button>\\
        <button type=\"button\" className={'tab' + (mode === 'paste' ? ' active' : '')} onClick={() => setMode('paste')}>Paste notes</button>\\
      </div>\\
      {mode === 'paste' ? <PasteNotes courses={courses} onDone={setDone} /> : (" src/pages/Contribute.jsx
sed -i "/<\/form>/a\      )}" src/pages/Contribute.jsx

# link from the admin dashboard
sed -i '/<h2>Pending review<\/h2>/i\    <a href="/bulk.html" style="display:block;text-align:center;background:#04CEFF;color:#002F68;padding:12px;border-radius:9999px;text-decoration:none;font-weight:600;margin-top:16px">Bulk upload and paste notes</a>' public/admin.html

echo
echo "DONE. Files changed:"
git status --short
echo
echo "Other places that may still use the old section names (blank means none):"
grep -rnE "Past questions|Slides|['\"]Textbook['\"]" src functions public --include='*.js' --include='*.jsx' --include='*.html' || true
