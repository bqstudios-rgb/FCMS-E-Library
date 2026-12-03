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
