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
